import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import 'novel_reader_assets.dart';
import 'novel_store.dart';

/// 将 EPUB 解析/读取异常转换成中文提示，避免把英文异常直接显示给用户。
String friendlyEpubError(Object error) {
  if (error is FormatException) {
    final message = error.message.trim();
    if (message.contains(RegExp(r'[\u4e00-\u9fff]'))) return message;
    return 'EPUB 文件格式异常，请确认文件完整后重试';
  }
  if (error is FileSystemException) {
    return '无法读取 EPUB 文件，请确认文件仍然存在且可访问';
  }
  if (error is StateError) {
    final message = error.message.trim();
    if (message.contains(RegExp(r'[\u4e00-\u9fff]'))) return message;
  }
  return 'EPUB 打开失败，请确认文件完整后重试';
}

class EpubPrepareResult {
  const EpubPrepareResult({
    required this.title,
    required this.author,
    required this.htmlPath,
    this.coverPath,
  });

  final String title;
  final String author;
  final String htmlPath;
  final String? coverPath;
}

/// 导入阶段只读取元数据/封面，不展开整本 EPUB。
class EpubImportResult {
  const EpubImportResult({
    required this.title,
    required this.author,
    this.coverPath,
  });

  final String title;
  final String author;
  final String? coverPath;
}

class _ZipItem {
  _ZipItem(this.entry, this.path);
  final ArchiveFile entry;
  final String path;
}

Map<String, String?> _inspectImportedBookInIsolate({
  required String bookId,
  required String epubPath,
  required String coversDirPath,
  String? fallbackTitle,
}) {
  final input = InputFileStream(epubPath);
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBuffer(input);
    } catch (_) {
      throw const FormatException('无法解析 EPUB 压缩包，请确认文件完整后重试');
    }
    final items = EpubService._mapEntries(archive);
    final containerItem = items['meta-inf/container.xml'];
    if (containerItem == null) {
      throw const FormatException('EPUB 缺少 META-INF/container.xml');
    }
    final containerXml = EpubService._decodeEntry(containerItem.entry);
    final opfHref = EpubService._matchFirst(
      containerXml,
      RegExp(r'''full-path\s*=\s*["']([^"']+)["']''', caseSensitive: false),
    );
    if (opfHref == null) {
      throw const FormatException('EPUB 缺少 OPF 文件');
    }
    final opfPath = EpubService._cleanZipPath(EpubService._safeDecode(opfHref));
    final opfItem = items[opfPath.toLowerCase()];
    if (opfItem == null) {
      throw const FormatException('EPUB 的 OPF 文件不存在');
    }
    final opfText = EpubService._decodeEntry(opfItem.entry);
    final manifest = EpubService._parseManifest(opfText);
    final title = EpubService._cleanText(
      EpubService._matchFirst(
        opfText,
        RegExp(r'<dc:title[^>]*>(.*?)</dc:title>', dotAll: true),
      ),
    );
    final author = EpubService._cleanText(
      EpubService._matchFirst(
        opfText,
        RegExp(r'<dc:creator[^>]*>(.*?)</dc:creator>', dotAll: true),
      ),
    );
    final baseName = EpubService._cleanText(
      p.basenameWithoutExtension(fallbackTitle ?? epubPath),
    ).replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    final finalTitle = title.isEmpty
        ? (baseName.isEmpty ? '未命名书籍' : baseName)
        : title;

    String? coverPath;
    final coverSource = EpubService._findCoverPath(
      opfText,
      opfPath,
      manifest,
      items,
    );
    if (coverSource != null) {
      final coverItem = items[coverSource.toLowerCase()];
      final raw = coverItem?.entry.content;
      if (raw is List<int> && raw.isNotEmpty) {
        final ext = p.extension(coverSource).isEmpty
            ? '.jpg'
            : p.extension(coverSource);
        final covers = Directory(coversDirPath);
        if (!covers.existsSync()) covers.createSync(recursive: true);
        final target = File(p.join(covers.path, '$bookId$ext'));
        target.writeAsBytesSync(raw, flush: false);
        coverPath = target.path;
      }
    }
    return {
      'title': finalTitle,
      'author': author,
      'coverPath': coverPath,
    };
  } finally {
    input.closeSync();
  }
}

class EpubService {
  static const Set<String> _imageExts = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.bmp',
  };

  /// EPUB 3 内嵌语音/音乐等音频素材，导入时需要解包到缓存目录，阅读页才能按
  /// 相对路径播放。视频体积大且阅读器不展示，仍然跳过。
  static const Set<String> _audioExts = {
    '.mp3',
    '.ogg',
    '.oga',
    '.opus',
    '.weba',
    '.wav',
    '.m4a',
    '.aac',
    '.flac',
    '.wma',
    '.aif',
    '.aiff',
    '.caf',
    '.amr',
    '.mka',
  };

  static const Set<String> _skippedMediaExts = {
    '.mp4',
    '.webm',
    '.m4v',
    '.mov',
    '.avi',
    '.mkv',
  };

  static const String _kPreparedMarker = '.prepared.json';
  // 4：阅读页基础 CSS/JS 更新（顶部悬浮图避开刘海、安全区、翻译预取）。
  // 除了 schema，缓存标记还记录阅读页资源的指纹；以后改阅读页样式/脚本即使
  // 忘了递增 schema，也会自动重建 index.html，避免旧缓存继续套用旧版悬浮图布局。
  static const int _kPreparedCacheSchema = 4;

  /// 阅读页内联 CSS/JS 的内容指纹，用来判断已生成的 index.html 是否过期。
  static String get _readerAssetsRevision {
    final combined =
        '$kNovelReaderCss\u0000$kNovelReaderOverrideCss\u0000$kNovelReaderJs';
    var hash = 0x811c9dc5;
    for (final unit in combined.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '${combined.length}:${hash.toRadixString(16).padLeft(8, '0')}';
  }

  /// 同一本书的并发 prepare（后台预热 + 用户点开）复用同一个任务，避免重复解包。
  static final Map<String, Future<EpubPrepareResult>> _preparing = {};
  static final List<({String bookId, String epubPath})> _warmQueue = [];
  static bool _warming = false;

  static bool _shouldSkipAsset(String cleanPath) {
    final ext = p.extension(cleanPath.toLowerCase());
    return _skippedMediaExts.contains(ext);
  }

  /// 新导入的书在后台按顺序提前生成阅读缓存；用户点开时就可以秒开。
  static void schedulePrepare({
    required String bookId,
    required String epubPath,
  }) {
    if (_warmQueue.any((e) => e.bookId == bookId && e.epubPath == epubPath)) {
      return;
    }
    _warmQueue.add((bookId: bookId, epubPath: epubPath));
    if (_warming) return;
    _warming = true;
    unawaited(_drainPrepareQueue());
  }

  static Future<void> _drainPrepareQueue() async {
    try {
      while (_warmQueue.isNotEmpty) {
        final job = _warmQueue.removeAt(0);
        try {
          await prepareBook(bookId: job.bookId, epubPath: job.epubPath);
        } catch (_) {
          // 预生成失败不打扰用户，真正打开时会再次尝试并给出明确错误。
        }
      }
    } finally {
      _warming = false;
      if (_warmQueue.isNotEmpty) {
        _warming = true;
        unawaited(_drainPrepareQueue());
      }
    }
  }

  /// 读取 EPUB 内嵌的标题/作者/封面，用于导入后立即刷新书架。
  static Future<EpubPrepareResult> readMetadata(String epubPath) async {
    final archive = await _openArchive(epubPath);
    final items = _mapEntries(archive);
    final container = items['meta-inf/container.xml'];
    if (container == null) {
      throw const FormatException('EPUB 缺少 META-INF/container.xml');
    }
    final containerXml = _decodeEntry(container.entry);
    final opfPath = _matchFirst(
      containerXml,
      RegExp(r'''full-path\s*=\s*["']([^"']+)["']''', caseSensitive: false),
    );
    if (opfPath == null) {
      throw const FormatException('EPUB 缺少 OPF 文件');
    }
    final opfKey = _cleanZipPath(_safeDecode(opfPath)).toLowerCase();
    final opfItem = items[opfKey];
    if (opfItem == null) {
      throw const FormatException('EPUB 的 OPF 文件不存在');
    }
    final opfText = _decodeEntry(opfItem.entry);
    final title = _cleanText(
      _matchFirst(
        opfText,
        RegExp(r'<dc:title[^>]*>(.*?)</dc:title>', dotAll: true),
      ),
    );
    final author = _cleanText(
      _matchFirst(
        opfText,
        RegExp(r'<dc:creator[^>]*>(.*?)</dc:creator>', dotAll: true),
      ),
    );

    // readMetadata 只读取书名/作者，不落到磁盘解包。
    final baseName = _cleanText(
      p.basenameWithoutExtension(epubPath),
    ).replaceAll(RegExp(r'[_\-]+'), ' ').trim();

    return EpubPrepareResult(
      title: title.isEmpty ? (baseName.isEmpty ? '未命名书籍' : baseName) : title,
      author: author,
      coverPath: null,
      htmlPath: '',
    );
  }

  /// 解包 EPUB、拼接所有 spine 文档，并生成离线阅读页 index.html。
  ///
  /// 结果按书缓存（`.prepared.json` + index.html）。同一本书第二次打开直接
  /// 返回缓存，不再重新解包/重写；首次生成放到后台 isolate 里做，避免卡 UI。
  static Future<EpubPrepareResult> prepareBook({
    required String bookId,
    required String epubPath,
  }) {
    final key = '$bookId\u0000$epubPath';
    final running = _preparing[key];
    if (running != null) return running;
    final future = _prepareBookEntry(bookId: bookId, epubPath: epubPath);
    _preparing[key] = future;
    future.whenComplete(() {
      if (identical(_preparing[key], future)) _preparing.remove(key);
    }).ignore();
    return future;
  }

  static Future<EpubPrepareResult> _prepareBookEntry({
    required String bookId,
    required String epubPath,
  }) async {
    final epubFile = File(epubPath);
    final stat = await epubFile.stat();
    if (stat.type == FileSystemEntityType.notFound) {
      throw FileSystemException('EPUB 文件不存在', epubPath);
    }
    final cacheDir = await novelCacheDir(bookId);
    final indexPath = p.join(cacheDir.path, 'index.html');
    final marker = File(p.join(cacheDir.path, _kPreparedMarker));

    final cached = await _readPreparedMarker(
      marker: marker,
      indexPath: indexPath,
      stat: stat,
    );
    if (cached != null) return cached;

    // schema 4 起 index.html 内联了会持续更新的阅读页 CSS/JS（安全区、悬浮图、
    // 翻译脚本等），旧缓存（包括 schema 3 的旧悬浮图样式）必须重新解包生成。
    final coversDir = await novelCoversDir();
    final cachePath = cacheDir.path;
    final coversPath = coversDir.path;
    final sourceLength = stat.size;
    final sourceModifiedMs = stat.modified.millisecondsSinceEpoch;
    return Isolate.run<EpubPrepareResult>(
      () => _prepareArchive(
        bookId: bookId,
        epubPath: epubPath,
        cachePath: cachePath,
        coversPath: coversPath,
        sourceLength: sourceLength,
        sourceModifiedMs: sourceModifiedMs,
      ),
    );
  }

  static Future<EpubPrepareResult?> _readPreparedMarker({
    required File marker,
    required String indexPath,
    required FileStat stat,
  }) async {
    if (!await marker.exists()) return null;
    if (!await File(indexPath).exists()) return null;
    try {
      final raw = jsonDecode(await marker.readAsString());
      if (raw is! Map) return null;
      final map = Map<String, dynamic>.from(raw);
      if ((map['schema'] as num?)?.toInt() != _kPreparedCacheSchema) {
        return null;
      }
      if (map['readerAssets'] != _readerAssetsRevision) return null;
      if ((map['sourceLength'] as num?)?.toInt() != stat.size) return null;
      if ((map['sourceModifiedMs'] as num?)?.toInt() !=
          stat.modified.millisecondsSinceEpoch) {
        return null;
      }
      final coverFile = map['coverFile'] as String?;
      String? coverPath;
      if (coverFile != null && coverFile.isNotEmpty) {
        final covers = await novelCoversDir();
        final candidate = File(p.join(covers.path, coverFile));
        if (await candidate.exists()) coverPath = candidate.path;
      }
      return EpubPrepareResult(
        title: map['title'] as String? ?? '',
        author: map['author'] as String? ?? '',
        htmlPath: indexPath,
        coverPath: coverPath,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<EpubPrepareResult> _prepareArchive({
    required String bookId,
    required String epubPath,
    required String cachePath,
    required String coversPath,
    required int sourceLength,
    required int sourceModifiedMs,
  }) async {
    final input = InputFileStream(epubPath);
    try {
      final Archive archive;
      try {
        archive = ZipDecoder().decodeBuffer(input);
      } catch (_) {
        throw const FormatException('无法解析 EPUB 压缩包，请确认文件完整后重试');
      }
      return await _prepareArchiveInner(
        archive: archive,
        bookId: bookId,
        epubPath: epubPath,
        cachePath: cachePath,
        coversPath: coversPath,
        sourceLength: sourceLength,
        sourceModifiedMs: sourceModifiedMs,
      );
    } finally {
      input.closeSync();
    }
  }

  static Future<EpubPrepareResult> _prepareArchiveInner({
    required Archive archive,
    required String bookId,
    required String epubPath,
    required String cachePath,
    required String coversPath,
    required int sourceLength,
    required int sourceModifiedMs,
  }) async {
    final items = _mapEntries(archive);

    final containerItem = items['meta-inf/container.xml'];
    if (containerItem == null) {
      throw const FormatException('EPUB 缺少 META-INF/container.xml');
    }
    final containerXml = _decodeEntry(containerItem.entry);
    final opfHref = _matchFirst(
      containerXml,
      RegExp(r'''full-path\s*=\s*["']([^"']+)["']''', caseSensitive: false),
    );
    if (opfHref == null) {
      throw const FormatException('EPUB 缺少 OPF 文件');
    }
    final opfPath = _cleanZipPath(_safeDecode(opfHref));
    final opfItem = items[opfPath.toLowerCase()];
    if (opfItem == null) {
      throw const FormatException('EPUB 的 OPF 文件不存在');
    }
    final opfText = _decodeEntry(opfItem.entry);
    final manifest = _parseManifest(opfText);
    final spine = _parseSpine(opfText);

    final title = _cleanText(
      _matchFirst(
        opfText,
        RegExp(r'<dc:title[^>]*>(.*?)</dc:title>', dotAll: true),
      ),
    );
    final author = _cleanText(
      _matchFirst(
        opfText,
        RegExp(r'<dc:creator[^>]*>(.*?)</dc:creator>', dotAll: true),
      ),
    );

    final cacheDir = Directory(cachePath);
    if (await cacheDir.exists()) {
      await cacheDir.delete(recursive: true);
    }
    await cacheDir.create(recursive: true);

    // 解包正文/插图/内嵌音频等阅读所需资源到缓存目录，相对路径就可以直接工作。
    // 跳过大体积视频、已合并进 index.html 的 spine 文档以及 EPUB 元数据文件；
    // 写入采用小批量并发（解压与落盘重叠），并限制同时在途的字节数。
    final skipPaths = <String>{
      'meta-inf/container.xml',
      'mimetype',
      opfPath.toLowerCase(),
    };
    for (final idref in spine) {
      final item = manifest[idref];
      final href = item?['href'] ?? '';
      if (href.isEmpty) continue;
      skipPaths.add(_resolveHref(p.posix.dirname(opfPath), href).toLowerCase());
    }
    final createdDirs = <String>{};
    final pendingWrites = <Future<void>>[];
    for (final entry in archive) {
      if (entry.name.endsWith('/')) continue;
      final clean = _cleanZipPath(_safeDecode(entry.name));
      if (clean.isEmpty) continue;
      final lower = clean.toLowerCase();
      if (lower.startsWith('meta-inf/') || skipPaths.contains(lower)) {
        continue;
      }
      final segments = clean.split('/');
      if (segments.any((s) => s == '..' || s.isEmpty)) continue;
      if (_shouldSkipAsset(clean)) {
        entry.clear();
        continue;
      }
      final raw = entry.content;
      if (raw is! List<int>) {
        entry.clear();
        continue;
      }
      final dest = File(p.joinAll([cacheDir.path, ...segments]));
      final parentPath = dest.parent.path;
      if (createdDirs.add(parentPath)) {
        await dest.parent.create(recursive: true);
      }
      pendingWrites.add(dest.writeAsBytes(raw, flush: false).then((_) {}));
      entry.clear();
      if (pendingWrites.length >= 8) {
        await Future.wait(pendingWrites);
        pendingWrites.clear();
      }
    }
    if (pendingWrites.isNotEmpty) {
      await Future.wait(pendingWrites);
      pendingWrites.clear();
    }

    // 封面另存一份，书架直接用。
    String? coverPath;
    final coverSource = _findCoverPath(opfText, opfPath, manifest, items);
    if (coverSource != null) {
      final srcFile = File(
        p.joinAll([cacheDir.path, ...coverSource.split('/')]),
      );
      if (await srcFile.exists()) {
        final ext = p.extension(coverSource).isEmpty
            ? '.jpg'
            : p.extension(coverSource);
        final covers = Directory(coversPath);
        final target = File(p.join(covers.path, '$bookId$ext'));
        await srcFile.copy(target.path);
        coverPath = target.path;
      }
    }

    final externalCssPaths = <String>[];
    final seenCssPaths = <String>{};
    final opfDir = p.posix.dirname(opfPath);
    for (final item in manifest.values) {
      final mediaType = (item['media-type'] ?? '').toLowerCase();
      if (mediaType != 'text/css') continue;
      final href = item['href'] ?? '';
      if (href.isEmpty) continue;
      final rel = _resolveHref(opfDir, href);
      if (seenCssPaths.add(rel.toLowerCase())) externalCssPaths.add(rel);
    }

    final chapterHtml = StringBuffer();
    final inlineChapterCss = <String>[];
    var chapterNo = 0;
    var audioNo = 0;
    for (final idref in spine) {
      final item = manifest[idref];
      if (item == null) continue;
      final href = item['href'] ?? '';
      if (href.isEmpty) continue;
      final chapterRel = _resolveHref(opfDir, href);
      final chapterItem = items[chapterRel.toLowerCase()];
      if (chapterItem == null) continue;
      final raw = _decodeEntry(chapterItem.entry);
      final doc = html_parser.parse(raw);
      for (final script in doc.querySelectorAll('script')) {
        script.remove();
      }
      final chapterDir = p.posix.dirname(chapterRel);
      // 有些书把样式表只在章节里 <link> 而不写进 OPF manifest，这里一并收集。
      for (final link in doc.querySelectorAll('link[href]')) {
        final relAttr = (link.attributes['rel'] ?? '').toLowerCase();
        final isStylesheet = relAttr
            .split(RegExp(r'\s+'))
            .contains('stylesheet');
        if (!isStylesheet) continue;
        final linkHref = link.attributes['href'] ?? '';
        if (linkHref.trim().isNotEmpty) {
          final relCss = _resolveHref(chapterDir, linkHref);
          if (seenCssPaths.add(relCss.toLowerCase())) {
            externalCssPaths.add(relCss);
          }
        }
        link.remove();
      }
      audioNo = _rewriteSources(doc, chapterDir, audioNo);
      // 章节 <head> 里的 <style>（@font-face / 字体族 / 排版规则）在只取
      // body 时会丢失，先收集并去掉节点，稍后统一注入 index.html 的 <head>。
      for (final styleEl in doc.querySelectorAll('style')) {
        final css = styleEl.text;
        if (css.trim().isNotEmpty) inlineChapterCss.add(css);
        styleEl.remove();
      }
      final bodyEl = doc.body;
      final bodyHtml =
          bodyEl?.innerHtml ?? doc.documentElement?.innerHtml ?? '';
      if (bodyHtml.trim().isEmpty) continue;
      chapterNo++;
      var chapterTitle = '';
      for (final selector in const ['h1', 'h2', 'h3', 'h4']) {
        chapterTitle = _cleanText(doc.querySelector(selector)?.text ?? '');
        if (chapterTitle.isNotEmpty) break;
      }
      if (chapterTitle.isEmpty) {
        chapterTitle = _cleanText(doc.querySelector('title')?.text ?? '');
      }
      // 保留原书 body 的 class / lang：不少 EPUB（如日文书）靠 body.vrtl 或
      // body.calibre、:lang(ja) 来选择竖排、字体族和排版规则。
      final bodyClasses = bodyEl == null
          ? ''
          : bodyEl.classes
                .map((c) => c.trim())
                .where((c) => c.isNotEmpty)
                .join(' ');
      final lang =
          (bodyEl?.attributes['lang'] ??
                  doc.documentElement?.attributes['lang'] ??
                  doc.documentElement?.attributes['xml:lang'] ??
                  '')
              .trim();
      final sectionClasses = bodyClasses.isEmpty
          ? 'epub-chapter'
          : 'epub-chapter ${_escapeAttr(bodyClasses)}';
      final langAttr = lang.isEmpty ? '' : ' lang="${_escapeAttr(lang)}"';
      chapterHtml.writeln(
        '<section class="$sectionClasses"$langAttr'
        ' data-chapter-index="$chapterNo"'
        ' data-chapter-title="${_escapeAttr(chapterTitle)}">'
        '$bodyHtml'
        '</section>',
      );
    }

    // 合并 EPUB 原书 CSS：保留 @font-face / 字体族 / 配色等原始排版，
    // 仅去掉会锁死“字号 / 行距”滑块的绝对字号与固定行高。
    final bookCss = StringBuffer();
    final seenCssContent = <String>{};
    void appendCss(String rawCss) {
      final trimmed = rawCss.trim();
      if (trimmed.isEmpty) return;
      final sanitized = _sanitizeEpubTypographyCss(trimmed).trim();
      if (sanitized.isEmpty) return;
      if (!seenCssContent.add(sanitized)) return;
      // 防止样式内容里包含 </style> 提前闭合标签。
      bookCss.writeln(
        sanitized.replaceAll(
          RegExp(r'</style', caseSensitive: false),
          '<\\/style',
        ),
      );
    }

    final includedCssPaths = <String>{};
    final importRuleReg = RegExp(
      r'''@import\s+(?:url\(\s*)?(?:"([^"]+)"|'([^']+)'|([^"')\s;]+))\s*\)?[^;]*;''',
      caseSensitive: false,
    );
    void appendCssFile(String relCss, int depth) {
      if (depth > 8) return;
      final key = relCss.toLowerCase();
      if (!includedCssPaths.add(key)) return;
      final cssItem = items[key];
      if (cssItem == null) return;
      final css = _decodeEntry(cssItem.entry);
      final cssDir = p.posix.dirname(relCss);
      for (final m in importRuleReg.allMatches(css)) {
        final href = (m.group(1) ?? m.group(2) ?? m.group(3) ?? '').trim();
        if (href.isEmpty) continue;
        final lower = href.toLowerCase();
        if (lower.startsWith('http://') ||
            lower.startsWith('https://') ||
            lower.startsWith('//') ||
            lower.startsWith('data:')) {
          continue;
        }
        final resolved = _resolveAsset(cssDir, href);
        if (resolved != null) appendCssFile(resolved, depth + 1);
      }
      appendCss(_rewriteCssUrls(css.replaceAll(importRuleReg, ''), cssDir));
    }

    for (final relCss in externalCssPaths) {
      appendCssFile(relCss, 0);
    }
    for (final css in inlineChapterCss) {
      appendCss(css);
    }

    final baseName = _cleanText(
      p.basenameWithoutExtension(epubPath),
    ).replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    final finalTitle = title.isEmpty
        ? (baseName.isEmpty ? '未命名书籍' : baseName)
        : title;

    final index = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="zh-CN">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln(
        '<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">',
      )
      ..writeln('<title>${_escapeHtml(finalTitle)}</title>')
      ..writeln('<style id="reader-base-css">$kNovelReaderCss</style>')
      ..writeln('<style id="epub-book-css">$bookCss</style>')
      ..writeln(
        '<style id="reader-override-css">$kNovelReaderOverrideCss</style>',
      )
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<div id="epub-root">')
      ..write(chapterHtml)
      ..writeln('</div>')
      ..writeln(
        '<div id="sticky-prev"><div id="sticky-prev-stack"></div><img id="sticky-prev-img" alt=""><button id="sticky-prev-toggle" type="button" aria-label="收起图片" title="收起图片" aria-expanded="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="6 9 12 15 18 9"></polyline></svg><span id="sticky-prev-toggle-label">收起图片</span></button></div>',
      )
      ..writeln('<script>$kNovelReaderJs</script>')
      ..writeln('</body>')
      ..writeln('</html>');

    final indexPath = p.join(cacheDir.path, 'index.html');
    await File(indexPath).writeAsString(index.toString(), flush: true);

    // 最后再写缓存标记：中途失败/被杀进程时不会留下“看似完整”的缓存。
    await File(p.join(cacheDir.path, _kPreparedMarker)).writeAsString(
      jsonEncode({
        'schema': _kPreparedCacheSchema,
        'readerAssets': _readerAssetsRevision,
        'sourceLength': sourceLength,
        'sourceModifiedMs': sourceModifiedMs,
        'title': finalTitle,
        'author': author,
        'coverFile': coverPath == null ? null : p.basename(coverPath),
      }),
      flush: true,
    );

    return EpubPrepareResult(
      title: finalTitle,
      author: author,
      htmlPath: indexPath,
      coverPath: coverPath,
    );
  }

  /// 快速导入：只把原 EPUB 原生复制进书架目录，并读取元数据/封面；
  /// 不解包整本书（和 Readest 导入只做 copy + metadata/cover 一致）。
  static Future<EpubImportResult> importFromPath({
    required String bookId,
    required String sourcePath,
    String? fallbackTitle,
  }) async {
    final booksDir = await novelBooksDir();
    final target = File(p.join(booksDir.path, '$bookId.epub'));
    await File(sourcePath).copy(target.path);
    try {
      return await inspectImportedBook(
        bookId: bookId,
        epubPath: target.path,
        fallbackTitle: fallbackTitle,
      );
    } catch (_) {
      try {
        if (await target.exists()) await target.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// 读取刚写入书架目录的 EPUB 的标题、作者与封面。只解压封面这一张图，
  /// 不展开正文/插图/音频；正文缓存留给后台预热或首次打开时生成。
  ///
  /// ZIP 解析放到后台 isolate，避免导入整个文件夹时大量 EPUB 解码阻塞主线程
  /// 导致界面卡死 / 被系统看门狗终止。
  static Future<EpubImportResult> inspectImportedBook({
    required String bookId,
    required String epubPath,
    String? fallbackTitle,
  }) async {
    final covers = await novelCoversDir();
    final data = await Isolate.run<Map<String, String?>>(
      () => _inspectImportedBookInIsolate(
        bookId: bookId,
        epubPath: epubPath,
        coversDirPath: covers.path,
        fallbackTitle: fallbackTitle,
      ),
    );
    return EpubImportResult(
      title: data['title'] ?? '未命名书籍',
      author: data['author'] ?? '',
      coverPath: data['coverPath'],
    );
  }

  static Future<Archive> _openArchive(String path) async {
    final bytes = await File(path).readAsBytes();
    try {
      return ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException('无法解析 EPUB 压缩包，请确认文件完整后重试');
    }
  }

  static Map<String, _ZipItem> _mapEntries(Archive archive) {
    final map = <String, _ZipItem>{};
    for (final entry in archive) {
      if (entry.name.endsWith('/')) continue;
      final raw = entry.name;
      final decoded = _safeDecode(raw);
      final path = _cleanZipPath(decoded);
      if (path.isEmpty) continue;
      map[path.toLowerCase()] = _ZipItem(entry, path);
    }
    return map;
  }

  static String _decodeEntry(ArchiveFile entry) {
    final bytes = entry.content as List<int>;
    var offset = 0;
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      offset = 3;
    }
    return utf8.decode(bytes.sublist(offset), allowMalformed: true);
  }

  static Map<String, Map<String, String>> _parseManifest(String opf) {
    final result = <String, Map<String, String>>{};
    final tagReg = RegExp(r'<item\b[^>]*>', caseSensitive: false);
    for (final match in tagReg.allMatches(opf)) {
      final attrs = _parseAttrs(match.group(0)!);
      final id = attrs['id'];
      final href = attrs['href'];
      if (id == null || href == null) continue;
      result[id] = attrs;
    }
    return result;
  }

  static List<String> _parseSpine(String opf) {
    final result = <String>[];
    final tagReg = RegExp(r'<itemref\b[^>]*>', caseSensitive: false);
    for (final match in tagReg.allMatches(opf)) {
      final attrs = _parseAttrs(match.group(0)!);
      final idref = attrs['idref'];
      if (idref != null && idref.isNotEmpty) result.add(idref);
    }
    return result;
  }

  static String? _findCoverPath(
    String opf,
    String opfPath,
    Map<String, Map<String, String>> manifest,
    Map<String, _ZipItem> items,
  ) {
    final coverHref = _findCoverHref(opf, manifest);
    if (coverHref != null) {
      final resolved = _resolveHref(
        p.posix.dirname(opfPath),
        coverHref,
      ).toLowerCase();
      final item = items[resolved];
      if (item != null) return item.path;
    }
    for (final item in items.values) {
      final lower = item.path.toLowerCase();
      if (_imageExts.contains(p.extension(lower)) && lower.contains('cover')) {
        return item.path;
      }
    }
    return null;
  }

  static String? _findCoverHref(
    String opf,
    Map<String, Map<String, String>> manifest,
  ) {
    final metaReg = RegExp(
      r'''<meta\b[^>]*name\s*=\s*["']cover["'][^>]*>''',
      caseSensitive: false,
    );
    for (final m in metaReg.allMatches(opf)) {
      final attrs = _parseAttrs(m.group(0)!);
      final content = attrs['content'];
      if (content != null) {
        final item = manifest[content];
        if (item?['href'] != null) return item!['href'];
      }
    }
    for (final item in manifest.values) {
      final props = item['properties'] ?? '';
      if (props.split(RegExp(r'\s+')).contains('cover-image')) {
        return item['href'];
      }
    }
    for (final item in manifest.values) {
      final href = item['href'] ?? '';
      final lower = href.toLowerCase();
      if (lower.contains('cover') && _imageExts.contains(p.extension(lower))) {
        return href;
      }
    }
    return null;
  }

  static Map<String, String> _parseAttrs(String tag) {
    final attrs = <String, String>{};
    final reg = RegExp(
      r'''([a-zA-Z_:][\w:.-]*)\s*=\s*(["'])(.*?)\2''',
      dotAll: true,
    );
    for (final m in reg.allMatches(tag)) {
      attrs[m.group(1)!.toLowerCase()] = m.group(3)!;
    }
    return attrs;
  }

  static int _rewriteSources(dom.Document doc, String chapterDir, int audioNo) {
    for (final img in doc.querySelectorAll('img')) {
      final raw = img.attributes['src'] ?? _readSvgHref(img);
      if (raw != null) {
        final resolved = _resolveAsset(chapterDir, raw);
        if (resolved != null) img.attributes['src'] = resolved;
      }
      final srcset = img.attributes['srcset'];
      if (srcset != null && srcset.trim().isNotEmpty) {
        img.attributes['srcset'] = _rewriteSrcset(srcset, chapterDir);
      }
      // 长篇小说/图文书里离屏图片很多：交给 WebView 原生懒加载，
      // 首屏只解码当前视口附近的图，打开时不用等整本书的插图。
      img.attributes.putIfAbsent('loading', () => 'lazy');
      img.attributes.putIfAbsent('decoding', () => 'async');
    }
    for (final source in doc.querySelectorAll('source[srcset]')) {
      final srcset = source.attributes['srcset'];
      if (srcset != null && srcset.trim().isNotEmpty) {
        source.attributes['srcset'] = _rewriteSrcset(srcset, chapterDir);
      }
    }
    for (final image in doc.querySelectorAll('image')) {
      final raw = _readSvgHref(image);
      if (raw == null) continue;
      final resolved = _resolveAsset(chapterDir, raw);
      if (resolved == null) continue;
      _writeSvgHref(image, resolved);
    }
    for (final use in doc.querySelectorAll('use')) {
      final raw = _readSvgHref(use);
      if (raw == null || raw.startsWith('#')) continue;
      final resolved = _resolveAsset(chapterDir, raw);
      if (resolved == null) continue;
      _writeSvgHref(use, resolved);
    }
    // <object data="..."> / <embed src="..."> 形式嵌入的图片。
    for (final media in doc.querySelectorAll('object[data], embed[src]')) {
      final isObject = media.localName == 'object';
      final raw = isObject ? media.attributes['data'] : media.attributes['src'];
      if (raw == null) continue;
      final ext = p.posix
          .extension(Uri.decodeFull(raw.split('?').first.split('#').first))
          .toLowerCase();
      if (!_imageExts.contains(ext)) continue;
      final resolved = _resolveAsset(chapterDir, raw);
      if (resolved == null) continue;
      media.attributes[isObject ? 'data' : 'src'] = resolved;
    }
    // 角色立绘 / 场景背景有时通过 CSS background-image 而不是 <img> 提供；
    // EPUB 正文里常见的是内联 style 和 <style>，这里一并把相对路径改成缓存根目录。
    for (final el in doc.querySelectorAll('[style]')) {
      final original = el.attributes['style'];
      if (original == null) continue;
      var style = original;
      if (style.contains('url(')) {
        style = _rewriteCssUrls(style, chapterDir);
      }
      style = _sanitizeEpubTypographyCss(style).trim();
      if (style.isEmpty) {
        el.attributes.remove('style');
      } else if (style != original) {
        el.attributes['style'] = style;
      }
    }
    for (final styleEl in doc.querySelectorAll('style')) {
      final css = styleEl.text;
      if (css.contains('url(')) {
        styleEl.text = _rewriteCssUrls(css, chapterDir);
      }
    }
    for (final a in doc.querySelectorAll('a[href]')) {
      final raw = a.attributes['href'] ?? '';
      if (raw.startsWith('http') || raw.startsWith('#')) continue;
      a.attributes['href'] = '#';
    }

    // 内嵌音频：重写相对路径并换成自定义播放卡片。
    // 只保留手动点击播放，去掉 EPUB 自带的 autoplay，避免翻到这一段就自动出声。
    for (final media in doc.querySelectorAll('audio, object, embed')) {
      final tag = media.localName;
      String? raw;
      if (tag == 'audio') {
        raw = media.attributes['src'];
        if (raw == null || raw.trim().isEmpty) {
          for (final source in media.querySelectorAll('source')) {
            final candidate = source.attributes['src'];
            if (candidate != null && candidate.trim().isNotEmpty) {
              raw = candidate;
              break;
            }
          }
        }
      } else if (tag == 'object') {
        raw = media.attributes['data'];
      } else {
        raw = media.attributes['src'];
      }
      if (raw == null || raw.trim().isEmpty) continue;
      if (tag != 'audio') {
        final rawExt = p.posix
            .extension(Uri.decodeFull(raw.split('?').first.split('#').first))
            .toLowerCase();
        if (!_audioExts.contains(rawExt)) continue;
      }
      final resolved = _resolveAsset(chapterDir, raw);
      if (resolved == null) {
        // 外链 / data: 音频不转本地卡片，但仍禁止自动播放。
        if (tag == 'audio') {
          media.attributes.remove('autoplay');
          media.attributes['controls'] = 'controls';
          media.attributes['preload'] = 'metadata';
        }
        continue;
      }
      audioNo++;
      var title =
          (media.attributes['title'] ??
                  media.attributes['aria-label'] ??
                  media.attributes['data-title'] ??
                  '')
              .trim();
      if (title.isEmpty) {
        final base = p.posix.basenameWithoutExtension(resolved);
        title = _safeDecode(base).replaceAll(RegExp(r'[_\-]+'), ' ').trim();
      }
      if (title.isEmpty) title = '语音 $audioNo';
      final loop =
          media.attributes.containsKey('loop') ||
          media.attributes['data-loop'] == 'true';
      final card = _buildAudioCard(
        key: 'epub-audio-$audioNo',
        src: resolved,
        badge: '语音 ${audioNo.toString().padLeft(2, '0')}',
        title: title,
        loop: loop,
      );
      media.replaceWith(card);
    }
    return audioNo;
  }

  static dom.Element _buildAudioCard({
    required String key,
    required String src,
    required String badge,
    required String title,
    required bool loop,
  }) {
    dom.Element el(String tag, [String? className]) {
      final node = dom.Element.tag(tag);
      if (className != null) node.classes.add(className);
      return node;
    }

    final card = el('span', 'epub-audio-card');
    card.attributes['data-audio-key'] = key;
    card.attributes['data-audio-src'] = src;
    card.attributes['data-audio-loop'] = loop ? '1' : '0';
    card.attributes['data-state'] = 'paused';

    final button = el('button', 'epub-audio-play');
    button.attributes['type'] = 'button';
    button.attributes['aria-label'] = '播放语音';
    button.append(el('span', 'epub-audio-icon-play'));
    button.append(el('span', 'epub-audio-icon-pause'));
    button.append(el('span', 'epub-audio-spinner'));

    final body = el('span', 'epub-audio-body');
    final top = el('span', 'epub-audio-top');
    final badgeEl = el('span', 'epub-audio-badge');
    badgeEl.text = badge;
    final nameEl = el('span', 'epub-audio-name');
    nameEl.text = title;
    top.append(badgeEl);
    top.append(nameEl);

    final progress = el('span', 'epub-audio-progress');
    progress.attributes['role'] = 'slider';
    progress.attributes['aria-label'] = '播放进度';
    final rail = el('span', 'epub-audio-rail');
    rail.append(el('span', 'epub-audio-fill'));
    rail.append(el('span', 'epub-audio-thumb'));
    progress.append(rail);

    final meta = el('span', 'epub-audio-meta');
    final stateEl = el('span', 'epub-audio-state');
    stateEl.text = '点击播放';
    final timeEl = el('span', 'epub-audio-time');
    meta.append(stateEl);
    meta.append(timeEl);

    body.append(top);
    body.append(progress);
    body.append(meta);
    card.append(button);
    card.append(body);
    return card;
  }

  /// html 包会把 SVG 的 `xlink:href` 解析成带命名空间的 AttributeName，
  /// 直接用字符串 key 取不到，必须遍历属性名匹配 `*:href`。
  static String? _readSvgHref(dom.Element el) {
    String? plainHref;
    for (final entry in el.attributes.entries) {
      final key = entry.key.toString().toLowerCase();
      if (key == 'xlink:href' || key.endsWith(':href')) return entry.value;
      if (key == 'href') plainHref = entry.value;
    }
    return plainHref;
  }

  static void _writeSvgHref(dom.Element el, String value) {
    final keys = el.attributes.keys.toList();
    for (final key in keys) {
      final keyName = key.toString().toLowerCase();
      if (keyName == 'href' ||
          keyName == 'xlink:href' ||
          keyName.endsWith(':href')) {
        el.attributes[key] = value;
      }
    }
    // 同时保留 SVG2 的普通 href，现代 WebView 两种写法都能识别。
    el.attributes['href'] = value;
  }

  /// 保留 EPUB 原书的字体族、@font-face、配色与排版结构，只去掉会覆盖
  /// 阅读器“字号 / 行距”设置的绝对字号和固定行高声明。
  static String _sanitizeEpubTypographyCss(String css) {
    var out = css.replaceAllMapped(
      RegExp(r'line-height\s*:\s*[^;{}]+;?', caseSensitive: false),
      (_) => '',
    );
    out = out.replaceAllMapped(
      RegExp(
        r'font-size\s*:\s*[^;{}]*?(?:px|pt|pc|cm|mm|in)\b[^;{}]*;?',
        caseSensitive: false,
      ),
      (_) => '',
    );
    return out;
  }

  static String _rewriteCssUrls(String css, String baseDir) {
    return css.replaceAllMapped(
      RegExp(r'''url\(\s*(['"]?)(.*?)\1\s*\)''', caseSensitive: false),
      (match) {
        final raw = match.group(2)?.trim() ?? '';
        if (raw.isEmpty) return match.group(0)!;
        final resolved = _resolveAsset(baseDir, raw);
        if (resolved == null) return match.group(0)!;
        final escaped = resolved.replaceAll('"', r'\"');
        return 'url("$escaped")';
      },
    );
  }

  static String _rewriteSrcset(String srcset, String baseDir) {
    final parts = <String>[];
    for (final part in srcset.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final match = RegExp(r'^(\S+)(\s+.*)?$').firstMatch(trimmed);
      final raw = match?.group(1);
      if (raw == null) {
        parts.add(trimmed);
        continue;
      }
      final resolved = _resolveAsset(baseDir, raw);
      final descriptor = match?.group(2) ?? '';
      parts.add(resolved == null ? trimmed : '$resolved$descriptor');
    }
    return parts.join(', ');
  }

  static String? _resolveAsset(String baseDir, String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('data:') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('blob:')) {
      return null;
    }
    final withoutFragment = trimmed.split('#').first.split('?').first;
    if (withoutFragment.isEmpty) return null;
    final decoded = _safeDecode(withoutFragment);
    final resolved = decoded.startsWith('/')
        ? p.posix.normalize(decoded.replaceFirst(RegExp(r'^/+'), ''))
        : p.posix.normalize(p.posix.join(baseDir, decoded));
    if (resolved.startsWith('..') || resolved.startsWith('/')) {
      // 超出解包目录的路径不安全，同样不保留。
      return null;
    }
    return resolved;
  }

  static String _resolveHref(String baseDir, String href) {
    final decoded = _safeDecode(href.split('#').first.split('?').first);
    return p.posix.normalize(p.posix.join(baseDir, decoded));
  }

  static String _cleanZipPath(String raw) {
    var s = raw.replaceAll('\\', '/').trim();
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    return p.posix.normalize(s == '.' ? '' : s);
  }

  static String _safeDecode(String raw) {
    try {
      return Uri.decodeFull(raw);
    } catch (_) {
      return raw;
    }
  }

  static String? _matchFirst(String input, RegExp reg) {
    final m = reg.firstMatch(input);
    if (m == null) return null;
    return m.groupCount >= 1 ? m.group(1) : m.group(0);
  }

  static String _cleanText(String? raw) {
    if (raw == null) return '';
    final stripped = raw.replaceAll(RegExp(r'<[^>]+>'), ' ');
    final parsed = html_parser.parseFragment(stripped).text ?? stripped;
    return parsed.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _escapeHtml(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
  }

  static String _escapeAttr(String text) {
    return _escapeHtml(text).replaceAll('"', '&quot;').replaceAll("'", '&#39;');
  }
}

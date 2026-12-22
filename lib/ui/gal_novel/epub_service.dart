import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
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

class _ZipItem {
  _ZipItem(this.entry, this.path);
  final ArchiveFile entry;
  final String path;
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

  static bool _shouldSkipAsset(String cleanPath) {
    final ext = p.extension(cleanPath.toLowerCase());
    return _skippedMediaExts.contains(ext);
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
  static Future<EpubPrepareResult> prepareBook({
    required String bookId,
    required String epubPath,
  }) async {
    final archive = await _openArchive(epubPath);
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

    final cacheDir = await novelCacheDir(bookId);
    if (await cacheDir.exists()) {
      await cacheDir.delete(recursive: true);
    }
    await cacheDir.create(recursive: true);

    // 解包正文/插图/内嵌音频等阅读所需资源到缓存目录，相对路径就可以直接工作。
    // 跳过大体积视频，并在每个条目写完后释放解压内存，避免导入大型
    // Galgame EPUB 时占用过高内存或中途失败。
    for (final entry in archive) {
      if (entry.name.endsWith('/')) continue;
      final clean = _cleanZipPath(_safeDecode(entry.name));
      if (clean.isEmpty) continue;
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
      await dest.parent.create(recursive: true);
      await dest.writeAsBytes(raw, flush: false);
      entry.clear();
    }

    // 封面另存一份，书架直接用。
    String? coverPath;
    final coverHref = _findCoverHref(opfText, manifest);
    String? coverSource;
    if (coverHref != null) {
      final resolved = _resolveHref(
        p.posix.dirname(opfPath),
        coverHref,
      ).toLowerCase();
      coverSource = items[resolved]?.path;
    }
    coverSource ??= items.values
        .where((item) {
          final lower = item.path.toLowerCase();
          return _imageExts.contains(p.extension(lower)) &&
              lower.contains('cover');
        })
        .map((e) => e.path)
        .cast<String?>()
        .firstWhere((_) => true, orElse: () => null);
    if (coverSource != null) {
      final srcFile = File(
        p.joinAll([cacheDir.path, ...coverSource.split('/')]),
      );
      if (await srcFile.exists()) {
        final ext = p.extension(coverSource).isEmpty
            ? '.jpg'
            : p.extension(coverSource);
        final covers = await novelCoversDir();
        final target = File(p.join(covers.path, '$bookId$ext'));
        await srcFile.copy(target.path);
        coverPath = target.path;
      }
    }

    final chapterHtml = StringBuffer();
    var chapterNo = 0;
    var audioNo = 0;
    for (final idref in spine) {
      final item = manifest[idref];
      if (item == null) continue;
      final href = item['href'] ?? '';
      if (href.isEmpty) continue;
      final chapterRel = _resolveHref(p.posix.dirname(opfPath), href);
      final chapterItem = items[chapterRel.toLowerCase()];
      if (chapterItem == null) continue;
      final raw = _decodeEntry(chapterItem.entry);
      final doc = html_parser.parse(raw);
      for (final script in doc.querySelectorAll('script')) {
        script.remove();
      }
      final chapterDir = p.posix.dirname(chapterRel);
      audioNo = _rewriteSources(doc, chapterDir, audioNo);
      final bodyHtml =
          doc.body?.innerHtml ?? doc.documentElement?.innerHtml ?? '';
      if (bodyHtml.trim().isEmpty) continue;
      chapterNo++;
      final chapterTitle = _cleanText(
        doc.querySelector('title')?.text ??
            doc.querySelector('h1')?.text ??
            doc.querySelector('h2')?.text ??
            '',
      );
      chapterHtml.writeln(
        '<section class="epub-chapter" data-chapter-index="$chapterNo"'
        ' data-chapter-title="${_escapeAttr(chapterTitle)}">'
        '$bodyHtml'
        '</section>',
      );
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
      ..writeln('<style>$kNovelReaderCss</style>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<div id="epub-root">')
      ..write(chapterHtml)
      ..writeln('</div>')
      ..writeln(
        '<div id="sticky-prev"><div id="sticky-prev-stack"></div><img id="sticky-prev-img" alt=""></div>',
      )
      ..writeln('<script>$kNovelReaderJs</script>')
      ..writeln('</body>')
      ..writeln('</html>');

    final indexPath = p.join(cacheDir.path, 'index.html');
    await File(indexPath).writeAsString(index.toString(), flush: true);

    return EpubPrepareResult(
      title: finalTitle,
      author: author,
      htmlPath: indexPath,
      coverPath: coverPath,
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
      final style = el.attributes['style'];
      if (style != null && style.contains('url(')) {
        el.attributes['style'] = _rewriteCssUrls(style, chapterDir);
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
    final resolved = p.posix.normalize(p.posix.join(baseDir, decoded));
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

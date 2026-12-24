import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../kiko/src/utils/file_picker_compat.dart';
import 'epub_service.dart';
import 'novel_models.dart';
import 'novel_store.dart';

/// 文件夹选择结果；iOS 会额外返回安全作用域书签用于重启后继续访问。
class PickedNovelFolder {
  const PickedNovelFolder({
    required this.path,
    this.bookmark,
    this.accessible = true,
  });
  final String path;
  final String? bookmark;

  /// iOS 是否真的拿到了该目录的访问权限。false 表示书签失效 / 文件提供程序
  /// 尚未就绪，调用方应提示重新授权而不是把书籍当成已丢失。
  final bool accessible;
}

/// 文件夹书库的原生 / 跨平台入口。
class NovelFolderAccess {
  static const MethodChannel _channel = MethodChannel('duanju/novel_folder');

  static Future<PickedNovelFolder?> pickFolder() async {
    if (Platform.isIOS) {
      try {
        final res = await _channel.invokeMapMethod<String, dynamic>(
          'pickFolder',
        );
        final path = (res?['path'] as String? ?? '').trim();
        if (path.isNotEmpty) {
          return PickedNovelFolder(
            path: path,
            bookmark: res?['bookmark'] as String?,
            accessible: res?['accessible'] as bool? ?? true,
          );
        }
        // 原生目录选择器正常返回空结果（用户取消）时直接结束，不再二次弹窗。
        return null;
      } catch (_) {
        // 原生通道不可用时退回通用目录选择器。
      }
    }
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '选择外部书库文件夹',
    );
    if (path == null || path.trim().isEmpty) return null;
    return PickedNovelFolder(path: path.trim());
  }

  /// 在开始扫描 / 阅读前确保 iOS 已拿到该外部文件夹的访问权限。
  /// 返回解析后的路径、可能刷新过的书签，以及当前是否真的可访问。
  static Future<PickedNovelFolder> resolveFolder(
    String path, {
    String? bookmark,
  }) async {
    if (!Platform.isIOS) {
      return PickedNovelFolder(path: path, bookmark: bookmark);
    }
    // 书签即使为空也交给原生层：原生层会在 UserDefaults 里按路径兜底查找，
    // 避免 Dart 侧旧数据丢过书签后直接放弃。
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await _channel.invokeMapMethod<String, dynamic>(
          'resolveFolder',
          {'bookmark': bookmark ?? '', 'path': path},
        );
        final resolved = (res?['path'] as String? ?? '').trim();
        final nextBookmark = (res?['bookmark'] as String? ?? '').trim();
        final accessible = res?['accessible'] as bool? ?? false;
        if (accessible) {
          return PickedNovelFolder(
            path: resolved.isEmpty ? path : resolved,
            bookmark: nextBookmark.isEmpty ? bookmark : nextBookmark,
            accessible: true,
          );
        }
      } catch (_) {
        // 原生通道偶发失败时重试一次；仍然失败则明确标记为不可访问。
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    return PickedNovelFolder(
      path: path,
      bookmark: bookmark,
      accessible: false,
    );
  }

  static Future<String?> releaseFolder({
    String? path,
    String? bookmark,
  }) async {
    if (!Platform.isIOS) return null;
    try {
      await _channel.invokeMethod<void>('releaseFolder', {
        'bookmark': bookmark ?? '',
        'path': path ?? '',
      });
    } catch (_) {}
    return null;
  }

  static Future<String> resolveFolderPath(
    String path, {
    String? bookmark,
  }) async {
    return (await resolveFolder(path, bookmark: bookmark)).path;
  }
}

class NovelFolderScanResult {
  NovelFolderScanResult({
    required this.added,
    required this.errors,
    required this.updated,
  });

  final List<NovelBook> added;
  final List<Object> errors;

  /// 已在书架上、但外部文件路径或相对路径信息需要刷新的书籍。
  final List<NovelBook> updated;
}

class NovelFolderCopyResult {
  NovelFolderCopyResult({required this.updated, required this.errors});

  final List<NovelBook> updated;
  final List<Object> errors;
}

/// 外部文件夹书库的扫描、原位登记与取消原位读取后的复制逻辑。
class NovelFolderLibraryService {
  static String normalizePath(String path) => p.normalize(p.absolute(path));

  static String pathKey(String path) {
    final normalized = normalizePath(path);
    return Platform.isWindows || Platform.isMacOS
        ? normalized.toLowerCase()
        : normalized;
  }

  /// 相对路径统一用 `/` 存储，跨平台都能用同一个键去重。
  static String normalizeRelativePath(String path) {
    final unified = path.replaceAll('\\', '/').trim();
    if (unified.isEmpty) return '';
    final normalized = p.posix.normalize(unified);
    if (normalized == '.' ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        p.isAbsolute(normalized)) {
      return '';
    }
    return normalized.startsWith('./') ? normalized.substring(2) : normalized;
  }

  static String relativeKey(String path) {
    final normalized = normalizeRelativePath(path);
    return Platform.isWindows || Platform.isMacOS
        ? normalized.toLowerCase()
        : normalized;
  }

  static String relativeFromFolder(String folderPath, String filePath) {
    if (folderPath.trim().isEmpty || filePath.trim().isEmpty) return '';
    final relative = p.relative(
      normalizePath(filePath),
      from: normalizePath(folderPath),
    );
    return normalizeRelativePath(relative);
  }

  static String joinFolderPath(String folderPath, String relativePath) {
    if (folderPath.trim().isEmpty) return '';
    final relative = normalizeRelativePath(relativePath);
    if (relative.isEmpty) return normalizePath(folderPath);
    return p.joinAll([normalizePath(folderPath), ...relative.split('/')]);
  }

  /// 旧数据没有 relativePath 时，按文件名在当前已解析的书库目录里找回它。
  static Future<String?> findRelativeByBasename(
    String folderPath,
    String basename,
  ) async {
    final target = basename.trim().toLowerCase();
    if (target.isEmpty) return null;
    final files = await listEpubFiles(folderPath);
    String? found;
    for (final file in files) {
      if (p.basename(file.path).toLowerCase() != target) continue;
      if (found != null) return null; // 重名时不猜。
      found = relativeFromFolder(folderPath, file.path);
    }
    return found;
  }

  /// 书签可能刷新为新的绝对路径；把该分组里所有书按相对路径迁移到新路径。
  static List<NovelBook> rebaseBooksToFolder({
    required NovelLibrary library,
    required List<NovelBook> books,
    required String nextFolderPath,
  }) {
    final nextRoot = normalizePath(nextFolderPath);
    final updated = <NovelBook>[];
    for (final book in books) {
      if (book.groupId != library.id) continue;
      var relative = normalizeRelativePath(book.relativePath);
      if (relative.isEmpty) {
        final source = book.sourcePath ?? book.filePath;
        relative = relativeFromFolder(library.path, source);
      }
      if (relative.isEmpty) continue;
      final nextSource = joinFolderPath(nextRoot, relative);
      final nextFilePath = book.inPlace ? nextSource : book.filePath;
      if (book.relativePath == relative &&
          book.filePath == nextFilePath &&
          (book.sourcePath == null || book.sourcePath == nextSource)) {
        continue;
      }
      updated.add(
        book.copyWith(
          relativePath: relative,
          filePath: nextFilePath,
          sourcePath: book.sourcePath == null ? null : nextSource,
        ),
      );
    }
    return updated;
  }

  /// 用户主动移除某本外部书时，同时记录绝对路径和相对路径，防止书签路径
  /// 变化后自动扫描又把它加回来。
  static Set<String> sourceKeysForHidden(
    NovelLibrary library,
    NovelBook book,
  ) {
    final keys = <String>{};
    final source = book.sourcePath ?? (book.inPlace ? book.filePath : null);
    if (source != null && source.isNotEmpty) {
      keys.add(pathKey(source));
    }
    var relative = normalizeRelativePath(book.relativePath);
    if (relative.isEmpty && source != null) {
      relative = relativeFromFolder(library.path, source);
    }
    if (relative.isNotEmpty) {
      keys.add('rel:${relativeKey(relative)}');
    }
    return keys;
  }

  static String _stableId(String seed) {
    final digest = sha1.convert(utf8.encode(seed)).toString();
    return 'novel_ext_${digest.substring(0, 20)}';
  }

  static Future<List<File>> listEpubFiles(String folderPath) async {
    final dir = Directory(folderPath);
    final results = <File>[];
    if (!await dir.exists()) return results;
    final root = normalizePath(folderPath);
    try {
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final filePath = normalizePath(entity.path);
        final relative = p.relative(filePath, from: root);
        final segments = p.split(relative);
        if (segments.any((s) => s.startsWith('.'))) continue;
        if (p.extension(filePath).toLowerCase() != '.epub') continue;
        results.add(File(filePath));
      }
    } catch (_) {
      // 文件夹无权限或已被移除时返回已发现的部分。
    }
    results.sort((a, b) => pathKey(a.path).compareTo(pathKey(b.path)));
    return results;
  }

  /// 扫描文件夹并登记新书。
  ///
  /// - [library].inPlace=true：原位读取外部文件，不复制 EPUB；
  /// - [library].inPlace=false 且 [copyNew]=true：把文件夹里的新书复制到书库。
  ///
  /// 相同来源路径只会登记一次；书库里的 id 由「分组 + 原始路径」稳定生成，
  /// 因此自动扫描、重复点击识别都不会产生重复书籍。
  static Future<NovelFolderScanResult> scanFolder({
    required NovelLibrary library,
    required List<NovelBook> existingBooks,
    bool copyNew = false,
    FutureOr<void> Function(NovelBook book)? onAdded,
    void Function(int processed, int total, String currentPath)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final added = <NovelBook>[];
    final updated = <NovelBook>[];
    final errors = <Object>[];
    final folderPath = normalizePath(library.path);
    if (!await Directory(folderPath).exists()) {
      errors.add(FileSystemException('外部书库文件夹不可访问', folderPath));
      return NovelFolderScanResult(
        added: added,
        errors: errors,
        updated: updated,
      );
    }

    final knownBySource = <String, NovelBook>{};
    final knownByRelative = <String, NovelBook>{};
    final legacyByBasename = <String, List<NovelBook>>{};
    for (final book in existingBooks) {
      if (book.groupId != library.id) continue;
      final source = book.sourcePath ?? book.filePath;
      if (source.isNotEmpty) {
        final sourceKey = pathKey(source);
        knownBySource[sourceKey] = book;
      }
      var relative = normalizeRelativePath(book.relativePath);
      if (relative.isEmpty) {
        relative = relativeFromFolder(folderPath, source);
      }
      if (relative.isNotEmpty) {
        knownByRelative[relativeKey(relative)] = book;
      } else if (source.isNotEmpty) {
        legacyByBasename
            .putIfAbsent(p.basename(source).toLowerCase(), () => [])
            .add(book);
      }
    }

    final files = await listEpubFiles(folderPath);
    final total = files.length;
    onProgress?.call(0, total, '');
    final shouldCopy = copyNew || !library.inPlace;
    for (var index = 0; index < files.length; index++) {
      if (shouldCancel?.call() ?? false) break;
      final file = files[index];
      final sourcePath = normalizePath(file.path);
      final key = pathKey(sourcePath);
      final relative = relativeFromFolder(folderPath, sourcePath);
      final relKey =
          relative.isEmpty ? '' : NovelFolderLibraryService.relativeKey(relative);
      void reportProgress() => onProgress?.call(index + 1, total, sourcePath);
      if (library.hiddenSourceKeys.contains(key) ||
          (relKey.isNotEmpty &&
              library.hiddenSourceKeys.contains('rel:$relKey'))) {
        reportProgress();
        continue;
      }

      NovelBook? existing = knownByRelative[relKey];
      existing ??= knownBySource[key];
      if (existing == null) {
        final legacy = legacyByBasename[p.basename(sourcePath).toLowerCase()];
        if (legacy != null && legacy.length == 1) {
          existing = legacy.removeAt(0);
        }
      }
      if (existing != null) {
        final nextFilePath = existing.inPlace ? sourcePath : existing.filePath;
        if (existing.relativePath != relative ||
            (existing.inPlace && existing.filePath != nextFilePath) ||
            existing.sourcePath != sourcePath) {
          updated.add(
            existing.copyWith(
              relativePath: relative,
              filePath: nextFilePath,
              sourcePath: sourcePath,
            ),
          );
        }
        if (relKey.isNotEmpty) knownByRelative[relKey] = existing;
        knownBySource[key] = existing;
        reportProgress();
        if (index % 25 == 0) await Future<void>.delayed(Duration.zero);
        continue;
      }

      final id = _stableId('${library.id}|${relKey.isEmpty ? key : relKey}');
      try {
        if (shouldCopy) {
          final booksDir = await novelBooksDir();
          final target = File(p.join(booksDir.path, '$id.epub'));
          await file.copy(target.path);
          final meta = await EpubService.inspectImportedBook(
            bookId: id,
            epubPath: target.path,
            fallbackTitle: p.basename(sourcePath),
          );
          final book = NovelBook(
            id: id,
            title: meta.title,
            author: meta.author,
            filePath: target.path,
            sourcePath: sourcePath,
            relativePath: relative,
            coverPath: meta.coverPath,
            addedAt: DateTime.now(),
            groupId: library.id,
            inPlace: false,
          );
          added.add(book);
          try {
            await onAdded?.call(book);
          } catch (_) {
            // 单本入库回调失败不影响继续扫描，最终仍会由调用方批量补写。
          }
        } else {
          final meta = await EpubService.inspectImportedBook(
            bookId: id,
            epubPath: sourcePath,
            fallbackTitle: p.basename(sourcePath),
          );
          final book = NovelBook(
            id: id,
            title: meta.title,
            author: meta.author,
            filePath: sourcePath,
            sourcePath: sourcePath,
            relativePath: relative,
            coverPath: meta.coverPath,
            addedAt: DateTime.now(),
            groupId: library.id,
            inPlace: true,
          );
          added.add(book);
          try {
            await onAdded?.call(book);
          } catch (_) {
            // 单本入库回调失败不影响继续扫描。
          }
        }
        knownBySource[key] = added.last;
        if (relKey.isNotEmpty) knownByRelative[relKey] = added.last;
      } catch (e) {
        errors.add(e);
        // 失败时清掉可能残留的封面 / 半成品副本；不会删外部原文件。
        await cleanupNovelBookFiles(id);
      }
      reportProgress();
      // 大批量扫描时主动让出事件循环，避免 UI 长时间没有响应。
      if (index % 10 == 0) await Future<void>.delayed(Duration.zero);
    }
    return NovelFolderScanResult(
      added: added,
      errors: errors,
      updated: updated,
    );
  }

  /// 重新开启原位读取：把该分组里已有原始路径的书改回读取外部文件；
  /// 原始文件已被移走的书继续保留应用书库里的副本，避免突然打不开。
  static Future<NovelFolderCopyResult> convertGroupToInPlace({
    required NovelLibrary library,
    required List<NovelBook> books,
  }) async {
    final updated = <NovelBook>[];
    final errors = <Object>[];
    for (final book in books) {
      if (book.groupId != library.id || book.inPlace) continue;
      final relative = normalizeRelativePath(book.relativePath).isNotEmpty
          ? normalizeRelativePath(book.relativePath)
          : (book.sourcePath == null
                ? ''
                : relativeFromFolder(library.path, book.sourcePath!));
      final source = relative.isNotEmpty
          ? joinFolderPath(library.path, relative)
          : (book.sourcePath ?? '');
      if (source.isEmpty) continue;
      try {
        if (!await File(source).exists()) continue;
        updated.add(
          book.copyWith(
            filePath: source,
            sourcePath: source,
            relativePath: relative,
            inPlace: true,
          ),
        );
      } catch (e) {
        errors.add(e);
      }
    }
    return NovelFolderCopyResult(updated: updated, errors: errors);
  }

  /// 取消原位读取：把该分组下仍指向外部文件的书籍复制回应用书库，
  /// 保留同一个书籍 id，因此阅读进度、书签、批注与书评不会丢失。
  static Future<NovelFolderCopyResult> copyGroupToLibrary({
    required NovelLibrary library,
    required List<NovelBook> books,
  }) async {
    final updated = <NovelBook>[];
    final errors = <Object>[];
    final booksDir = await novelBooksDir();
    for (final book in books) {
      if (book.groupId != library.id || !book.inPlace) continue;
      final relative = normalizeRelativePath(book.relativePath).isNotEmpty
          ? normalizeRelativePath(book.relativePath)
          : relativeFromFolder(library.path, book.sourcePath ?? book.filePath);
      final sourcePath = relative.isNotEmpty
          ? joinFolderPath(library.path, relative)
          : (book.sourcePath ?? book.filePath);
      final source = File(sourcePath);
      try {
        if (!await source.exists()) {
          throw FileSystemException('外部书籍文件不存在', source.path);
        }
        final target = File(p.join(booksDir.path, '${book.id}.epub'));
        if (pathKey(target.path) != pathKey(source.path)) {
          await source.copy(target.path);
        }
        updated.add(
          book.copyWith(
            filePath: target.path,
            sourcePath: source.path,
            relativePath: relative,
            inPlace: false,
          ),
        );
      } catch (e) {
        errors.add(e);
      }
    }
    return NovelFolderCopyResult(updated: updated, errors: errors);
  }
}

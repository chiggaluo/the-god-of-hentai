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
  const PickedNovelFolder({required this.path, this.bookmark});
  final String path;
  final String? bookmark;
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
  /// 返回解析后的路径与（可能刷新过的）书签。
  static Future<PickedNovelFolder> resolveFolder(
    String path, {
    String? bookmark,
  }) async {
    if (!Platform.isIOS) {
      return PickedNovelFolder(path: path, bookmark: bookmark);
    }
    if (bookmark == null || bookmark.isEmpty) {
      return PickedNovelFolder(path: path, bookmark: bookmark);
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'resolveFolder',
        {'bookmark': bookmark, 'path': path},
      );
      final resolved = (res?['path'] as String? ?? '').trim();
      final nextBookmark = (res?['bookmark'] as String? ?? '').trim();
      return PickedNovelFolder(
        path: resolved.isEmpty ? path : resolved,
        bookmark: nextBookmark.isEmpty ? bookmark : nextBookmark,
      );
    } catch (_) {
      return PickedNovelFolder(path: path, bookmark: bookmark);
    }
  }

  static Future<String> resolveFolderPath(
    String path, {
    String? bookmark,
  }) async {
    return (await resolveFolder(path, bookmark: bookmark)).path;
  }
}

class NovelFolderScanResult {
  NovelFolderScanResult({required this.added, required this.errors});

  final List<NovelBook> added;
  final List<Object> errors;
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
    void Function(NovelBook book)? onAdded,
  }) async {
    final added = <NovelBook>[];
    final errors = <Object>[];
    final folderPath = normalizePath(library.path);
    if (!await Directory(folderPath).exists()) {
      return NovelFolderScanResult(added: added, errors: errors);
    }

    final knownSourceKeys = <String>{};
    for (final book in existingBooks) {
      if (book.groupId != library.id) continue;
      final source = book.sourcePath ?? book.filePath;
      if (source.isNotEmpty) knownSourceKeys.add(pathKey(source));
    }

    final files = await listEpubFiles(folderPath);
    final shouldCopy = copyNew || !library.inPlace;
    for (final file in files) {
      final sourcePath = normalizePath(file.path);
      final key = pathKey(sourcePath);
      if (knownSourceKeys.contains(key) ||
          library.hiddenSourceKeys.contains(key)) {
        continue;
      }
      knownSourceKeys.add(key);

      final id = _stableId('${library.id}|$key');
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
            coverPath: meta.coverPath,
            addedAt: DateTime.now(),
            groupId: library.id,
            inPlace: false,
          );
          added.add(book);
          onAdded?.call(book);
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
            coverPath: meta.coverPath,
            addedAt: DateTime.now(),
            groupId: library.id,
            inPlace: true,
          );
          added.add(book);
          onAdded?.call(book);
        }
      } catch (e) {
        errors.add(e);
        // 失败时清掉可能残留的封面 / 半成品副本；不会删外部原文件。
        await cleanupNovelBookFiles(id);
      }
    }
    return NovelFolderScanResult(added: added, errors: errors);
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
      final source = book.sourcePath;
      if (source == null || source.isEmpty) continue;
      try {
        if (!await File(source).exists()) continue;
        updated.add(book.copyWith(filePath: source, inPlace: true));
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
      final source = File(book.sourcePath ?? book.filePath);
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

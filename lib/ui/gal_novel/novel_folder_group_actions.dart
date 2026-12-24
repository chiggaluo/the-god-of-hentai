import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'epub_service.dart';
import 'novel_folder_library.dart';
import 'novel_models.dart';
import 'novel_store.dart';

class NovelLibraryEditResult {
  const NovelLibraryEditResult({required this.name, required this.inPlace});
  final String name;
  final bool inPlace;
}

class NovelFolderSyncSummary {
  const NovelFolderSyncSummary({
    required this.added,
    required this.errors,
    this.inaccessible = false,
  });
  final int added;
  final int errors;
  final bool inaccessible;
}

Future<NovelLibraryEditResult?> showNovelFolderDialog(
  BuildContext context, {
  required String title,
  required String folderPath,
  required String initialName,
  required bool initialInPlace,
  required String confirmLabel,
  bool showPath = true,
  int? epubCount,
}) async {
  final controller = TextEditingController(text: initialName);
  var inPlace = initialInPlace;
  final result = await showDialog<NovelLibraryEditResult>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        backgroundColor: const Color(0xFF121821),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showPath) ...[
                  Text(
                    folderPath,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (epubCount != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF9BE7C4).withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF9BE7C4).withValues(alpha: 0.30),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.library_books_outlined,
                          size: 18,
                          color: Color(0xFF9BE7C4),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            epubCount == 0
                                ? '当前文件夹里没有找到 EPUB 文件'
                                : '共找到 $epubCount 本 EPUB，确认后会一本一本导入并显示进度',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: controller,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    labelText: '分组名称',
                    labelStyle: const TextStyle(color: Colors.white60),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.06),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setDialogState(() => inPlace = !inPlace),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: inPlace
                            ? const Color(0xFF7CFFB2).withValues(alpha: 0.45)
                            : Colors.white12,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          value: inPlace,
                          onChanged: (v) =>
                              setDialogState(() => inPlace = v ?? false),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '原位读取（推荐）',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                inPlace
                                    ? '直接读取文件夹里的 EPUB，不复制文件；之后往文件夹新增书籍会自动识别进来。'
                                    : '不自动扫描这个文件夹；确认导入时会把其中的 EPUB 复制到应用书库，之后不再读取原文件夹。',
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11.5,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final name = controller.text.trim();
              Navigator.pop(
                ctx,
                NovelLibraryEditResult(
                  name: name.isEmpty ? initialName : name,
                  inPlace: inPlace,
                ),
              );
            },
            child: Text(confirmLabel),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  return result;
}

/// 解析文件夹访问权限（iOS 刷新书签），必要时把解析结果写回分组。
Future<({NovelLibrary library, bool accessible})> resolveNovelLibraryAccess(
  WidgetRef ref,
  NovelLibrary library,
) async {
  final resolved = await NovelFolderAccess.resolveFolder(
    library.path,
    bookmark: library.bookmark,
  );
  if (!resolved.accessible) {
    return (library: library, accessible: false);
  }
  final nextPath = NovelFolderLibraryService.normalizePath(
    resolved.path.isEmpty ? library.path : resolved.path,
  );
  final nextBookmark = resolved.bookmark ?? library.bookmark;
  if (nextPath == library.path && nextBookmark == library.bookmark) {
    return (library: library, accessible: true);
  }
  final rebased = NovelFolderLibraryService.rebaseBooksToFolder(
    library: library,
    books: ref.read(novelBooksProvider),
    nextFolderPath: nextPath,
  );
  if (rebased.isNotEmpty) {
    await ref.read(novelBooksProvider.notifier).replaceBooks(rebased);
  }
  final next = library.copyWith(path: nextPath, bookmark: nextBookmark);
  await ref.read(novelLibrariesProvider.notifier).updateLibrary(next);
  return (library: next, accessible: true);
}

/// 扫描一个文件夹分组并把新书逐本加入书架。
///
/// 每解析完一本就立刻写入书架并回调进度，导入弹窗可以实时显示
/// 「已导入 x / 总数」；`shouldCancel` 可在下一本前安全停止。
Future<NovelFolderSyncSummary> scanNovelLibraryFolder(
  WidgetRef ref,
  NovelLibrary library, {
  bool copyNew = false,
  void Function(int processed, int total, String currentPath)? onProgress,
  Future<void> Function(NovelBook book)? onBookAdded,
  bool Function()? shouldCancel,
}) async {
  final access = await resolveNovelLibraryAccess(ref, library);
  if (!access.accessible) {
    return const NovelFolderSyncSummary(
      added: 0,
      errors: 1,
      inaccessible: true,
    );
  }
  final resolvedLibrary = access.library;
  final latestBooks = ref.read(novelBooksProvider);
  final scan = await NovelFolderLibraryService.scanFolder(
    library: resolvedLibrary,
    existingBooks: latestBooks,
    copyNew: copyNew,
    onProgress: onProgress,
    shouldCancel: shouldCancel,
    onAdded: (book) async {
      // 逐本刷新书架界面，让用户看到书籍一本一本出现；持久化留到扫描结束
      // 后由下方 addBooks 统一写一次，避免 O(N²) 的整表序列化卡住主线程。
      ref.read(novelBooksProvider.notifier).stageBook(book);
      await onBookAdded?.call(book);
    },
  );
  if (scan.updated.isNotEmpty) {
    await ref.read(novelBooksProvider.notifier).replaceBooks(scan.updated);
  }
  if (scan.added.isNotEmpty) {
    // 统一落盘并把本批书籍补齐到书架；逐本回调只负责刷新界面。
    await ref.read(novelBooksProvider.notifier).addBooks(scan.added);
    // 大文件夹一次导入几百本时，只预热最前面一小批；其余在首次打开时
    // 按需生成缓存，避免后台解包整批 EPUB 拖慢设备。
    for (final book in scan.added.take(20)) {
      EpubService.schedulePrepare(bookId: book.id, epubPath: book.filePath);
    }
  }
  return NovelFolderSyncSummary(
    added: scan.added.length,
    errors: scan.errors.length,
  );
}

Future<void> editNovelLibrary(
  BuildContext context,
  WidgetRef ref,
  NovelLibrary library,
) async {
  final latestList = ref.read(novelLibrariesProvider);
  NovelLibrary latest = library;
  for (final item in latestList) {
    if (item.id == library.id) {
      latest = item;
      break;
    }
  }
  final edited = await showNovelFolderDialog(
    context,
    title: '编辑书库分组',
    folderPath: latest.path,
    initialName: latest.name,
    initialInPlace: latest.inPlace,
    confirmLabel: '保存',
  );
  if (edited == null || !context.mounted) return;

  var updated = latest.copyWith(name: edited.name);
  final wasInPlace = latest.inPlace;
  var accessible = true;
  if (wasInPlace || edited.inPlace) {
    // 先刷新书签与路径，再做复制 / 重新开启原位读取，避免切后台后路径变化导致误判。
    final access = await resolveNovelLibraryAccess(ref, updated);
    updated = access.library;
    accessible = access.accessible;
  }
  if (wasInPlace && !edited.inPlace) {
    // 取消原位读取：先把仍在读取外部文件的书籍复制回书库，确保断开关联后仍可阅读。
    final copy = await NovelFolderLibraryService.copyGroupToLibrary(
      library: updated,
      books: ref.read(novelBooksProvider),
    );
    if (copy.errors.isNotEmpty) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '有 ${copy.errors.length} 本复制失败，分组保持原位读取：'
            '${friendlyEpubError(copy.errors.first)}',
          ),
        ),
      );
      await ref.read(novelLibrariesProvider.notifier).updateLibrary(updated);
      return;
    }
    await ref.read(novelBooksProvider.notifier).replaceBooks(copy.updated);
    updated = updated.copyWith(inPlace: false);
  } else {
    updated = updated.copyWith(inPlace: edited.inPlace);
    if (!wasInPlace && edited.inPlace && accessible) {
      // 重新开启原位读取：有原始文件的书改回直接读取外部文件。
      final converted = await NovelFolderLibraryService.convertGroupToInPlace(
        library: updated,
        books: ref.read(novelBooksProvider),
      );
      if (converted.updated.isNotEmpty) {
        await ref
            .read(novelBooksProvider.notifier)
            .replaceBooks(converted.updated);
      }
    }
  }
  if (!updated.inPlace) {
    await NovelFolderAccess.releaseFolder(
      path: updated.path,
      bookmark: updated.bookmark,
    );
  }
  await ref.read(novelLibrariesProvider.notifier).updateLibrary(updated);

  var added = 0;
  var errors = 0;
  if (updated.inPlace && accessible) {
    final sync = await scanNovelLibraryFolder(ref, updated);
    added = sync.added;
    errors = sync.errors;
  }
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  if (!updated.inPlace) {
    messenger.showSnackBar(
      const SnackBar(content: Text('已取消原位读取：现有书籍已复制进书库，不再自动读取该文件夹')),
    );
  } else if (!accessible) {
    messenger.showSnackBar(
      const SnackBar(content: Text('分组已保存，但暂时无法访问该外部文件夹；请稍后下拉刷新或重新选择文件夹授权')),
    );
  } else if (added > 0) {
    messenger.showSnackBar(SnackBar(content: Text('已保存分组，并识别到 $added 本新书')));
  } else if (errors > 0) {
    messenger.showSnackBar(SnackBar(content: Text('分组已保存，有 $errors 本读取失败')));
  } else {
    messenger.showSnackBar(const SnackBar(content: Text('已保存分组')));
  }
}

Future<void> deleteNovelLibrary(
  BuildContext context,
  WidgetRef ref,
  NovelLibrary library,
) async {
  final books = ref
      .read(novelBooksProvider)
      .where((b) => b.groupId == library.id)
      .toList();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF121821),
      title: Text(
        '删除分组「${library.name}」？',
        style: const TextStyle(color: Colors.white, fontSize: 16),
      ),
      content: Text(
        '会从书架移除这个分组及其中的 ${books.length} 本书，但不会删除外部文件夹里的原始 EPUB。'
        '已写下的书评、高亮和笔记仍会保留在「我的喜欢」。',
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 13,
          height: 1.5,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFB71C1C),
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('删除分组'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  await ref
      .read(novelBooksProvider.notifier)
      .removeBooks(books.map((e) => e.id).toSet());
  for (final book in books) {
    // 只清理应用内部缓存 / 副本 / 封面；外部原始文件不会被删除。
    await cleanupNovelBookFiles(book.id);
  }
  await ref.read(novelLibrariesProvider.notifier).removeLibrary(library.id);
  await NovelFolderAccess.releaseFolder(
    path: library.path,
    bookmark: library.bookmark,
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text('已删除分组「${library.name}」，外部原始文件未受影响')));
}

Future<void> showNovelLibraryActions(
  BuildContext context,
  WidgetRef ref,
  NovelLibrary library,
) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF121821),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            ListTile(
              leading: const Icon(
                Icons.folder_special_rounded,
                color: Color(0xFF9BE7C4),
              ),
              title: Text(
                library.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              subtitle: Text(
                library.inPlace ? '原位读取外部文件夹' : '已复制到书库 · 不自动扫描',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.edit_rounded, color: Color(0xFFB9C6FF)),
              title: const Text(
                '编辑名称 / 原位读取',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
              subtitle: const Text(
                '改名，或取消勾选「原位读取」把现有书籍复制进书库',
                style: TextStyle(color: Colors.white54, fontSize: 11.5),
              ),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: const Icon(
                Icons.refresh_rounded,
                color: Color(0xFF9BE7C4),
              ),
              title: Text(
                library.inPlace ? '立即识别新书' : '从文件夹补充新书（复制）',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              onTap: () => Navigator.pop(ctx, 'scan'),
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: Color(0xFFFF6B6B),
              ),
              title: const Text(
                '删除分组（不删除原始文件）',
                style: TextStyle(color: Color(0xFFFF6B6B), fontSize: 14),
              ),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || action == null) return;
  if (action == 'edit') {
    await editNovelLibrary(context, ref, library);
  } else if (action == 'scan') {
    await _scanLibraryNow(context, ref, library);
  } else if (action == 'delete') {
    await deleteNovelLibrary(context, ref, library);
  }
}

Future<void> _scanLibraryNow(
  BuildContext context,
  WidgetRef ref,
  NovelLibrary library,
) async {
  final latest = ref.read(novelLibrariesProvider);
  NovelLibrary current = library;
  for (final item in latest) {
    if (item.id == library.id) {
      current = item;
      break;
    }
  }
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (!current.inPlace) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121821),
        title: const Text('补充新书？', style: TextStyle(color: Colors.white)),
        content: const Text(
          '这个分组没有开启原位读取。继续会把文件夹里尚未加入书架的 EPUB 复制到应用书库，不会删除原始文件。',
          style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('复制新书'),
          ),
        ],
      ),
    );
    if (ok != true) return;
  }
  final summary = await scanNovelLibraryFolder(
    ref,
    current,
    copyNew: !current.inPlace,
  );
  messenger.hideCurrentSnackBar();
  if (summary.inaccessible) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('暂时无法访问外部文件夹，请确认「文件与文件夹」权限后重试；书籍不需要重新导入'),
      ),
    );
  } else if (summary.added > 0) {
    messenger.showSnackBar(
      SnackBar(content: Text('已识别并加入 ${summary.added} 本新书')),
    );
  } else if (summary.errors > 0) {
    messenger.showSnackBar(
      SnackBar(content: Text('没有新书，有 ${summary.errors} 本读取失败')),
    );
  } else {
    messenger.showSnackBar(const SnackBar(content: Text('没有发现新的 EPUB')));
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'novel_book_editor_screen.dart';
import 'novel_folder_library.dart';
import 'novel_models.dart';
import 'novel_store.dart';

/// 书架 / 文件夹分组里长按或右键书本时弹出的操作菜单。
Future<void> showNovelBookActions(
  BuildContext context,
  WidgetRef ref,
  NovelBook book,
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
              leading: const Icon(Icons.menu_book_rounded, color: Colors.white),
              title: Text(
                book.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              subtitle: Text(
                book.author.isEmpty ? '未知作者' : book.author,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
            ListTile(
              leading: const Icon(
                Icons.edit_note_rounded,
                color: Color(0xFFB9C6FF),
              ),
              title: const Text(
                '编辑书本 · 全部笔记与书评',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
              subtitle: const Text(
                '查看并全选高亮句子、剧情总结、笔记与点评',
                style: TextStyle(color: Colors.white54, fontSize: 11.5),
              ),
              onTap: () => Navigator.pop(ctx, 'edit_book'),
            ),
            ListTile(
              leading: Icon(
                book.favorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: const Color(0xFFFF5C7A),
              ),
              title: Text(
                book.favorite ? '取消收藏' : '收藏到我的喜欢',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              onTap: () => Navigator.pop(ctx, 'favorite'),
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: Color(0xFFFF6B6B),
              ),
              title: const Text(
                '从书架删除',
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

  if (action == 'edit_book') {
    final books = ref.read(novelBooksProvider);
    final matches = books.where((b) => b.id == book.id).toList();
    final latest = matches.isEmpty ? book : matches.first;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NovelBookEditorScreen(book: latest),
      ),
    );
  } else if (action == 'favorite') {
    await ref
        .read(novelBooksProvider.notifier)
        .setFavorite(book.id, !book.favorite);
  } else if (action == 'delete') {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121821),
        title: const Text('删除这本书？', style: TextStyle(color: Colors.white)),
        content: Text(
          book.inPlace
              ? '只会从书架移除这本书，不会删除文件夹里的原始 EPUB。已经写下的书评与高亮笔记仍会保留在「我的喜欢」。'
              : '会从书架移除应用书库里的 EPUB 副本；如果来自外部文件夹，原始文件不会被删除。已经写下的书评与高亮笔记仍会保留在「我的喜欢」。',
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
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(novelBooksProvider.notifier).removeBook(book.id);
    final groupId = book.groupId;
    if (groupId != null) {
      NovelLibrary? library;
      for (final item in ref.read(novelLibrariesProvider)) {
        if (item.id == groupId) {
          library = item;
          break;
        }
      }
      final source = book.sourcePath ?? (book.inPlace ? book.filePath : '');
      final hiddenKeys = library == null
          ? <String>{
              if (source.isNotEmpty)
                NovelFolderLibraryService.pathKey(source),
            }
          : NovelFolderLibraryService.sourceKeysForHidden(library, book);
      if (hiddenKeys.isNotEmpty) {
        await ref
            .read(novelLibrariesProvider.notifier)
            .hideSources(groupId, hiddenKeys);
      }
    }
    // 只清理应用内部副本、封面和缓存；外部原始 EPUB 不会在这里被删除。
    await cleanupNovelBookFiles(book.id);
  }
}

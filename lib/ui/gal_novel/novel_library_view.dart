import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../kiko/src/utils/file_picker_compat.dart';

import 'epub_service.dart';
import 'novel_book_editor_screen.dart';
import 'novel_models.dart';
import 'novel_reader_screen.dart';
import 'novel_store.dart';

class NovelLibraryView extends ConsumerStatefulWidget {
  const NovelLibraryView({super.key});

  @override
  ConsumerState<NovelLibraryView> createState() => _NovelLibraryViewState();
}

class _NovelLibraryViewState extends ConsumerState<NovelLibraryView> {
  bool _importing = false;

  Future<void> _refresh() async {
    await ref.read(novelBooksProvider.notifier).reload();
  }

  Future<void> _importEpub() async {
    if (_importing) return;
    setState(() => _importing = true);
    String? createdBookId;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['epub'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      var bytes = await picked.readAsBytes();
      if (bytes.isEmpty && (picked.path?.isNotEmpty ?? false)) {
        // 某些平台的文件选择器不会返回内存数据，回退为按路径读取。
        bytes = await File(picked.path!).readAsBytes();
      }
      if (bytes.isEmpty) {
        throw StateError('所选 EPUB 文件为空');
      }
      final id = 'novel_${DateTime.now().microsecondsSinceEpoch}';
      createdBookId = id;
      final booksDir = await novelBooksDir();
      final target = File(p.join(booksDir.path, '$id.epub'));
      await target.writeAsBytes(bytes, flush: true);
      final prepared = await EpubService.prepareBook(
        bookId: id,
        epubPath: target.path,
      );
      final now = DateTime.now();
      final book = NovelBook(
        id: id,
        title: prepared.title,
        author: prepared.author,
        filePath: target.path,
        coverPath: prepared.coverPath,
        addedAt: now,
      );
      await ref.read(novelBooksProvider.notifier).addBook(book);
      createdBookId = null;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已导入《${book.title}》')));
    } catch (e) {
      final failedId = createdBookId;
      if (failedId != null) {
        await cleanupNovelBookFiles(failedId);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('导入失败：${friendlyEpubError(e)}')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _showBookActions(NovelBook book) async {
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
                  Icons.menu_book_rounded,
                  color: Colors.white,
                ),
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
    if (!mounted || action == null) return;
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
          content: const Text(
            '会从书架移除 EPUB 文件，但已经写下的书评与高亮笔记仍会保留在「我的喜欢」。',
            style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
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
      try {
        final f = File(book.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final books = ref.watch(novelBooksProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 14, 10),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '游戏小说化 · EPUB 书架',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '导入 EPUB 后即可阅读；选中文字可高亮、划线、写笔记与书评，全部同步到「我的喜欢」。',
                      style: TextStyle(color: Colors.white54, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _importing ? null : _importEpub,
                icon: _importing
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_rounded, size: 18),
                label: Text(_importing ? '导入中' : '导入 EPUB'),
              ),
            ],
          ),
        ),
        Expanded(
          child: books.isEmpty
              ? RefreshIndicator(
                  onRefresh: _refresh,
                  child: LayoutBuilder(
                    builder: (context, constraints) => ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                          height: constraints.maxHeight,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 12, 24, 130),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.auto_stories_outlined,
                                    size: 58,
                                    color: Colors.white.withValues(alpha: 0.35),
                                  ),
                                  const SizedBox(height: 14),
                                  const Text(
                                    '书架还是空的',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 7),
                                  const Text(
                                    '点击「导入 EPUB」选择本地小说文件。\n支持外文/中文双语 EPUB，会自动跳过中文行只翻译外文行。',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white54,
                                      fontSize: 12.5,
                                      height: 1.55,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                    onPressed: _importing ? null : _importEpub,
                                    icon: const Icon(
                                      Icons.file_open_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('选择 EPUB 文件'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final crossCount = width < 560
                        ? 2
                        : width < 860
                        ? 3
                        : width < 1200
                        ? 4
                        : 5;
                    return RefreshIndicator(
                      onRefresh: _refresh,
                      child: GridView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(6, 4, 14, 130),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossCount,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 14,
                          childAspectRatio: 0.58,
                        ),
                        itemCount: books.length,
                        itemBuilder: (context, index) {
                          final book = books[index];
                          return _BookCard(
                            book: book,
                            onTap: () => openNovelReader(context, book),
                            onLongPress: () => _showBookActions(book),
                            onFavorite: () async {
                              await ref
                                  .read(novelBooksProvider.notifier)
                                  .setFavorite(book.id, !book.favorite);
                            },
                          );
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _BookCard extends StatelessWidget {
  const _BookCard({
    required this.book,
    required this.onTap,
    required this.onLongPress,
    required this.onFavorite,
  });

  final NovelBook book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final coverFile = book.coverPath != null ? File(book.coverPath!) : null;
    final hasCover = coverFile != null && coverFile.existsSync();
    final percent = (book.progress.clamp(0.0, 1.0) * 100).round();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasCover)
                      Image.file(
                        coverFile,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const _CoverPlaceholder(),
                      )
                    else
                      const _CoverPlaceholder(),
                    Positioned(
                      right: 4,
                      top: 4,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: onFavorite,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.42),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            book.favorite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 17,
                            color: book.favorite
                                ? const Color(0xFFFF5C7A)
                                : Colors.white70,
                          ),
                        ),
                      ),
                    ),
                    if (book.progress > 0.004)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: book.progress.clamp(0.0, 1.0),
                          minHeight: 4,
                          backgroundColor: Colors.black38,
                          color: const Color(0xFF7CFFB2),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      book.author.isEmpty ? '未知作者' : book.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 10.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      book.progress > 0.004 ? '上次读到这里 $percent%' : '尚未阅读',
                      style: TextStyle(
                        color: book.progress > 0.004
                            ? const Color(0xFFFFD54F)
                            : Colors.white38,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF23344D), Color(0xFF111827)],
        ),
      ),
      child: const Center(
        child: Icon(
          Icons.auto_stories_rounded,
          size: 40,
          color: Colors.white24,
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../kiko/src/utils/file_picker_compat.dart';
import '../shell/floating_section_nav.dart';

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
  int _importDone = 0;
  int _importTotal = 0;

  String get _importLabel =>
      _importTotal > 1 ? '导入中 $_importDone/$_importTotal' : '导入中';

  Future<void> _refresh() async {
    await ref.read(novelBooksProvider.notifier).reload();
  }

  /// 文件选择器没有给出本地路径时（部分平台只给 content URI / 内存流），
  /// 用流式写入，避免把整本大 EPUB 一次性读进内存。
  Future<void> _writePickedFile(PlatformFile picked, File target) async {
    final sink = target.openWrite();
    try {
      await sink.addStream(picked.readAsByteStream());
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<void> _importEpub() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _importDone = 0;
      _importTotal = 0;
    });
    final imported = <NovelBook>[];
    final errors = <Object>[];
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['epub'],
        allowMultiple: true,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final files = result.files;
      if (mounted) {
        setState(() {
          _importTotal = files.length;
          _importDone = 0;
        });
      }
      final booksDir = await novelBooksDir();
      for (var i = 0; i < files.length; i++) {
        final picked = files[i];
        final id = 'novel_${DateTime.now().microsecondsSinceEpoch}_$i';
        final target = File(p.join(booksDir.path, '$id.epub'));
        try {
          // 导入只做「复制原文件 + 读元数据/封面」，不再在导入时解包整本书。
          final EpubImportResult meta;
          final sourcePath = picked.path;
          if (sourcePath != null &&
              sourcePath.isNotEmpty &&
              await File(sourcePath).exists()) {
            meta = await EpubService.importFromPath(
              bookId: id,
              sourcePath: sourcePath,
              fallbackTitle: picked.name,
            );
          } else {
            await _writePickedFile(picked, target);
            meta = await EpubService.inspectImportedBook(
              bookId: id,
              epubPath: target.path,
              fallbackTitle: picked.name,
            );
          }
          final now = DateTime.now();
          final book = NovelBook(
            id: id,
            title: meta.title,
            author: meta.author,
            filePath: target.path,
            coverPath: meta.coverPath,
            addedAt: now,
          );
          await ref.read(novelBooksProvider.notifier).addBook(book);
          imported.add(book);
        } catch (e) {
          await cleanupNovelBookFiles(id);
          errors.add(e);
        }
        if (mounted) setState(() => _importDone = i + 1);
      }
      // 正文缓存交给后台队列逐本预热；点开时命中缓存即可秒开。
      for (final book in imported) {
        EpubService.schedulePrepare(bookId: book.id, epubPath: book.filePath);
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      if (errors.isEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              imported.length == 1
                  ? '已导入《${imported.first.title}》'
                  : '已导入 ${imported.length} 本 EPUB',
            ),
          ),
        );
      } else if (imported.isEmpty) {
        messenger.showSnackBar(
          SnackBar(content: Text('导入失败：${friendlyEpubError(errors.first)}')),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '已导入 ${imported.length} 本，${errors.length} 本失败：'
              '${friendlyEpubError(errors.first)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _importing = false;
          _importDone = 0;
          _importTotal = 0;
        });
      }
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
                label: Text(_importing ? _importLabel : '导入 EPUB'),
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
                              padding: const EdgeInsets.fromLTRB(
                                24,
                                12,
                                24,
                                130,
                              ),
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
                        padding: const EdgeInsets.fromLTRB(6, 4, 14, 130)
                            .copyWith(
                              bottom: floatingSectionBottomInset(
                                context,
                                minimum: 130,
                              ),
                            ),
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
                        fit: BoxFit.contain,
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

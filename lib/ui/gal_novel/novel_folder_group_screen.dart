import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shell/floating_section_nav.dart';
import 'novel_book_card.dart';
import 'novel_folder_group_actions.dart';
import 'novel_folder_library.dart';
import 'novel_models.dart';
import 'novel_reader_screen.dart';
import 'novel_shelf_preferences.dart';
import 'novel_shelf_settings_sheet.dart';
import 'novel_store.dart';

class NovelFolderGroupScreen extends ConsumerStatefulWidget {
  const NovelFolderGroupScreen({super.key, required this.libraryId});

  final String libraryId;

  @override
  ConsumerState<NovelFolderGroupScreen> createState() =>
      _NovelFolderGroupScreenState();
}

class _NovelFolderGroupScreenState
    extends ConsumerState<NovelFolderGroupScreen> {
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};

  NovelLibrary? _findLibrary(List<NovelLibrary> libraries) {
    for (final item in libraries) {
      if (item.id == widget.libraryId) return item;
    }
    return null;
  }

  Future<void> _refresh() async {
    await ref.read(novelBooksProvider.notifier).reload();
    final libraries = ref.read(novelLibrariesProvider);
    final library = _findLibrary(libraries);
    if (library == null || !library.inPlace) return;
    final summary = await scanNovelLibraryFolder(ref, library);
    if (!mounted) return;
    if (summary.added > 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已自动识别 ${summary.added} 本新书')));
    }
  }

  Future<void> _openGroupActions(NovelLibrary library) async {
    await showNovelLibraryActions(context, ref, library);
    if (!mounted) return;
    final stillExists = ref
        .read(novelLibrariesProvider)
        .any((e) => e.id == widget.libraryId);
    if (!stillExists) {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _rescanLibrary(NovelLibrary library) async {
    final summary = await scanNovelLibraryFolder(ref, library);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    if (summary.inaccessible) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('暂时无法访问外部文件夹；请确认「文件与文件夹」权限后再试，不需要重新导入'),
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

  void _exitSelection() {
    if (!_selectionMode && _selectedIds.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _startSelection(NovelBook book) {
    setState(() {
      _selectionMode = true;
      _selectedIds
        ..clear()
        ..add(book.id);
    });
  }

  void _toggleSelection(String bookId) {
    setState(() {
      if (_selectedIds.contains(bookId)) {
        _selectedIds.remove(bookId);
      } else {
        _selectedIds.add(bookId);
      }
      if (_selectedIds.isEmpty) _selectionMode = false;
    });
  }

  void _onBookLongPress(NovelBook book) {
    if (!_selectionMode) {
      _startSelection(book);
    } else {
      _toggleSelection(book.id);
    }
  }

  void _onBookTap(NovelBook book) {
    if (_selectionMode) {
      _toggleSelection(book.id);
    } else {
      openNovelReader(context, book);
    }
  }

  void _toggleSelectAll(List<NovelBook> books) {
    final allIds = books.map((e) => e.id).toSet();
    setState(() {
      if (allIds.isNotEmpty && allIds.every(_selectedIds.contains)) {
        _selectedIds.clear();
        _selectionMode = false;
      } else {
        _selectedIds
          ..clear()
          ..addAll(allIds);
      }
    });
  }

  Future<void> _moveSelectedToGroup(
    NovelLibrary currentLibrary,
    List<NovelLibrary> libraries,
  ) async {
    if (_selectedIds.isEmpty) return;
    const ungroupedChoice = '__ungrouped__';
    final others = libraries.where((e) => e.id != currentLibrary.id).toList();
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF121821),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.drive_file_move_rounded,
                      size: 19,
                      color: Color(0xFFB9C6FF),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '将 ${_selectedIds.length} 本书移动到分组',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.layers_clear_outlined,
                          color: Colors.white60,
                        ),
                        title: const Text(
                          '移出分组（放到主书架未分组）',
                          style: TextStyle(color: Colors.white, fontSize: 13.5),
                        ),
                        onTap: () => Navigator.pop(ctx, ungroupedChoice),
                      ),
                      for (final item in others)
                        ListTile(
                          leading: const Icon(
                            Icons.folder_special_rounded,
                            color: Color(0xFF9BE7C4),
                          ),
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            item.inPlace ? '原位读取分组' : '已复制到书库分组',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                          onTap: () => Navigator.pop(ctx, item.id),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    final targetId = choice == ungroupedChoice ? null : choice;
    final allBooks = ref.read(novelBooksProvider);
    final selectedBooks = allBooks
        .where(
          (b) => b.groupId == currentLibrary.id && _selectedIds.contains(b.id),
        )
        .toList();
    if (selectedBooks.isEmpty) {
      _exitSelection();
      return;
    }
    final updated = <NovelBook>[];
    final hiddenKeys = <String>[];
    for (final book in selectedBooks) {
      updated.add(book.copyWith(groupId: targetId));
      hiddenKeys.addAll(
        NovelFolderLibraryService.sourceKeysForHidden(currentLibrary, book),
      );
    }
    if (hiddenKeys.isNotEmpty) {
      await ref
          .read(novelLibrariesProvider.notifier)
          .hideSources(currentLibrary.id, hiddenKeys);
    }
    await ref.read(novelBooksProvider.notifier).replaceBooks(updated);
    var targetName = '目标分组';
    if (targetId == null) {
      targetName = '未分组';
    } else {
      for (final item in libraries) {
        if (item.id == targetId) {
          targetName = item.name;
          break;
        }
      }
    }
    if (!mounted) return;
    _exitSelection();
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text('已将 ${selectedBooks.length} 本书移动到「$targetName」')),
    );
  }

  Future<void> _deleteSelected(NovelLibrary currentLibrary) async {
    if (_selectedIds.isEmpty) return;
    final allBooks = ref.read(novelBooksProvider);
    final selectedBooks = allBooks
        .where(
          (b) => b.groupId == currentLibrary.id && _selectedIds.contains(b.id),
        )
        .toList();
    if (selectedBooks.isEmpty) {
      _exitSelection();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121821),
        title: Text(
          '删除选中的 ${selectedBooks.length} 本书？',
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: const Text(
          '只会从书架移除这些书，不会删除外部文件夹里的原始 EPUB。已经写下的书评、高亮和笔记仍会保留在「我的喜欢」。',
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
    final ids = selectedBooks.map((e) => e.id).toSet();
    final hiddenKeys = <String>[];
    for (final book in selectedBooks) {
      hiddenKeys.addAll(
        NovelFolderLibraryService.sourceKeysForHidden(currentLibrary, book),
      );
    }
    await ref.read(novelBooksProvider.notifier).removeBooks(ids);
    if (hiddenKeys.isNotEmpty) {
      await ref
          .read(novelLibrariesProvider.notifier)
          .hideSources(currentLibrary.id, hiddenKeys);
    }
    for (final book in selectedBooks) {
      // 只清理应用内部缓存 / 副本 / 封面；外部原始文件不会被删除。
      await cleanupNovelBookFiles(book.id);
    }
    if (!mounted) return;
    _exitSelection();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已从书架移除 ${selectedBooks.length} 本书')),
    );
  }

  Widget _buildBookView({
    required BuildContext context,
    required List<NovelBook> books,
    required NovelShelfSettings shelfSettings,
  }) {
    final bottomInset = floatingSectionBottomInset(context, minimum: 130);
    final bottomPadding = _selectionMode ? bottomInset + 120 : bottomInset;
    if (shelfSettings.layout == NovelShelfLayout.list) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(6, 4, 14, bottomPadding),
          itemCount: books.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final book = books[index];
            return NovelBookListTile(
              book: book,
              selectionMode: _selectionMode,
              selected: _selectedIds.contains(book.id),
              onTap: () => _onBookTap(book),
              onLongPress: () => _onBookLongPress(book),
              onFavorite: () async {
                await ref
                    .read(novelBooksProvider.notifier)
                    .setFavorite(book.id, !book.favorite);
              },
            );
          },
        ),
      );
    }
    return LayoutBuilder(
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
            padding: EdgeInsets.fromLTRB(6, 4, 14, bottomPadding),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossCount,
              crossAxisSpacing: 12,
              mainAxisSpacing: 14,
              childAspectRatio: 0.58,
            ),
            itemCount: books.length,
            itemBuilder: (context, index) {
              final book = books[index];
              return NovelBookCard(
                book: book,
                selectionMode: _selectionMode,
                selected: _selectedIds.contains(book.id),
                onTap: () => _onBookTap(book),
                onLongPress: () => _onBookLongPress(book),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final libraries = ref.watch(novelLibrariesProvider);
    final library = _findLibrary(libraries);
    final allBooks = ref.watch(novelBooksProvider);
    final shelfSettings = ref.watch(novelShelfSettingsProvider);
    final books = library == null
        ? const <NovelBook>[]
        : sortNovelBooks(
            allBooks.where((b) => b.groupId == library.id).toList(),
            shelfSettings,
          );
    final allSelected =
        books.isNotEmpty && books.every((b) => _selectedIds.contains(b.id));

    return Scaffold(
      backgroundColor: const Color(0xFF0D121B),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D121B),
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: _selectionMode
            ? IconButton(
                tooltip: '取消选择',
                onPressed: _exitSelection,
                icon: const Icon(Icons.close_rounded),
              )
            : null,
        title: _selectionMode
            ? Text(
                '已选 ${_selectedIds.length} 本',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              )
            : library == null
            ? const Text(
                '书库分组',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              )
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: () => _openGroupActions(library),
                onSecondaryTap: () => _openGroupActions(library),
                child: Row(
                  children: [
                    const Icon(
                      Icons.folder_special_rounded,
                      size: 20,
                      color: Color(0xFF9BE7C4),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        library.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        actions: _selectionMode
            ? [
                TextButton(
                  onPressed: books.isEmpty
                      ? null
                      : () => _toggleSelectAll(books),
                  child: Text(allSelected ? '取消全选' : '全选'),
                ),
              ]
            : [
                if (library != null) ...[
                  IconButton(
                    tooltip: '书架设置',
                    onPressed: () => showNovelShelfSettingsSheet(context),
                    icon: const Icon(Icons.tune_rounded),
                  ),
                  IconButton(
                    tooltip: '分组操作',
                    onPressed: () => _openGroupActions(library),
                    icon: const Icon(Icons.more_horiz_rounded),
                  ),
                ],
              ],
      ),
      body: SafeArea(
        top: false,
        child: library == null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.folder_off_outlined,
                      size: 52,
                      color: Colors.white24,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '这个分组已被删除',
                      style: TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('返回书架'),
                    ),
                  ],
                ),
              )
            : Column(
                children: [
                  if (!_selectionMode)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                      child: _GroupInfoBar(
                        library: library,
                        bookCount: books.length,
                        onTap: () => _openGroupActions(library),
                        onRescan: library.inPlace
                            ? () => _rescanLibrary(library)
                            : null,
                      ),
                    ),
                  Expanded(
                    child: books.isEmpty
                        ? LayoutBuilder(
                            builder: (context, constraints) => RefreshIndicator(
                              onRefresh: _refresh,
                              child: ListView(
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
                                            const Icon(
                                              Icons.menu_book_outlined,
                                              size: 48,
                                              color: Colors.white24,
                                            ),
                                            const SizedBox(height: 12),
                                            Text(
                                              library.inPlace
                                                  ? '这个文件夹里还没有 EPUB'
                                                  : '这个分组里还没有书籍',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              library.inPlace
                                                  ? '把 EPUB 放进「${library.name}」文件夹后点击识别，或等待自动识别。'
                                                  : '原位置文件夹中尚未加入的 EPUB 可以通过「补充新书」复制进来。',
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                color: Colors.white54,
                                                fontSize: 12.5,
                                                height: 1.55,
                                              ),
                                            ),
                                            if (library.inPlace) ...[
                                              const SizedBox(height: 14),
                                              FilledButton.icon(
                                                onPressed: () =>
                                                    _rescanLibrary(library),
                                                icon: const Icon(
                                                  Icons.refresh_rounded,
                                                  size: 18,
                                                ),
                                                label: const Text('立即识别新书'),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Stack(
                            children: [
                              Positioned.fill(
                                child: _buildBookView(
                                  context: context,
                                  books: books,
                                  shelfSettings: shelfSettings,
                                ),
                              ),
                              if (_selectionMode)
                                Positioned(
                                  left: 12,
                                  right: 12,
                                  bottom:
                                      MediaQuery.paddingOf(context).bottom + 86,
                                  child: _SelectionToolbar(
                                    count: _selectedIds.length,
                                    onGroup: () => _moveSelectedToGroup(
                                      library,
                                      libraries,
                                    ),
                                    onDelete: () => _deleteSelected(library),
                                    onCancel: _exitSelection,
                                  ),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _SelectionToolbar extends StatelessWidget {
  const _SelectionToolbar({
    required this.count,
    required this.onGroup,
    required this.onDelete,
    required this.onCancel,
  });

  final int count;
  final VoidCallback onGroup;
  final VoidCallback onDelete;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF182331),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _ToolbarAction(
              icon: Icons.drive_file_move_rounded,
              label: '分组',
              color: const Color(0xFFB9C6FF),
              onTap: count > 0 ? onGroup : null,
            ),
          ),
          Container(width: 1, height: 26, color: Colors.white10),
          Expanded(
            child: _ToolbarAction(
              icon: Icons.delete_outline_rounded,
              label: '删除',
              color: const Color(0xFFFF6B6B),
              onTap: count > 0 ? onDelete : null,
            ),
          ),
          Container(width: 1, height: 26, color: Colors.white10),
          Expanded(
            child: _ToolbarAction(
              icon: Icons.close_rounded,
              label: '取消',
              color: Colors.white60,
              onTap: onCancel,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolbarAction extends StatelessWidget {
  const _ToolbarAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupInfoBar extends StatelessWidget {
  const _GroupInfoBar({
    required this.library,
    required this.bookCount,
    required this.onTap,
    required this.onRescan,
  });

  final NovelLibrary library;
  final int bookCount;
  final VoidCallback onTap;
  final VoidCallback? onRescan;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onTap,
        onSecondaryTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white10),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: library.inPlace
                                ? const Color(
                                    0xFF7CFFB2,
                                  ).withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            library.inPlace ? '原位读取' : '已复制到书库',
                            style: TextStyle(
                              color: library.inPlace
                                  ? const Color(0xFF9BE7C4)
                                  : Colors.white60,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$bookCount 本 · 长按多选',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      library.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (onRescan != null)
                TextButton.icon(
                  onPressed: onRescan,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('识别新书'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

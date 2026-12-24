import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../kiko/src/utils/file_picker_compat.dart';
import '../shell/floating_section_nav.dart';

import 'epub_service.dart';
import 'novel_book_actions.dart';
import 'novel_book_card.dart';
import 'novel_folder_group_actions.dart';
import 'novel_folder_group_screen.dart';
import 'novel_folder_library.dart';
import 'novel_models.dart';
import 'novel_reader_screen.dart';
import 'novel_shelf_preferences.dart';
import 'novel_shelf_settings_sheet.dart';
import 'novel_store.dart';

class NovelLibraryView extends ConsumerStatefulWidget {
  const NovelLibraryView({super.key});

  @override
  ConsumerState<NovelLibraryView> createState() => _NovelLibraryViewState();
}

class _NovelLibraryViewState extends ConsumerState<NovelLibraryView>
    with WidgetsBindingObserver {
  bool _importing = false;
  bool _folderBusy = false;
  int _importDone = 0;
  int _importTotal = 0;
  bool _scanning = false;

  String get _importLabel =>
      _importTotal > 1 ? '导入中 $_importDone/$_importTotal' : '导入中';

  bool get _busy => _importing || _folderBusy || _scanning;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bootstrapAutoScan();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _autoScanLibraries();
    }
  }

  Future<void> _bootstrapAutoScan() async {
    for (var i = 0; i < 12; i++) {
      if (!mounted) return;
      if (ref.read(novelLibrariesProvider.notifier).loaded) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (mounted) await _autoScanLibraries();
  }

  /// 原位读取分组会定时检查文件夹；新增 EPUB 自动登记到书架。
  Future<void> _autoScanLibraries({bool showSnackBar = true}) async {
    if (_scanning || _busy || !mounted) return;
    final libraries = ref
        .read(novelLibrariesProvider)
        .where((e) => e.inPlace)
        .toList();
    if (libraries.isEmpty) return;
    _scanning = true;
    try {
      var added = 0;
      for (final library in libraries) {
        if (!mounted || _folderBusy || _importing) break;
        final summary = await scanNovelLibraryFolder(ref, library);
        added += summary.added;
        if (_folderBusy || _importing) break;
      }
      if (added > 0 && mounted && showSnackBar) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(SnackBar(content: Text('已自动识别 $added 本新书')));
      }
    } catch (_) {
      // 外部文件夹暂时不可访问时静默跳过，避免自动扫描把界面卡死或打断使用。
    } finally {
      _scanning = false;
    }
  }

  Future<void> _refresh() async {
    await ref.read(novelLibrariesProvider.notifier).reload();
    await ref.read(novelBooksProvider.notifier).reload();
    await _autoScanLibraries();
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

  Future<void> _showImportSheet() async {
    if (_busy) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF121821),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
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
              ListTile(
                leading: const Icon(
                  Icons.file_open_rounded,
                  color: Color(0xFFB9C6FF),
                ),
                title: const Text(
                  '选择 EPUB 文件',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
                subtitle: const Text(
                  '一本或多本导入，文件会复制到应用书库',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () => Navigator.pop(ctx, 'epub'),
              ),
              ListTile(
                leading: const Icon(
                  Icons.drive_folder_upload_rounded,
                  color: Color(0xFF9BE7C4),
                ),
                title: const Text(
                  '从文件夹导入',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
                subtitle: const Text(
                  '绑定为分组书库，默认原位读取并自动识别新增 EPUB',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () => Navigator.pop(ctx, 'folder'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'epub') {
      await _importEpub();
    } else if (choice == 'folder') {
      await _importFolder();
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

  Future<void> _importFolder() async {
    if (_busy) return;
    final pickedRaw = await NovelFolderAccess.pickFolder();
    if (pickedRaw == null || !mounted) return;
    // 选完文件夹就立刻锁住导入入口，避免选择器关闭触发生命周期自动扫描时
    // 与本次导入并发扫描同一个书库。
    setState(() {
      _folderBusy = true;
      _importDone = 0;
      _importTotal = 0;
    });
    var progressDialogShown = false;
    var dialogClosed = false;
    BuildContext? progressDialogContextRef;
    void closeProgressDialog() {
      if (dialogClosed) return;
      dialogClosed = true;
      final ctx = progressDialogContextRef;
      if (ctx != null && ctx.mounted) {
        Navigator.of(ctx).pop();
      } else if (mounted) {
        // progressDialogShown 为 true 时顶层路由就是进度弹窗；PopScope 会拦住
        // maybePop，这里必须用程序化 pop 关闭它。
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      var picked = await NovelFolderAccess.resolveFolder(
        pickedRaw.path,
        bookmark: pickedRaw.bookmark,
      );
      if (!mounted) return;
      var folderPath = NovelFolderLibraryService.normalizePath(picked.path);
      if (picked.accessible && !await Directory(folderPath).exists()) {
        // iCloud Drive / 文件提供程序首次授权后，底层路径可能稍晚才在 Dart 侧可见；
        // 稍等片刻重新解析一次，避免刚选完文件夹就误报没有访问权限。
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!mounted) return;
        picked = await NovelFolderAccess.resolveFolder(
          pickedRaw.path,
          bookmark: pickedRaw.bookmark ?? picked.bookmark,
        );
        if (!mounted) return;
        folderPath = NovelFolderLibraryService.normalizePath(picked.path);
      }
      if (!picked.accessible || !await Directory(folderPath).exists()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              picked.accessible
                  ? '文件夹暂时还没准备好，请稍后再试或重新选择文件夹'
                  : '无法访问这个文件夹，请重新选择；如之前在系统设置中关闭过「文件与文件夹」权限，请重新打开后再试',
            ),
          ),
        );
        return;
      }
      if (!mounted) return;

      // 先统计文件夹里的 EPUB 总数，让用户在确认前就看到共有多少本书。
      List<File> epubFiles;
      try {
        epubFiles = await NovelFolderLibraryService.listEpubFiles(folderPath);
      } catch (_) {
        epubFiles = <File>[];
      }
      if (!mounted) return;
      final total = epubFiles.length;

      var defaultName = p.basename(folderPath);
      if (defaultName.trim().isEmpty) defaultName = '外部书库';
      final config = await showNovelFolderDialog(
        context,
        title: '从文件夹导入',
        folderPath: folderPath,
        initialName: defaultName,
        initialInPlace: true,
        confirmLabel: '确定导入',
        epubCount: total,
      );
      if (config == null || !mounted) return;

      setState(() {
        _importTotal = total;
      });
      final id = 'novel_lib_${DateTime.now().microsecondsSinceEpoch}';
      final mode = config.inPlace ? '原位读取' : '已复制到书库';
      final library = NovelLibrary(
        id: id,
        name: config.name,
        path: folderPath,
        addedAt: DateTime.now(),
        inPlace: config.inPlace,
        bookmark: picked.bookmark,
      );
      await ref.read(novelLibrariesProvider.notifier).addLibrary(library);
      if (!mounted) return;

      if (total == 0) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(content: Text('已绑定书库「${config.name}」（$mode），当前文件夹里没有 EPUB')),
        );
        return;
      }

      final progressState = ValueNotifier<_FolderImportProgress>(
        _FolderImportProgress(
          processed: 0,
          total: total,
          currentName: '',
        ),
      );
      var cancelled = false;
      final dialogFuture = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          progressDialogContextRef = ctx;
          return ValueListenableBuilder<_FolderImportProgress>(
            valueListenable: progressState,
            builder: (context, value, _) => PopScope(
              canPop: false,
              child: AlertDialog(
                backgroundColor: const Color(0xFF121821),
                title: Text(
                  '正在导入「${config.name}」',
                  style: const TextStyle(color: Colors.white),
                ),
                content: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '已导入 ${value.processed} / ${value.total} 本',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: value.fraction,
                          minHeight: 7,
                          backgroundColor: Colors.white12,
                          color: const Color(0xFF9BE7C4),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        value.cancelling
                            ? '正在取消，已读取的书籍会保留…'
                            : value.currentName.isEmpty
                            ? '正在准备导入…'
                            : '正在读取：${value.currentName}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: value.cancelling || value.finished
                        ? null
                        : () {
                            cancelled = true;
                            progressState.value = progressState.value.copyWith(
                              cancelling: true,
                            );
                          },
                    child: Text(value.cancelling ? '取消中…' : '取消导入'),
                  ),
                ],
              ),
            ),
          );
        },
      );
      progressDialogShown = true;
      // 先让进度弹窗完成首帧绘制，再开始逐本解析。
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!mounted) {
        closeProgressDialog();
        await dialogFuture;
        return;
      }

      NovelFolderSyncSummary summary;
      try {
        summary = await scanNovelLibraryFolder(
          ref,
          library,
          onProgress: (processed, scannedTotal, currentPath) {
            progressState.value = _FolderImportProgress(
              processed: processed,
              total: scannedTotal,
              currentName: currentPath.isEmpty ? '' : p.basename(currentPath),
              cancelling: cancelled,
            );
            // 进度弹窗自己监听 ValueNotifier；这里只同步头部按钮数字，
            // 不额外 setState，避免每本书触发两次整页重建。
            if (mounted) {
              _importDone = processed;
              _importTotal = scannedTotal;
            }
          },
          shouldCancel: () => cancelled,
        );
      } catch (_) {
        summary = const NovelFolderSyncSummary(added: 0, errors: 1);
      }

      progressState.value = progressState.value.copyWith(
        finished: true,
        cancelling: cancelled,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      closeProgressDialog();
      await dialogFuture;
      if (!mounted) return;

      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      if (cancelled) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              summary.added > 0
                  ? '已取消导入，已保留导入的 ${summary.added} 本 EPUB'
                  : '已取消导入',
            ),
          ),
        );
      } else if (summary.inaccessible) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '已绑定书库「${config.name}」，但暂时无法访问该文件夹；请稍后下拉刷新或重新选择授权',
            ),
          ),
        );
      } else if (summary.errors > 0) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              summary.added > 0
                  ? '已导入 ${summary.added} 本，${summary.errors} 本读取失败'
                  : '导入失败，有 ${summary.errors} 本读取失败',
            ),
          ),
        );
      } else if (summary.added > 0) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '已绑定书库「${config.name}」（$mode），导入 ${summary.added} 本 EPUB',
            ),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '已绑定书库「${config.name}」（$mode），共 ${total} 本，书架已是最新',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(content: Text('导入书库失败：${friendlyEpubError(e)}')),
        );
      }
    } finally {
      if (progressDialogShown && !dialogClosed) {
        closeProgressDialog();
      }
      if (mounted) {
        setState(() {
          _folderBusy = false;
          _importDone = 0;
          _importTotal = 0;
        });
      }
    }
  }

  Future<void> _openGroup(NovelLibrary library) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NovelFolderGroupScreen(libraryId: library.id),
      ),
    );
  }

  Widget _buildBookSliver({
    required List<NovelBook> books,
    required NovelShelfLayout layout,
    required int crossCount,
  }) {
    if (layout == NovelShelfLayout.list) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(6, 0, 14, 0),
        sliver: SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            if (index.isOdd) return const SizedBox(height: 8);
            final book = books[index ~/ 2];
            return NovelBookListTile(
              book: book,
              onTap: () => openNovelReader(context, book),
              onLongPress: () => showNovelBookActions(context, ref, book),
              onFavorite: () async {
                await ref
                    .read(novelBooksProvider.notifier)
                    .setFavorite(book.id, !book.favorite);
              },
            );
          }, childCount: books.length * 2 - 1),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(6, 0, 14, 0),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossCount,
          crossAxisSpacing: 12,
          mainAxisSpacing: 14,
          childAspectRatio: 0.58,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final book = books[index];
          return NovelBookCard(
            book: book,
            onTap: () => openNovelReader(context, book),
            onLongPress: () => showNovelBookActions(context, ref, book),
            onFavorite: () async {
              await ref
                  .read(novelBooksProvider.notifier)
                  .setFavorite(book.id, !book.favorite);
            },
          );
        }, childCount: books.length),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final books = ref.watch(novelBooksProvider);
    final libraries = ref.watch(novelLibrariesProvider);
    final shelfSettings = ref.watch(novelShelfSettingsProvider);
    final libraryIds = libraries.map((e) => e.id).toSet();
    final grouped = <String, List<NovelBook>>{
      for (final library in libraries) library.id: <NovelBook>[],
    };
    final ungrouped = <NovelBook>[];
    for (final book in books) {
      final groupId = book.groupId;
      if (groupId != null && libraryIds.contains(groupId)) {
        grouped[groupId]!.add(book);
      } else {
        ungrouped.add(book);
      }
    }
    final sortedUngrouped = sortNovelBooks(ungrouped, shelfSettings);
    final isEmpty = books.isEmpty && libraries.isEmpty;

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
                      'EPUB 小说 · 书架',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '导入 EPUB 或从文件夹建立原位书库；长按分组可改名、取消原位读取或删除。',
                      style: TextStyle(color: Colors.white54, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: '书架设置',
                onPressed: () => showNovelShelfSettingsSheet(context),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                  foregroundColor: Colors.white70,
                ),
                icon: const Icon(Icons.tune_rounded, size: 19),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: _busy ? null : _showImportSheet,
                icon: _busy
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_rounded, size: 18),
                label: Text(
                  _importing
                      ? _importLabel
                      : _folderBusy
                      ? (_importTotal > 0
                            ? '导入中 $_importDone/$_importTotal'
                            : '读取中')
                      : '导入书籍',
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: isEmpty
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
                                    '可以单本导入 EPUB，也可以从文件夹建立书库：\n勾选「原位读取」后不复制文件，并自动识别文件夹里新增的书籍。',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white54,
                                      fontSize: 12.5,
                                      height: 1.55,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      FilledButton.icon(
                                        onPressed: _busy ? null : _importFolder,
                                        icon: const Icon(
                                          Icons.drive_folder_upload_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('从文件夹导入'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _busy
                                            ? null
                                            : _showImportSheet,
                                        icon: const Icon(
                                          Icons.file_open_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('选择 EPUB 文件'),
                                      ),
                                    ],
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
                    final bookCrossCount = width < 560
                        ? 2
                        : width < 860
                        ? 3
                        : width < 1200
                        ? 4
                        : 5;
                    final groupCrossCount = width < 560
                        ? 1
                        : width < 1040
                        ? 2
                        : 3;
                    return RefreshIndicator(
                      onRefresh: _refresh,
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (libraries.isNotEmpty) ...[
                            const SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(8, 2, 14, 8),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.folder_copy_rounded,
                                      size: 16,
                                      color: Color(0xFF9BE7C4),
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      '书库分组',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '点击进入 · 长按编辑',
                                        style: TextStyle(
                                          color: Colors.white38,
                                          fontSize: 10.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(6, 0, 14, 4),
                              sliver: SliverGrid(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: groupCrossCount,
                                      crossAxisSpacing: 10,
                                      mainAxisSpacing: 10,
                                      mainAxisExtent: 90,
                                    ),
                                delegate: SliverChildBuilderDelegate((
                                  context,
                                  index,
                                ) {
                                  final library = libraries[index];
                                  return _LibraryGroupCard(
                                    library: library,
                                    bookCount: grouped[library.id]?.length ?? 0,
                                    onTap: () => _openGroup(library),
                                    onLongPress: () => showNovelLibraryActions(
                                      context,
                                      ref,
                                      library,
                                    ),
                                  );
                                }, childCount: libraries.length),
                              ),
                            ),
                          ],
                          if (ungrouped.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(
                                  8,
                                  libraries.isEmpty ? 2 : 12,
                                  14,
                                  8,
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.book_rounded,
                                      size: 15,
                                      color: Color(0xFFB9C6FF),
                                    ),
                                    const SizedBox(width: 6),
                                    const Text(
                                      '书架',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${sortedUngrouped.length} 本',
                                      style: const TextStyle(
                                        color: Colors.white38,
                                        fontSize: 10.5,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${shelfSettings.sort.label} · '
                                      '${shelfSettings.ascending ? '升序' : '降序'}',
                                      style: const TextStyle(
                                        color: Colors.white38,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            _buildBookSliver(
                              books: sortedUngrouped,
                              layout: shelfSettings.layout,
                              crossCount: bookCrossCount,
                            ),
                          ],
                          SliverToBoxAdapter(
                            child: SizedBox(
                              height:
                                  floatingSectionBottomInset(
                                    context,
                                    minimum: 130,
                                  ) +
                                  14,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _LibraryGroupCard extends StatelessWidget {
  const _LibraryGroupCard({
    required this.library,
    required this.bookCount,
    required this.onTap,
    required this.onLongPress,
  });

  final NovelLibrary library;
  final int bookCount;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.055),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFF9BE7C4).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.folder_special_rounded,
                  color: Color(0xFF9BE7C4),
                  size: 23,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      library.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: library.inPlace
                                ? const Color(
                                    0xFF7CFFB2,
                                  ).withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            library.inPlace ? '原位读取' : '已复制',
                            style: TextStyle(
                              color: library.inPlace
                                  ? const Color(0xFF9BE7C4)
                                  : Colors.white60,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '$bookCount 本',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      library.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white38,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _FolderImportProgress {
  const _FolderImportProgress({
    required this.processed,
    required this.total,
    required this.currentName,
    this.cancelling = false,
    this.finished = false,
  });

  final int processed;
  final int total;
  final String currentName;
  final bool cancelling;
  final bool finished;

  double get fraction =>
      total <= 0 ? 0 : (processed / total).clamp(0.0, 1.0);

  _FolderImportProgress copyWith({
    int? processed,
    int? total,
    String? currentName,
    bool? cancelling,
    bool? finished,
  }) => _FolderImportProgress(
    processed: processed ?? this.processed,
    total: total ?? this.total,
    currentName: currentName ?? this.currentName,
    cancelling: cancelling ?? this.cancelling,
    finished: finished ?? this.finished,
  );
}

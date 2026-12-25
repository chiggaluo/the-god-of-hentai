import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../app_device.dart';
import '../../kiko/src/providers/settings_provider.dart';
import '../../kiko/src/services/translation_service.dart';
import '../unified/unified_chrome.dart';
import 'epub_audio_settings.dart';
import 'epub_service.dart';
import 'novel_folder_library.dart';
import 'novel_models.dart';
import 'novel_store.dart';

Future<void> openNovelReader(BuildContext context, NovelBook book) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      settings: const RouteSettings(
        name: UnifiedCapsuleRouteObserver.novelReaderRouteName,
      ),
      builder: (_) => NovelReaderScreen(book: book),
    ),
  );
}

class NovelReaderScreen extends ConsumerStatefulWidget {
  const NovelReaderScreen({super.key, required this.book});

  final NovelBook book;

  @override
  ConsumerState<NovelReaderScreen> createState() => _NovelReaderScreenState();
}

class _NovelReaderScreenState extends ConsumerState<NovelReaderScreen> {
  InAppWebViewController? _controller;
  String? _htmlPath;
  String? _error;
  bool _preparing = true;
  bool _webReady = false;
  bool _chromeVisible = true;
  bool _restored = false;
  int _currentPage = 1;
  int _totalPages = 1;
  double _progress = 0;
  List<_ReaderChapter> _chapters = const [];
  int _currentChapter = 1;
  Timer? _saveTimer;
  Timer? _batteryTimer;
  Timer? _clockTimer;
  DateTime _clockNow = DateTime.now();
  ({int level, bool charging})? _battery;
  bool _batteryLoading = false;
  bool _showTranslationBusy = false;
  bool _capturedInsets = false;
  double _initialTopInset = 0;
  Size? _lastLayoutSize;
  final List<Map<String, dynamic>> _readerTranslationQueue = [];
  Timer? _readerTranslationFlushTimer;

  static const double _statusStripHeight = 28;

  // EPUB 内嵌音频：由 WebView 内的 HTML5 Audio 直接播放（与 Readest 一致），
  // 手动点按卡片后才播放，不自动播放；Flutter 侧只负责同步全局倍速。
  @override
  void initState() {
    super.initState();
    _currentPage = widget.book.currentPage;
    _totalPages = widget.book.totalPages;
    _progress = widget.book.progress;
    EpubAudioSettings.speed.addListener(_applyAudioSpeed);
    unawaited(
      EpubAudioSettings.ensureLoaded().then((_) {
        if (mounted) _applyAudioSpeed();
      }),
    );
    _prepare();
    unawaited(_pollBattery());
    _batteryTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_pollBattery()),
    );
    _startClock();
    // 阅读页顶部用自绘状态行展示页数、电量和时间；隐藏系统状态栏避免重叠。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_enterReaderSystemUi());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.of(context);
    if (!_capturedInsets) {
      _capturedInsets = true;
      _initialTopInset = media.padding.top > media.viewPadding.top
          ? media.padding.top
          : media.viewPadding.top;
    }
    final previousSize = _lastLayoutSize;
    _lastLayoutSize = media.size;
    if (previousSize != null && previousSize != media.size && _webReady) {
      unawaited(_pushSettings());
    }
  }

  ({
    double top,
    double left,
    double right,
    double bottom,
    bool useTopStatus,
    double bandHeight,
    double contentTop,
  })
  _readerInsets() {
    final media = MediaQuery.of(context);
    final isLandscape = media.orientation == Orientation.landscape;
    final rawTopInset = media.padding.top > media.viewPadding.top
        ? media.padding.top
        : media.viewPadding.top;
    // iOS 隐藏系统状态栏后仍保留刘海/灵动岛安全距离；横屏时该距离转移到左右两侧。
    final safeTop =
        Platform.isIOS && !isLandscape && _initialTopInset > rawTopInset
        ? _initialTopInset
        : rawTopInset;
    final safeLeft = media.padding.left > media.viewPadding.left
        ? media.padding.left
        : media.viewPadding.left;
    final safeRight = media.padding.right > media.viewPadding.right
        ? media.padding.right
        : media.viewPadding.right;
    final safeBottom = media.padding.bottom > media.viewPadding.bottom
        ? media.padding.bottom
        : media.viewPadding.bottom;
    final isMobile = Platform.isIOS || Platform.isAndroid;
    final useTopStatus = isMobile || safeTop > 0;
    final bandHeight = useTopStatus ? (safeTop < 28 ? 28.0 : safeTop) : 0.0;
    return (
      top: safeTop,
      left: safeLeft,
      right: safeRight,
      bottom: safeBottom,
      useTopStatus: useTopStatus,
      bandHeight: bandHeight,
      contentTop: useTopStatus ? bandHeight : 0.0,
    );
  }

  void _startClock() {
    _clockTimer?.cancel();
    void scheduleNext() {
      final now = DateTime.now();
      final elapsedInMinute = now.second * 1000 + now.millisecond;
      final wait = Duration(milliseconds: 60000 - elapsedInMinute + 80);
      _clockTimer = Timer(wait, () {
        if (!mounted) return;
        setState(() => _clockNow = DateTime.now());
        scheduleNext();
      });
    }

    _clockNow = DateTime.now();
    scheduleNext();
  }

  Future<void> _enterReaderSystemUi() async {
    if (!Platform.isIOS && !Platform.isAndroid) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: const [SystemUiOverlay.bottom],
      );
    } catch (_) {}
  }

  Future<void> _restoreSystemUi() async {
    if (Platform.isIOS) {
      try {
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: SystemUiOverlay.values,
        );
      } catch (_) {}
    } else if (Platform.isAndroid) {
      try {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } catch (_) {}
    }
  }

  Future<void> _pollBattery() async {
    if (_batteryLoading) return;
    _batteryLoading = true;
    try {
      final battery = await AppDevice.battery();
      if (!mounted || battery == null) return;
      if (_battery?.level != battery.level ||
          _battery?.charging != battery.charging) {
        setState(() => _battery = battery);
      }
    } finally {
      _batteryLoading = false;
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _batteryTimer?.cancel();
    _clockTimer?.cancel();
    _readerTranslationFlushTimer?.cancel();
    _readerTranslationQueue.clear();
    EpubAudioSettings.speed.removeListener(_applyAudioSpeed);
    if (Platform.isIOS || Platform.isAndroid) {
      unawaited(_restoreSystemUi());
    }
    super.dispose();
  }

  Future<void> _prepare() async {
    setState(() {
      _preparing = true;
      _error = null;
    });
    try {
      var epubPath = widget.book.filePath;
      final groupId = widget.book.groupId;
      if (groupId != null && widget.book.inPlace) {
        final libraries = ref.read(novelLibrariesProvider);
        NovelLibrary? library;
        for (final item in libraries) {
          if (item.id == groupId) {
            library = item;
            break;
          }
        }
        if (library != null) {
          final resolved = await NovelFolderAccess.resolveFolder(
            library.path,
            bookmark: library.bookmark,
          );
          if (!resolved.accessible) {
            throw StateError('暂时无法访问外部书库文件夹，请确认「文件与文件夹」权限后重试；书籍仍在书架上，不需要重新导入');
          }
          final resolvedPath = resolved.path.isEmpty
              ? library.path
              : resolved.path;
          if (resolvedPath != library.path ||
              (resolved.bookmark ?? '') != (library.bookmark ?? '')) {
            final rebased = NovelFolderLibraryService.rebaseBooksToFolder(
              library: library,
              books: ref.read(novelBooksProvider),
              nextFolderPath: resolvedPath,
            );
            if (rebased.isNotEmpty) {
              await ref.read(novelBooksProvider.notifier).replaceBooks(rebased);
            }
            library = library.copyWith(
              path: resolvedPath,
              bookmark: resolved.bookmark,
            );
            await ref
                .read(novelLibrariesProvider.notifier)
                .updateLibrary(library);
          }
          var relative = NovelFolderLibraryService.normalizeRelativePath(
            widget.book.relativePath,
          );
          if (relative.isEmpty) {
            relative = NovelFolderLibraryService.relativeFromFolder(
              library.path,
              widget.book.sourcePath ?? widget.book.filePath,
            );
          }
          if (relative.isEmpty) {
            relative =
                await NovelFolderLibraryService.findRelativeByBasename(
                  resolvedPath,
                  p.basename(epubPath),
                ) ??
                '';
          }
          if (relative.isNotEmpty) {
            epubPath = NovelFolderLibraryService.joinFolderPath(
              resolvedPath,
              relative,
            );
          }
        }
      }
      final result = await EpubService.prepareBook(
        bookId: widget.book.id,
        epubPath: epubPath,
      );
      if (!mounted) return;
      // 如果解析出了新的标题/作者，顺手同步到书架。
      if (result.title.isNotEmpty && result.title != widget.book.title) {
        unawaited(
          ref
              .read(novelBooksProvider.notifier)
              .rename(
                widget.book.id,
                result.title,
                result.author.isNotEmpty ? result.author : widget.book.author,
              ),
        );
      }
      setState(() {
        _htmlPath = result.htmlPath;
        _preparing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyEpubError(e);
        _preparing = false;
      });
    }
  }

  Future<void> _eval(String js) async {
    try {
      await _controller?.evaluateJavascript(source: js);
    } catch (_) {}
  }

  Future<void> _pushSettings() async {
    if (!_webReady) return;
    final s = ref.read(novelReaderSettingsProvider);
    final insets = _readerInsets();
    await _eval(
      'window.readerApplySettings && window.readerApplySettings(${jsonEncode({'backgroundColor': s.backgroundColor, 'textColor': s.textColor, 'fontSize': s.fontSize, 'lineHeight': s.lineHeight, 'translationColor': s.translationColor, 'translationFont': NovelTranslationFonts.cssFamily(s.translationFont), 'safeTop': insets.contentTop, 'safeLeft': insets.left, 'safeRight': insets.right})});',
    );
  }

  Future<void> _pushAudioSpeed() async {
    if (!_webReady) return;
    final speed = EpubAudioSettings.speed.value;
    await _eval(
      'window.readerSetAudioSpeed && window.readerSetAudioSpeed($speed);',
    );
  }

  Future<void> _pushTranslation() async {
    if (!_webReady) return;
    final enabled = ref.read(novelReaderSettingsProvider).translationEnabled;
    if (enabled) {
      // 在把新配置推给阅读器之前就开始预热，切换引擎后无需再等会话/认证。
      unawaited(TranslationService().warmUp());
    }
    final config = await TranslationService().readerTranslationConfig();
    await _eval(
      'window.readerSetTranslationConfig && window.readerSetTranslationConfig(${jsonEncode(config)});',
    );
    await _eval(
      'window.readerSetTranslationEnabled && window.readerSetTranslationEnabled(${enabled ? 'true' : 'false'});',
    );
  }

  Future<void> _pushAnnotations() async {
    if (!_webReady) return;
    final anns = ref
        .read(novelAnnotationsProvider)
        .where((a) => a.bookId == widget.book.id)
        .map((a) => a.toJson())
        .toList();
    await _eval(
      'window.readerSetAnnotations && window.readerSetAnnotations(${jsonEncode(anns)});',
    );
  }

  Future<void> _onPageLoaded() async {
    _webReady = true;
    await _pushSettings();
    await _pushAnnotations();
    await _pushAudioSpeed();
    if (!_restored) {
      _restored = true;
      final saved = widget.book.progress;
      if (saved > 0.0005) {
        await Future<void>.delayed(const Duration(milliseconds: 380));
        if (!mounted) return;
        await _eval(
          'window.readerScrollToProgress && window.readerScrollToProgress($saved);',
        );
      }
    }
    await _eval('window.readerRefresh && window.readerRefresh();');
    await _eval('window.readerEmitChapters && window.readerEmitChapters();');
    // 即使用户暂未开启翻译，也先在后台预热当前引擎的会话/认证，
    // 之后点自动翻译时可以少等一轮握手。
    unawaited(TranslationService().warmUp());
    // 等滚动位置恢复后再开启翻译，避免先翻译书首、真正阅读位置反而排队。
    await _pushTranslation();
    if (mounted) setState(() {});
  }

  void _registerHandlers(InAppWebViewController controller) {
    controller.addJavaScriptHandler(
      handlerName: 'readerReady',
      callback: (args) async {
        if (!_webReady) {
          await _onPageLoaded();
        }
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'progress',
      callback: (args) {
        if (args.isEmpty) return null;
        final data = _asMap(args.first);
        final current = (data['current'] as num?)?.toInt() ?? 1;
        final total = (data['total'] as num?)?.toInt() ?? 1;
        final progress = (data['progress'] as num?)?.toDouble() ?? 0;
        final chapter = (data['chapter'] as num?)?.toInt();
        if (!mounted) return null;
        setState(() {
          _currentPage = current;
          _totalPages = total;
          _progress = progress.clamp(0.0, 1.0);
          if (chapter != null && chapter > 0) _currentChapter = chapter;
        });
        _scheduleSave();
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'chapters',
      callback: (args) {
        if (args.isEmpty || !mounted) return null;
        final parsed = _parseChapters(args.first);
        if (parsed.isEmpty) return null;
        setState(() {
          _chapters = parsed;
          if (!parsed.any((c) => c.index == _currentChapter)) {
            _currentChapter = parsed.first.index;
          }
        });
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'toggleChrome',
      callback: (args) {
        if (!mounted) return null;
        setState(() => _chromeVisible = !_chromeVisible);
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'onSelection',
      callback: (args) async {
        if (args.isEmpty || !mounted) return null;
        final data = _asMap(args.first);
        await _showSelectionSheet(data);
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'openAnnotation',
      callback: (args) async {
        if (args.isEmpty || !mounted) return null;
        await _openAnnotationById(args.first.toString());
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'translate',
      callback: (args) {
        // 结果改为 Dart 主动 evaluateJavascript 推回，避免 WebView 返回值桥
        // 在 Windows/iOS 上不回传导致一直卡在“翻译中…”。
        if (args.length < 2) return null;
        final reqId = args[0].toString();
        final text = args[1].toString().trim();
        unawaited(_translateForReader(reqId, text));
        return null;
      },
    );
  }

  String _friendlyReaderTranslationError(Object e) {
    final raw = e
        .toString()
        .replaceFirst('Exception: ', '')
        .replaceFirst('ReadestTranslatorException: ', '')
        .trim();
    if (e is TimeoutException) return '翻译超时';
    final oneLine = raw.replaceAll(RegExp(r'\s+'), ' ');
    if (oneLine.length > 64) {
      return '${oneLine.substring(0, 64)}…';
    }
    return oneLine.isEmpty ? '翻译失败' : oneLine;
  }

  Future<void> _translateForReader(String reqId, String text) async {
    if (text.trim().isEmpty) {
      if (mounted && _webReady) {
        _queueReaderTranslation({'id': reqId, 'text': '', 'error': '原文为空'});
      }
      return;
    }
    try {
      // 阅读器逐段直译：保留上一版的低延迟首屏回填，
      // 预取页由 JS 端用低优先级并发槽在后台完成，不阻塞当前页。
      final result = await TranslationService().translateForReader(text);
      if (!mounted || !_webReady) return;
      _queueReaderTranslation({'id': reqId, 'text': result, 'error': null});
    } catch (e) {
      if (!mounted || !_webReady) return;
      _queueReaderTranslation({
        'id': reqId,
        'text': null,
        'error': _friendlyReaderTranslationError(e),
      });
    }
  }

  /// 同一时间段完成的译文合并为一次 JS 调用，减少 WebView 桥接次数和
  /// 多次分批布局造成的卡顿。
  void _queueReaderTranslation(Map<String, dynamic> payload) {
    _readerTranslationQueue.add(payload);
    if (_readerTranslationFlushTimer != null) return;
    _readerTranslationFlushTimer = Timer(
      const Duration(milliseconds: 16),
      () => unawaited(_flushReaderTranslations()),
    );
  }

  Future<void> _flushReaderTranslations() async {
    _readerTranslationFlushTimer = null;
    if (!mounted || !_webReady || _readerTranslationQueue.isEmpty) {
      _readerTranslationQueue.clear();
      return;
    }
    final batch = List<Map<String, dynamic>>.from(_readerTranslationQueue);
    _readerTranslationQueue.clear();
    await _eval(
      'window.readerReceiveTranslations && window.readerReceiveTranslations(${jsonEncode(batch)});',
    );
  }

  void _applyAudioSpeed() {
    if (!_webReady) return;
    unawaited(_pushAudioSpeed());
  }

  Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}
    }
    return const {};
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 900), () {
      unawaited(_saveProgress());
    });
  }

  Future<void> _saveProgress() async {
    if (!mounted) return;
    try {
      await ref
          .read(novelBooksProvider.notifier)
          .updateProgress(
            widget.book.id,
            progress: _progress,
            currentPage: _currentPage,
            totalPages: _totalPages,
          );
    } catch (_) {}
  }

  Future<void> _closeReader() async {
    _saveTimer?.cancel();
    await _saveProgress();
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _showSelectionSheet(Map<String, dynamic> data) async {
    final text = (data['text'] ?? '').toString();
    if (text.trim().isEmpty) return;
    final pid = (data['pid'] as num?)?.toInt() ?? -1;
    final start = (data['start'] as num?)?.toInt() ?? 0;
    final end = (data['end'] as num?)?.toInt() ?? 0;
    if (pid < 0 || end <= start) return;

    final action = await showModalBottomSheet<_SelectionAction>(
      context: context,
      backgroundColor: const Color(0xFF121821),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '选中文本',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white12),
                ),
                child: Text(
                  text.trim(),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _SheetActionChip(
                    icon: Icons.auto_awesome_rounded,
                    label: '高亮',
                    color: const Color(0xFFFFD54F),
                    onTap: () => Navigator.pop(ctx, _SelectionAction.highlight),
                  ),
                  _SheetActionChip(
                    icon: Icons.format_underline_rounded,
                    label: '划线',
                    color: const Color(0xFFFF6B6B),
                    onTap: () => Navigator.pop(ctx, _SelectionAction.underline),
                  ),
                  _SheetActionChip(
                    icon: Icons.bookmark_added_rounded,
                    label: '摘要',
                    color: const Color(0xFF81C784),
                    onTap: () => Navigator.pop(ctx, _SelectionAction.summary),
                  ),
                  _SheetActionChip(
                    icon: Icons.edit_note_rounded,
                    label: '写笔记',
                    color: const Color(0xFF90CAF9),
                    onTap: () => Navigator.pop(ctx, _SelectionAction.note),
                  ),
                  if (Platform.isIOS)
                    _SheetActionChip(
                      icon: Icons.translate_rounded,
                      label: '系统翻译',
                      color: const Color(0xFF7DD3FC),
                      onTap: () =>
                          Navigator.pop(ctx, _SelectionAction.systemTranslate),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;

    if (action == _SelectionAction.systemTranslate) {
      await _eval(
        'try { window.getSelection && window.getSelection().removeAllRanges(); } catch (e) {}',
      );
      if (!mounted) return;
      final opened = await AppDevice.systemTranslate(text);
      if (!mounted) return;
      if (!opened) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('系统翻译需要 iOS 17.4 及以上版本')));
      }
      return;
    }

    var note = '';
    if (action == _SelectionAction.note) {
      note = await _askForNote(title: '写笔记');
      if (!mounted) return;
      if (note.trim().isEmpty) return;
    }
    final type = switch (action) {
      _SelectionAction.highlight => NovelAnnotationType.highlight,
      _SelectionAction.underline => NovelAnnotationType.underline,
      _SelectionAction.summary => NovelAnnotationType.summary,
      _SelectionAction.note => NovelAnnotationType.note,
      _SelectionAction.systemTranslate => throw StateError(
        'systemTranslate handled above',
      ),
    };
    final now = DateTime.now();
    final annotation = NovelAnnotation(
      id: '${widget.book.id}_${now.microsecondsSinceEpoch}',
      bookId: widget.book.id,
      bookTitle: widget.book.title,
      pid: pid,
      start: start,
      end: end,
      quote: text,
      note: note,
      type: type,
      createdAt: now,
    );
    await ref.read(novelAnnotationsProvider.notifier).add(annotation);
    await _pushAnnotations();
    await _eval(
      'try { window.getSelection && window.getSelection().removeAllRanges(); } catch (e) {}',
    );
  }

  Future<String> _askForNote({
    String title = '写笔记',
    String initial = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) {
        void closeAndSave() => Navigator.of(ctx).pop(controller.text.trim());
        return AlertDialog(
          backgroundColor: const Color(0xFF121821),
          titlePadding: const EdgeInsets.fromLTRB(24, 18, 12, 0),
          title: Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(color: Colors.white)),
              ),
              IconButton(
                tooltip: '关闭并保存',
                onPressed: closeAndSave,
                icon: const Icon(Icons.close_rounded, color: Colors.white70),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                maxLines: 5,
                minLines: 3,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: '写下这一段的笔记、摘要或想法…',
                  hintStyle: TextStyle(color: Colors.white38),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '关闭窗口时自动保存',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        );
      },
    );
    final draft = controller.text.trim();
    controller.dispose();
    return result ?? draft;
  }

  Future<void> _openAnnotationById(String id) async {
    final annotations = ref.read(novelAnnotationsProvider);
    final found = annotations.where((a) => a.id == id).toList();
    if (found.isEmpty || !mounted) return;
    final ann = found.first;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF121821),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${ann.type.label} · ${_formatTime(ann.createdAt)}',
                style: const TextStyle(
                  color: Color(0xFFFFD54F),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                ann.quote.trim(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.6,
                ),
              ),
              if (ann.note.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    ann.note,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'edit'),
                      icon: const Icon(Icons.edit_note_rounded),
                      label: const Text('编辑笔记'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFB71C1C),
                      ),
                      onPressed: () => Navigator.pop(ctx, 'delete'),
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('删除'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'delete') {
      await ref.read(novelAnnotationsProvider.notifier).remove(ann.id);
      await _pushAnnotations();
    } else if (action == 'edit') {
      final note = await _askForNote(title: '编辑笔记', initial: ann.note);
      if (!mounted) return;
      if (note == ann.note) return;
      await ref
          .read(novelAnnotationsProvider.notifier)
          .update(
            ann.copyWith(
              note: note,
              type: ann.type == NovelAnnotationType.highlight && note.isNotEmpty
                  ? NovelAnnotationType.note
                  : ann.type,
            ),
          );
      await _pushAnnotations();
    }
  }

  String _formatTime(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _openSettingsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF121821),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const _ReaderSettingsSheet(),
    );
    await _pushSettings();
    await _pushTranslation();
  }

  Future<void> _openNotebookSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF121821),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _NotebookSheet(book: widget.book),
    );
  }

  Future<void> _toggleFavorite() async {
    final books = ref.read(novelBooksProvider);
    final index = books.indexWhere((b) => b.id == widget.book.id);
    final current = index >= 0 ? books[index].favorite : widget.book.favorite;
    await ref
        .read(novelBooksProvider.notifier)
        .setFavorite(widget.book.id, !current);
  }

  Future<void> _toggleTranslation() async {
    if (_showTranslationBusy) return;
    setState(() => _showTranslationBusy = true);
    final notifier = ref.read(novelReaderSettingsProvider.notifier);
    final s = ref.read(novelReaderSettingsProvider);
    await notifier.update(
      s.copyWith(translationEnabled: !s.translationEnabled),
    );
    await _pushTranslation();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (mounted) setState(() => _showTranslationBusy = false);
  }

  Future<void> _openChapterSheet() async {
    if (_chapters.isEmpty) {
      await _eval('window.readerEmitChapters && window.readerEmitChapters();');
      await Future<void>.delayed(const Duration(milliseconds: 140));
    }
    if (!mounted) return;
    if (_chapters.isEmpty) {
      try {
        final raw = await _controller?.evaluateJavascript(
          source:
              'window.readerGetChapters ? window.readerGetChapters() : "[]"',
        );
        if (raw is String && raw.trim().isNotEmpty) {
          final parsed = _parseChapters(jsonDecode(raw));
          if (parsed.isNotEmpty && mounted) {
            setState(() => _chapters = parsed);
          }
        }
      } catch (_) {}
    }
    if (!mounted) return;
    if (_chapters.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这本书没有识别到可跳转的目录')));
      return;
    }
    final selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF121821),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) =>
          _ChapterListSheet(chapters: _chapters, currentIndex: _currentChapter),
    );
    if (selected == null || !mounted) return;
    await _eval(
      'window.readerScrollToChapter && window.readerScrollToChapter($selected);',
    );
  }

  List<_ReaderChapter> _parseChapters(dynamic raw) {
    final result = <_ReaderChapter>[];
    if (raw is! List) return result;
    for (final item in raw) {
      final map = _asMap(item);
      final index = (map['index'] as num?)?.toInt() ?? (result.length + 1);
      final title = (map['title'] ?? '').toString().trim();
      result.add(
        _ReaderChapter(
          index: index,
          title: title.isEmpty ? '第 $index 章' : title,
        ),
      );
    }
    return result;
  }

  void _seekProgress(double value) {
    final p = value.clamp(0.0, 1.0);
    setState(() => _progress = p);
    unawaited(
      _eval(
        'window.readerScrollToProgress && window.readerScrollToProgress($p);',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<List<NovelAnnotation>>(novelAnnotationsProvider, (_, __) {
      if (_webReady) unawaited(_pushAnnotations());
    });
    ref.listen<NovelReaderSettings>(novelReaderSettingsProvider, (prev, next) {
      if (!_webReady) return;
      unawaited(_pushSettings());
      if (prev?.translationEnabled != next.translationEnabled) {
        unawaited(_pushTranslation());
      }
    });
    final books = ref.watch(novelBooksProvider);
    final book = books.firstWhere(
      (b) => b.id == widget.book.id,
      orElse: () => widget.book,
    );
    final settings = ref.watch(novelReaderSettingsProvider);
    final bg = _parseHex(settings.backgroundColor) ?? const Color(0xFFCCE8CF);
    final fg = _parseHex(settings.textColor) ?? const Color(0xFF203126);
    final readerVisible = !_preparing && _error == null && _htmlPath != null;
    final insets = _readerInsets();
    final safeRight = insets.right;
    final safeBottom = insets.bottom;
    final useTopStatus = insets.useTopStatus;
    final statusBandHeight = insets.bandHeight;
    final contentTopInset = insets.contentTop;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // WebView 全屏铺底，阅读正文与悬浮图通过 CSS 安全区变量避开刘海/灵动岛。
          Positioned.fill(child: _buildReaderBody()),
          if (readerVisible && useTopStatus)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: statusBandHeight,
              child: ColoredBox(color: bg),
            ),
          // 右缘常驻进度条：平时为细竖条，点按展开后拖动定位。
          if (readerVisible)
            Positioned(
              top: contentTopInset,
              right: safeRight,
              bottom: 0,
              child: Padding(
                padding: EdgeInsets.only(
                  top: 18,
                  bottom:
                      safeBottom +
                      (useTopStatus ? 12 : _statusStripHeight + 10),
                ),
                child: _ReaderEdgeProgress(
                  key: const ValueKey('novel-edge-progress'),
                  progress: _progress,
                  foreground: fg,
                  background: bg,
                  onChanged: _seekProgress,
                ),
              ),
            ),
          // 移动端顶部状态行：灵动岛左侧为页数，右侧为电量与时间。
          if (readerVisible && useTopStatus)
            _buildTopStatusBar(fg, statusBandHeight, insets.left, safeRight),
          // 桌面端保留底部常驻横条：电量、页数、阅读百分比。
          if (readerVisible && !useTopStatus)
            _buildStatusStrip(bg, fg, safeBottom),
          Positioned(
            left: 0,
            right: 0,
            top: contentTopInset,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedSlide(
                offset: _chromeVisible ? Offset.zero : const Offset(0, -1.2),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: _buildTopBar(book),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: readerVisible
                ? safeBottom + (useTopStatus ? 8 : _statusStripHeight + 8)
                : 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedSlide(
                offset: _chromeVisible ? Offset.zero : const Offset(0, 1.2),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: SafeArea(
                    top: false,
                    bottom: !readerVisible,
                    child: _buildBottomBar(book, settings),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopStatusBar(
    Color fg,
    double height,
    double safeLeft,
    double safeRight,
  ) {
    final subtle = fg.withValues(alpha: 0.78);
    final battery = _battery;
    final numbersStyle = TextStyle(
      color: subtle,
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    final hour = _clockNow.hour.toString().padLeft(2, '0');
    final minute = _clockNow.minute.toString().padLeft(2, '0');
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      height: height,
      child: IgnorePointer(
        child: Padding(
          padding: EdgeInsets.only(left: safeLeft + 14, right: safeRight + 14),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '第 $_currentPage / $_totalPages 页',
                  maxLines: 1,
                  style: numbersStyle,
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (battery != null) ...[
                      _ReaderBatteryBadge(battery: battery, color: subtle),
                      const SizedBox(width: 6),
                    ],
                    Text('$hour:$minute', maxLines: 1, style: numbersStyle),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusStrip(Color bg, Color fg, double safeBottom) {
    final percent = (_progress.clamp(0.0, 1.0) * 100).round();
    final subtle = fg.withValues(alpha: 0.74);
    final battery = _battery;
    final numbersStyle = TextStyle(
      color: subtle,
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        decoration: BoxDecoration(
          color: bg.withValues(alpha: 0.92),
          border: Border(
            top: BorderSide(color: fg.withValues(alpha: 0.10), width: 0.6),
          ),
        ),
        padding: EdgeInsets.only(bottom: safeBottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 2,
              child: LayoutBuilder(
                builder: (context, constraints) => Stack(
                  children: [
                    Positioned.fill(
                      child: ColoredBox(color: fg.withValues(alpha: 0.06)),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width:
                          constraints.maxWidth *
                          _progress.clamp(0.0, 1.0).toDouble(),
                      child: ColoredBox(color: fg.withValues(alpha: 0.36)),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: 26,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (battery != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _ReaderBatteryBadge(
                          battery: battery,
                          color: subtle,
                        ),
                      ),
                    Align(
                      alignment: Alignment.center,
                      child: Text(
                        '第 $_currentPage / $_totalPages 页',
                        style: numbersStyle,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text('$percent%', style: numbersStyle),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReaderBody() {
    if (_preparing) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 30,
              height: 30,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(height: 14),
            Text(
              '正在打开《${widget.book.title}》…',
              style: const TextStyle(color: Colors.black54, fontSize: 13),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 40,
                  color: Colors.redAccent,
                ),
                const SizedBox(height: 12),
                const Text(
                  '无法打开这本 EPUB',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12.5, color: Colors.black54),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('返回'),
                    ),
                    FilledButton.icon(
                      onPressed: _prepare,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重试'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    final htmlPath = _htmlPath!;
    final cacheDir = File(htmlPath).parent.path;
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(Uri.file(htmlPath).toString())),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        allowFileAccess: true,
        allowFileAccessFromFileURLs: true,
        allowUniversalAccessFromFileURLs: true,
        allowingReadAccessTo: WebUri(Uri.directory(cacheDir).toString()),
        supportZoom: false,
        verticalScrollBarEnabled: false,
        horizontalScrollBarEnabled: false,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
        _registerHandlers(controller);
      },
      onLoadStop: (controller, url) async {
        _controller = controller;
        await _onPageLoaded();
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame ?? true) {
          if (mounted) {
            setState(() => _error = '阅读页面加载失败，请点击重试');
          }
        }
      },
    );
  }

  Widget _buildTopBar(NovelBook book) {
    final fav = book.favorite;
    final translating = ref
        .watch(novelReaderSettingsProvider)
        .translationEnabled;
    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
              ),
              child: Row(
                children: [
                  _ReaderTopButton(
                    icon: Icons.close_rounded,
                    tooltip: '关闭',
                    onTap: _closeReader,
                    highlight: false,
                  ),
                  _ReaderTopButton(
                    icon: Icons.settings_rounded,
                    tooltip: '阅读设置',
                    onTap: _openSettingsSheet,
                  ),
                  _ReaderTopButton(
                    icon: Icons.menu_book_rounded,
                    tooltip: '笔记本',
                    onTap: _openNotebookSheet,
                  ),
                  Expanded(
                    child: Text(
                      book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  _ReaderTopButton(
                    icon: fav
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    tooltip: '收藏到我的喜欢',
                    onTap: _toggleFavorite,
                    highlight: fav,
                    highlightColor: const Color(0xFFFF5C7A),
                  ),
                  _ReaderTopButton(
                    icon: Icons.translate_rounded,
                    tooltip: '自动翻译',
                    onTap: _toggleTranslation,
                    highlight: translating,
                    busy: _showTranslationBusy,
                    highlightColor: const Color(0xFF7CFFB2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(NovelBook book, NovelReaderSettings settings) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.42),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        settings.translationEnabled
                            ? '自动翻译已开启（只翻译外文行，跳过中文行）'
                            : '点击正文可隐藏 / 显示上下界面',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: settings.translationEnabled
                              ? const Color(0xFF7CFFB2)
                              : Colors.white54,
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Material(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _openChapterSheet,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(
                            Icons.format_list_bulleted_rounded,
                            size: 18,
                            color: Colors.white,
                          ),
                          SizedBox(width: 6),
                          Text(
                            '目录',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReaderChapter {
  const _ReaderChapter({required this.index, required this.title});

  final int index;
  final String title;
}

class _ChapterListSheet extends StatefulWidget {
  const _ChapterListSheet({required this.chapters, required this.currentIndex});

  final List<_ReaderChapter> chapters;
  final int currentIndex;

  @override
  State<_ChapterListSheet> createState() => _ChapterListSheetState();
}

class _ChapterListSheetState extends State<_ChapterListSheet> {
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    final currentPos = widget.chapters.indexWhere(
      (c) => c.index == widget.currentIndex,
    );
    final initialOffset = currentPos > 1 ? (currentPos - 1) * 54.0 : 0.0;
    _scrollController = ScrollController(initialScrollOffset: initialOffset);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = const Color(0xFF7CFFB2);
    final screenHeight = MediaQuery.sizeOf(context).height;
    return SizedBox(
      height: screenHeight * 0.72,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
            child: Row(
              children: [
                const Icon(
                  Icons.format_list_bulleted_rounded,
                  color: Color(0xFFB9C6FF),
                  size: 20,
                ),
                const SizedBox(width: 8),
                const Text(
                  '目录',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '共 ${widget.chapters.length} 章',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.6,
            color: Colors.white.withValues(alpha: 0.10),
          ),
          Expanded(
            child: ListView.separated(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemCount: widget.chapters.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                thickness: 0.5,
                color: Colors.white.withValues(alpha: 0.06),
              ),
              itemBuilder: (context, index) {
                final chapter = widget.chapters[index];
                final current = chapter.index == widget.currentIndex;
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => Navigator.of(context).pop(chapter.index),
                    child: Container(
                      color: current
                          ? accent.withValues(alpha: 0.08)
                          : Colors.transparent,
                      padding: const EdgeInsets.fromLTRB(18, 12, 16, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 34,
                            child: Text(
                              '${chapter.index}',
                              style: TextStyle(
                                color: current ? accent : Colors.white38,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              chapter.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: current ? accent : Colors.white,
                                fontSize: 13.5,
                                height: 1.35,
                                fontWeight: current
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          if (current) ...[
                            const SizedBox(width: 8),
                            Icon(
                              Icons.play_arrow_rounded,
                              color: accent,
                              size: 17,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 底部状态条左侧的电量标识。
class _ReaderBatteryBadge extends StatelessWidget {
  const _ReaderBatteryBadge({required this.battery, required this.color});

  final ({int level, bool charging}) battery;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const levels = [
      Icons.battery_0_bar_rounded,
      Icons.battery_1_bar_rounded,
      Icons.battery_2_bar_rounded,
      Icons.battery_3_bar_rounded,
      Icons.battery_4_bar_rounded,
      Icons.battery_5_bar_rounded,
      Icons.battery_6_bar_rounded,
      Icons.battery_full_rounded,
    ];
    final level = battery.level.clamp(0, 100);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          battery.charging
              ? Icons.battery_charging_full_rounded
              : levels[(level * 7 / 100).round()],
          size: 15,
          color: color,
        ),
        const SizedBox(width: 2),
        Text(
          '$level%',
          style: TextStyle(
            color: color,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

enum _SelectionAction { highlight, underline, summary, note, systemTranslate }

class _ReaderTopButton extends StatelessWidget {
  const _ReaderTopButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.highlight = false,
    this.highlightColor = const Color(0xFFFFD54F),
    this.busy = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool highlight;
  final Color highlightColor;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: busy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    icon,
                    size: 21,
                    color: highlight ? highlightColor : Colors.white,
                  ),
          ),
        ),
      ),
    );
  }
}

class _SheetActionChip extends StatelessWidget {
  const _SheetActionChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 常驻阅读屏右缘的竖向进度条。
///
/// 平时是靠近屏幕边缘的细竖条，只展示当前阅读位置；
/// 点按后展开成更宽的“完全体”胶囊形态，方便上下拖动定位，
/// 停止操作几秒后自动收回，不遮挡正文阅读。
class _ReaderEdgeProgress extends StatefulWidget {
  const _ReaderEdgeProgress({
    super.key,
    required this.progress,
    required this.foreground,
    required this.background,
    required this.onChanged,
  });

  final double progress;
  final Color foreground;
  final Color background;
  final ValueChanged<double> onChanged;

  @override
  State<_ReaderEdgeProgress> createState() => _ReaderEdgeProgressState();
}

class _ReaderEdgeProgressState extends State<_ReaderEdgeProgress> {
  static const double _collapsedWidth = 24;
  static const double _expandedWidth = 50;
  static const double _verticalInset = 12;

  bool _expanded = false;
  bool _dragging = false;
  double? _dragProgress;
  Timer? _collapseTimer;

  double get _shownProgress {
    final base = _dragging && _dragProgress != null
        ? _dragProgress!
        : widget.progress;
    return base.clamp(0.0, 1.0).toDouble();
  }

  @override
  void dispose() {
    _collapseTimer?.cancel();
    super.dispose();
  }

  void _scheduleCollapse([Duration delay = const Duration(seconds: 3)]) {
    _collapseTimer?.cancel();
    _collapseTimer = Timer(delay, () {
      if (!mounted || _dragging) return;
      setState(() {
        _expanded = false;
        _dragProgress = null;
      });
    });
  }

  void _expand() {
    if (_expanded) return;
    setState(() => _expanded = true);
    _scheduleCollapse(const Duration(seconds: 5));
  }

  void _seek(Offset local, double height) {
    final usable = height - _verticalInset * 2;
    if (usable <= 0) return;
    final ratio = ((local.dy - _verticalInset) / usable).clamp(0.0, 1.0);
    setState(() => _dragProgress = ratio);
    widget.onChanged(ratio);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '阅读进度',
      value: '${(_shownProgress * 100).round()}%',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final height = constraints.maxHeight;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              _collapseTimer?.cancel();
              if (!_expanded) {
                _expand();
                return;
              }
              _seek(details.localPosition, height);
              _scheduleCollapse(const Duration(milliseconds: 1400));
            },
            onVerticalDragStart: (details) {
              _collapseTimer?.cancel();
              if (!_expanded) setState(() => _expanded = true);
              setState(() => _dragging = true);
              _seek(details.localPosition, height);
            },
            onVerticalDragUpdate: (details) {
              _seek(details.localPosition, height);
            },
            onVerticalDragEnd: (_) {
              setState(() {
                _dragging = false;
                _dragProgress = null;
              });
              _scheduleCollapse(const Duration(milliseconds: 2200));
            },
            onVerticalDragCancel: () {
              setState(() {
                _dragging = false;
                _dragProgress = null;
              });
              _scheduleCollapse(const Duration(milliseconds: 1600));
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: _expanded ? _expandedWidth : _collapsedWidth,
              child: CustomPaint(
                painter: _EdgeProgressPainter(
                  progress: _shownProgress,
                  foreground: widget.foreground,
                  background: widget.background,
                  expanded: _expanded,
                  dragging: _dragging,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EdgeProgressPainter extends CustomPainter {
  _EdgeProgressPainter({
    required this.progress,
    required this.foreground,
    required this.background,
    required this.expanded,
    required this.dragging,
  });

  final double progress;
  final Color foreground;
  final Color background;
  final bool expanded;
  final bool dragging;

  static const double _inset = 12;

  @override
  void paint(Canvas canvas, Size size) {
    final fg = foreground;
    final value = progress.clamp(0.0, 1.0).toDouble();
    final cx = size.width / 2;
    final top = _inset;
    final bottom = size.height - _inset;
    if (bottom <= top) return;

    if (expanded) {
      final pillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(4, 0, size.width - 8, size.height),
        const Radius.circular(22),
      );
      canvas.drawRRect(
        pillRect.shift(const Offset(-1, 0)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.14)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      final pillColor = Color.alphaBlend(
        fg.withValues(alpha: 0.06),
        background.withValues(alpha: 0.94),
      );
      canvas.drawRRect(pillRect, Paint()..color = pillColor);
      canvas.drawRRect(
        pillRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = fg.withValues(alpha: 0.16),
      );

      // 展开时显示少量刻度，方便定位长书中的大致位置。
      final tickPaint = Paint()
        ..color = fg.withValues(alpha: 0.17)
        ..strokeWidth = 1;
      for (var i = 0; i <= 10; i++) {
        final y = top + (bottom - top) * (i / 10);
        final half = i % 5 == 0 ? 7.0 : 4.5;
        canvas.drawLine(Offset(cx - half, y), Offset(cx + half, y), tickPaint);
      }
    }

    final trackWidth = expanded ? 8.0 : 3.6;
    final radius = trackWidth / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(cx - radius, top, cx + radius, bottom),
        Radius.circular(radius),
      ),
      Paint()..color = fg.withValues(alpha: expanded ? 0.16 : 0.18),
    );

    final thumbY = top + (bottom - top) * value;
    if (thumbY > top + 0.5) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(cx - radius, top, cx + radius, thumbY),
          Radius.circular(radius),
        ),
        Paint()..color = fg.withValues(alpha: expanded ? 0.86 : 0.74),
      );
    }

    final thumbRadius = expanded ? (dragging ? 8.5 : 7.5) : 4.2;
    if (expanded) {
      canvas.drawCircle(
        Offset(cx, thumbY),
        thumbRadius + 4,
        Paint()..color = fg.withValues(alpha: dragging ? 0.20 : 0.12),
      );
      canvas.drawCircle(
        Offset(cx, thumbY),
        thumbRadius + 2,
        Paint()..color = background.withValues(alpha: 0.95),
      );
    }
    canvas.drawCircle(
      Offset(cx, thumbY),
      thumbRadius,
      Paint()..color = fg.withValues(alpha: expanded ? 0.95 : 0.84),
    );
    if (expanded) {
      canvas.drawCircle(
        Offset(cx, thumbY),
        thumbRadius * 0.34,
        Paint()..color = background.withValues(alpha: 0.92),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EdgeProgressPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.foreground != foreground ||
      oldDelegate.background != background ||
      oldDelegate.expanded != expanded ||
      oldDelegate.dragging != dragging;
}

class _ReaderSettingsSheet extends ConsumerStatefulWidget {
  const _ReaderSettingsSheet();

  @override
  ConsumerState<_ReaderSettingsSheet> createState() =>
      _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends ConsumerState<_ReaderSettingsSheet> {
  late final TextEditingController _colorController;
  late final TextEditingController _translationColorController;
  String _translationSource = TranslationSource.defaultSource.value;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(novelReaderSettingsProvider);
    _colorController = TextEditingController(text: settings.backgroundColor);
    _translationColorController = TextEditingController(
      text: settings.translationColor,
    );
    _loadTranslationSource();
  }

  @override
  void dispose() {
    _colorController.dispose();
    _translationColorController.dispose();
    super.dispose();
  }

  Future<void> _loadTranslationSource() async {
    final prefs = await SharedPreferences.getInstance();
    final source = TranslationSource.fromEpubValue(
      prefs.getString('translation_source'),
    ).value;
    if (mounted) setState(() => _translationSource = source);
  }

  Future<void> _setTranslationSource(String source) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('translation_source', source);
    if (mounted) setState(() => _translationSource = source);
  }

  void _applyPreset(Color bg, Color fg) {
    final hex = _toHex(bg);
    _colorController.text = hex;
    ref
        .read(novelReaderSettingsProvider.notifier)
        .update(
          ref
              .read(novelReaderSettingsProvider)
              .copyWith(backgroundColor: hex, textColor: _toHex(fg)),
        );
  }

  void _applyCustomHex(String text) {
    final color = _parseHex(text.trim());
    if (color == null) return;
    final luminance = color.computeLuminance();
    final fg = luminance < 0.45
        ? const Color(0xFFEDEDED)
        : const Color(0xFF1F261F);
    ref
        .read(novelReaderSettingsProvider.notifier)
        .update(
          ref
              .read(novelReaderSettingsProvider)
              .copyWith(
                backgroundColor: text.trim().toUpperCase(),
                textColor: _toHex(fg),
              ),
        );
  }

  void _setTranslationColor(String hex) {
    final color = _parseHex(hex);
    if (color == null) return;
    final normalized = _toHex(color);
    _translationColorController.text = normalized;
    ref
        .read(novelReaderSettingsProvider.notifier)
        .update(
          ref
              .read(novelReaderSettingsProvider)
              .copyWith(translationColor: normalized),
        );
  }

  void _applyCustomTranslationHex(String text) {
    _setTranslationColor(text.trim());
  }

  void _setTranslationFont(String key) {
    if (!NovelTranslationFonts.labels.containsKey(key)) return;
    ref
        .read(novelReaderSettingsProvider.notifier)
        .update(
          ref.read(novelReaderSettingsProvider).copyWith(translationFont: key),
        );
  }

  String _toHex(Color color) {
    final r = (color.r * 255).round();
    final g = (color.g * 255).round();
    final b = (color.b * 255).round();
    return '#${r.toRadixString(16).padLeft(2, '0')}${g.toRadixString(16).padLeft(2, '0')}${b.toRadixString(16).padLeft(2, '0')}'
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(novelReaderSettingsProvider);
    final notifier = ref.read(novelReaderSettingsProvider.notifier);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          16,
          18,
          18 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    '阅读设置',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '自动翻译接口',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          '优先翻译当前屏幕及上下临近段落，滚动时自动续译；支持 Readest 免费接口（Google / Azure Bing / Yandex）。Yandex 更贴近日语原文语序，选中时会严格使用 Yandex，不再自动替换为其他引擎。',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: 11.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  DropdownButton<String>(
                    value: _translationSource,
                    dropdownColor: const Color(0xFF1A2330),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    items: [
                      for (final s in TranslationSource.epubSources)
                        DropdownMenuItem(
                          value: s.value,
                          child: Text(s.displayName),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) _setTranslationSource(v);
                    },
                  ),
                ],
              ),
              const Divider(color: Colors.white12, height: 26),
              const Text(
                '全局背景颜色',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _ColorPreset(
                    label: '护眼绿',
                    color: const Color(0xFFCCE8CF),
                    selected:
                        settings.backgroundColor.toUpperCase() == '#CCE8CF',
                    onTap: () => _applyPreset(
                      const Color(0xFFCCE8CF),
                      const Color(0xFF203126),
                    ),
                  ),
                  _ColorPreset(
                    label: '浅绿',
                    color: const Color(0xFFDDEBD8),
                    selected:
                        settings.backgroundColor.toUpperCase() == '#DDEBD8',
                    onTap: () => _applyPreset(
                      const Color(0xFFDDEBD8),
                      const Color(0xFF203126),
                    ),
                  ),
                  _ColorPreset(
                    label: '羊皮纸',
                    color: const Color(0xFFF3EAD3),
                    selected:
                        settings.backgroundColor.toUpperCase() == '#F3EAD3',
                    onTap: () => _applyPreset(
                      const Color(0xFFF3EAD3),
                      const Color(0xFF3A3020),
                    ),
                  ),
                  _ColorPreset(
                    label: '纯白',
                    color: const Color(0xFFFFFFFF),
                    selected:
                        settings.backgroundColor.toUpperCase() == '#FFFFFF',
                    onTap: () => _applyPreset(
                      const Color(0xFFFFFFFF),
                      const Color(0xFF222222),
                    ),
                  ),
                  _ColorPreset(
                    label: '夜间',
                    color: const Color(0xFF1C1F1B),
                    selected:
                        settings.backgroundColor.toUpperCase() == '#1C1F1B',
                    onTap: () => _applyPreset(
                      const Color(0xFF1C1F1B),
                      const Color(0xFFE6E6E6),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _colorController,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: '自定义背景色（#RRGGBB）',
                        labelStyle: TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: _applyCustomHex,
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: () => _applyCustomHex(_colorController.text),
                    child: const Text('应用'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                '字号  ${settings.fontSize.toStringAsFixed(0)}',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              Slider(
                value: settings.fontSize.clamp(14, 30),
                min: 14,
                max: 30,
                divisions: 16,
                onChanged: (v) =>
                    notifier.update(settings.copyWith(fontSize: v)),
              ),
              Text(
                '行距  ${settings.lineHeight.toStringAsFixed(2)}',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              Slider(
                value: settings.lineHeight.clamp(1.35, 2.4),
                min: 1.35,
                max: 2.4,
                divisions: 21,
                onChanged: (v) =>
                    notifier.update(settings.copyWith(lineHeight: v)),
              ),
              const Divider(color: Colors.white12, height: 26),
              const Text(
                '译文样式（译文显示在原文下一行）',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '译文颜色',
                style: TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in const [
                    ('#2B6CB0', '蓝'),
                    ('#2E7D32', '绿'),
                    ('#7C3AED', '紫'),
                    ('#B45309', '棕'),
                    ('#C2413B', '红'),
                    ('#374151', '灰'),
                  ])
                    _TranslationColorChip(
                      label: item.$2,
                      color: item.$1,
                      selected:
                          settings.translationColor.toUpperCase() ==
                          item.$1.toUpperCase(),
                      onTap: () => _setTranslationColor(item.$1),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _translationColorController,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: '自定义译文颜色（#RRGGBB）',
                        labelStyle: TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: _applyCustomTranslationHex,
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: () => _applyCustomTranslationHex(
                      _translationColorController.text,
                    ),
                    child: const Text('应用'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                '译文字体',
                style: TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in NovelTranslationFonts.labels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: settings.translationFont == entry.key,
                      selectedColor: const Color(0xFF7CFFB2),
                      backgroundColor: Colors.white10,
                      side: const BorderSide(color: Colors.white24),
                      labelStyle: TextStyle(
                        color: settings.translationFont == entry.key
                            ? const Color(0xFF0B111C)
                            : Colors.white70,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) => _setTranslationFont(entry.key),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TranslationColorChip extends StatelessWidget {
  const _TranslationColorChip({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final parsed = _parseHex(color) ?? const Color(0xFF2B6CB0);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF24343C) : Colors.white10,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? const Color(0xFF7CFFB2) : Colors.white24,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: parsed,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white54, width: 1),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorPreset extends StatelessWidget {
  const _ColorPreset({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = color.computeLuminance() < 0.4;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        width: 78,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? const Color(0xFF7CFFB2) : Colors.white24,
            width: selected ? 2 : 1,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: dark ? Colors.white : const Color(0xFF203126),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _NotebookSheet extends ConsumerStatefulWidget {
  const _NotebookSheet({required this.book});
  final NovelBook book;

  @override
  ConsumerState<_NotebookSheet> createState() => _NotebookSheetState();
}

class _NotebookSheetState extends ConsumerState<_NotebookSheet> {
  late final TextEditingController _plotSummaryController;
  late final TextEditingController _reviewController;
  int _rating = 0;
  bool _reviewSynced = false;

  @override
  void initState() {
    super.initState();
    final review = ref.read(novelReviewsProvider)[widget.book.id];
    _reviewSynced = review != null;
    _plotSummaryController = TextEditingController(
      text: review?.plotSummary ?? '',
    );
    _reviewController = TextEditingController(text: review?.text ?? '');
    _rating = review?.rating ?? 0;
  }

  @override
  void dispose() {
    _plotSummaryController.dispose();
    _reviewController.dispose();
    super.dispose();
  }

  Future<void> _saveReview() async {
    final review = NovelReview(
      bookId: widget.book.id,
      bookTitle: widget.book.title,
      rating: _rating,
      text: _reviewController.text.trim(),
      plotSummary: _plotSummaryController.text.trim(),
      updatedAt: DateTime.now(),
    );
    await ref.read(novelReviewsProvider.notifier).save(review);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('书评与剧情总结已保存，并同步到「我的喜欢」')));
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(novelAnnotationsProvider);
    final annotations = all.where((a) => a.bookId == widget.book.id).toList();
    final review = ref.watch(novelReviewsProvider)[widget.book.id];
    if (!_reviewSynced && review != null) {
      _reviewSynced = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _plotSummaryController.text = review.plotSummary;
        _reviewController.text = review.text;
        setState(() => _rating = review.rating);
      });
    }
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            16,
            18,
            14 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    '笔记本',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '剧情总结',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _plotSummaryController,
                maxLines: 4,
                minLines: 2,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  height: 1.5,
                ),
                decoration: const InputDecoration(
                  hintText: '概括这本书的剧情走向、关键转折和结局…',
                  hintStyle: TextStyle(color: Colors.white38, fontSize: 12.5),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '我的点评',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      padding: const EdgeInsets.only(right: 2),
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      onPressed: () => setState(() => _rating = i),
                      icon: Icon(
                        i <= _rating
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        color: const Color(0xFFFFD54F),
                        size: 23,
                      ),
                    ),
                ],
              ),
              TextField(
                controller: _reviewController,
                maxLines: 4,
                minLines: 2,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  height: 1.5,
                ),
                decoration: const InputDecoration(
                  hintText: '写下这本书的评价、读后感和想法…',
                  hintStyle: TextStyle(color: Colors.white38, fontSize: 12.5),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _saveReview,
                  icon: const Icon(Icons.save_rounded, size: 17),
                  label: const Text('保存总结与点评'),
                ),
              ),
              const Divider(color: Colors.white12, height: 24),
              Expanded(
                child: annotations.isEmpty
                    ? const Center(
                        child: Text(
                          '还没有高亮、划线或笔记。\n在正文中选中文字即可添加。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white38,
                            fontSize: 12.5,
                            height: 1.6,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: annotations.length,
                        separatorBuilder: (_, __) =>
                            const Divider(color: Colors.white10, height: 18),
                        itemBuilder: (_, index) {
                          final ann = annotations[index];
                          final color = switch (ann.type) {
                            NovelAnnotationType.highlight => const Color(
                              0xFFFFD54F,
                            ),
                            NovelAnnotationType.underline => const Color(
                              0xFFFF6B6B,
                            ),
                            NovelAnnotationType.summary => const Color(
                              0xFF81C784,
                            ),
                            NovelAnnotationType.note => const Color(0xFF90CAF9),
                          };
                          return Column(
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
                                      color: color.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      ann.type.label,
                                      style: TextStyle(
                                        color: color,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const Spacer(),
                                  InkWell(
                                    onTap: () async {
                                      await ref
                                          .read(
                                            novelAnnotationsProvider.notifier,
                                          )
                                          .remove(ann.id);
                                    },
                                    child: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 17,
                                      color: Colors.white38,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                ann.quote.trim(),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  height: 1.55,
                                ),
                              ),
                              if (ann.note.trim().isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(
                                  ann.note,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
              ),
              const SizedBox(height: 6),
              const Text(
                '所有笔记、摘要、高亮、划线和书评都会同步到「我的喜欢」。',
                style: TextStyle(color: Colors.white38, fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color? _parseHex(String? raw) {
  if (raw == null) return null;
  var s = raw.trim();
  if (s.startsWith('#')) s = s.substring(1);
  if (s.length == 3) {
    s = '${s[0]}${s[0]}${s[1]}${s[1]}${s[2]}${s[2]}';
  }
  if (s.length != 6) return null;
  final value = int.tryParse(s, radix: 16);
  if (value == null) return null;
  return Color(0xFF000000 | value);
}

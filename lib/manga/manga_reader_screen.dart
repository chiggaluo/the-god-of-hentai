import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'eh_client.dart';
import 'manga_image_loader.dart';
import 'manga_models.dart';
import 'manga_settings_screen.dart';
import 'manga_store.dart';
import 'manga_widgets.dart';

class MangaReaderScreen extends StatefulWidget {
  const MangaReaderScreen({
    super.key,
    required this.gallery,
    required this.initialThumbs,
    required this.initialIndex,
    required this.loadedThumbPages,
    required this.totalThumbPages,
    required this.pageCount,
  });

  final MangaGallery gallery;
  final List<MangaThumb> initialThumbs;
  final int initialIndex;
  final int loadedThumbPages;
  final int totalThumbPages;
  final int pageCount;

  @override
  State<MangaReaderScreen> createState() => _MangaReaderScreenState();
}

class _MangaReaderScreenState extends State<MangaReaderScreen> {
  late PageController _pageController;
  final ScrollController _verticalController = ScrollController();
  final FocusNode _focus = FocusNode();
  late final List<MangaThumb> _thumbs;
  late int _loadedThumbPages;
  late final int _totalPages;
  late int _current;
  final Map<int, MangaImageInfo> _images = {};
  final Set<int> _loadingImages = {};
  final Map<int, String> _errors = {};
  final Map<int, GlobalKey> _verticalKeys = {};
  MangaSettingsSnapshot? _snap;
  bool _loadingMoreThumbs = false;
  bool _barsVisible = true;
  bool _isVertical = false;
  double _verticalStepEstimate = 640;
  DateTime _lastViewportUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  bool _readBool(String field, {bool fallback = false}) =>
      _snap?.boolOf('readSetting', field, fallback: fallback) ?? fallback;

  int _readInt(String field, {int fallback = 0}) =>
      _snap?.intOf('readSetting', field, fallback: fallback) ?? fallback;

  int get _readDirection => _readInt('readDirection', fallback: 0);

  bool get _verticalMode {
    final d = _readDirection;
    return d == 0 || d == 4 || d == 8;
  }

  bool get _reverseHorizontal {
    final d = _readDirection;
    return d == 5 || d == 6 || d == 7;
  }

  bool get _isDoublePage {
    final d = _readDirection;
    return d == 3 || d == 7;
  }

  bool get _doubleFirstAlone =>
      _readBool('displayFirstPageAlone', fallback: true);

  int get _horizontalPageCount {
    if (!_isDoublePage) return _totalPages;
    if (_totalPages <= 1) return 1;
    if (_doubleFirstAlone) return 1 + ((_totalPages - 1) / 2).ceil();
    return (_totalPages / 2).ceil();
  }

  int _firstImageOfPage(int page) {
    if (!_isDoublePage) return page;
    if (_doubleFirstAlone) return page == 0 ? 0 : page * 2 - 1;
    return page * 2;
  }

  int _pageOfImage(int imageIndex) {
    if (!_isDoublePage) return imageIndex;
    final i = imageIndex.clamp(0, _totalPages - 1);
    if (_doubleFirstAlone) return i == 0 ? 0 : (i + 1) ~/ 2;
    return i ~/ 2;
  }

  int? _maxImageBytes(MangaSettingsSnapshot? snap) {
    if (snap == null) return null;
    if (!snap.boolOf('readSetting', 'enableMaxImageKilobyte')) return null;
    final kb = snap
        .intOf('readSetting', 'maxImageKilobyte', fallback: 100)
        .clamp(10, 4096);
    return kb * 1024;
  }

  double _imageWidthFactor(MangaSettingsSnapshot? snap) {
    if (snap == null) return 1;
    final landscape =
        MediaQuery.maybeOf(context)?.orientation == Orientation.landscape;
    final orientationSpecific = snap.boolOf(
      'readSetting',
      'enableOrientationSpecificReadDirection',
    );
    final raw = orientationSpecific
        ? snap.doubleOf(
            'readSetting',
            landscape
                ? 'landscapeImageRegionWidthRatio'
                : 'portraitImageRegionWidthRatio',
            fallback: 100,
          )
        : snap.doubleOf('readSetting', 'imageRegionWidthRatio', fallback: 100);
    return (raw / 100).clamp(0.3, 1.0).toDouble();
  }

  @override
  void initState() {
    super.initState();
    _thumbs = List<MangaThumb>.from(widget.initialThumbs);
    _loadedThumbPages = widget.loadedThumbPages;
    _totalPages = widget.pageCount > 0
        ? widget.pageCount
        : (widget.initialThumbs.isEmpty ? 1 : widget.initialThumbs.length);
    _current = widget.initialIndex.clamp(0, _totalPages - 1);
    _snap = JhentaiStore.instance.cachedSnapshot;
    _pageController = PageController(initialPage: _pageOfImage(_current));
    final immersive = _readBool('enableImmersiveMode', fallback: true);
    _barsVisible = !immersive;
    _isVertical = _verticalMode;
    _verticalController.addListener(_onVerticalScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      _ensureImage(_current);
      JhentaiStore.instance.saveReadIndex(widget.gallery.gid, _current);
      if (_verticalMode && _current > 0) {
        _jumpVerticalImmediate(_current);
      }
      _applySystemUiForBars();
      _reloadSnapshotQuietly();
    });
  }

  Future<void> _reloadSnapshotQuietly() async {
    try {
      final snap = await JhentaiStore.instance.loadSnapshot();
      if (!mounted) return;
      final before = _isVertical;
      setState(() {
        _snap = snap;
        _isVertical = _verticalMode;
      });
      if (before != _isVertical) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_isVertical) {
            _jumpVerticalImmediate(_current);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _updateCurrentFromViewport();
            });
          } else if (_pageController.hasClients) {
            _pageController.jumpToPage(_pageOfImage(_current));
          }
        });
      }
    } catch (_) {}
  }

  void _applySystemUiForBars() {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        _barsVisible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
  }

  @override
  void dispose() {
    JhentaiStore.instance.saveReadIndex(widget.gallery.gid, _current);
    _verticalController.removeListener(_onVerticalScroll);
    _pageController.dispose();
    _verticalController.dispose();
    _focus.dispose();
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  Future<void> _ensureThumbsFor(int index) async {
    if (index < _thumbs.length ||
        _loadingMoreThumbs ||
        _loadedThumbPages >= widget.totalThumbPages) {
      return;
    }
    _loadingMoreThumbs = true;
    try {
      while (_thumbs.length <= index &&
          _loadedThumbPages < widget.totalThumbPages) {
        final nextPage = _loadedThumbPages;
        final detail = await EhClient.instance.fetchDetail(
          widget.gallery,
          thumbPage: nextPage,
        );
        if (detail.thumbnails.isEmpty) break;
        _thumbs.addAll(detail.thumbnails);
        _loadedThumbPages++;
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errors[index] = e.toString());
      }
    } finally {
      _loadingMoreThumbs = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _ensureImage(
    int index, {
    bool force = false,
    bool prefetch = true,
  }) async {
    if (index < 0 || index >= _totalPages) return;
    if (!force &&
        (_images.containsKey(index) || _loadingImages.contains(index))) {
      return;
    }
    if (index >= _thumbs.length) {
      await _ensureThumbsFor(index);
      if (!mounted) return;
      if (index >= _thumbs.length) return;
    }
    _loadingImages.add(index);
    _errors.remove(index);
    if (mounted) setState(() {});
    try {
      final info = await EhClient.instance.fetchImagePage(_thumbs[index].href);
      if (!mounted) return;
      setState(() {
        _images[index] = info;
        _loadingImages.remove(index);
      });
      // 拿到图片地址后立刻预热图片字节，避免翻到该页时才开始下载。
      final headers = JhentaiStore.instance.cachedSnapshot?.imageHeadersForUrl(
        info.url,
      );
      unawaited(
        MangaImageLoader.instance
            .load(info.url, headers: headers, force: force)
            .then<void>((_) {}, onError: (_) {}),
      );
      // 预取后面几页（遵循阅读设置里的预加载距离，限制一次性请求量）。
      // 预取调用自身不再继续链式预取，否则会递归把整本画廊的图片页
      // 在几秒内全部请求一遍，触发 ExHentai 的 excessive pageloads 封禁。
      if (prefetch) {
        final ahead = _readInt('preloadDistance', fallback: 3).clamp(1, 2);
        for (var delta = 1; delta <= ahead; delta++) {
          unawaited(_ensureImage(index + delta, prefetch: false));
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errors[index] = e.toString();
        _loadingImages.remove(index);
      });
    }
  }

  void _retryImagePage(int index) {
    setState(() {
      _errors.remove(index);
      _loadingImages.remove(index);
      _images.remove(index);
    });
    _ensureImage(index, force: true);
  }

  void _onPageChanged(int page) {
    final index = _firstImageOfPage(page).clamp(0, _totalPages - 1);
    setState(() => _current = index);
    JhentaiStore.instance.saveReadIndex(widget.gallery.gid, index);
    _ensureImage(index);
    if (_isDoublePage && index + 1 < _totalPages) _ensureImage(index + 1);
    if (index >= _totalPages - 3) {
      _ensureThumbsFor(_thumbs.length + 5);
    }
  }

  void _onVerticalScroll() {
    if (!mounted || !_verticalMode) return;
    final now = DateTime.now();
    if (now.difference(_lastViewportUpdate).inMilliseconds < 70) return;
    _lastViewportUpdate = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _verticalMode) _updateCurrentFromViewport();
    });
  }

  void _updateCurrentFromViewport() {
    if (!mounted || !_isVertical) return;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final centerY = screenHeight / 2;
    int? bestIndex;
    double bestDistance = double.infinity;
    double? sampleHeight;
    for (final entry in _verticalKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final height = box.size.height;
      if (height > 80) sampleHeight = height;
      final itemCenter = top + height / 2;
      final dist = (itemCenter - centerY).abs();
      if (dist < bestDistance) {
        bestDistance = dist;
        bestIndex = entry.key;
      }
    }
    if (sampleHeight != null) {
      final space = _readInt('imageSpace', fallback: 10).toDouble();
      _verticalStepEstimate = (sampleHeight + space).clamp(
        120,
        screenHeight * 3,
      );
    }
    final idx = bestIndex;
    if (idx == null || idx == _current) return;
    if (idx < 0 || idx >= _totalPages) return;
    setState(() => _current = idx);
    JhentaiStore.instance.saveReadIndex(widget.gallery.gid, idx);
    _ensureImage(idx);
    if (idx >= _totalPages - 3) {
      _ensureThumbsFor(_thumbs.length + 5);
    }
  }

  void _jumpVerticalImmediate(int index) {
    if (!_verticalController.hasClients) return;
    final target = (index * _verticalStepEstimate).clamp(
      0.0,
      _verticalController.position.maxScrollExtent,
    );
    _verticalController.jumpTo(target);
  }

  void _jumpTo(int index) {
    final target = index.clamp(0, _totalPages - 1);
    if (target >= _thumbs.length) {
      unawaited(_ensureThumbsFor(target));
    }
    _ensureImage(target);
    if (_verticalMode) {
      setState(() => _current = target);
      JhentaiStore.instance.saveReadIndex(widget.gallery.gid, target);
      if (!_verticalController.hasClients) return;
      final max = _verticalController.position.maxScrollExtent;
      final offset = (target * _verticalStepEstimate).clamp(0.0, max);
      _verticalController
          .animateTo(
            offset,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (!mounted) return;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _updateCurrentFromViewport();
            });
          });
      return;
    }
    if (_pageController.hasClients) {
      final page = _pageOfImage(target);
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _toggleBars() {
    setState(() => _barsVisible = !_barsVisible);
    _applySystemUiForBars();
  }

  Future<void> _openReadSettings() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const MangaReadSettingsScreen()));
    if (!mounted) return;
    final wasVertical = _isVertical;
    MangaSettingsSnapshot? snap;
    try {
      snap = await JhentaiStore.instance.loadSnapshot(force: true);
      await EhClient.instance.refreshSettings();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      if (snap != null) _snap = snap;
      _isVertical = _verticalMode;
      _barsVisible = true;
    });
    _applySystemUiForBars();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_verticalMode) {
        _jumpVerticalImmediate(_current);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _updateCurrentFromViewport();
        });
      } else if (_pageController.hasClients) {
        _pageController.jumpToPage(_pageOfImage(_current));
      } else if (wasVertical) {
        // PageView 刚重建时控制器会在下一帧 attach。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pageController.hasClients) {
            _pageController.jumpToPage(_pageOfImage(_current));
          }
        });
      }
    });
  }

  Key _verticalKey(int index) =>
      _verticalKeys.putIfAbsent(index, GlobalKey.new);

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final forward =
        event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.pageDown ||
        event.logicalKey == LogicalKeyboardKey.space;
    final backward =
        event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowUp ||
        event.logicalKey == LogicalKeyboardKey.pageUp;
    if (forward) {
      _jumpTo(_current + 1);
      return KeyEventResult.handled;
    }
    if (backward) {
      _jumpTo(_current - 1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snap ?? JhentaiStore.instance.cachedSnapshot;
    final safePadding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF05070C),
      body: Focus(
        focusNode: _focus,
        onKeyEvent: _handleKey,
        child: Stack(
          children: [
            Positioned.fill(
              child: _isVertical
                  ? _buildVerticalList(snap)
                  : _buildHorizontalPages(snap),
            ),
            // 顶部栏：左返回，右阅读设置，中间标题与页码。
            Positioned(
              left: safePadding.left,
              right: safePadding.right,
              top: safePadding.top,
              child: IgnorePointer(
                ignoring: !_barsVisible,
                child: AnimatedOpacity(
                  opacity: _barsVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: _ReaderBar(
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '返回详情',
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            widget.gallery.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${_current + 1} / $_totalPages',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: '阅读设置',
                          onPressed: _openReadSettings,
                          icon: const Icon(Icons.tune_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // 底部栏：缩略图条（可开关） + 上一页 / 进度 / 下一页。
            Positioned(
              left: safePadding.left,
              right: safePadding.right,
              bottom: safePadding.bottom,
              child: IgnorePointer(
                ignoring: !_barsVisible,
                child: AnimatedOpacity(
                  opacity: _barsVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_readBool('showThumbnails', fallback: true) &&
                          _thumbs.isNotEmpty)
                        _ReaderThumbnailStrip(
                          thumbs: _thumbs,
                          current: _current,
                          onTap: _jumpTo,
                        ),
                      _ReaderBar(
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: '上一页',
                              onPressed: _current > 0
                                  ? () => _jumpTo(_current - 1)
                                  : null,
                              icon: const Icon(
                                Icons.chevron_left_rounded,
                                size: 28,
                              ),
                            ),
                            Expanded(
                              child: Slider(
                                value: (_current + 1)
                                    .clamp(1, _totalPages)
                                    .toDouble(),
                                min: 1,
                                max: _totalPages.toDouble().clamp(
                                  1,
                                  double.infinity,
                                ),
                                activeColor: const Color(0xFFD1A2FF),
                                inactiveColor: Colors.white.withValues(
                                  alpha: 0.18,
                                ),
                                onChanged: _totalPages <= 1
                                    ? null
                                    : (v) => _jumpTo(v.round() - 1),
                              ),
                            ),
                            IconButton(
                              tooltip: '下一页',
                              onPressed: _current < _totalPages - 1
                                  ? () => _jumpTo(_current + 1)
                                  : null,
                              icon: const Icon(
                                Icons.chevron_right_rounded,
                                size: 28,
                              ),
                            ),
                          ],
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
    );
  }

  Widget _buildHorizontalPages(MangaSettingsSnapshot? snap) {
    final maxBytes = _maxImageBytes(snap);
    return PageView.builder(
      controller: _pageController,
      reverse: _reverseHorizontal,
      itemCount: _horizontalPageCount,
      onPageChanged: _onPageChanged,
      itemBuilder: (_, page) {
        final first = _firstImageOfPage(page);
        final second = _isDoublePage && first + 1 < _totalPages
            ? first + 1
            : null;
        final Widget content;
        if (second == null) {
          content = _buildHorizontalImage(first, snap, maxBytes);
        } else {
          final left = _buildHorizontalImage(first, snap, maxBytes);
          final right = _buildHorizontalImage(second, snap, maxBytes);
          content = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _reverseHorizontal ? right : left),
              const SizedBox(width: 8),
              Expanded(child: _reverseHorizontal ? left : right),
            ],
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleBars,
          child: content,
        );
      },
    );
  }

  Widget _buildHorizontalImage(
    int index,
    MangaSettingsSnapshot? snap,
    int? maxBytes,
  ) {
    final info = _images[index];
    if (info != null) {
      return InteractiveViewer(
        minScale: 1,
        maxScale: 5,
        child: Center(
          child: MangaImage(
            url: info.url,
            fit: BoxFit.contain,
            headers: snap?.imageHeadersForUrl(info.url),
            radius: 0,
            errorIconSize: 40,
            maxBytes: maxBytes,
          ),
        ),
      );
    }
    final err = _errors[index];
    if (err != null) {
      return _ReaderMessage(
        icon: Icons.error_outline_rounded,
        message: err,
        actionLabel: '重试',
        onAction: () => _retryImagePage(index),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureImage(index));
    return const Center(child: CircularProgressIndicator(strokeWidth: 2));
  }

  Widget _buildVerticalList(MangaSettingsSnapshot? snap) {
    final maxBytes = _maxImageBytes(snap);
    final space = _readInt(
      'imageSpace',
      fallback: 10,
    ).toDouble().clamp(0.0, 60.0).toDouble();
    final widthFactor = _imageWidthFactor(snap);
    return NotificationListener<ScrollNotification>(
      onNotification: (_) {
        _onVerticalScroll();
        return false;
      },
      child: ListView.builder(
        controller: _verticalController,
        physics: const ClampingScrollPhysics(),
        itemCount: _totalPages,
        itemBuilder: (context, index) => KeyedSubtree(
          key: _verticalKey(index),
          child: _buildVerticalItem(
            index,
            snap,
            maxBytes: maxBytes,
            space: space,
            widthFactor: widthFactor,
          ),
        ),
      ),
    );
  }

  Widget _buildVerticalItem(
    int index,
    MangaSettingsSnapshot? snap, {
    required int? maxBytes,
    required double space,
    required double widthFactor,
  }) {
    final info = _images[index];
    if (info != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleBars,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: space / 2),
          child: Center(
            child: FractionallySizedBox(
              widthFactor: widthFactor,
              child: MangaImage(
                url: info.url,
                fit: BoxFit.fitWidth,
                headers: snap?.imageHeadersForUrl(info.url),
                radius: 0,
                errorIconSize: 40,
                maxBytes: maxBytes,
                expand: false,
                backgroundColor: Colors.transparent,
              ),
            ),
          ),
        ),
      );
    }
    final err = _errors[index];
    if (err != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleBars,
        child: SizedBox(
          height: 360,
          child: _ReaderMessage(
            icon: Icons.error_outline_rounded,
            message: err,
            actionLabel: '重试',
            onAction: () => _retryImagePage(index),
          ),
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureImage(index));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleBars,
      child: SizedBox(
        height: 520,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(height: 10),
              Text(
                '第 ${index + 1} 页',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderThumbnailStrip extends StatelessWidget {
  const _ReaderThumbnailStrip({
    required this.thumbs,
    required this.current,
    required this.onTap,
  });

  final List<MangaThumb> thumbs;
  final int current;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final index = current.clamp(0, thumbs.length - 1);
    return Container(
      height: 68,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xCC111622),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: thumbs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final t = thumbs[i];
          final active = i == index;
          return GestureDetector(
            onTap: () => onTap(i),
            child: Container(
              width: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: active
                      ? const Color(0xFFD1A2FF)
                      : Colors.white.withValues(alpha: 0.10),
                  width: active ? 2 : 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: MangaImage(
                url: t.thumbUrl,
                fit: BoxFit.cover,
                radius: 0,
                errorIconSize: 16,
                decodeWidth: 120,
                sourceRect: t.isSprite
                    ? Rect.fromLTWH(
                        t.offsetX,
                        t.offsetY,
                        t.thumbWidth,
                        t.cropHeight,
                      )
                    : null,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ReaderBar extends StatelessWidget {
  const _ReaderBar({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xCC111622),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        boxShadow: const [
          BoxShadow(
            color: Colors.black45,
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: SafeArea(top: false, bottom: false, child: child),
    );
  }
}

class _ReaderMessage extends StatelessWidget {
  const _ReaderMessage({
    required this.icon,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: Colors.white38),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: Colors.white.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
              ),
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

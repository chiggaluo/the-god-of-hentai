import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../kiko/src/widgets/liquid_glass.dart';
import '../ui/shell/floating_section_nav.dart';
import '../ui/unified/capsule_refresh.dart';
import 'manga_desktop.dart';
import 'manga_detail_screen.dart';
import 'manga_favorite_sync.dart';
import 'manga_highlight.dart';
import 'manga_pages.dart';
import 'manga_quick_search.dart';
import 'manga_store.dart';
import 'manga_widgets.dart';

/// 漫画板块：主页、搜索、收藏、快速搜索、历史、随机抽组成浮动子导航胶囊，
/// 固定在全局底部大胶囊正上方。桌面宽屏采用主从分栏：左侧画廊流/搜索，
/// 右侧当前画廊详情；手机/窄屏保持点击进入全屏详情。右往左滑可打开快速搜索抽屉。
class MangaModule extends StatefulWidget {
  const MangaModule({super.key});

  @override
  State<MangaModule> createState() => _MangaModuleState();
}

class _MangaModuleState extends State<MangaModule> {
  int _index =
      (int.tryParse(Platform.environment['MANGA_INITIAL_SECTION'] ?? '') ?? 0)
          .clamp(0, 5);
  final PageStorageBucket _bucket = PageStorageBucket();
  late final Set<int> _visited = {_index};
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final MangaDesktopDetailController _detailController =
      MangaDesktopDetailController();
  final ValueNotifier<MangaSearchRequest?> _searchRequest =
      ValueNotifier<MangaSearchRequest?>(null);
  int _searchSeq = 0;
  bool _drawerGesture = true;
  int? _quickSwipePointer;
  Offset? _quickSwipeStart;
  bool _quickSwipeTriggered = false;
  bool _bootReady = Platform.environment['MANGA_INITIAL_SECTION'] != null;
  bool _resumeHomeOffset = false;
  double _splitRatio = 0.66;
  double _splitDragStartRatio = 0.66;
  bool _splitHover = false;
  bool _splitDragging = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    _detailController.dispose();
    _searchRequest.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final snap = await JhentaiStore.instance.loadSnapshot(force: true);
      updateMangaQuickSearchKeywords(snap.config('quickSearch'));
      if (mounted) {
        setState(() {
          _drawerGesture = snap.enableQuickSearchDrawerGesture;
          _splitRatio = snap
              // V2：详情页摘要区改为左封面+右信息并希望右侧约占 1/3 宽度，
              // 旧版保存过的分栏比例（约 0.46~0.48，右侧过宽）不再沿用。
              .doubleOf('layoutSetting', 'desktopSplitRatioV2', fallback: 0.66)
              .clamp(0.30, 0.70);
        });
      }
      final hasInitialEnv =
          Platform.environment['MANGA_INITIAL_SECTION'] != null;
      if (!hasInitialEnv && snap.resumeBrowsingPosition) {
        final session = await JhentaiStore.instance.loadBrowsingSession();
        final savedSection = (session['section'] is num)
            ? (session['section'] as num).toInt().clamp(0, 5)
            : 0;
        final savedOffset = (session['offset'] is num)
            ? (session['offset'] as num).toDouble()
            : 0.0;
        if (mounted &&
            session.isNotEmpty &&
            (savedSection != 0 || savedOffset > 0)) {
          final names = ['主页', '搜索', '收藏', '快速搜索', '历史', '随机抽'];
          final title = (session['title'] ?? '').toString();
          final choice = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF1B2030),
              title: const Text('恢复上次浏览位置？'),
              content: Text(
                savedSection == 0 && savedOffset > 0
                    ? '上次停在「${names[savedSection]}」${title.isEmpty ? '' : '（$title）'}，滚动位置约 ${savedOffset.round()} px。\n要回溯到上次位置，还是从头开始？'
                    : '上次停在「${names[savedSection]}」。\n要回溯到上次位置，还是从头开始？',
                style: const TextStyle(fontSize: 13.5, height: 1.55),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('从头开始'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('回溯'),
                ),
              ],
            ),
          );
          if (!mounted) return;
          if (choice == true) {
            setState(() {
              _index = savedSection;
              _visited.add(savedSection);
              _resumeHomeOffset = savedSection == 0 && savedOffset > 0;
            });
          } else if (choice == false) {
            await JhentaiStore.instance.clearBrowsingSession();
          }
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _bootReady = true);
    // 每次启动后台自动执行一次“收藏夹快速识别新增”。
    // 未登录 / 没有编号卡池 / 网络失败时会静默结束。
    unawaited(MangaFavoriteSyncService.instance.autoQuickSyncOnStartup());
  }

  Future<void> _saveSection(int index) async {
    try {
      final current = await JhentaiStore.instance.loadBrowsingSession();
      final next = Map<String, dynamic>.from(current);
      next['section'] = index;
      next['time'] = DateTime.now().toIso8601String();
      if (index != 0) {
        next['title'] = const ['主页', '搜索', '收藏', '快速搜索', '历史', '随机抽'][index];
      }
      await JhentaiStore.instance.saveBrowsingSession(next);
    } catch (_) {}
  }

  void _setSplitRatio(double ratio) {
    final next = ratio.clamp(0.30, 0.70);
    if ((next - _splitRatio).abs() < 0.0005) return;
    setState(() => _splitRatio = next);
  }

  void _persistSplitRatio() {
    final ratio = double.parse(_splitRatio.toStringAsFixed(4));
    unawaited(
      JhentaiStore.instance
          .writeConfigJson('layoutSetting', {
            'desktopSplitRatio': ratio,
            'desktopSplitRatioV2': ratio,
          })
          .catchError((_) {}),
    );
  }

  void _select(int index) {
    if (_index == index) return;
    _saveSection(index);
    setState(() {
      _index = index;
      _visited.add(index);
      if (index != 0) _resumeHomeOffset = false;
    });
  }

  void _runQuickSearch(String name, String query) {
    _searchSeq++;
    _searchRequest.value = MangaSearchRequest(
      query: query,
      name: name,
      seq: _searchSeq,
    );
    _select(1);
    _scaffoldKey.currentState?.closeEndDrawer();
  }

  void _searchFromDetail(String text) {
    final q = text.trim();
    if (q.isEmpty) return;
    _searchSeq++;
    _searchRequest.value = MangaSearchRequest(
      query: q,
      name: '选中文本',
      seq: _searchSeq,
    );
    _select(1);
  }

  void _openQuickSearch() {
    _scaffoldKey.currentState?.openEndDrawer();
  }

  /// 主页、搜索页等任意页面都支持从屏幕右侧往左滑打开快速搜索抽屉。
  /// 用 Listener 旁路监听指针，不参与手势竞技场，因此不会打断纵向滚动、
  /// 卡片点击或输入框选字。
  void _onQuickSwipeDown(PointerDownEvent e, double width) {
    if (!_drawerGesture || _quickSwipePointer != null) return;
    if (_scaffoldKey.currentState?.isEndDrawerOpen ?? false) return;
    if (e.localPosition.dx < width * 0.68) return;
    _quickSwipePointer = e.pointer;
    _quickSwipeStart = e.localPosition;
    _quickSwipeTriggered = false;
  }

  void _onQuickSwipeMove(PointerMoveEvent e) {
    if (e.pointer != _quickSwipePointer || _quickSwipeTriggered) return;
    final start = _quickSwipeStart;
    if (start == null) return;
    final delta = e.localPosition - start;
    final mostlyHorizontal = delta.dx.abs() >= delta.dy.abs() * 1.35;
    if (delta.dx <= -48 && mostlyHorizontal) {
      _quickSwipeTriggered = true;
      _openQuickSearch();
    }
  }

  void _onQuickSwipeEnd(PointerEvent e) {
    if (e.pointer != _quickSwipePointer) return;
    _quickSwipePointer = null;
    _quickSwipeStart = null;
    _quickSwipeTriggered = false;
  }

  Widget _wrapQuickSwipe(Widget child, double width) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) => _onQuickSwipeDown(e, width),
      onPointerMove: _onQuickSwipeMove,
      onPointerUp: _onQuickSwipeEnd,
      onPointerCancel: _onQuickSwipeEnd,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_bootReady) {
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final pages = PageStorage(
      bucket: _bucket,
      child: IndexedStack(
        index: _index,
        children: [
          UnifiedCapsuleRefreshScope(
            active: _index == 0,
            child: _visited.contains(0)
                ? MangaHomePage(resumeSavedOffset: _resumeHomeOffset)
                : const SizedBox.shrink(),
          ),
          UnifiedCapsuleRefreshScope(
            active: _index == 1,
            child: _visited.contains(1)
                ? MangaSearchPage(request: _searchRequest)
                : const SizedBox.shrink(),
          ),
          UnifiedCapsuleRefreshScope(
            active: _index == 2,
            child: _visited.contains(2)
                ? const MangaFavoritePage()
                : const SizedBox.shrink(),
          ),
          UnifiedCapsuleRefreshScope(
            active: _index == 3,
            child: _visited.contains(3)
                ? MangaQuickSearchPage(onRun: _runQuickSearch)
                : const SizedBox.shrink(),
          ),
          UnifiedCapsuleRefreshScope(
            active: _index == 4,
            child: _visited.contains(4)
                ? const MangaHistoryPage()
                : const SizedBox.shrink(),
          ),
          UnifiedCapsuleRefreshScope(
            active: _index == 5,
            child: _visited.contains(5)
                ? const MangaRandomPage()
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );

    final navItems = <FloatingSectionNavItem>[
      FloatingSectionNavItem(
        icon: Icons.home_outlined,
        selectedIcon: Icons.home_rounded,
        label: '主页',
        selected: _index == 0,
        onTap: () => _select(0),
      ),
      FloatingSectionNavItem(
        icon: Icons.search_rounded,
        selectedIcon: Icons.search_rounded,
        label: '搜索',
        selected: _index == 1,
        onTap: () => _select(1),
      ),
      FloatingSectionNavItem(
        icon: Icons.favorite_border_rounded,
        selectedIcon: Icons.favorite_rounded,
        label: '收藏',
        selected: _index == 2,
        onTap: () => _select(2),
      ),
      FloatingSectionNavItem(
        icon: Icons.travel_explore_outlined,
        selectedIcon: Icons.travel_explore_rounded,
        label: '快速搜索',
        selected: _index == 3,
        onTap: () => _select(3),
      ),
      FloatingSectionNavItem(
        icon: Icons.history_rounded,
        selectedIcon: Icons.history_rounded,
        label: '历史',
        selected: _index == 4,
        onTap: () => _select(4),
      ),
      FloatingSectionNavItem(
        icon: Icons.casino_outlined,
        selectedIcon: Icons.casino_rounded,
        label: '随机抽',
        selected: _index == 5,
        onTap: () => _select(5),
      ),
    ];

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.transparent,
      drawerEdgeDragWidth: 48,
      endDrawerEnableOpenDragGesture: _drawerGesture,
      endDrawer: Drawer(
        width: 380,
        backgroundColor: Colors.transparent,
        child: MangaQuickSearchPanel(
          onRun: _runQuickSearch,
          onClose: () => _scaffoldKey.currentState?.closeEndDrawer(),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 1040;
          Widget mainContent;
          if (!wide) {
            mainContent = _wrapQuickSwipe(pages, constraints.maxWidth);
          } else {
            // 子导航已改为底部浮动胶囊，内容区域不再为左侧导航栏让出宽度。
            final available = constraints.maxWidth.clamp(
              600.0,
              double.infinity,
            );
            final leftWidth = (available * _splitRatio).clamp(
              360.0,
              available - 380.0,
            );
            final dividerActive = _splitHover || _splitDragging;
            mainContent = MangaDesktopScope(
              controller: _detailController,
              child: Row(
                children: [
                  SizedBox(
                    width: leftWidth,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(26),
                      child: _wrapQuickSwipe(pages, leftWidth),
                    ),
                  ),
                  Tooltip(
                    message: '长按或左右拖动调整左右比例，双击恢复默认',
                    waitDuration: const Duration(milliseconds: 500),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      onEnter: (_) => setState(() => _splitHover = true),
                      onExit: (_) => setState(() => _splitHover = false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onDoubleTap: () {
                          _setSplitRatio(0.66);
                          _persistSplitRatio();
                        },
                        onHorizontalDragStart: (_) {
                          _splitDragStartRatio = _splitRatio;
                          setState(() => _splitDragging = true);
                        },
                        onHorizontalDragUpdate: (d) {
                          _setSplitRatio(
                            _splitRatio + (d.primaryDelta ?? 0) / available,
                          );
                        },
                        onHorizontalDragEnd: (_) {
                          setState(() => _splitDragging = false);
                          _persistSplitRatio();
                        },
                        onHorizontalDragCancel: () {
                          if (_splitDragging) {
                            setState(() => _splitDragging = false);
                          }
                        },
                        onLongPressStart: (_) {
                          _splitDragStartRatio = _splitRatio;
                          setState(() => _splitDragging = true);
                        },
                        onLongPressMoveUpdate: (d) {
                          _setSplitRatio(
                            _splitDragStartRatio +
                                d.offsetFromOrigin.dx / available,
                          );
                        },
                        onLongPressEnd: (_) {
                          setState(() => _splitDragging = false);
                          _persistSplitRatio();
                        },
                        child: SizedBox(
                          width: 14,
                          height: double.infinity,
                          child: Center(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              width: dividerActive ? 6 : 4,
                              height: dividerActive ? 92 : 58,
                              decoration: BoxDecoration(
                                color: dividerActive
                                    ? Colors.white.withValues(alpha: 0.78)
                                    : Colors.white.withValues(alpha: 0.24),
                                borderRadius: BorderRadius.circular(999),
                                boxShadow: dividerActive
                                    ? [
                                        BoxShadow(
                                          color: mangaAccent.withValues(
                                            alpha: 0.55,
                                          ),
                                          blurRadius: 14,
                                          spreadRadius: 1,
                                        ),
                                      ]
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: KikoGlassSurface(
                      borderRadius: BorderRadius.circular(26),
                      padding: EdgeInsets.zero,
                      tintAlpha: 0.06,
                      borderAlpha: 0.20,
                      blur: 18,
                      child: AnimatedBuilder(
                        animation: _detailController,
                        builder: (context, _) {
                          final selected = _detailController.selected;
                          if (selected == null) {
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.all(28),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.auto_stories_outlined,
                                      size: 54,
                                      color: Colors.white.withValues(
                                        alpha: 0.22,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    const Text(
                                      '选择一部作品查看详情',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      '左侧浏览主页、搜索、收藏、快速搜索或历史；点击任意画廊，详情会显示在右侧。',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.55,
                                        color: Colors.white.withValues(
                                          alpha: 0.50,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                          return MangaDetailScreen(
                            key: ValueKey(
                              'desktop_${selected.gid}_${selected.token}',
                            ),
                            gallery: selected,
                            embedded: true,
                            onSearchText: _searchFromDetail,
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return FloatingSectionNav(
            accent: mangaAccent,
            items: navItems,
            child: mainContent,
          );
        },
      ),
    );
  }
}

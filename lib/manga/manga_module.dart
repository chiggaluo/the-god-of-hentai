import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../kiko/src/widgets/liquid_glass.dart';
import 'manga_desktop.dart';
import 'manga_detail_screen.dart';
import 'manga_favorite_sync.dart';
import 'manga_highlight.dart';
import 'manga_pages.dart';
import 'manga_quick_search.dart';
import 'manga_store.dart';
import 'manga_widgets.dart';

/// 漫画板块：沿用音声板块的左侧玻璃导航结构，导航项来自原版 JHenTai
/// 左侧抽屉中保留的六项——主页、搜索、收藏、关注、历史、随机抽。
/// 桌面宽屏采用主从分栏：左侧画廊流/搜索，右侧当前画廊详情；
/// 手机/窄屏保持点击进入全屏详情。右侧往左滑可打开快速搜索抽屉。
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
      final hasInitialEnv = Platform.environment['MANGA_INITIAL_SECTION'] != null;
      if (!hasInitialEnv && snap.resumeBrowsingPosition) {
        final session = await JhentaiStore.instance.loadBrowsingSession();
        final savedSection = (session['section'] is num) ? (session['section'] as num).toInt().clamp(0, 5) : 0;
        final savedOffset = (session['offset'] is num) ? (session['offset'] as num).toDouble() : 0.0;
        if (mounted && session.isNotEmpty && (savedSection != 0 || savedOffset > 0)) {
          final names = ['主页', '搜索', '收藏', '关注', '历史', '随机抽'];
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
        next['title'] = const ['主页', '搜索', '收藏', '关注', '历史', '随机抽'][index];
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
          _visited.contains(0) ? MangaHomePage(resumeSavedOffset: _resumeHomeOffset) : const SizedBox.shrink(),
          _visited.contains(1) ? MangaSearchPage(request: _searchRequest) : const SizedBox.shrink(),
          _visited.contains(2) ? const MangaFavoritePage() : const SizedBox.shrink(),
          _visited.contains(3) ? const MangaWatchedPage() : const SizedBox.shrink(),
          _visited.contains(4) ? const MangaHistoryPage() : const SizedBox.shrink(),
          _visited.contains(5) ? const MangaRandomPage() : const SizedBox.shrink(),
        ],
      ),
    );

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.transparent,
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
            mainContent = pages;
          } else {
            // 左侧固定导航栏占 14 + 82 + 10 = 106px，分栏比例按真实可用宽度计算，
// 这样无论拉到哪里，右侧详情面板都至少保留约 380px。
            final available = (constraints.maxWidth - 106).clamp(600.0, double.infinity);
            final leftWidth = (available * _splitRatio).clamp(360.0, available - 380.0);
            final dividerActive = _splitHover || _splitDragging;
            mainContent = MangaDesktopScope(
              controller: _detailController,
              child: Row(
                children: [
                  SizedBox(
                    width: leftWidth,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(26),
                      child: pages,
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
                          _setSplitRatio(_splitRatio + (d.primaryDelta ?? 0) / available);
                        },
                        onHorizontalDragEnd: (_) {
                          setState(() => _splitDragging = false);
                          _persistSplitRatio();
                        },
                        onHorizontalDragCancel: () {
                          if (_splitDragging) setState(() => _splitDragging = false);
                        },
                        onLongPressStart: (_) {
                          _splitDragStartRatio = _splitRatio;
                          setState(() => _splitDragging = true);
                        },
                        onLongPressMoveUpdate: (d) {
                          _setSplitRatio(_splitDragStartRatio + d.offsetFromOrigin.dx / available);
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
                                          color: mangaAccent.withValues(alpha: 0.55),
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
                                      color: Colors.white.withValues(alpha: 0.22),
                                    ),
                                    const SizedBox(height: 14),
                                    const Text(
                                      '选择一部作品查看详情',
                                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      '左侧浏览主页、搜索、收藏、关注或历史；点击任意画廊，详情会显示在右侧。',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.55,
                                        color: Colors.white.withValues(alpha: 0.50),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                          return MangaDetailScreen(
                            key: ValueKey('desktop_${selected.gid}_${selected.token}'),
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

          return Row(
            children: [
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 18, 10, 118),
                  child: SizedBox(
                    width: 82,
                    child: KikoGlassSurface(
                      borderRadius: BorderRadius.circular(30),
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                      tintAlpha: 0.08,
                      borderAlpha: 0.30,
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        child: Column(
                          children: [
                            _MangaRailItem(
                              icon: Icons.home_outlined,
                              selectedIcon: Icons.home_rounded,
                              label: '主页',
                              selected: _index == 0,
                              onTap: () => _select(0),
                            ),
                            _MangaRailItem(
                              icon: Icons.search_rounded,
                              selectedIcon: Icons.search_rounded,
                              label: '搜索',
                              selected: _index == 1,
                              onTap: () => _select(1),
                            ),
                            _MangaRailItem(
                              icon: Icons.favorite_border_rounded,
                              selectedIcon: Icons.favorite_rounded,
                              label: '收藏',
                              selected: _index == 2,
                              onTap: () => _select(2),
                            ),
                            _MangaRailItem(
                              icon: Icons.visibility_outlined,
                              selectedIcon: Icons.visibility_rounded,
                              label: '关注',
                              selected: _index == 3,
                              onTap: () => _select(3),
                            ),
                            _MangaRailItem(
                              icon: Icons.history_rounded,
                              selectedIcon: Icons.history_rounded,
                              label: '历史',
                              selected: _index == 4,
                              onTap: () => _select(4),
                            ),
                            _MangaRailItem(
                              icon: Icons.casino_outlined,
                              selectedIcon: Icons.casino_rounded,
                              label: '随机抽',
                              selected: _index == 5,
                              onTap: () => _select(5),
                            ),
                            const SizedBox(height: 6),
                            Divider(color: Colors.white.withValues(alpha: 0.14), height: 12),
                            _MangaRailItem(
                              icon: Icons.travel_explore_outlined,
                              selectedIcon: Icons.travel_explore_rounded,
                              label: '快搜',
                              selected: false,
                              onTap: _openQuickSearch,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(child: mainContent),
            ],
          );
        },
      ),
    );
  }
}

class _MangaRailItem extends StatelessWidget {
  const _MangaRailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: selected ? Colors.white.withValues(alpha: 0.15) : Colors.transparent,
          border: Border.all(
            color: selected ? Colors.white.withValues(alpha: 0.30) : Colors.transparent,
            width: 0.8,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: mangaAccent.withValues(alpha: 0.18),
                    blurRadius: 16,
                    spreadRadius: -4,
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: SizedBox(
              height: 62,
              width: 62,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    selected ? selectedIcon : icon,
                    size: 22,
                    color: selected ? Colors.white : Colors.white.withValues(alpha: 0.66),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
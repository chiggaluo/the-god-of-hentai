import 'dart:async';

import 'package:flutter/material.dart';

import '../../hanime/hanime_module.dart';
import '../../kiko/src/widgets/liquid_glass.dart';
import '../jav/jav_api.dart';
import '../jav/jav_page_cache.dart';
import '../jav/jav_store.dart';
import '../jav/jav_web.dart';
import '../jav/jav_widgets.dart';
import '../jav/javdb_view.dart';
import '../jav/javlib_view.dart';
import '../jav/missav_web_bridge.dart';
import '../western/dickdrainers_view.dart';
import '../western/western_web.dart';

/// 统一「视频」大板块。
///
/// 左侧导航固定为：资讯 / 片源 / 我的喜爱，排布样式与音频板块一致。
/// 资讯内包含 Dick Drainer、JAVDB、JAVLib；片源与我的喜爱复用 Hanime 模块。
class VideoModule extends StatefulWidget {
  const VideoModule({super.key});

  @override
  State<VideoModule> createState() => _VideoModuleState();
}

class _VideoModuleState extends State<VideoModule> {
  int _navIndex = 0;
  final PageStorageBucket _bucket = PageStorageBucket();
  final ValueNotifier<int> _hanimeSection = ValueNotifier<int>(0);
  bool _hanimeVisited = false;

  void _selectNav(int index) {
    index = index.clamp(0, 2);
    if (index == _navIndex) return;
    if (index >= 1) {
      // 1 = 片源（发现），2 = 我的喜爱。
      _hanimeSection.value = index == 1 ? 0 : 1;
      _hanimeVisited = true;
    }
    setState(() => _navIndex = index);
  }

  @override
  void dispose() {
    _hanimeSection.dispose();
    // JavLib 的隐藏 WebView 保持驻留，避免离开视频模块后再次进入又要重新预热。
    unawaited(MissAvBridge.instance.reset());
    unawaited(WesternBridgePool.instance.resetAll());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 8,
                ),
                tintAlpha: 0.08,
                borderAlpha: 0.30,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _VideoRailItem(
                      icon: Icons.article_outlined,
                      selectedIcon: Icons.article_rounded,
                      label: '资讯',
                      selected: _navIndex == 0,
                      onTap: () => _selectNav(0),
                    ),
                    _VideoRailItem(
                      icon: Icons.video_library_outlined,
                      selectedIcon: Icons.video_library_rounded,
                      label: '片源',
                      selected: _navIndex == 1,
                      onTap: () => _selectNav(1),
                    ),
                    _VideoRailItem(
                      icon: Icons.favorite_border_rounded,
                      selectedIcon: Icons.favorite_rounded,
                      label: '我的喜爱',
                      selected: _navIndex == 2,
                      onTap: () => _selectNav(2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: PageStorage(
            bucket: _bucket,
            child: IndexedStack(
              index: _navIndex == 0 ? 0 : 1,
              children: [
                const _VideoInfoView(),
                if (_hanimeVisited)
                  HanimeModule(
                    key: const PageStorageKey('video-hanime'),
                    sectionNotifier: _hanimeSection,
                    showNavigation: false,
                  )
                else
                  const SizedBox.shrink(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _VideoRailItem extends StatelessWidget {
  const _VideoRailItem({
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

  static const _accent = Color(0xFFFF8A7A);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: selected
              ? Colors.white.withValues(alpha: 0.15)
              : Colors.transparent,
          border: Border.all(
            color: selected
                ? Colors.white.withValues(alpha: 0.30)
                : Colors.transparent,
            width: 0.8,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: _accent.withValues(alpha: 0.18),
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
              height: 64,
              width: 62,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    selected ? selectedIcon : icon,
                    size: 22,
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.66),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.62),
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

class _VideoInfoView extends StatefulWidget {
  const _VideoInfoView();

  @override
  State<_VideoInfoView> createState() => _VideoInfoViewState();
}

class _VideoInfoViewState extends State<_VideoInfoView> {
  int _tab = 0;
  final Set<int> _visited = {0};

  static const _javlibEntryUrl =
      'https://www.javlibrary.com/cn/vl_newrelease.php';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_prefetchCaches());
    });
  }

  Future<void> _prefetchCaches() async {
    // 进入视频资讯页就并行预热：JavDB 最新页 + JavLib 隐藏 WebView 首屏。
    unawaited(JavLibBridge.instance.warmUp());
    unawaited(_prefetchJavDbLatest());
    unawaited(_prefetchJavLibLatest());
  }

  Future<void> _prefetchJavDbLatest() async {
    const cacheId = 'javdb:latest:1';
    try {
      final cached = await JavPageCache.read(cacheId);
      if (cached != null &&
          DateTime.now().difference(cached.at) < const Duration(minutes: 2)) {
        return;
      }
      final result = await JavApiService.fetchJavDbLatest(
        page: 1,
        cookie: '',
        userAgent: javBrowserUserAgent,
      );
      if (result.works.isEmpty) return;
      await JavPageCache.write(
        cacheId,
        JavCachedPage(
          works: result.works,
          nextPageUrl: result.nextPageUrl,
          sourceUrl: result.sourceUrl,
          hasMore: result.nextPageUrl.isNotEmpty,
          sourcePaged: false,
          at: DateTime.now(),
        ),
      );
    } catch (_) {}
  }

  Future<void> _prefetchJavLibLatest() async {
    final cacheId = 'javlib:$_javlibEntryUrl';
    try {
      final cached = await JavPageCache.read(cacheId);
      if (cached != null &&
          DateTime.now().difference(cached.at) < const Duration(minutes: 2)) {
        return;
      }
      final result = await JavLibBridge.instance.tryFetch(_javlibEntryUrl);
      if (result == null) return;
      final parsed = JavApiService.parseJavLibList(result.html, result.url);
      if (parsed.works.isEmpty) return;
      await JavPageCache.write(
        cacheId,
        JavCachedPage(
          works: parsed.works,
          nextPageUrl: parsed.nextPageUrl,
          sourceUrl: result.url,
          hasMore: parsed.nextPageUrl.isNotEmpty,
          sourcePaged: false,
          at: DateTime.now(),
        ),
      );
    } catch (_) {}
  }

  static const _tabs = [
    (
      label: 'Dick Drainer',
      icon: Icons.public_rounded,
      accent: Color(0xFF6CB8FF),
    ),
    (
      label: 'JAVDB',
      icon: Icons.storage_rounded,
      accent: Color(0xFFFFB454),
    ),
    (
      label: 'JAVLib',
      icon: Icons.library_books_rounded,
      accent: Color(0xFF7CC4FF),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _tabs.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        JavTopSwitchButton(
                          label: _tabs[i].label,
                          icon: _tabs[i].icon,
                          accent: _tabs[i].accent,
                          selected: _tab == i,
                          onTap: () => setState(() {
                            _tab = i;
                            _visited.add(i);
                          }),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: [
              if (_visited.contains(0))
                const DickDrainersView(key: PageStorageKey('video-dd'))
              else
                const SizedBox.shrink(),
              if (_visited.contains(1))
                const JavDbView(key: PageStorageKey('video-javdb'))
              else
                const SizedBox.shrink(),
              if (_visited.contains(2))
                const JavLibView(key: PageStorageKey('video-javlib'))
              else
                const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }
}
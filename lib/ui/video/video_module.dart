import 'dart:async';

import 'package:flutter/material.dart';

import '../../hanime/hanime_module.dart';
import '../irm/irmlab_view.dart';
import '../jav/jav_api.dart';
import '../jav/jav_page_cache.dart';
import '../jav/jav_store.dart';
import '../jav/jav_web.dart';
import '../jav/jav_widgets.dart';
import '../jav/javdb_view.dart';
import '../jav/javlib_view.dart';
import '../jav/missav_web_bridge.dart';
import '../shell/floating_section_nav.dart';
import '../unified/capsule_refresh.dart';
import '../western/dickdrainers_view.dart';
import '../western/western_web.dart';

/// 统一「视频」大板块。
///
/// 顶部二级「资讯 / 片源 / 我的喜爱」导航以浮动胶囊形式显示在全局底部大胶囊
/// 正上方；资讯内包含 Dick Drainer、IRMLAB、JAVDB、JAVLib，片源与我的喜爱复用 Hanime 模块。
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
    return FloatingSectionNav(
      accent: const Color(0xFFFF8A7A),
      items: [
        FloatingSectionNavItem(
          icon: Icons.article_outlined,
          selectedIcon: Icons.article_rounded,
          label: '资讯',
          selected: _navIndex == 0,
          onTap: () => _selectNav(0),
        ),
        FloatingSectionNavItem(
          icon: Icons.video_library_outlined,
          selectedIcon: Icons.video_library_rounded,
          label: '片源',
          selected: _navIndex == 1,
          onTap: () => _selectNav(1),
        ),
        FloatingSectionNavItem(
          icon: Icons.favorite_border_rounded,
          selectedIcon: Icons.favorite_rounded,
          label: '我的喜爱',
          selected: _navIndex == 2,
          onTap: () => _selectNav(2),
        ),
      ],
      child: PageStorage(
        bucket: _bucket,
        child: IndexedStack(
          index: _navIndex == 0 ? 0 : 1,
          children: [
            UnifiedCapsuleRefreshActive(
              active: _navIndex == 0,
              child: const _VideoInfoView(),
            ),
            if (_hanimeVisited)
              UnifiedCapsuleRefreshActive(
                active: _navIndex != 0,
                child: HanimeModule(
                  key: const PageStorageKey('video-hanime'),
                  sectionNotifier: _hanimeSection,
                  showNavigation: false,
                ),
              )
            else
              const SizedBox.shrink(),
          ],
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
    (label: 'IRMLAB', icon: Icons.science_rounded, accent: Color(0xFFFF8AA8)),
    (label: 'JAVDB', icon: Icons.storage_rounded, accent: Color(0xFFFFB454)),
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
              UnifiedCapsuleRefreshScope(
                active: _tab == 0,
                child: _visited.contains(0)
                    ? const DickDrainersView(key: PageStorageKey('video-dd'))
                    : const SizedBox.shrink(),
              ),
              UnifiedCapsuleRefreshScope(
                active: _tab == 1,
                child: _visited.contains(1)
                    ? const IrmlabView(key: PageStorageKey('video-irm'))
                    : const SizedBox.shrink(),
              ),
              UnifiedCapsuleRefreshScope(
                active: _tab == 2,
                child: _visited.contains(2)
                    ? const JavDbView(key: PageStorageKey('video-javdb'))
                    : const SizedBox.shrink(),
              ),
              UnifiedCapsuleRefreshScope(
                active: _tab == 3,
                child: _visited.contains(3)
                    ? const JavLibView(key: PageStorageKey('video-javlib'))
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

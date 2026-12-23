import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../app_language.dart';
import '../background_playback.dart';
import '../core_bridge.dart';
import '../download_converter.dart';
import '../download_overview.dart';
import '../local_store.dart';
import '../merge_queue.dart';
import '../page_animation.dart';
import '../ui/app_scope.dart';
import '../ui/downloads/downloads_page.dart';
import '../ui/explore/explore_page.dart';
import '../ui/settings/settings_page.dart';
import '../ui/shell/app_shell.dart';
import '../ui/shell/page_transition.dart';
import '../ui/theme/global_glass_theme.dart';
import '../ui/theme/motion.dart';
import '../kiko/src/widgets/liquid_glass.dart';
import '../ui/unified/capsule_refresh.dart';
import '../ui/unified/unified_chrome.dart';
import '../ui/widgets/focus_ring.dart';
import '../webdav_sync.dart';
import 'hanime_library.dart';
import 'hanime_library_page.dart';
import 'hanime_runtime.dart';

class HanimeModule extends StatefulWidget {
  const HanimeModule({
    super.key,
    this.sectionNotifier,
    this.showNavigation = true,
  });

  /// 外层视频板块左侧导航控制：0 = 片源（发现），1 = 我的喜爱。
  final ValueNotifier<int>? sectionNotifier;

  /// 嵌入视频板块时由外层统一绘制左侧导航，隐藏模块自带的导航。
  final bool showNavigation;

  @override
  State<HanimeModule> createState() => _HanimeModuleState();
}

class _HanimeModuleState extends State<HanimeModule> {
  late Future<HanimeServices> _services;

  @override
  void initState() {
    super.initState();
    _services = HanimeRuntime.instance.load();
  }

  void _retry() {
    setState(() => _services = HanimeRuntime.instance.load());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<HanimeServices>(
    future: _services,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _HanimeLoadingView(
          error: snapshot.error.toString(),
          onRetry: _retry,
        );
      }
      final services = snapshot.data;
      if (services == null) {
        return const _HanimeLoadingView();
      }
      return _HanimeApp(
        services: services,
        sectionNotifier: widget.sectionNotifier,
        showNavigation: widget.showNavigation,
      );
    },
  );
}

class _HanimeLoadingView extends StatelessWidget {
  const _HanimeLoadingView({this.error, this.onRetry});
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 96),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error == null)
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              )
            else
              Icon(
                Icons.warning_amber_rounded,
                size: 34,
                color: Theme.of(context).colorScheme.error,
              ),
            const SizedBox(height: 14),
            SizedBox(
              width: 420,
              child: Text(
                error == null ? tr('正在加载片源…') : tr('片源初始化失败'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: 460,
                child: Text(
                  error!,
                  textAlign: TextAlign.center,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: muted),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(tr('重试')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<void> openHanimeSettings(BuildContext context) async {
  final services = await HanimeRuntime.instance.load();
  if (!context.mounted) return;
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => HanimeSettingsPage(services: services),
    ),
  );
}

class HanimeSettingsPage extends StatefulWidget {
  const HanimeSettingsPage({super.key, required this.services});
  final HanimeServices services;

  @override
  State<HanimeSettingsPage> createState() => _HanimeSettingsPageState();
}

class _HanimeSettingsPageState extends State<HanimeSettingsPage> {
  final _navigator = GlobalKey<NavigatorState>();
  late final AppRepository _repository;
  late final DownloadOverview _downloads;
  late final DownloadConverter _converter;
  late final MergeQueue _merges;
  late final WebDavSyncController _webDavSync;
  final _backgroundPlayback = BackgroundPlaybackController();

  @override
  void initState() {
    super.initState();
    _repository = widget.services.repository;
    _downloads = DownloadOverview(_repository, widget.services.store);
    _converter = DownloadConverter(_repository, _downloads);
    _merges = MergeQueue(_repository);
    _webDavSync = WebDavSyncController(widget.services.store);
  }

  @override
  void dispose() {
    _backgroundPlayback.dispose();
    _webDavSync.dispose();
    _converter.dispose();
    _merges.dispose();
    _downloads.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.services.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final reducedMotion = Motion.reduced(context);
        final theme = buildGlobalGlassTheme();
        return Theme(
          data: theme,
          child: AppScope(
            repository: _repository,
            webDavSync: _webDavSync,
            backgroundPlayback: _backgroundPlayback,
            systemColorAvailable: false,
            version: widget.services.version,
            child: WindowBreakpoints(
              child: PageAnimationScope(
                animation: reducedMotion
                    ? PageAnimation.none
                    : store.pageAnimation,
                child: FocusOutlineMotion(
                  child: FocusOutlineLayer(
                    child: FocusTraversalGroup(
                      policy: ReadingOrderTraversalPolicy(
                        requestFocusCallback: revealFocus,
                      ),
                      child: HanimeLibraryScope(
                        library: widget.services.library,
                        child: ScopedRootNavigator(
                          navigatorKey: _navigator,
                          child: Navigator(
                            key: _navigator,
                            onGenerateRoute: (_) => MaterialPageRoute<void>(
                              builder: (_) => Builder(
                                builder: (innerContext) => SettingsPage(
                                  store: store,
                                  includeHistory: true,
                                  onBack: () => Navigator.of(
                                    innerContext,
                                    rootNavigator: true,
                                  ).maybePop(),
                                  onOpenDownloads: () => openPage<void>(
                                    innerContext,
                                    (_) => DownloadsPage(
                                      store: store,
                                      downloads: _downloads,
                                      converter: _converter,
                                      merges: _merges,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HanimeApp extends StatefulWidget {
  const _HanimeApp({
    required this.services,
    this.sectionNotifier,
    this.showNavigation = true,
  });
  final HanimeServices services;
  final ValueNotifier<int>? sectionNotifier;
  final bool showNavigation;

  @override
  State<_HanimeApp> createState() => _HanimeAppState();
}

class _HanimeNavigatorObserver extends NavigatorObserver {
  bool _scheduled = false;

  void _sync() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final state = navigator;
      if (state == null) return;
      final hidden = state.canPop();
      if (unifiedChromeHidden.value != hidden) {
        unifiedChromeHidden.value = hidden;
      }
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _sync();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _sync();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _sync();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _sync();
}

class _HanimeAppState extends State<_HanimeApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _routeObserver = _HanimeNavigatorObserver();
  late final WebDavSyncController _webDavSync;
  final _backgroundPlayback = BackgroundPlaybackController();
  late final AppRepository _repository;
  late final DownloadOverview _downloads;
  late final DownloadConverter _converter;
  late final MergeQueue _merges;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _repository = widget.services.repository;
    _downloads = DownloadOverview(_repository, widget.services.store);
    _converter = DownloadConverter(_repository, _downloads);
    _merges = MergeQueue(_repository);
    _webDavSync = WebDavSyncController(widget.services.store);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _backgroundPlayback.dispose();
    _webDavSync.dispose();
    _converter.dispose();
    _merges.dispose();
    _downloads.dispose();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (unifiedChromeHidden.value) unifiedChromeHidden.value = false;
    });
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _backgroundPlayback.syncAppLifecycle(state);
    if (state == AppLifecycleState.resumed) {
      _downloads.setForeground(true);
      _webDavSync.onResumed();
      if (Platform.isAndroid || Platform.isIOS) {
        unawaited(_repository.resetNetwork().catchError((Object _) {}));
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _downloads.setForeground(false);
      _webDavSync.onPaused();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.services.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final reducedMotion = Motion.reduced(context);
        return Theme(
          data: buildGlobalGlassTheme(),
          child: AppScope(
            repository: _repository,
            webDavSync: _webDavSync,
            backgroundPlayback: _backgroundPlayback,
            systemColorAvailable: false,
            version: widget.services.version,
            child: WindowBreakpoints(
              child: PageAnimationScope(
                animation: reducedMotion
                    ? PageAnimation.none
                    : store.pageAnimation,
                child: FocusOutlineMotion(
                  child: FocusOutlineLayer(
                    child: FocusTraversalGroup(
                      policy: ReadingOrderTraversalPolicy(
                        requestFocusCallback: revealFocus,
                      ),
                      child: HanimeLibraryScope(
                        library: widget.services.library,
                        child: ScopedRootNavigator(
                          navigatorKey: _navigator,
                          child: Navigator(
                            key: _navigator,
                            observers: [_routeObserver],
                            onGenerateRoute: (_) => MaterialPageRoute<void>(
                              builder: (_) => _HanimeHome(
                                store: store,
                                library: widget.services.library,
                                repository: _repository,
                                downloads: _downloads,
                                converter: _converter,
                                merges: _merges,
                                sectionNotifier: widget.sectionNotifier,
                                showNavigation: widget.showNavigation,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HanimeHome extends StatefulWidget {
  const _HanimeHome({
    required this.store,
    required this.library,
    required this.repository,
    required this.downloads,
    required this.converter,
    required this.merges,
    this.sectionNotifier,
    this.showNavigation = true,
  });
  final LocalStore store;
  final HanimeLibraryStore library;
  final AppRepository repository;
  final DownloadOverview downloads;
  final DownloadConverter converter;
  final MergeQueue merges;
  final ValueNotifier<int>? sectionNotifier;
  final bool showNavigation;

  @override
  State<_HanimeHome> createState() => _HanimeHomeState();
}

class _HanimeHomeState extends State<_HanimeHome> {
  late int _section;

  @override
  void initState() {
    super.initState();
    _section =
        (widget.sectionNotifier?.value ?? HanimeRuntime.instance.lastSection)
            .clamp(0, 1);
    widget.sectionNotifier?.addListener(_onExternalSection);
  }

  @override
  void didUpdateWidget(covariant _HanimeHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sectionNotifier != widget.sectionNotifier) {
      oldWidget.sectionNotifier?.removeListener(_onExternalSection);
      widget.sectionNotifier?.addListener(_onExternalSection);
    }
    _onExternalSection();
  }

  @override
  void dispose() {
    widget.sectionNotifier?.removeListener(_onExternalSection);
    super.dispose();
  }

  void _onExternalSection() {
    final notifier = widget.sectionNotifier;
    if (notifier == null) return;
    final next = notifier.value.clamp(0, 1);
    if (next == _section) return;
    if (!mounted) return;
    setState(() => _section = next);
    HanimeRuntime.instance.lastSection = next;
  }

  void _select(int section) {
    section = section.clamp(0, 1);
    if (_section == section) return;
    setState(() => _section = section);
    HanimeRuntime.instance.lastSection = section;
    final notifier = widget.sectionNotifier;
    if (notifier != null && notifier.value != section) {
      notifier.value = section;
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = IndexedStack(
      index: _section,
      children: [
        UnifiedCapsuleRefreshScope(
          active: _section == 0,
          child: ExplorePage(store: widget.store, naturalCoverAspect: true),
        ),
        UnifiedCapsuleRefreshScope(
          active: _section == 1,
          child: HanimeLibraryPage(
            store: widget.store,
            library: widget.library,
          ),
        ),
      ],
    );
    if (!widget.showNavigation) return pages;
    // 全部使用统一外壳的透明玻璃 UI：不再包一层不透明 Material，也不在底部
    // 预留胶囊导航高度；内容直接铺满并延伸到胶囊下方，由各滚动视图自行
    // 加底部安全间距。
    return LayoutBuilder(
      builder: (context, box) {
        final wide = desktopPlatform && box.maxWidth >= 760;
        if (wide) {
          return Stack(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 18, 10, 118),
                      child: SizedBox(
                        width: 78,
                        child: KikoGlassSurface(
                          borderRadius: BorderRadius.circular(30),
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 6,
                          ),
                          tintAlpha: 0.08,
                          borderAlpha: 0.30,
                          child: _rail(context),
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: pages),
                ],
              ),
            ],
          );
        }
        return Column(
          children: [
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: _segmented(context),
              ),
            ),
            Expanded(child: pages),
          ],
        );
      },
    );
  }

  Widget _rail(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12, top: 4),
          child: Text(
            tr('片源'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ),
        ),
        _railItem(
          context,
          index: 0,
          icon: Icons.explore_outlined,
          selectedIcon: Icons.explore_rounded,
          label: tr('发现'),
        ),
        const SizedBox(height: 8),
        _railItem(
          context,
          index: 1,
          icon: Icons.favorite_border_rounded,
          selectedIcon: Icons.favorite_rounded,
          label: tr('我的喜爱'),
        ),
        const Spacer(),
        Icon(
          Icons.lock_rounded,
          size: 14,
          color: colors.onSurfaceVariant.withValues(alpha: 0.5),
        ),
      ],
    );
  }

  Widget _railItem(
    BuildContext context, {
    required int index,
    required IconData icon,
    required IconData selectedIcon,
    required String label,
  }) {
    final selected = _section == index;
    final colors = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _select(index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          height: 58,
          width: double.infinity,
          decoration: BoxDecoration(
            color: selected
                ? colors.primary.withValues(alpha: 0.22)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            border: selected
                ? Border.all(color: colors.primary.withValues(alpha: 0.34))
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [
              Icon(
                selected ? selectedIcon : icon,
                size: 21,
                color: selected
                    ? colors.primary
                    : Colors.white.withValues(alpha: 0.68),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  color: selected
                      ? colors.primary
                      : Colors.white.withValues(alpha: 0.68),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _segmented(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final items = [
      (Icons.explore_outlined, Icons.explore_rounded, tr('发现')),
      (Icons.favorite_border_rounded, Icons.favorite_rounded, tr('我的喜爱')),
    ];
    return KikoGlassSurface(
      borderRadius: BorderRadius.circular(22),
      padding: const EdgeInsets.all(4),
      tintAlpha: 0.08,
      borderAlpha: 0.28,
      child: SizedBox(
        height: 42,
        child: Row(
          children: [
            for (var index = 0; index < items.length; index++)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _select(index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    decoration: BoxDecoration(
                      color: _section == index
                          ? colors.primary.withValues(alpha: 0.24)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 6,
                      children: [
                        Icon(
                          _section == index ? items[index].$2 : items[index].$1,
                          size: 17,
                          color: _section == index
                              ? colors.primary
                              : Colors.white.withValues(alpha: 0.68),
                        ),
                        Text(
                          items[index].$3,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: _section == index
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: _section == index
                                ? colors.primary
                                : Colors.white.withValues(alpha: 0.68),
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
}

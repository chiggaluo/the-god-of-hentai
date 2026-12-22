import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_provider.dart';
import 'mini_player.dart';

/// 监听导航栈，判断当前是否处于“二级及更深页面”，以及是否被弹窗/全屏播放器盖住。
class GlobalShellRouteObserver extends NavigatorObserver {
  final ValueNotifier<GlobalShellVisibility> visibility =
      ValueNotifier(const GlobalShellVisibility());

  final List<Route<dynamic>> _routes = [];

  void _recompute() {
    var pageCount = 0;
    Route<dynamic>? topRoute;
    for (final route in _routes) {
      if (route is PageRoute) pageCount++;
      topRoute = route;
    }

    final topIsPopup = topRoute != null && topRoute is! PageRoute;
    final topIsPlayer =
        topRoute is PageRoute &&
        topRoute.settings.name == GlobalShellVisibility.playerRouteName;

    final next = GlobalShellVisibility(
      showMiniPlayer: pageCount > 1 && !topIsPopup && !topIsPlayer,
    );
    if (visibility.value != next) {
      visibility.value = next;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    _recompute();
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _recompute();
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _recompute();
    super.didRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0 && newRoute != null) {
      _routes[index] = newRoute;
    } else if (newRoute != null) {
      _routes.add(newRoute);
    }
    _recompute();
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }
}

class GlobalShellVisibility {
  static const String playerRouteName = '/audio-player';

  final bool showMiniPlayer;

  const GlobalShellVisibility({this.showMiniPlayer = false});

  @override
  bool operator ==(Object other) =>
      other is GlobalShellVisibility && other.showMiniPlayer == showMiniPlayer;

  @override
  int get hashCode => showMiniPlayer.hashCode;
}

/// 把迷你播放器提升到所有二级及更深页面的最外层底部，页面内容自动让出高度。
///
/// 外层通过 [Overlay] 提供 Overlay ancestor（Tooltip 等组件需要），否则在
/// Navigator 之外直接渲染迷你播放器会报 "No Overlay widget found"。
class GlobalMiniPlayerShell extends StatefulWidget {
  final Widget child;
  final GlobalShellRouteObserver observer;

  const GlobalMiniPlayerShell({
    super.key,
    required this.child,
    required this.observer,
  });

  @override
  State<GlobalMiniPlayerShell> createState() => _GlobalMiniPlayerShellState();
}

class _GlobalMiniPlayerShellState extends State<GlobalMiniPlayerShell> {
  late final OverlayEntry _entry;

  @override
  void initState() {
    super.initState();
    _entry = OverlayEntry(builder: _buildOverlayContent);
  }

  @override
  void didUpdateWidget(covariant GlobalMiniPlayerShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child != widget.child ||
        oldWidget.observer != widget.observer) {
      _entry.markNeedsBuild();
    }
  }

  Widget _buildOverlayContent(BuildContext overlayContext) {
    return ValueListenableBuilder<GlobalShellVisibility>(
      valueListenable: widget.observer.visibility,
      builder: (context, visibility, _) {
        final child = widget.child;
        // 注意：保持 Navigator 始终处于同一个树位置（Expanded 内），
        // 只切换底部迷你播放器是否显示，否则切换路由时 Navigator 会被重建、
        // 导航栈丢失。这里不用条件返回 child。
        return ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(
            children: [
              Expanded(child: child),
              if (visibility.showMiniPlayer)
                Material(
                  type: MaterialType.transparency,
                  child: SafeArea(
                    top: false,
                    child: ScaffoldMessenger(
                      child: Consumer(
                        builder: (context, ref, _) {
                          final currentTrack = ref.watch(currentTrackProvider);
                          return currentTrack.when(
                            data: (track) =>
                                track != null
                                    ? const MiniPlayer(
                                        enableArtworkHero: false,
                                      )
                                    : const SizedBox.shrink(),
                            loading: () => const SizedBox.shrink(),
                            error: (_, __) => const SizedBox.shrink(),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(initialEntries: [_entry]);
  }
}
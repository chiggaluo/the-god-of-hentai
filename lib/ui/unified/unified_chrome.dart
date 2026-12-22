import 'package:flutter/material.dart';

/// 旧接口：保留给内部模块兼容；底部胶囊导航现在始终可见，不再受该标记控制。
final ValueNotifier<bool> unifiedChromeHidden = ValueNotifier<bool>(false);

/// 当前选中的一级板块（0..6），由统一外壳和全局胶囊导航共用。
final ValueNotifier<int> unifiedSelectedModuleIndex = ValueNotifier<int>(0);

/// 当前是否有视频正在播放（或停留在视频播放页）。
///
/// 由 `PlaybackPage` 与 `BackgroundPlaybackController` 通过 owner 注册表维护：
/// 进入视频播放页时立即为 true；退出播放页但视频继续在后台/小窗播放时保持 true；
/// 暂停后台视频、停止播放或切换到纯音频内容后恢复 false。
final ValueNotifier<bool> unifiedVideoPlaybackActive = ValueNotifier<bool>(
  false,
);

final Set<Object> _videoPlaybackOwners = <Object>{};

/// 注册 / 注销一个「视频播放占用方」。
///
/// 使用集合而不是单个布尔值，避免多个播放页叠加、或播放页退出并与后台播放入口
/// 交接时出现短暂闪回音频小播放器。
void setUnifiedVideoPlaybackOwner(Object owner, bool active) {
  final changed = active
      ? _videoPlaybackOwners.add(owner)
      : _videoPlaybackOwners.remove(owner);
  if (!changed) return;
  final next = _videoPlaybackOwners.isNotEmpty;
  if (unifiedVideoPlaybackActive.value != next) {
    unifiedVideoPlaybackActive.value = next;
  }
}

/// 监听根 Navigator 的路由栈：
/// - 打开二级及更深页面时显示全局底部胶囊导航；
/// - 弹窗 / 底部菜单盖在最上层时临时隐藏，避免遮挡弹窗；
/// - 音频播放详情页、EPUB 小说阅读页按沉浸页处理：隐藏全局胶囊与悬浮小播放器，
///   返回后按实际页面状态自动恢复；
/// - 有任何视频正在播放时，隐藏音频小播放器，但不影响底部胶囊。
class UnifiedCapsuleRouteObserver extends NavigatorObserver {
  /// 与 `AudioPlayerScreen.routeName` 保持一致，避免 unified 层反向依赖
  /// 音频模块的页面实现。
  static const String audioPlayerRouteName = '/audio-player';

  /// EPUB 小说阅读器路由名，与 `openNovelReader` 保持一致。
  static const String novelReaderRouteName = '/gal-novel-reader';

  final ValueNotifier<bool> showFloatingCapsule = ValueNotifier<bool>(false);

  /// 当前需要隐藏全局悬浮小播放器时为 true：
  /// 音频播放详情页（小窗与详情页互斥）、EPUB 阅读页（沉浸阅读）、
  /// 以及视频正在播放时（避免音频小窗盖住视频/与视频声音混淆）。
  final ValueNotifier<bool> hideFloatingMiniPlayer = ValueNotifier<bool>(false);

  final List<Route<dynamic>> _routes = <Route<dynamic>>[];

  UnifiedCapsuleRouteObserver() {
    unifiedVideoPlaybackActive.addListener(_recompute);
  }

  static bool _isNamedPageRoute(Route<dynamic>? route, String name) {
    return route is PageRoute && route.settings.name == name;
  }

  static bool _isImmersiveRoute(Route<dynamic>? route) {
    return _isNamedPageRoute(route, audioPlayerRouteName) ||
        _isNamedPageRoute(route, novelReaderRouteName);
  }

  void _recompute() {
    var pageCount = 0;
    Route<dynamic>? topRoute;
    Route<dynamic>? topPageRoute;
    for (final route in _routes) {
      if (route is PageRoute) {
        pageCount++;
        topPageRoute = route;
      }
      topRoute = route;
    }
    final topIsPopup = topRoute != null && topRoute is! PageRoute;
    final audioPlayerActive = _isNamedPageRoute(
      topPageRoute,
      audioPlayerRouteName,
    );
    final novelReaderActive = _isNamedPageRoute(
      topPageRoute,
      novelReaderRouteName,
    );
    final videoActive = unifiedVideoPlaybackActive.value;

    final nextCapsule =
        pageCount > 1 &&
        !topIsPopup &&
        !audioPlayerActive &&
        !novelReaderActive;
    if (showFloatingCapsule.value != nextCapsule) {
      showFloatingCapsule.value = nextCapsule;
    }

    final nextHideMini = audioPlayerActive || novelReaderActive || videoActive;
    if (hideFloatingMiniPlayer.value != nextHideMini) {
      hideFloatingMiniPlayer.value = nextHideMini;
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
    if (_isImmersiveRoute(route)) {
      // 等退场动画（含 iOS 侧滑返回）真正结束再恢复小播放器与底部胶囊，
      // 避免它们在半透明/滑动中的沉浸页上方闪一下。
      final Animation<double>? animation = route is TransitionRoute<dynamic>
          ? route.animation
          : null;
      if (animation != null && animation.status != AnimationStatus.dismissed) {
        void handleStatus(AnimationStatus status) {
          if (status == AnimationStatus.dismissed) {
            animation.removeStatusListener(handleStatus);
            _recompute();
          }
        }

        animation.addStatusListener(handleStatus);
      } else {
        _recompute();
      }
    } else {
      _recompute();
    }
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

final UnifiedCapsuleRouteObserver unifiedCapsuleRouteObserver =
    UnifiedCapsuleRouteObserver();

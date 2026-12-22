import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// 旧接口：保留给内部模块兼容；底部胶囊导航现在始终可见，不再受该标记控制。
final ValueNotifier<bool> unifiedChromeHidden = ValueNotifier<bool>(false);

/// 当前选中的一级板块（0..6），由统一外壳和全局胶囊导航共用。
final ValueNotifier<int> unifiedSelectedModuleIndex = ValueNotifier<int>(0);

/// 当前是否处于视频全屏播放。
///
/// 全屏时统一外壳的全局底部胶囊与各模块的二级胶囊都应完全隐藏，只保留视频。
/// 由横屏播放页/桌面播放页按各自全屏状态用 owner 集合维护，退出全屏或销毁页面
/// 时自动移除，不会因为某个页面没来得及回调而一直卡在隐藏状态。
final ValueNotifier<bool> unifiedVideoFullscreenActive = ValueNotifier<bool>(
  false,
);

final Set<Object> _videoFullscreenOwners = <Object>{};
bool _videoFullscreenSyncScheduled = false;

/// 注册 / 注销一个「全屏视频占用方」。
///
/// 播放页会在 `didChangeDependencies`（旋转进入横屏）或 `dispose` 时调用，
/// 这些时机可能正处于 build 阶段；若直接修改全局 notifier 会让上层
/// `ValueListenableBuilder` 在 build 中 setState，因此非空闲阶段延后到本帧结束。
void setUnifiedVideoFullscreenOwner(Object owner, bool active) {
  final changed = active
      ? _videoFullscreenOwners.add(owner)
      : _videoFullscreenOwners.remove(owner);
  if (!changed) return;
  final next = _videoFullscreenOwners.isNotEmpty;
  if (unifiedVideoFullscreenActive.value == next) return;

  void apply() {
    final value = _videoFullscreenOwners.isNotEmpty;
    if (unifiedVideoFullscreenActive.value != value) {
      unifiedVideoFullscreenActive.value = value;
    }
  }

  if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
    apply();
    return;
  }
  if (_videoFullscreenSyncScheduled) return;
  _videoFullscreenSyncScheduled = true;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _videoFullscreenSyncScheduled = false;
    apply();
  });
}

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
/// - 全屏视频播放时隐藏全局胶囊（包括嵌套 Navigator 中播放、路由观察器看不到的
///   视频片源页），退出全屏后恢复；
/// - 有任何视频正在播放时，隐藏音频小播放器，但不影响非全屏时的底部胶囊。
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
    unifiedVideoFullscreenActive.addListener(_recompute);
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
    final videoFullscreen = unifiedVideoFullscreenActive.value;

    final nextCapsule =
        pageCount > 1 &&
        !topIsPopup &&
        !audioPlayerActive &&
        !novelReaderActive &&
        !videoFullscreen;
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

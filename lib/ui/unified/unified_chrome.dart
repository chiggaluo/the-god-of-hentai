import 'package:flutter/material.dart';

/// 旧接口：保留给内部模块兼容；底部胶囊导航现在始终可见，不再受该标记控制。
final ValueNotifier<bool> unifiedChromeHidden = ValueNotifier<bool>(false);

/// 当前选中的一级板块（0..6），由统一外壳和全局胶囊导航共用。
final ValueNotifier<int> unifiedSelectedModuleIndex = ValueNotifier<int>(0);

/// 监听根 Navigator 的路由栈：
/// 打开二级及更深页面时显示全局底部胶囊导航；
/// 弹窗 / 底部菜单盖在最上层时临时隐藏，避免遮挡弹窗。
class UnifiedCapsuleRouteObserver extends NavigatorObserver {
  final ValueNotifier<bool> showFloatingCapsule = ValueNotifier<bool>(false);
  final List<Route<dynamic>> _routes = <Route<dynamic>>[];

  void _recompute() {
    var pageCount = 0;
    Route<dynamic>? topRoute;
    for (final route in _routes) {
      if (route is PageRoute) pageCount++;
      topRoute = route;
    }
    final topIsPopup = topRoute != null && topRoute is! PageRoute;
    final next = pageCount > 1 && !topIsPopup;
    if (showFloatingCapsule.value != next) {
      showFloatingCapsule.value = next;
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

final UnifiedCapsuleRouteObserver unifiedCapsuleRouteObserver =
    UnifiedCapsuleRouteObserver();
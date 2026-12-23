import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/pull_refresh.dart';

/// 由统一外壳标记当前一级板块是否在前台。
///
/// 各模块内部自己维护的子板块（如漫画的 6 个页面、视频的 4 个来源）再用
/// [UnifiedCapsuleRefreshScope] 叠加各自是否激活，避免后台页面抢走双击事件。
class UnifiedCapsuleRefreshActive extends InheritedWidget {
  const UnifiedCapsuleRefreshActive({
    super.key,
    required this.active,
    required super.child,
  });

  final bool active;

  static bool? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<UnifiedCapsuleRefreshActive>()
        ?.active;
  }

  @override
  bool updateShouldNotify(UnifiedCapsuleRefreshActive oldWidget) {
    return active != oldWidget.active;
  }
}

typedef UnifiedCapsuleRefreshHandler = Future<void> Function();

/// 页面可以按需实现，精确指定双击胶囊时的刷新动作。
///
/// 适用于内部有多页 PageView / 自定义刷新组件的页面，避免通用遍历误触发
/// 缓存中的非当前页面。
abstract interface class UnifiedCapsuleRefreshTarget {
  Future<void> refreshFromCapsule();
}

/// 全局唯一的「胶囊双击 -> 回到顶部并刷新」回调入口。
///
/// 后台板块仍在 IndexedStack 中保活，所以只允许当前前台页面注册处理器；
/// 切换板块/子标签时旧页面注销、新页面注册，互不干扰。
class UnifiedCapsuleRefreshBus {
  const UnifiedCapsuleRefreshBus._();

  static Object? _owner;
  static UnifiedCapsuleRefreshHandler? _handler;

  static void register(Object owner, UnifiedCapsuleRefreshHandler handler) {
    _owner = owner;
    _handler = handler;
  }

  static void unregister(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _handler = null;
  }

  static void trigger() {
    final handler = _handler;
    if (handler == null) return;
    unawaited(handler());
  }
}

/// 页面级刷新作用域：双击任意一个底部胶囊按钮时，把当前页面滚回顶部，
/// 并触发当前页面里负责刷新的逻辑。
///
/// 默认会查找子树里正在使用的 [RefreshIndicatorState] 并调用其 show()，
/// 这样各页面原有的下拉刷新逻辑（加载第一页 / 重新取数据）都会被复用；
/// 对于没有下拉刷新指示器的静态页面，可用 [onRefresh] 提供兜底刷新。
class UnifiedCapsuleRefreshScope extends StatefulWidget {
  const UnifiedCapsuleRefreshScope({
    super.key,
    required this.child,
    this.active = true,
    this.onRefresh,
  });

  final Widget child;
  final bool active;
  final UnifiedCapsuleRefreshHandler? onRefresh;

  @override
  State<UnifiedCapsuleRefreshScope> createState() =>
      _UnifiedCapsuleRefreshScopeState();
}

class _UnifiedCapsuleRefreshScopeState
    extends State<UnifiedCapsuleRefreshScope> {
  bool _registered = false;
  bool _inheritedActive = true;

  bool get _effectiveActive => widget.active && _inheritedActive;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inheritedActive = UnifiedCapsuleRefreshActive.maybeOf(context) ?? true;
    _syncRegistration();
  }

  @override
  void didUpdateWidget(covariant UnifiedCapsuleRefreshScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRegistration();
  }

  @override
  void dispose() {
    if (_registered) {
      UnifiedCapsuleRefreshBus.unregister(this);
      _registered = false;
    }
    super.dispose();
  }

  void _syncRegistration() {
    if (!mounted) return;
    final active = _effectiveActive;
    if (active && !_registered) {
      _registered = true;
      UnifiedCapsuleRefreshBus.register(this, _handleRefresh);
    } else if (!active && _registered) {
      _registered = false;
      UnifiedCapsuleRefreshBus.unregister(this);
    }
  }

  Future<void> _handleRefresh() async {
    if (!mounted || !_effectiveActive) return;

    final scrollables = <ScrollableState>[];
    final targets = <UnifiedCapsuleRefreshTarget>[];
    final indicators = <RefreshIndicatorState>[];
    final pullRefreshers = <PullRefreshState>[];

    void collect(Element element) {
      if (element is StatefulElement) {
        final state = element.state;
        if (state is ScrollableState && state.mounted) {
          scrollables.add(state);
        } else if (state is UnifiedCapsuleRefreshTarget && state.mounted) {
          targets.add(state as UnifiedCapsuleRefreshTarget);
        } else if (state is RefreshIndicatorState && state.mounted) {
          indicators.add(state);
        } else if (state is PullRefreshState && state.mounted) {
          pullRefreshers.add(state);
        }
      }
      element.visitChildren(collect);
    }

    final root = context as Element;
    root.visitChildren(collect);

    // 先回到顶部：对所有带滚动条且不在顶部的纵向列表执行快速回顶。
    for (final scrollable in scrollables) {
      if (!scrollable.mounted) continue;
      final position = scrollable.position;
      if (position.axis != Axis.vertical || !position.hasPixels) continue;
      final target = position.minScrollExtent;
      if (position.pixels <= target + 0.5) continue;
      unawaited(
        position
            .animateTo(
              target,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            )
            .catchError((_) {}),
      );
    }

    // 页面明确提供的刷新入口优先级最高。
    if (targets.isNotEmpty) {
      try {
        await targets.first.refreshFromCapsule();
      } catch (_) {}
      return;
    }

    // 再触发原有下拉刷新逻辑；同一作用域通常只有一个 RefreshIndicator。
    if (indicators.isNotEmpty) {
      try {
        await indicators.first.show();
      } catch (_) {
        // 刷新失败由页面自身错误态或提示处理。
      }
      return;
    }

    // 里番片源等页面使用自定义 PullRefresh，也复用它的刷新动画与回调。
    if (pullRefreshers.isNotEmpty) {
      try {
        await pullRefreshers.first.show();
      } catch (_) {}
      return;
    }

    final fallback = widget.onRefresh;
    if (fallback != null) {
      try {
        await fallback();
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

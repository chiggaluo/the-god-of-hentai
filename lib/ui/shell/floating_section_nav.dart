import 'package:flutter/material.dart';

import '../../kiko/src/widgets/liquid_glass.dart';
import '../../kiko/src/widgets/liquid_glass_layout.dart';
import '../unified/capsule_refresh.dart';
import '../unified/unified_chrome.dart';

/// 全局底部大胶囊与模块子导航胶囊共用的几何常量。
///
/// 模块子导航固定浮在全局底部胶囊正上方；不参与左侧抽屉/收起逻辑。
class FloatingSectionNavMetrics {
  const FloatingSectionNavMetrics._();

  /// 子导航胶囊高度（含上下内边距）。
  static const double navHeight = 52;

  /// 全局底部大胶囊高度与距底部安全区的距离。
  static const double globalCapsuleHeight = 64;
  static const double globalCapsuleBottomMargin = 10;

  /// 子导航与全局大胶囊之间的间距。
  static const double gapAboveGlobalCapsule = 16;

  /// 子导航上方留给页面内容的缓冲间距。
  static const double gapAboveNav = 8;

  /// 读取系统底部安全区。
  ///
  /// 统一外壳使用 `Scaffold(extendBody: true)`，其 body 的 MediaQuery 会
  /// 扣掉底部安全区，导致 `viewPadding.bottom` 变成 0；而全局底部胶囊本身
  /// 仍按真实系统安全区定位。这里同时读取平台视图的安全区，避免子导航下沉
  /// 到全局胶囊后面。
  static double systemBottomInset(BuildContext context) {
    final platformBottom = MediaQueryData.fromView(
      View.of(context),
    ).viewPadding.bottom;
    final inheritedBottom = MediaQuery.viewPaddingOf(context).bottom;
    return platformBottom > inheritedBottom ? platformBottom : inheritedBottom;
  }

  /// 子导航胶囊底边距屏幕底部的距离（包含底部安全区）。
  static double navBottomOffset(double safeBottom) =>
      safeBottom +
      globalCapsuleBottomMargin +
      globalCapsuleHeight +
      gapAboveGlobalCapsule;

  /// 底部浮层需要为页面内容预留的总高度（包含底部安全区）。
  static double bottomExtent(double safeBottom) =>
      navBottomOffset(safeBottom) + navHeight + gapAboveNav;
}

/// 页面底部滚动留白：在模块浮动子导航环境中避开整个底部浮层，否则保持原值。
double floatingSectionBottomInset(BuildContext context, {double minimum = 0}) {
  final dockInset = MediaQuery.paddingOf(context).bottom + 16;
  return dockInset > minimum ? dockInset : minimum;
}

/// 模块子导航的按钮配置。
class FloatingSectionNavItem {
  const FloatingSectionNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
}

/// 模块内的二级导航胶囊：固定浮在全局底部胶囊正上方。
///
/// 同时通过 [LiquidGlassDockScope] / [LiquidGlassDockMediaQuery] 向页面
/// 暴露底部浮层占用高度，让列表尾部、悬浮按钮和右下角控件避开胶囊。
class FloatingSectionNav extends StatefulWidget {
  const FloatingSectionNav({
    super.key,
    required this.items,
    required this.child,
    required this.accent,
  });

  final List<FloatingSectionNavItem> items;
  final Widget child;
  final Color accent;

  @override
  State<FloatingSectionNav> createState() => _FloatingSectionNavState();
}

class _FloatingSectionNavState extends State<FloatingSectionNav> {
  late final ValueNotifier<double> _dockExtent = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    unifiedVideoFullscreenActive.addListener(_syncDockExtent);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncDockExtent();
  }

  /// 全屏视频只保留视频画面：隐藏二级胶囊的同时收回它占用的底部留白，
  /// 避免全屏播放器仍被模块子导航的安全区顶高；退出全屏后自动恢复。
  void _syncDockExtent() {
    if (!mounted) return;
    final safeBottom = FloatingSectionNavMetrics.systemBottomInset(context);
    final next = unifiedVideoFullscreenActive.value
        ? 0.0
        : FloatingSectionNavMetrics.bottomExtent(safeBottom);
    if (_dockExtent.value != next) {
      _dockExtent.value = next;
    }
  }

  @override
  void dispose() {
    unifiedVideoFullscreenActive.removeListener(_syncDockExtent);
    _dockExtent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = FloatingSectionNavMetrics.systemBottomInset(context);
    return ValueListenableBuilder<bool>(
      valueListenable: unifiedVideoFullscreenActive,
      builder: (context, fullscreen, _) {
        return Stack(
          fit: StackFit.expand,
          children: [
            LiquidGlassDockScope(
              notifier: _dockExtent,
              child: LiquidGlassDockMediaQuery(child: widget.child),
            ),
            if (!fullscreen)
              Positioned(
                left: 10,
                right: 10,
                bottom: FloatingSectionNavMetrics.navBottomOffset(safeBottom),
                child: Center(
                  child: _SectionNavCapsule(
                    items: widget.items,
                    accent: widget.accent,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SectionNavCapsule extends StatelessWidget {
  const _SectionNavCapsule({required this.items, required this.accent});

  final List<FloatingSectionNavItem> items;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxWidth = (screenWidth - 20).clamp(200.0, double.infinity);
    final itemWidth = switch (items.length) {
      <= 3 => 68.0,
      <= 4 => 60.0,
      <= 5 => 54.0,
      <= 6 => 50.0,
      _ => 46.0,
    };
    final contentWidth = items.length * itemWidth + 12;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: KikoGlassSurface(
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          blur: 22,
          tintAlpha: 0.14,
          borderAlpha: 0.32,
          glowColor: accent,
          glowAlpha: 0.16,
          elevation: 14,
          child: SizedBox(
            width: contentWidth,
            height: FloatingSectionNavMetrics.navHeight - 10,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in items)
                  SizedBox(
                    width: itemWidth,
                    height: FloatingSectionNavMetrics.navHeight - 10,
                    child: _SectionNavButton(item: item, accent: accent),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionNavButton extends StatefulWidget {
  const _SectionNavButton({required this.item, required this.accent});

  final FloatingSectionNavItem item;
  final Color accent;

  @override
  State<_SectionNavButton> createState() => _SectionNavButtonState();
}

class _SectionNavButtonState extends State<_SectionNavButton> {
  DateTime? _lastTapAt;

  void _handleTap() {
    final item = widget.item;
    item.onTap();
    final now = DateTime.now();
    final last = _lastTapAt;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 360)) {
      _lastTapAt = null;
      // 连续点击两下二级胶囊：回到当前页面顶部并刷新。
      UnifiedCapsuleRefreshBus.trigger();
    } else {
      _lastTapAt = now;
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final accent = widget.accent;
    final selected = item.selected;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1.5),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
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
                    color: accent.withValues(alpha: 0.20),
                    blurRadius: 14,
                    spreadRadius: -4,
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: _handleTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  selected ? item.selectedIcon : item.icon,
                  size: 19,
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.66),
                ),
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      item.label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.05,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.66),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

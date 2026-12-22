import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 左侧胶囊导航抽屉：默认展开，可向左滑动收起；收起后左边缘会留出手柄，
/// 点击手柄或向右滑动即可重新展开。
///
/// 每个一级模块各自持有一份状态，主壳体的 IndexedStack 会保留它们，所以在
/// 漫画/音声之间切换时抽屉的展开状态不会丢失。
class CollapsibleLeftRail extends StatefulWidget {
  const CollapsibleLeftRail({
    super.key,
    required this.rail,
    required this.child,
    this.railWidth = 82,
    this.initialExpanded = true,
    this.railPadding = const EdgeInsets.fromLTRB(14, 18, 10, 118),
    this.collapsedInset = 22,
  });

  final Widget rail;
  final Widget child;
  final double railWidth;
  final bool initialExpanded;
  final EdgeInsets railPadding;
  final double collapsedInset;

  @override
  State<CollapsibleLeftRail> createState() => _CollapsibleLeftRailState();
}

class _CollapsibleLeftRailState extends State<CollapsibleLeftRail> {
  late bool _expanded = widget.initialExpanded;
  double _dragDistance = 0;

  static const _duration = Duration(milliseconds: 240);
  static const _curve = Curves.easeOutCubic;

  void _setExpanded(bool value) {
    if (_expanded == value) return;
    HapticFeedback.selectionClick();
    setState(() => _expanded = value);
  }

  void _onDragStart(DragStartDetails _) {
    _dragDistance = 0;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _dragDistance += details.primaryDelta ?? 0;
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_expanded) {
      if (_dragDistance < -24 || velocity < -280) _setExpanded(false);
    } else {
      if (_dragDistance > 24 || velocity > 280) _setExpanded(true);
    }
    _dragDistance = 0;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final sideSafe = media.padding.left;
    final expandedInset =
        sideSafe +
        widget.railPadding.left +
        widget.railWidth +
        widget.railPadding.right;

    final collapseTab = Positioned(
      right: 0,
      top: 0,
      bottom: 0,
      child: Center(
        child: Tooltip(
          message: '收起侧边栏',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _setExpanded(false),
            child: Container(
              width: 13,
              height: 48,
              decoration: BoxDecoration(
                color: const Color(0xFF0B111C).withValues(alpha: 0.62),
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(10),
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.24),
                  width: 0.6,
                ),
              ),
              child: Icon(
                Icons.chevron_left_rounded,
                size: 16,
                color: Colors.white.withValues(alpha: 0.86),
              ),
            ),
          ),
        ),
      ),
    );

    final railLayer = Positioned(
      left: 0,
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_expanded,
        child: AnimatedSlide(
          offset: _expanded ? Offset.zero : const Offset(-1.25, 0),
          duration: _duration,
          curve: _curve,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: _onDragStart,
            onHorizontalDragUpdate: _onDragUpdate,
            onHorizontalDragEnd: _onDragEnd,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: widget.railPadding,
                child: SizedBox(
                  width: widget.railWidth,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(child: widget.rail),
                      collapseTab,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final edgeHandle = Positioned(
      left: sideSafe,
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: _expanded,
        child: AnimatedOpacity(
          opacity: _expanded ? 0 : 1,
          duration: const Duration(milliseconds: 180),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _setExpanded(true),
            onHorizontalDragStart: _onDragStart,
            onHorizontalDragUpdate: _onDragUpdate,
            onHorizontalDragEnd: _onDragEnd,
            child: SizedBox(
              width: 26,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Tooltip(
                  message: '展开侧边栏',
                  child: Container(
                    width: 20,
                    height: 64,
                    decoration: BoxDecoration(
                      color: const Color(0xFF111827).withValues(alpha: 0.80),
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(16),
                      ),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.26),
                        width: 0.8,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 12,
                          offset: const Offset(2, 4),
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: Colors.white.withValues(alpha: 0.88),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return SizedBox.expand(
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(
            child: AnimatedPadding(
              duration: _duration,
              curve: _curve,
              padding: EdgeInsets.only(
                left: _expanded
                    ? expandedInset
                    : sideSafe + widget.collapsedInset,
              ),
              child: widget.child,
            ),
          ),
          railLayer,
          edgeHandle,
        ],
      ),
    );
  }
}
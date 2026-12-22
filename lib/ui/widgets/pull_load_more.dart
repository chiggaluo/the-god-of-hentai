import 'dart:async';

import 'package:flutter/material.dart';

/// 全局滚动增强：到达列表底部后继续「上拉」，松手加载下一页。
///
/// 与顶部下拉刷新（PullRefresh / RefreshIndicator）配套使用，
/// 里番3D、漫画、音声以及后续 JAV / 欧美板块共用同一套交互反馈。
class PullLoadMore extends StatefulWidget {
  const PullLoadMore({
    super.key,
    required this.child,
    required this.onLoadMore,
    this.hasMore = true,
    this.loading = false,
    this.triggerThreshold = 88,
    this.promptText = '继续上拉加载下一页',
    this.releaseText = '松开加载下一页',
    this.loadingText = '正在加载下一页…',
  });

  final Widget child;
  final FutureOr<void> Function()? onLoadMore;
  final bool hasMore;
  final bool loading;
  final double triggerThreshold;
  final String promptText;
  final String releaseText;
  final String loadingText;

  @override
  State<PullLoadMore> createState() => _PullLoadMoreState();
}

class _PullLoadMoreState extends State<PullLoadMore> {
  double _overscroll = 0;
  bool _triggered = false;
  bool _dragging = false;

  bool get _canPull =>
      widget.hasMore && !widget.loading && widget.onLoadMore != null;

  @override
  Widget build(BuildContext context) {
    final visible = (_overscroll > 0 && _canPull) || widget.loading;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _handleScroll,
          child: widget.child,
        ),
        if (visible)
          Positioned(
            left: 18,
            right: 18,
            bottom: 16,
            child: IgnorePointer(
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xE61A2334),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 16,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Opacity(
                      opacity: widget.loading
                          ? 1
                          : (_overscroll / widget.triggerThreshold).clamp(
                              0.35,
                              1.0,
                            ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.loading)
                            const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else
                            Icon(
                              _triggered
                                  ? Icons.arrow_circle_up_rounded
                                  : Icons.keyboard_double_arrow_up_rounded,
                              size: 19,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          const SizedBox(width: 8),
                          Text(
                            widget.loading
                                ? widget.loadingText
                                : (_triggered
                                      ? widget.releaseText
                                      : widget.promptText),
                            style: TextStyle(
                              color: _triggered || widget.loading
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.white.withValues(alpha: 0.88),
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (!_canPull) {
      if (_overscroll > 0 || _triggered || _dragging) _reset();
      return false;
    }
    if (notification is ScrollStartNotification) {
      if (_overscroll > 0 || _triggered) _reset();
      _dragging = notification.dragDetails != null;
      return false;
    }
    if (notification is OverscrollNotification) {
      if (notification.dragDetails != null) _dragging = true;
      if (_dragging &&
          notification.overscroll > 0 &&
          _atBottom(notification.metrics)) {
        _update(
          (_overscroll + notification.overscroll).clamp(0.0, 140.0),
        );
      }
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      if (notification.dragDetails != null) {
        _dragging = true;
      } else if (_dragging) {
        // 松手后的回弹阶段保留已打到的触发状态，等待 ScrollEnd 统一处理。
        _dragging = false;
      }
      final bottomOverscroll = notification.metrics.pixels >
              notification.metrics.maxScrollExtent
          ? notification.metrics.pixels -
                notification.metrics.maxScrollExtent
          : 0.0;
      if (notification.dragDetails != null && bottomOverscroll > 0) {
        _update((bottomOverscroll * 1.4).clamp(0.0, 140.0));
      } else if (notification.dragDetails != null &&
          _overscroll > 0 &&
          bottomOverscroll <= 0) {
        _reset(keepDragging: true);
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      final shouldTrigger = _triggered;
      _reset();
      if (shouldTrigger) {
        final result = widget.onLoadMore?.call();
        if (result is Future) unawaited(result);
      }
    }
    return false;
  }

  bool _atBottom(ScrollMetrics metrics) =>
      metrics.extentAfter <= 0.5 ||
      metrics.pixels >= metrics.maxScrollExtent;

  void _update(double value) {
    final clamped = value.clamp(0.0, 140.0);
    final triggered = clamped >= widget.triggerThreshold;
    if (clamped == _overscroll && triggered == _triggered) return;
    setState(() {
      _overscroll = clamped;
      _triggered = triggered;
    });
  }

  void _reset({bool keepDragging = false}) {
    if (_overscroll == 0 &&
        !_triggered &&
        _dragging == keepDragging) {
      return;
    }
    setState(() {
      _overscroll = 0;
      _triggered = false;
      if (!keepDragging) _dragging = false;
    });
  }
}
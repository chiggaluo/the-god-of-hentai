import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

/// 全局小播放器的自定义位置（绝对逻辑像素，屏幕左上角为原点）。
/// null 表示使用默认位置（左下角，避开底部胶囊栏）。
class MiniPlayerPositionNotifier extends StateNotifier<Offset?> {
  MiniPlayerPositionNotifier() : super(null);

  static const double defaultLeft = 108;
  static const double defaultBottom = 104;
  static const double edgeMargin = 8;

  static Offset defaultPositionFor(Size screen, {double height = 100}) {
    final top = (screen.height - defaultBottom - height).clamp(
      edgeMargin,
      double.infinity,
    );
    return Offset(defaultLeft, top);
  }

  void moveBy(
    Offset delta, {
    required Size screen,
    required double width,
    double height = 100,
  }) {
    final current = state ?? defaultPositionFor(screen, height: height);
    final maxLeft = (screen.width - width - edgeMargin).clamp(
      edgeMargin,
      double.infinity,
    );
    final maxTop = (screen.height - height - edgeMargin).clamp(
      edgeMargin,
      double.infinity,
    );
    final next = Offset(
      (current.dx + delta.dx).clamp(edgeMargin, maxLeft),
      (current.dy + delta.dy).clamp(edgeMargin, maxTop),
    );
    state = next;
  }

  void reset() {
    state = null;
  }
}

final miniPlayerPositionProvider =
    StateNotifierProvider<MiniPlayerPositionNotifier, Offset?>((ref) {
      return MiniPlayerPositionNotifier();
    });
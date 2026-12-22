import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

/// 全局小播放器的自定义位置（绝对逻辑像素，屏幕左上角为原点）。
/// null 表示使用默认位置（左下角，避开底部胶囊栏）。
class MiniPlayerPositionNotifier extends StateNotifier<Offset?> {
  MiniPlayerPositionNotifier() : super(null);

  static const double defaultLeft = 108;
  static const double defaultBottom = 104;
  static const double edgeMargin = 8;

  /// 与统一外壳底部胶囊的几何尺寸保持一致：
  /// 胶囊高 64 + 距底部安全区外 10 + 小播放器与胶囊之间留 12 的间距。
  static const double capsuleHeight = 64;
  static const double capsuleBottomMargin = 10;
  static const double capsuleGap = 12;

  /// 小播放器默认按约 100 高的外框预留位置（实际高度随歌词行数在 72~96 变化）。
  static const double defaultPlayerHeight = 100;

  static double bottomClearanceFor(double safeBottom) {
    return safeBottom + capsuleHeight + capsuleBottomMargin + capsuleGap;
  }

  static Offset defaultPositionFor(
    Size screen, {
    double height = defaultPlayerHeight,
    double bottomClearance = defaultBottom,
  }) {
    final top = (screen.height - bottomClearance - height).clamp(
      edgeMargin,
      double.infinity,
    );
    return Offset(defaultLeft, top);
  }

  void moveBy(
    Offset delta, {
    required Size screen,
    required double width,
    double height = defaultPlayerHeight,
    double bottomClearance = defaultBottom,
  }) {
    final current =
        state ??
        defaultPositionFor(
          screen,
          height: height,
          bottomClearance: bottomClearance,
        );
    final maxLeft = (screen.width - width - edgeMargin).clamp(
      edgeMargin,
      double.infinity,
    );
    final maxTop = (screen.height - bottomClearance - height).clamp(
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

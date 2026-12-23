const double kDragSeekSpanMs = 120000;

/// 根据横向拖动距离计算目标播放位置。
///
/// 拖过整个宽度最多对应 [kDragSeekSpanMs]（两分钟），视频更短时不超过总时长。
double dragSeekTarget({
  required double baseMs,
  required double deltaX,
  required double width,
  required double durationMs,
}) {
  if (durationMs <= 0) return 0;
  final safeWidth = width > 0 ? width : 1;
  final span = durationMs < kDragSeekSpanMs ? durationMs : kDragSeekSpanMs;
  final target = baseMs + deltaX / safeWidth * span;
  if (target < 0) return 0;
  if (target > durationMs) return durationMs;
  return target;
}

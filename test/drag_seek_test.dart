import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/ui/player/drag_seek.dart';

void main() {
  group('dragSeekTarget', () {
    test('横向拖过四分之一宽度对应两分钟跨度的四分之一', () {
      expect(
        dragSeekTarget(
          baseMs: 10000,
          deltaX: 120,
          width: 480,
          durationMs: 600000,
        ),
        40000,
      );
    });

    test('短于两分钟的视频按总时长计算跨度', () {
      expect(
        dragSeekTarget(
          baseMs: 5000,
          deltaX: 240,
          width: 480,
          durationMs: 30000,
        ),
        20000,
      );
    });

    test('向左和向右拖动都不会超出边界', () {
      expect(
        dragSeekTarget(
          baseMs: 3000,
          deltaX: -480,
          width: 480,
          durationMs: 600000,
        ),
        0,
      );
      expect(
        dragSeekTarget(
          baseMs: 590000,
          deltaX: 480,
          width: 480,
          durationMs: 600000,
        ),
        600000,
      );
    });

    test('无时长或异常宽度时安全返回', () {
      expect(
        dragSeekTarget(baseMs: 100, deltaX: 50, width: 0, durationMs: 0),
        0,
      );
      expect(
        dragSeekTarget(baseMs: 1000, deltaX: 0, width: 0, durationMs: 60000),
        1000,
      );
    });
  });
}

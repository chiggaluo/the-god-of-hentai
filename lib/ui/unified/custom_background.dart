import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as ui_image;
import 'package:path_provider/path_provider.dart';

/// 背景图可读性分析结果。
///
/// [p90Luma] 取亮度最高的 10% 像素阈值，用来覆盖画面里局部很亮的区域，
/// 避免只看平均亮度导致亮斑处的白字看不清。
class BackgroundReadability {
  const BackgroundReadability({
    required this.averageLuma,
    required this.p90Luma,
  });

  const BackgroundReadability.fallback()
      : averageLuma = 0.5,
        p90Luma = 0.7;

  final double averageLuma;
  final double p90Luma;

  /// 全局深色遮罩不透明度：让最亮区域叠加遮罩后仍落到足够暗的亮度，
  /// 保证白色主文字和次级文字都能稳定看清，同时尽量保留深色背景原貌。
  double get scrimOpacity {
    const targetLuma = 48.0;
    const minOpacity = 0.28;
    const maxOpacity = 0.84;
    double needed(double luma255) {
      if (luma255 <= targetLuma) return minOpacity;
      return 1.0 - targetLuma / luma255;
    }

    final peak = p90Luma.clamp(0.0, 1.0) * 255.0;
    final avg = averageLuma.clamp(0.0, 1.0) * 255.0;
    return math
        .max(needed(peak), needed(avg))
        .clamp(minOpacity, maxOpacity)
        .toDouble();
  }
}

/// 在后台 isolate 里采样分析背景图亮度，避免保存/启动时阻塞主线程。
BackgroundReadability analyzeBackgroundReadability(Uint8List bytes) {
  try {
    final image = ui_image.decodeImage(bytes);
    if (image == null || image.width <= 0 || image.height <= 0) {
      return const BackgroundReadability.fallback();
    }
    final hist = List<int>.filled(256, 0);
    var sum = 0.0;
    var count = 0;
    final stepX = math.max(1, (image.width / 160).ceil());
    final stepY = math.max(1, (image.height / 260).ceil());
    for (var y = 0; y < image.height; y += stepY) {
      for (var x = 0; x < image.width; x += stepX) {
        final pixel = image.getPixel(x, y);
        if (pixel.a <= 8) continue;
        final luma =
            0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b;
        final bin = luma.round().clamp(0, 255).toInt();
        hist[bin]++;
        sum += bin;
        count++;
      }
    }
    if (count == 0) return const BackgroundReadability.fallback();
    final average = (sum / count / 255.0).clamp(0.0, 1.0).toDouble();
    final target = count * 0.90;
    var accumulated = 0;
    var p90 = 255;
    for (var i = 0; i < 256; i++) {
      accumulated += hist[i];
      if (accumulated >= target) {
        p90 = i;
        break;
      }
    }
    return BackgroundReadability(
      averageLuma: average,
      p90Luma: (p90 / 255.0).clamp(0.0, 1.0).toDouble(),
    );
  } catch (_) {
    return const BackgroundReadability.fallback();
  }
}

/// 全局界面背景图：保存在应用支持目录，重启后自动恢复。
class CustomBackgroundNotifier extends StateNotifier<Uint8List?> {
  CustomBackgroundNotifier() : super(null) {
    _load();
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(
      '${dir.path}${Platform.pathSeparator}custom_app_background.jpg',
    );
  }

  Future<void> _load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;
      if (mounted) state = bytes;
    } catch (_) {
      // 读取失败时使用内置背景。
    }
  }

  Future<void> setBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return;
    state = bytes;
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {
      // 写入失败时本次会话仍保留新背景。
    }
  }

  Future<void> reset() async {
    state = null;
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 忽略删除失败。
    }
  }
}

final customBackgroundProvider =
    StateNotifierProvider<CustomBackgroundNotifier, Uint8List?>((ref) {
      return CustomBackgroundNotifier();
    });

/// 随自定义背景图自动更新的可读性分析；未设置背景时为深色默认底，不需要遮罩。
final backgroundReadabilityProvider =
    FutureProvider<BackgroundReadability>((ref) async {
  final bytes = ref.watch(customBackgroundProvider);
  if (bytes == null) {
    return const BackgroundReadability(averageLuma: 0, p90Luma: 0);
  }
  try {
    final values = await Isolate.run<List<double>>(() {
      final result = analyzeBackgroundReadability(bytes);
      return [result.averageLuma, result.p90Luma];
    });
    return BackgroundReadability(
      averageLuma: values[0],
      p90Luma: values[1],
    );
  } catch (_) {
    return const BackgroundReadability.fallback();
  }
});

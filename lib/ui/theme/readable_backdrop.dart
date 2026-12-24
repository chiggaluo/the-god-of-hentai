import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../unified/custom_background.dart';

/// 全局可读性背景层。
///
/// 任何自定义背景图都会根据自身亮度自动叠加一层深色遮罩：深色图片只轻微
/// 压暗，保留原图；亮色/高对比图片则自动加强遮罩，确保上面的白色文字不会
/// 与背景混在一起。顶部和底部再补一点渐变压暗，照顾顶栏与底部胶囊。
class ReadableBackground extends ConsumerWidget {
  const ReadableBackground({
    super.key,
    required this.fallback,
    this.edgeVignette = true,
  });

  /// 未设置自定义背景图时显示的默认背景。
  final Widget fallback;

  /// 是否在顶部/底部叠加渐变暗角。
  final bool edgeVignette;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(customBackgroundProvider);
    if (bytes == null) return fallback;
    final readability =
        ref.watch(backgroundReadabilityProvider).valueOrNull ??
        const BackgroundReadability.fallback();
    final scrim = readability.scrimOpacity;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.high,
          ),
          ColoredBox(color: Colors.black.withValues(alpha: scrim)),
          if (edgeVignette)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x38000000),
                    Color(0x00000000),
                    Color(0x00000000),
                    Color(0x4D000000),
                  ],
                  stops: [0.0, 0.22, 0.70, 1.0],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../kiko/src/widgets/liquid_glass.dart';
import '../../local_store.dart';

/// 浏览界面右下角的封面缩放控制：加号放大、减号缩小。
/// 右键（手机端长按）恢复默认 100%；设置写入全局 LocalStore，后续 JAV / 欧美共用。
class CoverZoomControl extends StatelessWidget {
  const CoverZoomControl({
    super.key,
    required this.store,
    this.right = 18,
    this.bottom = 18,
  });

  final LocalStore store;
  final double right;
  final double bottom;

  Future<void> _step(double delta) {
    final next = (store.coverScale + delta).clamp(
      globalCoverScaleMin,
      globalCoverScaleMax,
    );
    return store.setCoverScale(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = store.coverScale;
    final canGrow = scale < globalCoverScaleMax - 0.001;
    final canShrink = scale > globalCoverScaleMin + 0.001;

    Widget button({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback? onTap,
    }) {
      return Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          child: InkResponse(
            key: key,
            onTap: onTap,
            onLongPress: onTap == null ? null : () => store.setCoverScale(globalCoverScaleDefault),
            onSecondaryTap: onTap == null
                ? null
                : () => store.setCoverScale(globalCoverScaleDefault),
            radius: 26,
            containedInkWell: false,
            child: SizedBox(
              width: 46,
              height: 46,
              child: Icon(
                icon,
                size: 24,
                color: onTap == null
                    ? Colors.white.withValues(alpha: 0.28)
                    : Colors.white.withValues(alpha: 0.92),
              ),
            ),
          ),
        ),
      );
    }

    return Positioned(
      right: right,
      bottom: bottom,
      child: KikoGlassSurface(
        borderRadius: BorderRadius.circular(26),
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        tintAlpha: 0.12,
        borderAlpha: 0.32,
        elevation: 10,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(
              key: const ValueKey('cover-zoom-in'),
              icon: Icons.add_rounded,
              tooltip: '放大封面',
              onTap: canGrow ? () => _step(globalCoverScaleStep) : null,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${(scale * 100).round()}%',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ),
            button(
              key: const ValueKey('cover-zoom-out'),
              icon: Icons.remove_rounded,
              tooltip: '缩小封面',
              onTap: canShrink ? () => _step(-globalCoverScaleStep) : null,
            ),
          ],
        ),
      ),
    );
  }
}
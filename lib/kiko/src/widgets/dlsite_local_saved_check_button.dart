import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/dlsite_saved_provider.dart';
import '../utils/dlsite_saved_lookup.dart';
import '../utils/rj_code_utils.dart';

/// 检测作品是否已加入本软件的 DLsite 本地收藏夹。
///
/// 与 DLsite 详情页的 ASMR.one / Japanese ASMR 红绿检测按钮保持同一视觉语言：
/// 绿色 = 已收藏，红色 = 未收藏。
class DlsiteLocalSavedCheckButton extends ConsumerWidget {
  final String rjCode;
  final VoidCallback? onPressed;

  /// 紧凑竖排样式，供多个来源检测按钮并排展示。
  final bool compact;

  const DlsiteLocalSavedCheckButton({
    super.key,
    required this.rjCode,
    this.onPressed,
    this.compact = false,
  });

  static const _foundColor = Color(0xFF2E7D32);
  static const _missingColor = Color(0xFFC62828);
  static const _unknownColor = Color(0xFF757575);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final saved = ref.watch(dlsiteSavedWorksProvider);
    final hasRj = RjCodeUtils.normalizeInput(rjCode) != null;
    final matched = findDlsiteSavedWork(saved, rjCode);

    Color color;
    String status;
    IconData icon;
    if (!hasRj) {
      color = _unknownColor;
      status = '无法识别';
      icon = Icons.help_outline_rounded;
    } else if (matched != null) {
      color = _foundColor;
      status = '已收藏';
      icon = Icons.check_circle_rounded;
    } else {
      color = _missingColor;
      status = '未收藏';
      icon = Icons.cancel_rounded;
    }

    final tooltip = [
      'DLsite 本地收藏',
      if (matched != null) '${matched.id} · ${matched.title}',
      status,
      if (onPressed != null) '点击打开 DLsite 本地收藏夹',
    ].join('\n');

    if (compact) {
      return Tooltip(
        message: tooltip,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            disabledBackgroundColor: color,
            disabledForegroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: Colors.white),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'DLsite',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Colors.white.withValues(alpha: 0.95),
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Tooltip(
      message: tooltip,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          disabledBackgroundColor: color,
          disabledForegroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: Colors.white),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'DLsite 本地收藏 · $status',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

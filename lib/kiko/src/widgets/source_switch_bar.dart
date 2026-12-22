import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/content_source_provider.dart';
import '../../l10n/app_localizations.dart';
import 'liquid_glass.dart';

/// 主页顶部的内容源切换：只保留 ASMR.one、Japanese ASMR、DLsite 音声 三个大类。
/// 外层与选中项均为透明液态玻璃，与底部胶囊导航保持同一质感。
class SourceSwitchBar extends ConsumerWidget {
  final EdgeInsetsGeometry padding;

  const SourceSwitchBar({super.key, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(contentSourceProvider);
    final theme = Theme.of(context);
    final s = S.of(context);

    Widget buildTab(ContentSource source, String label, IconData icon) {
      final selected = current == source;
      final content = Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected
                    ? Colors.white
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 13.5,
                    color: selected
                        ? Colors.white
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      final tap = InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          if (current != source) {
            ref.read(contentSourceProvider.notifier).state = source;
          }
        },
        child: content,
      );
      return Expanded(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: selected
                ? Colors.white.withValues(alpha: 0.15)
                : Colors.transparent,
            border: Border.all(
              color: selected
                  ? Colors.white.withValues(alpha: 0.30)
                  : Colors.transparent,
              width: 0.8,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: theme.colorScheme.primary.withValues(alpha: 0.16),
                      blurRadius: 14,
                      spreadRadius: -4,
                    ),
                  ]
                : null,
          ),
          child: Material(color: Colors.transparent, child: tap),
        ),
      );
    }

    return Padding(
      padding: padding,
      child: KikoGlassSurface(
        borderRadius: BorderRadius.circular(24),
        padding: const EdgeInsets.all(4),
        blur: 22,
        tintAlpha: 0.09,
        borderAlpha: 0.30,
        elevation: 16,
        child: SizedBox(
          height: 38,
          child: Row(
            children: [
              buildTab(
                ContentSource.asmrOne,
                s.sourceAsmrOne,
                Icons.headphones_rounded,
              ),
              buildTab(
                ContentSource.japaneseAsmr,
                s.sourceJapaneseAsmr,
                Icons.translate_rounded,
              ),
              buildTab(
                ContentSource.dlsite,
                'DLsite 音声',
                Icons.storefront_rounded,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
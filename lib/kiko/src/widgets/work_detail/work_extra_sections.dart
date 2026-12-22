import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../models/work.dart';
import '../../providers/auth_provider.dart';
import '../../providers/local_marks_provider.dart';
import '../../providers/work_selection_provider.dart';
import 'work_detail_section_title.dart';

class WorkReleaseDateSection extends StatelessWidget {
  const WorkReleaseDateSection({
    super.key,
    this.release,
    this.visible = true,
  });

  final String? release;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    if (!visible || release == null || release!.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WorkDetailSectionTitle(S.of(context).releaseDate),
        const SizedBox(height: 8),
        Text(
          release!.split('T').first,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 14,
              ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

class OtherLanguageEditionsSection extends ConsumerWidget {
  const OtherLanguageEditionsSection({
    super.key,
    this.editions,
    this.currentWork,
    this.onEditionSelected,
  });

  final List<OtherLanguageEdition>? editions;
  final Work? currentWork;
  final ValueChanged<OtherLanguageEdition>? onEditionSelected;

  bool get _hasEditions => editions != null && editions!.isNotEmpty;

  static const Color selectedGreen = Color(0xFF16A36A);
  static const Color unselectedRed = Color(0xFFD32F2F);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!_hasEditions) return const SizedBox.shrink();
    final marks = ref.watch(localMarksProvider);
    final selection = ref.watch(workSelectionProvider);
    final auth = ref.watch(authProvider);
    if ((auth.host ?? '').isNotEmpty &&
        (auth.token ?? '').isNotEmpty &&
        !selection.remoteLoaded &&
        !selection.remoteLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(workSelectionProvider.notifier).ensureLoaded();
      });
    }

    final current = currentWork;
    final currentSelected = current == null
        ? null
        : isAsmrWorkSelected(current, marks, selection);
    var otherSelectedCount = 0;
    for (final edition in editions!) {
      final pseudo = Work(
        id: edition.id,
        title: edition.title,
        sourceId: edition.sourceId,
      );
      if (isAsmrWorkSelected(pseudo, marks, selection)) {
        otherSelectedCount++;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            WorkDetailSectionTitle(S.of(context).otherEditions),
            const Spacer(),
            const _LegendDot(color: selectedGreen, label: '已收藏/标记'),
            const SizedBox(width: 8),
            const _LegendDot(color: unselectedRed, label: '未标记'),
          ],
        ),
        const SizedBox(height: 8),
        if (current != null || otherSelectedCount > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              otherSelectedCount > 0
                  ? '提醒：已收藏本作品的其他语言版本（$otherSelectedCount 个），请留意不要重复收藏。'
                  : '提醒：尚未收藏本作品的其他语言版本。',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: otherSelectedCount > 0
                    ? selectedGreen
                    : unselectedRed,
              ),
            ),
          ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (current != null)
              _OtherLanguageEditionChip(
                label: '当前版本',
                selected: currentSelected ?? false,
                onTap: null,
              ),
            ...editions!.map((edition) {
              final pseudo = Work(
                id: edition.id,
                title: edition.title,
                sourceId: edition.sourceId,
              );
              final selected = isAsmrWorkSelected(pseudo, marks, selection);
              return _OtherLanguageEditionChip(
                label: '「${edition.lang}」',
                selected: selected,
                onTap: onEditionSelected == null
                    ? null
                    : () => onEditionSelected!(edition),
              );
            }),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _OtherLanguageEditionChip extends StatelessWidget {
  const _OtherLanguageEditionChip({
    required this.label,
    required this.selected,
    this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? OtherLanguageEditionsSection.selectedGreen
        : OtherLanguageEditionsSection.unselectedRed;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color, width: 1.4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.check_circle : Icons.cancel_outlined,
              size: 14,
              color: color,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color.lerp(color, Colors.white, 0.55),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

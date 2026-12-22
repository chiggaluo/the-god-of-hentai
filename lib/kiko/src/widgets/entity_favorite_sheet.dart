import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/content_favorites_provider.dart';

const Color favoriteHighlightColor = Color(0xFFD32F2F);

List<String> _dedupeEntities(Iterable<String> raw, {bool splitCv = false}) {
  final out = <String>[];
  final seen = <String>{};
  for (final item in raw) {
    final pieces = splitCv
        ? ContentFavoritesNotifier.splitCvTokens(item)
        : [item.trim()];
    for (final piece in pieces) {
      final trimmed = piece.trim();
      if (trimmed.isEmpty) continue;
      final key = ContentFavoritesNotifier.normalizeValue(trimmed);
      if (seen.add(key)) out.add(trimmed);
    }
  }
  return out;
}

/// 作品详情页里的「兴趣偏好」区域：社团 / CV / Tag 均可点按收藏或取消。
class EntityFavoriteInlineSection extends ConsumerWidget {
  final String? circle;
  final Iterable<String> cvs;
  final Iterable<String> tags;
  final EdgeInsetsGeometry padding;

  const EntityFavoriteInlineSection({
    super.key,
    this.circle,
    this.cvs = const [],
    this.tags = const [],
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final fav = ref.watch(contentFavoritesProvider);
    final circleText = (circle ?? '').trim();
    final cvList = _dedupeEntities(cvs, splitCv: true);
    final tagList = _dedupeEntities(tags);
    if (circleText.isEmpty && cvList.isEmpty && tagList.isEmpty) {
      return const SizedBox.shrink();
    }

    Widget chip(FavoriteEntityType type, String value) {
      final selected = fav.isFavorite(type, value);
      return FilterChip(
        label: Text(value),
        selected: selected,
        showCheckmark: false,
        avatar: Icon(
          selected ? Icons.bookmark : Icons.bookmark_add_outlined,
          size: 16,
          color: selected ? favoriteHighlightColor : theme.colorScheme.outline,
        ),
        side: BorderSide(
          color: selected
              ? favoriteHighlightColor
              : theme.colorScheme.outlineVariant,
        ),
        selectedColor: favoriteHighlightColor.withValues(alpha: 0.14),
        backgroundColor: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        labelStyle: theme.textTheme.labelMedium?.copyWith(
          color: selected
              ? favoriteHighlightColor
              : theme.colorScheme.onSurfaceVariant,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
        onSelected: (_) =>
            ref.read(contentFavoritesProvider.notifier).toggle(type, value),
      );
    }

    Widget group(
      IconData icon,
      String label,
      FavoriteEntityType type,
      List<String> values,
    ) {
      if (values.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 58,
              child: Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Row(
                  children: [
                    Icon(icon, size: 15, color: theme.colorScheme.outline),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final value in values) chip(type, value)],
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 6),
        decoration: BoxDecoration(
          color: favoriteHighlightColor.withValues(alpha: 0.055),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: favoriteHighlightColor.withValues(alpha: 0.28),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.favorite_rounded,
                  size: 17,
                  color: favoriteHighlightColor,
                ),
                const SizedBox(width: 6),
                Text(
                  '兴趣偏好 · 点按收藏',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: favoriteHighlightColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '命中社团 / CV / Tag 的作品会显示红框',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 10.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            group(
              Icons.groups_outlined,
              '社团',
              FavoriteEntityType.circle,
              circleText.isEmpty ? const [] : [circleText],
            ),
            group(
              Icons.mic_none_outlined,
              'CV',
              FavoriteEntityType.cv,
              cvList,
            ),
            group(Icons.sell_outlined, 'Tag', FavoriteEntityType.tag, tagList),
          ],
        ),
      ),
    );
  }
}

/// 通用底部弹窗：长按作品卡片后，一键收藏社团 / CV / Tag。
/// 也可以附带原有的「编辑标记 / 评分」入口。
class EntityFavoriteSheet extends StatelessWidget {
  final String? circle;
  final List<String> cvs;
  final List<String> tags;
  final VoidCallback? onEditMark;
  final String editMarkLabel;

  const EntityFavoriteSheet({
    super.key,
    this.circle,
    this.cvs = const [],
    this.tags = const [],
    this.onEditMark,
    this.editMarkLabel = '编辑标记 / 评分',
  });

  static Future<void> show(
    BuildContext context, {
    String? circle,
    List<String> cvs = const [],
    List<String> tags = const [],
    VoidCallback? onEditMark,
    String editMarkLabel = '编辑标记 / 评分',
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: EntityFavoriteSheet(
              circle: circle,
              cvs: cvs,
              tags: tags,
              onEditMark: onEditMark == null
                  ? null
                  : () {
                      Navigator.of(sheetContext).pop();
                      onEditMark();
                    },
              editMarkLabel: editMarkLabel,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(
              Icons.bookmarks_outlined,
              color: favoriteHighlightColor,
            ),
            const SizedBox(width: 8),
            Text(
              '本地收藏偏好',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '点按下方社团、CV、Tag 即可收藏 / 取消。之后 ASMR.one、Japanese ASMR、DLsite 列表里命中这些偏好的作品会显示红色边框。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 12),
        EntityFavoriteInlineSection(
          circle: circle,
          cvs: cvs,
          tags: tags,
        ),
        if (onEditMark != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onEditMark,
            icon: const Icon(Icons.edit_outlined),
            label: Text(editMarkLabel),
          ),
        ],
      ],
    );
  }
}
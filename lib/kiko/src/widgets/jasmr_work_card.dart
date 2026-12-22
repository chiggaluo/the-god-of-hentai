import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/jasmr_work.dart';
import '../providers/auth_provider.dart';
import '../providers/content_favorites_provider.dart';
import '../providers/dlsite_provider.dart';
import '../providers/jasmr_providers.dart';
import '../providers/local_marks_provider.dart';
import '../providers/work_selection_provider.dart';
import '../screens/jasmr_work_detail_screen.dart';
import '../services/jasmr_api_service.dart';
import '../utils/rj_code_utils.dart';
import 'entity_favorite_sheet.dart';
import 'jasmr_bookmark_manager.dart';
import 'kiko_favorite_marker.dart';
import 'review_progress_dialog.dart';

class JasmrWorkCard extends ConsumerWidget {
  final JasmrWork work;
  final VoidCallback? onTap;
  final bool gridMode;

  const JasmrWorkCard({
    super.key,
    required this.work,
    this.onTap,
    this.gridMode = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final stateAsync = ref.watch(jasmrWorkStateProvider(work.id));
    final state = stateAsync.hasValue ? stateAsync.value : null;
    final display = stateAsync.hasValue ? work.withState(state) : work;
    final favorites = ref.watch(contentFavoritesProvider);
    final rjId =
        RjCodeUtils.extract(work.id) ??
        RjCodeUtils.extract(work.title) ??
        RjCodeUtils.extract(work.displayId);
    final meta = rjId == null
        ? null
        : ref.watch(dlsiteCardMetaByIdProvider(rjId)).valueOrNull;
    final baseHighlighted = meta != null
        ? (favorites.matchesCircle(meta.circle) ||
              favorites.matchesAnyCv(meta.voiceActors) ||
              favorites.matchesAnyTag(meta.genres))
        : favorites.matchesJasmr(work);

    final localMarks = ref.watch(localMarksProvider);
    final highlighted = jasmrIsMarkedOrFavorite(
      work,
      favorites: favorites,
      marks: localMarks,
      progress: display.progress,
      rating: display.rating,
      matchedContentFavorite: baseHighlighted,
    );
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
    final selectedRj = rjId ?? work.id;
    final selectedMetaTitle = meta?.title.trim() ?? '';
    final cardTitleForSelected = selectedMetaTitle.isNotEmpty
        ? selectedMetaTitle
        : display.title;
    final alreadySelected = isJasmrWorkSelected(
      selectedRj,
      title: cardTitleForSelected,
      marks: localMarks,
      selection: selection,
      progress: display.progress,
      rating: display.rating,
    );

    Future<void> openDetail() async {
      if (onTap != null) {
        onTap!();
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              JasmrWorkDetailScreen(workId: work.id, initialWork: work),
        ),
      );
    }

    Future<void> openMarkDialog() async {
      final manager = JasmrBookmarkManager(ref: ref, context: context);
      await manager.showMarkDialog(work: work, state: state);
    }

    final originalCvs = ContentFavoritesNotifier.splitCvTokens(work.cv);
    Future<void> openFavoriteSheet() async {
      await EntityFavoriteSheet.show(
        context,
        circle: meta != null && meta.circle.trim().isNotEmpty
            ? meta.circle
            : work.circle,
        cvs: meta != null && meta.voiceActors.isNotEmpty
            ? meta.voiceActors
            : originalCvs,
        tags: meta != null && meta.genres.isNotEmpty
            ? meta.genres
            : ContentFavoritesNotifier.jasmrTagNames(work),
        onEditMark: () {
          if (context.mounted) openMarkDialog();
        },
        editMarkLabel: '编辑标记 / 评分',
      );
    }

    final metaTitle = meta?.title.trim() ?? '';
    final cardTitle = metaTitle.isNotEmpty ? metaTitle : display.title;
    final metaCircle = meta?.circle.trim() ?? '';
    final cardCircle = metaCircle.isNotEmpty
        ? metaCircle
        : (display.circle?.trim() ?? '');
    final cardCvs = meta != null && meta.voiceActors.isNotEmpty
        ? meta.voiceActors
        : ContentFavoritesNotifier.splitCvTokens(display.cv);
    final originalTags = display.tags.isNotEmpty
        ? display.tags
        : display.categories.where((c) {
            final lower = c.toLowerCase();
            return lower != 'nsfw' && lower != 'requested';
          }).toList();
    final visibleTags = meta != null && meta.genres.isNotEmpty
        ? meta.genres
        : originalTags;
    final cardReleaseDate = display.releaseDate;
    if (gridMode) {
      final coverUrl = work.coverUrl ?? display.coverUrl;
      final placeholder = Container(
        color: theme.colorScheme.surfaceContainerHighest,
        alignment: Alignment.center,
        child: Icon(Icons.headphones, color: theme.colorScheme.outline),
      );
      final httpHeaders = (coverUrl == null || coverUrl.isEmpty)
          ? null
          : JasmrApiService.headersForUrl(coverUrl);
      return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: highlighted
              ? kikoFavoriteBorderSide
              : BorderSide.none,
        ),
        child: InkWell(
          onTap: openDetail,
          onLongPress: openFavoriteSheet,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                // Japanese ASMR 封面原图为 4:3（560×420），按原比例完整显示。
                aspectRatio: 4 / 3,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (coverUrl == null || coverUrl.isEmpty)
                      placeholder
                    else
                      SafeModeBlur(
                        child: CachedNetworkImage(
                          imageUrl: coverUrl,
                          httpHeaders: httpHeaders,
                          fit: BoxFit.contain,
                          placeholder: (context, url) => placeholder,
                          errorWidget: (context, url, error) => placeholder,
                        ),
                      ),
                    if (highlighted)
                      const Positioned.fill(
                        child: KikoFavoriteHeart(compact: true),
                      ),
                    if (highlighted)
                      const Positioned(
                        left: 4,
                        top: 4,
                        child: KikoFavoriteBadge(),
                      ),
                    if (alreadySelected)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: _buildSelectedBadge(),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cardTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                        ),
                      ),
                      if (cardCircle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          cardCircle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            height: 1.15,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (cardCvs.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          'CV: ${cardCvs.join(' / ')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 9.5,
                            height: 1.15,
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ],
                      const Spacer(),
                      Row(
                        children: [
                          if (display.rating != null)
                            _buildStars(context, display.rating!),
                          const Spacer(),
                          if (display.progress != null)
                            Icon(
                              ReviewProgressDialog.getProgressIcon(
                                display.progress,
                              ),
                              size: 14,
                              color: theme.colorScheme.primary,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: highlighted
            ? kikoFavoriteBorderSide
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: openDetail,
        onLongPress: openFavoriteSheet,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildCover(context, highlighted: highlighted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cardTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    if (cardCircle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        cardCircle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (cardCvs.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        'CV: ${cardCvs.join(' / ')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    ],
                    if (visibleTags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        visibleTags.take(3).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (alreadySelected) _buildSelectedBadge(),
                        Text(
                          display.displayId,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (cardReleaseDate != null &&
                            cardReleaseDate.isNotEmpty)
                          Text(
                            cardReleaseDate,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        if (display.progress != null)
                          _buildStatusChip(context, display.progress!),
                        if (display.category != null &&
                            display.category!.isNotEmpty)
                          _buildCategoryChip(context, display.category!),
                        if (display.rating != null)
                          _buildStars(context, display.rating!),
                      ],
                    ),
                  ],
                ),
              ),
              if (display.progress != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    ReviewProgressDialog.getProgressIcon(display.progress),
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCover(BuildContext context, {bool highlighted = false}) {
    final theme = Theme.of(context);
    final coverUrl = work.coverUrl ?? '';
    final placeholder = Container(
      color: theme.colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.headphones, color: theme.colorScheme.outline),
    );
    final httpHeaders = coverUrl.isEmpty
        ? null
        : JasmrApiService.headersForUrl(coverUrl);

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 92,
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              coverUrl.isEmpty
                  ? placeholder
                  : SafeModeBlur(
                      child: CachedNetworkImage(
                        imageUrl: coverUrl,
                        httpHeaders: httpHeaders,
                        fit: BoxFit.contain,
                        placeholder: (context, url) => placeholder,
                        errorWidget: (context, url, error) => placeholder,
                      ),
                    ),
              if (highlighted)
                const Positioned.fill(
                  child: KikoFavoriteHeart(compact: true),
                ),
              if (highlighted)
                const Positioned(
                  left: 4,
                  top: 4,
                  child: KikoFavoriteBadge(),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0E9F83), Color(0xFF19C3A5)],
        ),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0E9F83).withValues(alpha: 0.55),
            blurRadius: 6,
          ),
        ],
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, size: 12, color: Colors.white),
          SizedBox(width: 2),
          Text(
            '已选',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusChip(BuildContext context, String progress) {
    final theme = Theme.of(context);
    final label = ReviewProgressDialog.getProgressLabel(progress, context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildCategoryChip(BuildContext context, String category) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        category,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }

  Widget _buildStars(BuildContext context, int rating) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        5,
        (index) => Icon(
          index < rating ? Icons.star : Icons.star_border,
          size: 14,
          color: Colors.amber,
        ),
      ),
    );
  }
}

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/dlsite_work.dart';
import '../providers/dlsite_game_favorites_provider.dart';
import '../providers/dlsite_game_reviews_provider.dart';
import '../providers/dlsite_liked_provider.dart';
import '../providers/dlsite_provider.dart';
import '../providers/dlsite_saved_provider.dart';
import '../providers/dlsite_source_search_provider.dart';
import '../services/dlsite_api_service.dart';
import '../services/translation_service.dart';
import '../utils/rj_code_utils.dart';
import '../widgets/dlsite_game_review_dialog.dart';
import '../widgets/dlsite_image_gallery.dart';
import '../widgets/dlsite_local_saved_check_button.dart';
import '../widgets/entity_favorite_sheet.dart';
import '../widgets/translatable_description_section.dart';
import 'dlsite_saved_screen.dart';
import 'dlsite_source_search_screen.dart';

/// DLsite 作品详情页：直接在 App 内抓取并展示 DLsite 原站信息。
///
/// 保留原站的试听/购买入口，并支持简介中文双语翻译。
class DlsiteDetailScreen extends ConsumerWidget {
  final DlsiteWork work;

  /// 音声详情显示 ASMR.one / Japanese ASMR 红绿检测按钮；游戏详情不需要。
  final bool showCrossSource;

  const DlsiteDetailScreen({
    super.key,
    required this.work,
    this.showCrossSource = true,
  });

  static Route<void> route(DlsiteWork work, {bool showCrossSource = true}) {
    return MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/dlsite-detail'),
      builder: (_) =>
          DlsiteDetailScreen(work: work, showCrossSource: showCrossSource),
    );
  }

  Future<void> _openInBrowser(BuildContext context) async {
    final uri = Uri.tryParse(work.url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开 DLsite 原页面')));
    }
  }

  Future<void> _refreshDetail(
    WidgetRef ref,
    String detailUrl, {
    required bool game,
  }) async {
    if (game) {
      ref.invalidate(dlsiteGameWorkDetailProvider(detailUrl));
      try {
        await ref.read(dlsiteGameWorkDetailProvider(detailUrl).future);
      } catch (_) {}
      return;
    }
    ref.invalidate(dlsiteWorkDetailProvider(detailUrl));
    try {
      await ref.read(dlsiteWorkDetailProvider(detailUrl).future);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gameCollection = !showCrossSource;
    final detailUrl = DlsiteApiService.normalizeWorkUrl(
      work.url.trim().isEmpty ? work.id : work.url,
    );
    // 详情抓取偶发失败时，用列表/收藏卡片已有信息兜底，保证详情页可打开。
    DlsiteApiService.rememberCardFallback(work);
    final detailAsync = gameCollection
        ? ref.watch(dlsiteGameWorkDetailProvider(detailUrl))
        : ref.watch(dlsiteWorkDetailProvider(detailUrl));
    final detail = detailAsync.valueOrNull;
    final titleId = detail?.id.isNotEmpty == true ? detail!.id : work.id;
    final savedWorks = gameCollection
        ? ref.watch(dlsiteGameSavedWorksProvider)
        : ref.watch(dlsiteSavedWorksProvider);
    final isSaved = savedWorks.any((w) => w.id == titleId);
    final likedWorks = gameCollection
        ? ref.watch(dlsiteGameLikedWorksProvider)
        : ref.watch(dlsiteLikedWorksProvider);
    final isLiked = likedWorks.any((w) => w.id == titleId);
    final gameReview = gameCollection
        ? ref.watch(dlsiteGameReviewsProvider)[titleId]
        : null;
    final hasGameReview = gameReview?.hasContent == true;

    return Scaffold(
      appBar: AppBar(
        title: Text(titleId.isEmpty ? '作品详情' : titleId),
        actions: [
          IconButton(
            tooltip: isLiked ? '已喜欢（点击取消）' : '喜欢（加入我的喜欢）',
            icon: Icon(
              isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: isLiked ? const Color(0xFFFF5C7A) : null,
            ),
            onPressed: () async {
              final likeWork = detail != null
                  ? DlsiteWork.fromDetail(detail, fallback: work)
                  : work;
              final nowLiked = gameCollection
                  ? await ref
                        .read(dlsiteGameLikedWorksProvider.notifier)
                        .toggle(likeWork)
                  : await ref
                        .read(dlsiteLikedWorksProvider.notifier)
                        .toggle(likeWork);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(nowLiked ? '已喜欢，可在「我的喜欢」查看' : '已取消喜欢'),
                  ),
                );
            },
          ),
          IconButton(
            tooltip: isSaved ? '已标记到本地收藏夹' : '标记到本地收藏夹',
            icon: Icon(
              isSaved ? Icons.bookmark : Icons.bookmark_border,
              color: isSaved ? favoriteHighlightColor : null,
            ),
            onPressed: () async {
              final saveWork = detail != null
                  ? DlsiteWork.fromDetail(detail, fallback: work)
                  : work;
              final nowSaved = gameCollection
                  ? await ref
                        .read(dlsiteGameSavedWorksProvider.notifier)
                        .toggle(saveWork)
                  : await ref
                        .read(dlsiteSavedWorksProvider.notifier)
                        .toggle(saveWork);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(nowSaved ? '已标记，可在「我的喜欢」查看' : '已取消标记'),
                  ),
                );
            },
          ),
          if (gameCollection && (isLiked || isSaved))
            IconButton(
              tooltip: hasGameReview ? '编辑我的评价' : '评价与编辑',
              icon: Icon(
                hasGameReview
                    ? Icons.rate_review_rounded
                    : Icons.rate_review_outlined,
                color: (gameReview?.rating ?? 0) > 0
                    ? const Color(0xFFFFD54F)
                    : null,
              ),
              onPressed: () {
                final target = detail != null
                    ? DlsiteWork.fromDetail(detail, fallback: work)
                    : work;
                showDlsiteGameReviewEditor(context, ref, target);
              },
            ),
        ],
      ),
      body: detailAsync.when(
        data: (data) {
          final body = _DetailBody(
            detail: data,
            work: work,
            showCrossSource: showCrossSource,
            onRefresh: () =>
                _refreshDetail(ref, detailUrl, game: gameCollection),
            onOpenBrowser: () => _openInBrowser(context),
          );
          if (!data.isPartial) return body;
          return Column(
            children: [
              _PartialDetailBanner(
                onRetry: () =>
                    _refreshDetail(ref, detailUrl, game: gameCollection),
              ),
              Expanded(child: body),
            ],
          );
        },
        loading: () => RefreshIndicator(
          onRefresh: () => _refreshDetail(ref, detailUrl, game: gameCollection),
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: SizedBox(
                height: constraints.maxHeight,
                child: _LoadingView(work: work),
              ),
            ),
          ),
        ),
        error: (error, _) => RefreshIndicator(
          onRefresh: () => _refreshDetail(ref, detailUrl, game: gameCollection),
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: SizedBox(
                height: constraints.maxHeight,
                child: _ErrorView(
                  error: error,
                  onRetry: () =>
                      _refreshDetail(ref, detailUrl, game: gameCollection),
                  onOpenBrowser: () => _openInBrowser(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  final DlsiteWork work;

  const _LoadingView({required this.work});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 18),
            Text('正在抓取作品详情…', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Text(
              work.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onOpenBrowser;

  const _ErrorView({
    required this.error,
    required this.onRetry,
    required this.onOpenBrowser,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 56, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            const Text('详情加载失败'),
            const SizedBox(height: 8),
            Text(
              error.toString(),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onOpenBrowser,
              icon: const Icon(Icons.open_in_new),
              label: const Text('在浏览器打开原页面'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PartialDetailBanner extends StatelessWidget {
  final RefreshCallback onRetry;

  const _PartialDetailBanner({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.92),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Row(
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 18,
              color: theme.colorScheme.onTertiaryContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'DLsite 详情暂时抓取失败，当前先显示本地保存的基础信息；下拉或点击重试可重新获取完整详情。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onTertiaryContainer,
                  height: 1.3,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                onRetry();
              },
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailBody extends ConsumerWidget {
  final DlsiteWorkDetail detail;
  final DlsiteWork work;
  final bool showCrossSource;
  final RefreshCallback onRefresh;
  final VoidCallback onOpenBrowser;

  const _DetailBody({
    required this.detail,
    required this.work,
    required this.showCrossSource,
    required this.onRefresh,
    required this.onOpenBrowser,
  });

  static const Map<String, String> _infoLabels = {
    '販売日': '发售日',
    'サークル名': '社团',
    '声優': '声优',
    '音楽': '音乐',
    'シナリオ': '剧本',
    'イラスト': '插画',
    '年齢指定': '年龄指定',
    '作品形式': '作品类型',
    'ファイル形式': '文件格式',
    'その他': '其他',
    'ファイル容量': '文件大小',
    'シリーズ名': '系列',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final rawRj = detail.id.isNotEmpty ? detail.id : work.id;
    final rjCode = RjCodeUtils.normalizeInput(rawRj) ?? rawRj;
    final asmrQuery = DlsiteSourceSearchQuery(
      rjCode: rjCode,
      source: DlsiteCrossSource.asmrOne,
    );
    final jasmrQuery = DlsiteSourceSearchQuery(
      rjCode: rjCode,
      source: DlsiteCrossSource.jasmr,
    );
    final AsyncValue<DlsiteSourceSearchResult> asmrAsync =
        (!showCrossSource || rjCode.isEmpty)
        ? const AsyncData(DlsiteSourceSearchResult.empty())
        : ref.watch(dlsiteSourceSearchProvider(asmrQuery));
    final AsyncValue<DlsiteSourceSearchResult> jasmrAsync =
        (!showCrossSource || rjCode.isEmpty)
        ? const AsyncData(DlsiteSourceSearchResult.empty())
        : ref.watch(dlsiteSourceSearchProvider(jasmrQuery));
    final savedWorks = showCrossSource
        ? ref.watch(dlsiteSavedWorksProvider)
        : ref.watch(dlsiteGameSavedWorksProvider);
    final isSavedLocally = savedWorks.any((w) => w.id == detail.id);
    final images = detail.images.isNotEmpty
        ? detail.images
        : (work.imageUrl.isNotEmpty ? [work.imageUrl] : <String>[]);
    final price = detail.priceText.isNotEmpty
        ? detail.priceText
        : work.priceText;
    final sales = detail.sales ?? work.sales;
    final rating = work.rating;
    final gameReview = !showCrossSource
        ? ref.watch(dlsiteGameReviewsProvider)[rawRj]
        : null;
    final circle = detail.circle.isNotEmpty ? detail.circle : work.circle;
    final people = detail.voiceActors.isNotEmpty
        ? detail.voiceActors.join(' / ')
        : work.author;

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          detail.title,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            height: 1.3,
          ),
        ),
        if (circle.isNotEmpty || people.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            [
              if (circle.isNotEmpty) circle,
              if (people.isNotEmpty) people,
            ].join('  ·  '),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (sales != null)
              _StatChip(
                icon: Icons.shopping_bag_outlined,
                label: '销量 $sales',
                emphasized: true,
              ),
            if (detail.favorites != null)
              _StatChip(
                icon: Icons.favorite_outline,
                label: '收藏 ${detail.favorites}',
              ),
            if (rating != null)
              _StatChip(
                icon: Icons.star_rounded,
                label: work.reviewCount != null
                    ? '评分 ${rating.toStringAsFixed(1)} (${work.reviewCount})'
                    : '评分 ${rating.toStringAsFixed(1)}',
                color: theme.colorScheme.tertiary,
              ),
            if (detail.info['販売日'] != null)
              _StatChip(icon: Icons.event_outlined, label: detail.info['販売日']!),
          ],
        ),
        if (gameReview != null && gameReview.hasContent) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 9, 8, 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.55,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFFFD54F).withValues(alpha: 0.28),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.rate_review_rounded,
                      size: 16,
                      color: Color(0xFFFFD54F),
                    ),
                    const SizedBox(width: 6),
                    const Text(
                      '我的评价',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8),
                    for (var i = 1; i <= 5; i++)
                      Icon(
                        i <= gameReview.rating
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 15,
                        color: i <= gameReview.rating
                            ? const Color(0xFFFFC857)
                            : theme.colorScheme.outlineVariant,
                      ),
                    const Spacer(),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => showDlsiteGameReviewEditor(
                        context,
                        ref,
                        DlsiteWork.fromDetail(detail, fallback: work),
                      ),
                      child: const Text('编辑'),
                    ),
                  ],
                ),
                if (gameReview.note.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, right: 4),
                    child: Text(
                      gameReview.note.trim(),
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),

        if (showCrossSource) ...[
          _CrossSourceSearchButtons(
            rjCode: rjCode,
            asmrAsync: asmrAsync,
            jasmrAsync: jasmrAsync,
            onOpen: (source) {
              Navigator.of(context).push(
                DlsiteSourceSearchScreen.route(source: source, rjCode: rjCode),
              );
            },
            onOpenLocalSaved: () {
              Navigator.of(context).push(DlsiteSavedScreen.route());
            },
          ),
        ],
        if (price.isNotEmpty) ...[
          const SizedBox(height: 12),
          _PriceCard(price: price, originalPrice: detail.originalPriceText),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () async {
            final saveWork = DlsiteWork.fromDetail(detail, fallback: work);
            final nowSaved = showCrossSource
                ? await ref
                      .read(dlsiteSavedWorksProvider.notifier)
                      .toggle(saveWork)
                : await ref
                      .read(dlsiteGameSavedWorksProvider.notifier)
                      .toggle(saveWork);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(nowSaved ? '已加入 DLsite 本地收藏夹' : '已从本地收藏夹移除'),
                ),
              );
          },
          icon: Icon(isSavedLocally ? Icons.bookmark : Icons.bookmark_border),
          label: Text(
            isSavedLocally ? '已收藏到 DLsite 本地收藏夹' : '收藏到 DLsite 本地收藏夹',
          ),
        ),
        if (detail.info.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            '作品信息',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            color: theme.colorScheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Column(
                children: [
                  for (final entry in detail.info.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 72,
                            child: Text(
                              _infoLabels[entry.key] ?? entry.key,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              entry.value,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        if (detail.genres.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            '类型标签',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final genre in detail.genres)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer.withValues(
                      alpha: 0.7,
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    genre,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (detail.description.isNotEmpty) ...[
          const SizedBox(height: 20),
          TranslatableDescriptionSection(
            title: '作品简介',
            description: detail.description,
          ),
        ],
        const SizedBox(height: 16),
        EntityFavoriteInlineSection(
          circle: circle,
          cvs: detail.voiceActors,
          tags: detail.genres,
        ),
        const SizedBox(height: 24),
        OutlinedButton.icon(
          onPressed: onOpenBrowser,
          icon: const Icon(Icons.open_in_new),
          label: Text(
            showCrossSource ? '在浏览器打开原页面（试听 / 购买）' : '在浏览器打开原页面（查看 / 购买）',
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        if (!wide) {
          return RefreshIndicator(
            onRefresh: onRefresh,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DlsiteImageGallery(images: images),
                      const SizedBox(height: 16),
                      SelectionArea(child: infoColumn),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: onRefresh,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 11,
                      child: DlsiteImageGallery(images: images),
                    ),
                    const SizedBox(width: 28),
                    Expanded(flex: 10, child: SelectionArea(child: infoColumn)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DescriptionPair {
  final String source;
  final String translation;

  const _DescriptionPair({required this.source, required this.translation});
}

/// DLsite 作品简介：全宽「翻译成中文」按钮，翻译后按句双语显示，
/// 原文在上、译文在下（用青色区分）。
class _DlsiteDescriptionSection extends StatefulWidget {
  final String description;

  const _DlsiteDescriptionSection({required this.description});

  @override
  State<_DlsiteDescriptionSection> createState() =>
      _DlsiteDescriptionSectionState();
}

class _DlsiteDescriptionSectionState extends State<_DlsiteDescriptionSection> {
  static const _translationColor = Color(0xFF7DE8D4);

  List<List<_DescriptionPair>>? _paragraphs;
  bool _translating = false;
  bool _showTranslation = false;
  String? _error;

  @override
  void didUpdateWidget(covariant _DlsiteDescriptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.description != widget.description) {
      _paragraphs = null;
      _translating = false;
      _showTranslation = false;
      _error = null;
    }
  }

  List<List<String>> _splitParagraphs(String text) {
    final paragraphs = <List<String>>[];
    for (final line in text.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final sentences = trimmed
          .split(RegExp(r'(?<=[。！？!?])\s*'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      paragraphs.add(sentences.isEmpty ? [trimmed] : sentences);
    }
    return paragraphs;
  }

  Future<void> _onTranslatePressed() async {
    if (_translating) return;
    if (_paragraphs != null) {
      setState(() => _showTranslation = !_showTranslation);
      return;
    }

    setState(() {
      _translating = true;
      _error = null;
    });

    try {
      final rawParagraphs = _splitParagraphs(widget.description);
      final flat = <String>[
        for (final paragraph in rawParagraphs) ...paragraph,
      ];
      final translations = List<String>.filled(flat.length, '');
      final service = TranslationService();
      const batchSize = 4;
      for (var i = 0; i < flat.length; i += batchSize) {
        final end = i + batchSize < flat.length ? i + batchSize : flat.length;
        await Future.wait([
          for (var j = i; j < end; j++)
            service
                .translate(flat[j], sourceLang: 'ja', forceSource: 'google')
                .then((value) => translations[j] = value),
        ]);
      }

      var cursor = 0;
      final result = <List<_DescriptionPair>>[];
      for (final paragraph in rawParagraphs) {
        final pairs = <_DescriptionPair>[];
        for (final sentence in paragraph) {
          pairs.add(
            _DescriptionPair(
              source: sentence,
              translation: translations[cursor++],
            ),
          );
        }
        result.add(pairs);
      }

      if (!mounted) return;
      setState(() {
        _paragraphs = result;
        _translating = false;
        _showTranslation = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _translating = false;
        _error = '翻译失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paragraphs = _paragraphs;
    final showBilingual = paragraphs != null && _showTranslation;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '作品简介',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.tonalIcon(
            onPressed: _translating ? null : _onTranslatePressed,
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.primaryContainer.withValues(
                alpha: 0.58,
              ),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
              ),
            ),
            icon: _translating
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.translate_rounded, size: 20),
            label: Text(
              _translating
                  ? '正在翻译成中文…'
                  : paragraphs == null
                  ? '翻译作品简介为中文'
                  : (_showTranslation ? '收起中文翻译' : '显示中文翻译'),
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: const Color(0xB3141D2E),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: showBilingual
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var p = 0; p < paragraphs.length; p++) ...[
                        if (p > 0) const SizedBox(height: 14),
                        for (final pair in paragraphs[p])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  pair.source,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.6,
                                    color: Colors.white.withValues(alpha: 0.88),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  pair.translation,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.6,
                                    color: _translationColor,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  )
                : Text(
                    widget.description,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.65),
                  ),
          ),
        ),
      ],
    );
  }
}

class _CrossSourceSearchButtons extends StatelessWidget {
  final String rjCode;
  final AsyncValue<DlsiteSourceSearchResult> asmrAsync;
  final AsyncValue<DlsiteSourceSearchResult> jasmrAsync;
  final ValueChanged<DlsiteCrossSource> onOpen;
  final VoidCallback onOpenLocalSaved;

  const _CrossSourceSearchButtons({
    required this.rjCode,
    required this.asmrAsync,
    required this.jasmrAsync,
    required this.onOpen,
    required this.onOpenLocalSaved,
  });

  static const _foundColor = Color(0xFF2E7D32);
  static const _missingColor = Color(0xFFC62828);
  static const _loadingColor = Color(0xFF757575);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _buildButton(
                context,
                DlsiteCrossSource.asmrOne,
                asmrAsync,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _buildButton(context, DlsiteCrossSource.jasmr, jasmrAsync),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: DlsiteLocalSavedCheckButton(
                rjCode: rjCode,
                compact: true,
                onPressed: onOpenLocalSaved,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          '自动用 $rjCode 检测三个来源：绿色=有收录/已收藏，红色=没有；点按可查看对应来源。',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.3,
          ),
        ),
      ],
    );
  }

  String _buttonLabel(DlsiteCrossSource source) =>
      source == DlsiteCrossSource.asmrOne ? 'ASMR.one' : 'JASMR';

  Widget _buildButton(
    BuildContext context,
    DlsiteCrossSource source,
    AsyncValue<DlsiteSourceSearchResult> async,
  ) {
    final theme = Theme.of(context);
    final result = async.valueOrNull;
    final loading = async.isLoading && result == null;
    final errorText = async.hasError
        ? (async.error?.toString() ?? '未知错误')
        : result?.error;

    Color color;
    String status;
    IconData icon;
    if (loading) {
      color = _loadingColor;
      status = '检测中…';
      icon = Icons.hourglass_top_rounded;
    } else if (errorText != null && errorText.isNotEmpty) {
      color = _missingColor;
      status = '不可用';
      icon = Icons.error_outline_rounded;
    } else if (result?.found == true) {
      color = _foundColor;
      status = '有结果 (${result!.count})';
      icon = Icons.check_circle_rounded;
    } else {
      color = _missingColor;
      status = '未找到';
      icon = Icons.cancel_rounded;
    }

    final tooltip = [
      source.shortLabel,
      status,
      if (errorText != null && errorText.isNotEmpty) errorText,
      '点击查看搜索结果',
    ].join('\n');

    return Tooltip(
      message: tooltip,
      child: FilledButton(
        onPressed: () => onOpen(source),
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          disabledBackgroundColor: color,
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
                    _buttonLabel(source),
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
}

class _PriceCard extends StatelessWidget {
  final String price;
  final String? originalPrice;

  const _PriceCard({required this.price, required this.originalPrice});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.payments_outlined,
              color: theme.colorScheme.primary,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              '当前价格',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            if (originalPrice != null && originalPrice!.isNotEmpty) ...[
              Text(
                originalPrice!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
              const SizedBox(width: 8),
            ],
            Text(
              price,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool emphasized;
  final Color? color;

  const _StatChip({
    required this.icon,
    required this.label,
    this.emphasized = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg =
        color ??
        (emphasized
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurfaceVariant);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: emphasized
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.72)
            : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: fg,
              fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _ImageGallery extends StatefulWidget {
  final List<String> images;

  const _ImageGallery({required this.images});

  @override
  State<_ImageGallery> createState() => _ImageGalleryState();
}

class _ImageGalleryState extends State<_ImageGallery> {
  final PageController _pageController = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    setState(() => _index = index);
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.images.isEmpty) {
      return AspectRatio(
        aspectRatio: 4 / 3,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Container(
            color: theme.colorScheme.surfaceContainerHighest,
            child: const Icon(Icons.image_not_supported_outlined, size: 48),
          ),
        ),
      );
    }

    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pageController,
                  itemCount: widget.images.length,
                  onPageChanged: (index) => setState(() => _index = index),
                  itemBuilder: (context, index) =>
                      _DlsiteDetailImage(imageUrl: widget.images[index]),
                ),
                if (widget.images.length > 1)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_index + 1}/${widget.images.length}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (widget.images.length > 1) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 58,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: widget.images.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final selected = index == _index;
                return GestureDetector(
                  onTap: () => _goTo(index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 78,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected
                            ? theme.colorScheme.primary
                            : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: _DlsiteDetailImage(imageUrl: widget.images[index]),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _DlsiteDetailImage extends StatelessWidget {
  final String imageUrl;

  const _DlsiteDetailImage({required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeModeBlur(
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        fit: BoxFit.cover,
        httpHeaders: const {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 Chrome/148.0.0.0 Safari/537.36',
          'Referer': 'https://www.dlsite.com/',
        },
        placeholder: (_, __) =>
            Container(color: theme.colorScheme.surfaceContainerHighest),
        errorWidget: (_, __, ___) => Container(
          color: theme.colorScheme.surfaceContainerHighest,
          child: Icon(
            Icons.broken_image_outlined,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

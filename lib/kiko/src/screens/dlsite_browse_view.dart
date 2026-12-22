import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../providers/content_favorites_provider.dart';
import '../providers/dlsite_game_favorites_provider.dart';
import '../providers/dlsite_provider.dart';
import '../providers/dlsite_saved_provider.dart';
import '../providers/work_card_display_provider.dart';
import '../widgets/dlsite_game_review_dialog.dart';
import '../widgets/entity_favorite_sheet.dart';
import '../widgets/kiko_favorite_marker.dart';
import '../../../ui/shell/floating_section_nav.dart';
import '../../../ui/widgets/pull_load_more.dart';
import 'dlsite_detail_screen.dart';
import 'dlsite_saved_screen.dart';
import 'dlsite_search_screen.dart';

String _gridColumnsLabel(int columns) {
  return switch (columns) {
    2 => '两列',
    3 => '三列',
    4 => '四列',
    5 => '五列',
    6 => '六列',
    _ => '$columns列',
  };
}

/// DLsite 音声更新资讯页。
///
/// 列表按发售日从新到旧翻页，每页抓取 100 条后再在本地过滤低销量作品。
/// 支持「详细卡片」和网格视图两种显示方式；网格列数跟随作品卡片显示设置
/// （手机默认 2 列、桌面默认 4 列）。点击卡片打开官方详情页，
/// 试听、购买等能力仍由 DLsite 网页提供。
class DlsiteBrowseView extends ConsumerStatefulWidget {
  final EdgeInsetsGeometry padding;

  /// true = 第 4 个主页来源「DLsite 游戏」；false = DLsite 音声。
  final bool games;

  const DlsiteBrowseView({
    super.key,
    this.padding = EdgeInsets.zero,
    this.games = false,
  });

  @override
  ConsumerState<DlsiteBrowseView> createState() => _DlsiteBrowseViewState();
}

class _DlsiteBrowseViewState extends ConsumerState<DlsiteBrowseView> {
  final ScrollController _scrollController = ScrollController();

  StateNotifierProvider<DlsiteBrowseNotifier, DlsiteState>
  get _browseProvider =>
      widget.games ? dlsiteGameBrowseProvider : dlsiteBrowseProvider;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = ref.read(_browseProvider);
      if (!state.initialized && !state.isLoading) {
        ref.read(_browseProvider.notifier).refresh();
      }
    });
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 500) {
      ref.read(_browseProvider.notifier).loadMore();
    }
  }

  Future<void> _openFilterDialog(DlsiteState state) async {
    final thresholdController = TextEditingController(
      text: state.threshold.toString(),
    );
    var hideUnknown = state.hideUnknown;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final threshold = int.tryParse(thresholdController.text.trim());
            return AlertDialog(
              title: const Text('DLsite 销量过滤'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '只显示销量达到下限的作品。设为 0 可关闭过滤。',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: thresholdController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '销量下限',
                      suffixText: '件',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('隐藏未显示销量的作品'),
                    subtitle: const Text('新上架或页面没有销量字段时通常也意味着销量很低。'),
                    value: hideUnknown,
                    onChanged: (v) => setDialogState(() => hideUnknown = v),
                  ),
                  if (threshold != null && threshold > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '当前将显示销量 ≥ $threshold 的作品。',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    final parsed =
                        int.tryParse(thresholdController.text.trim()) ?? 25;
                    final notifier = ref.read(_browseProvider.notifier);
                    await notifier.setThreshold(parsed);
                    await notifier.setHideUnknown(hideUnknown);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                  child: const Text('应用'),
                ),
              ],
            );
          },
        );
      },
    );

    thresholdController.dispose();
  }

  Future<void> _openWork(DlsiteWork work) async {
    await Navigator.of(
      context,
    ).push(DlsiteDetailScreen.route(work, showCrossSource: !widget.games));
  }

  Future<void> _openGameSearch() async {
    await Navigator.of(
      context,
    ).push(DlsiteSearchScreen.route(keyword: '', games: true));
  }

  Future<void> _showFavoriteSheet(DlsiteWork work) async {
    await EntityFavoriteSheet.show(
      context,
      circle: work.circle,
      cvs: [if (work.author.trim().isNotEmpty) work.author],
      tags: const [],
    );
  }

  Future<void> _handleLongPress(DlsiteWork work) async {
    if (widget.games) {
      final liked = ref.read(dlsiteGameLikedWorksProvider);
      final saved = ref.read(dlsiteGameSavedWorksProvider);
      final collected =
          liked.any((w) => w.id == work.id) ||
          saved.any((w) => w.id == work.id);
      if (collected) {
        await showDlsiteGameReviewEditor(context, ref, work);
        return;
      }
    }
    await _showFavoriteSheet(work);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_browseProvider);
    final gridColumns = ref.watch(
      workCardDisplayProvider.select((settings) => settings.gridColumns),
    );
    final favorites = ref.watch(contentFavoritesProvider);
    final savedWorks = widget.games
        ? ref.watch(dlsiteGameSavedWorksProvider)
        : ref.watch(dlsiteSavedWorksProvider);
    final savedCount = savedWorks.length;
    final savedIds = savedWorks.map((w) => w.id).toSet();

    if (!state.initialized || (state.isLoading && state.works.isEmpty)) {
      return Padding(
        padding: widget.padding,
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    if (state.error != null && state.works.isEmpty) {
      return Padding(
        padding: widget.padding,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 56,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              const Text('DLsite 列表加载失败'),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text(
                  state.error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => ref.read(_browseProvider.notifier).refresh(),
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final basePad = widget.padding.resolve(Directionality.of(context));
    final bottomPad = floatingSectionBottomInset(
      context,
      minimum: basePad.bottom > 16 ? basePad.bottom : 20.0,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final gridWidth = constraints.maxWidth - basePad.left - basePad.right;
        final crossCount = gridColumns;
        const crossSpacing = 8.0;
        final tileWidth =
            (gridWidth - crossSpacing * (crossCount - 1)) / crossCount;
        // DLsite 封面原图为 4:3（240×180 / 560×420），按原比例展示不裁剪。
        final tileExtent = tileWidth * 3 / 4 + 104;
        final markerIndex = state.lastSeenWorkId == null
            ? -1
            : state.works.indexWhere((w) => w.id == state.lastSeenWorkId);
        final hasMarker = markerIndex >= 0;
        final beforeMarker = hasMarker
            ? state.works.sublist(0, markerIndex)
            : const <DlsiteWork>[];
        final fromMarker = hasMarker
            ? state.works.sublist(markerIndex)
            : state.works;

        Widget gridSliver(List<DlsiteWork> items) {
          return SliverPadding(
            padding: EdgeInsets.only(left: basePad.left, right: basePad.right),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossCount,
                crossAxisSpacing: crossSpacing,
                mainAxisSpacing: 10,
                mainAxisExtent: tileExtent,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final work = items[index];
                return _DlsiteGridCard(
                  work: work,
                  highlighted:
                      favorites.matchesDlsite(work) ||
                      savedIds.contains(work.id),
                  onTap: () => _openWork(work),
                  onLongPress: () => _handleLongPress(work),
                  onSecondaryTap: () => _handleLongPress(work),
                );
              }, childCount: items.length),
            ),
          );
        }

        Widget listSliver(List<DlsiteWork> items) {
          return SliverPadding(
            padding: EdgeInsets.only(left: basePad.left, right: basePad.right),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                if (index.isOdd) return const SizedBox(height: 10);
                final work = items[index ~/ 2];
                return _DlsiteWorkCard(
                  work: work,
                  highlighted:
                      favorites.matchesDlsite(work) ||
                      savedIds.contains(work.id),
                  onTap: () => _openWork(work),
                  onLongPress: () => _handleLongPress(work),
                  onSecondaryTap: () => _handleLongPress(work),
                );
              }, childCount: items.isEmpty ? 0 : items.length * 2 - 1),
            ),
          );
        }

        Widget worksSliver(List<DlsiteWork> items) {
          if (items.isEmpty) return const SliverToBoxAdapter();
          return state.gridView ? gridSliver(items) : listSliver(items);
        }

        return PullLoadMore(
          hasMore: state.hasMore,
          loading: state.isLoadingMore,
          onLoadMore: () => ref.read(_browseProvider.notifier).loadMore(),
          child: RefreshIndicator(
            onRefresh: () => ref.read(_browseProvider.notifier).refresh(),
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    basePad.left,
                    basePad.top + 8,
                    basePad.right,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _Header(
                      state: state,
                      savedCount: savedCount,
                      isGame: widget.games,
                      onOpenSaved: () =>
                          Navigator.of(context).push(DlsiteSavedScreen.route()),
                      onSearch: widget.games ? _openGameSearch : null,
                      onFilter: () => _openFilterDialog(state),
                      gridColumns: gridColumns,
                      onToggleView: () => ref
                          .read(_browseProvider.notifier)
                          .setGridView(!state.gridView),
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 10)),
                if (state.works.isEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: basePad.left),
                    sliver: SliverToBoxAdapter(
                      child: _EmptyFiltered(state: state),
                    ),
                  )
                else if (hasMarker) ...[
                  worksSliver(beforeMarker),
                  SliverPadding(
                    padding: EdgeInsets.symmetric(
                      horizontal: basePad.left,
                      vertical: 6,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: _LastSeenDivider(newCount: markerIndex),
                    ),
                  ),
                  worksSliver(fromMarker),
                ] else
                  worksSliver(state.works),
                SliverPadding(
                  padding: EdgeInsets.only(
                    left: basePad.left,
                    right: basePad.right,
                    bottom: bottomPad,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _Footer(
                      state: state,
                      onLoadMore: () =>
                          ref.read(_browseProvider.notifier).loadMore(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  final DlsiteState state;
  final int savedCount;
  final bool isGame;
  final VoidCallback onOpenSaved;
  final VoidCallback? onSearch;
  final VoidCallback onFilter;
  final int gridColumns;
  final VoidCallback onToggleView;

  const _Header({
    required this.state,
    required this.savedCount,
    required this.isGame,
    required this.onOpenSaved,
    required this.onSearch,
    required this.onFilter,
    required this.gridColumns,
    required this.onToggleView,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filterActive = state.threshold > 0;
    final summary = filterActive
        ? '发售日 新→旧 · 销量 ≥ ${state.threshold} · '
              '已抓取 ${state.fetchedCount} 条，过滤 ${state.hiddenCount} 条'
        : '发售日 新→旧 · 未启用销量过滤 · 已抓取 ${state.fetchedCount} 条';
    return Card(
      elevation: 0,
      color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.55),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.new_releases_outlined,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isGame
                        ? 'DLsite 游戏更新 · 第 ${state.loadedPages} 页'
                        : 'DLsite 音声更新 · 第 ${state.loadedPages} 页',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!isGame)
                  IconButton(
                    tooltip: 'DLsite 本地收藏夹',
                    onPressed: onOpenSaved,
                    visualDensity: VisualDensity.compact,
                    icon: Badge(
                      isLabelVisible: savedCount > 0,
                      label: Text('$savedCount'),
                      child: Icon(
                        savedCount > 0
                            ? Icons.bookmarks_rounded
                            : Icons.bookmarks_outlined,
                        size: 20,
                        color: savedCount > 0 ? favoriteHighlightColor : null,
                      ),
                    ),
                  ),
                TextButton.icon(
                  onPressed: onToggleView,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: Icon(
                    state.gridView
                        ? Icons.view_agenda_outlined
                        : Icons.grid_view_rounded,
                    size: 19,
                  ),
                  label: Text(
                    state.gridView ? '详细' : _gridColumnsLabel(gridColumns),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    summary,
                    maxLines: 2,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (onSearch != null)
                  TextButton.icon(
                    onPressed: onSearch,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('搜索'),
                  ),
                TextButton.icon(
                  onPressed: onFilter,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: Icon(
                    filterActive ? Icons.filter_alt : Icons.filter_alt_off,
                    size: 18,
                  ),
                  label: const Text('过滤'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LastSeenDivider extends StatelessWidget {
  final int newCount;

  const _LastSeenDivider({required this.newCount});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const markerColor = Color(0xFF1565C0);
    final label = newCount > 0
        ? '上方有 $newCount 个新作品 · 到这里可以停了'
        : '没有新作品 · 上次也是从这里开始看的';
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 2,
            decoration: BoxDecoration(
              color: markerColor.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: markerColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: markerColor.withValues(alpha: 0.5)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.bookmark_rounded, size: 16, color: markerColor),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '上次浏览到这里',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: markerColor,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: markerColor.withValues(alpha: 0.85),
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyFiltered extends StatelessWidget {
  final DlsiteState state;

  const _EmptyFiltered({required this.state});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
      child: Column(
        children: [
          Icon(
            Icons.filter_alt_off_outlined,
            size: 48,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 10),
          Text(
            state.threshold > 0
                ? '这一页 ${state.fetchedCount} 条作品的销量都低于 ${state.threshold}'
                : '这一页没有可显示的作品',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '可以点下方「继续翻页」，或调整过滤条件。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final DlsiteState state;
  final VoidCallback onLoadMore;

  const _Footer({required this.state, required this.onLoadMore});

  @override
  Widget build(BuildContext context) {
    if (state.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (state.error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            Text(
              '继续加载失败：${state.error}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
            TextButton(onPressed: onLoadMore, child: const Text('点击重试')),
          ],
        ),
      );
    }
    if (!state.hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: Text(
            '已经翻到最后一页',
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: TextButton.icon(
          onPressed: onLoadMore,
          icon: const Icon(Icons.expand_more),
          label: const Text('继续翻页'),
        ),
      ),
    );
  }
}

class _DlsiteCover extends StatelessWidget {
  final String imageUrl;

  const _DlsiteCover({required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fallback = Container(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Icon(Icons.audiotrack, color: theme.colorScheme.onSurfaceVariant),
    );
    if (imageUrl.isEmpty) return fallback;

    return SafeModeBlur(
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        fit: BoxFit.contain,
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

class _DlsiteWorkCard extends StatelessWidget {
  final DlsiteWork work;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSecondaryTap;
  final bool highlighted;

  const _DlsiteWorkCard({
    required this.work,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: highlighted ? kikoFavoriteBorderSide : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onSecondaryTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 112,
                  child: AspectRatio(
                    aspectRatio: 4 / 3,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _DlsiteCover(imageUrl: work.imageUrl),
                        if (highlighted) const KikoFavoriteHeart(compact: true),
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
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 112,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        work.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (work.circle.isNotEmpty || work.author.isNotEmpty)
                        Text(
                          [
                            if (work.circle.isNotEmpty) work.circle,
                            if (work.author.isNotEmpty) 'CV: ${work.author}',
                          ].join('  ·  '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      const Spacer(),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (work.sales != null)
                            _MetaChip(
                              icon: Icons.shopping_bag_outlined,
                              label: '${work.sales} 销量',
                              emphasized: true,
                            )
                          else if (work.salesText.isNotEmpty)
                            _MetaChip(
                              icon: Icons.shopping_bag_outlined,
                              label: work.salesText,
                            ),
                          if (work.rating != null)
                            _MetaChip(
                              icon: Icons.star_rounded,
                              label: work.reviewCount != null
                                  ? '${work.rating!.toStringAsFixed(1)} (${work.reviewCount})'
                                  : work.rating!.toStringAsFixed(1),
                            ),
                          if (work.priceText.isNotEmpty)
                            _MetaChip(
                              icon: Icons.payments_outlined,
                              label: work.priceText,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            work.id,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                          const Spacer(),
                          Icon(
                            Icons.open_in_new,
                            size: 15,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '详情 / 试听',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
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
      ),
    );
  }
}

class _DlsiteGridCard extends StatelessWidget {
  final DlsiteWork work;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSecondaryTap;
  final bool highlighted;

  const _DlsiteGridCard({
    required this.work,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final salesLabel = work.sales != null
        ? '${work.sales}'
        : (work.salesText.isNotEmpty ? work.salesText : '—');
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: highlighted ? kikoFavoriteBorderSide : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onSecondaryTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _DlsiteCover(imageUrl: work.imageUrl),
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
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      work.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    if (work.circle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        work.circle,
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
                    if (work.author.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        'CV: ${work.author}',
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
                        Icon(
                          Icons.shopping_bag_outlined,
                          size: 11,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 2),
                        Flexible(
                          child: Text(
                            salesLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w700,
                              fontSize: 10,
                            ),
                          ),
                        ),
                        if (work.rating != null) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.star_rounded,
                            size: 11,
                            color: theme.colorScheme.tertiary,
                          ),
                          Text(
                            work.rating!.toStringAsFixed(1),
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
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
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool emphasized;

  const _MetaChip({
    required this.icon,
    required this.label,
    this.emphasized = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = emphasized
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: emphasized
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.72)
            : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

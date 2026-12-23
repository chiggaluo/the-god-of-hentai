import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../providers/content_favorites_provider.dart';
import '../providers/dlsite_game_favorites_provider.dart';
import '../providers/dlsite_provider.dart';
import '../providers/dlsite_saved_provider.dart';
import '../services/dlsite_api_service.dart';
import '../widgets/dlsite_game_review_dialog.dart';
import '../widgets/entity_favorite_sheet.dart';
import '../widgets/kiko_favorite_marker.dart';
import '../../../../ui/widgets/pull_load_more.dart';
import 'dlsite_detail_screen.dart';

/// DLsite 音声 / 游戏关键词搜索结果页。
///
/// 支持社团名、声优名、作品标题和 RJ 番号；结果沿用 DLsite 站内搜索结果，
/// 每页 30 条，可继续翻页，点卡片在 App 内打开详情。
class DlsiteSearchScreen extends ConsumerStatefulWidget {
  final String keyword;
  final bool games;

  const DlsiteSearchScreen({super.key, this.keyword = '', required this.games});

  static Route<void> route({String keyword = '', required bool games}) {
    return MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/dlsite-search'),
      builder: (_) => DlsiteSearchScreen(keyword: keyword, games: games),
    );
  }

  @override
  ConsumerState<DlsiteSearchScreen> createState() => _DlsiteSearchScreenState();
}

class _DlsiteSearchScreenState extends ConsumerState<DlsiteSearchScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _queryController = TextEditingController();
  final List<DlsiteWork> _works = [];
  String _keyword = '';
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  int _loadedPage = 0;

  DlsiteApiService get _api => ref.read(
    widget.games ? dlsiteGameApiServiceProvider : dlsiteApiServiceProvider,
  );

  @override
  void initState() {
    super.initState();
    _keyword = widget.keyword.trim();
    _queryController.text = _keyword;
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _keyword.isNotEmpty) _startSearch();
    });
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _queryController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  void _submitSearch() {
    if (_loading) return;
    final query = _queryController.text.trim();
    if (query.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              widget.games ? '请输入游戏名、社团名或 RJ 编号' : '请输入标题、社团名、声优名或 RJ 编号',
            ),
          ),
        );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _keyword = query);
    _startSearch();
  }

  Future<void> _startSearch() async {
    if (!mounted || _loading) return;
    final keyword = _keyword.trim();
    if (keyword.isEmpty) return;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _hasMore = true;
      _error = null;
      _loadedPage = 0;
      _works.clear();
    });
    try {
      final result = await _api.searchWorks(keyword, page: 1);
      if (!mounted) return;
      setState(() {
        _works.addAll(result.works);
        _hasMore = result.hasNextPage;
        _loadedPage = 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final nextPage = _loadedPage + 1;
      final result = await _api.searchWorks(_keyword, page: nextPage);
      if (!mounted) return;
      final existing = _works.map((w) => w.id).toSet();
      setState(() {
        for (final work in result.works) {
          if (existing.add(work.id)) _works.add(work);
        }
        _hasMore = result.hasNextPage;
        _loadedPage = nextPage;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loadingMore = false;
      });
    }
  }

  Future<void> _openWork(DlsiteWork work) async {
    await Navigator.of(
      context,
    ).push(DlsiteDetailScreen.route(work, showCrossSource: !widget.games));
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
    final theme = Theme.of(context);
    final favorites = ref.watch(contentFavoritesProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.games ? 'DLsite 游戏搜索' : 'DLsite 音声搜索'),
        actions: [
          IconButton(
            tooltip: '重新搜索',
            onPressed: _loading ? null : _startSearch,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        autofocus: _keyword.isEmpty,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _submitSearch(),
                        decoration: InputDecoration(
                          hintText: widget.games
                              ? '游戏标题 / 社团名 / RJ 编号'
                              : '标题 / 社团名 / 声优名 / RJ 编号',
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 20,
                          ),
                          isDense: true,
                          filled: true,
                          fillColor: theme.colorScheme.surface.withValues(
                            alpha: 0.72,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _loading ? null : _submitSearch,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('搜索'),
                    ),
                  ],
                ),
                if (_keyword.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, left: 2, right: 2),
                    child: Text(
                      _loading
                          ? '正在 DLsite 搜索「$_keyword」…'
                          : '关键词：$_keyword · 已加载 ${_works.length} 条 · 第 $_loadedPage 页',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: _buildBody(theme, favorites)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme, ContentFavoritesState favorites) {
    final saved = widget.games
        ? ref.watch(dlsiteGameSavedWorksProvider)
        : ref.watch(dlsiteSavedWorksProvider);
    final savedIds = saved.map((w) => w.id).toSet();
    if (_keyword.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.manage_search_rounded,
                size: 58,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                widget.games ? '搜索 DLsite 游戏资讯' : '搜索 DLsite 音声资讯',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.games
                    ? '输入游戏名、社团名或 RJ 编号，点「搜索」或按回车。\n找到作品后点进详情页，即可添加到喜欢和本地收藏。'
                    : '输入标题、社团名、声优名或 RJ 编号，点「搜索」或按回车。\n找到作品后点进详情页，即可添加到喜欢和本地收藏。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.55,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_loading && _works.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 14),
            Text('正在 DLsite 搜索「$_keyword」…'),
          ],
        ),
      );
    }
    if (_error != null && _works.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 52,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 12),
              const Text('搜索失败'),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _startSearch,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_works.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 56,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text('没有找到「$_keyword」', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                widget.games
                    ? '可以换一个社团名、作品标题或 RJ 编号再试试。'
                    : '可以换一个社团名、声优名、标题或 RJ 号再试试。',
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

    return PullLoadMore(
      hasMore: _hasMore,
      loading: _loadingMore,
      onLoadMore: _loadMore,
      child: RefreshIndicator(
        onRefresh: _startSearch,
        child: ListView.separated(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
          itemCount: _works.length + 1,
          separatorBuilder: (_, index) => index >= _works.length - 1
              ? const SizedBox.shrink()
              : const SizedBox(height: 8),
          itemBuilder: (context, index) {
            if (index == _works.length) {
              return _buildFooter(theme);
            }
            final work = _works[index];
            return _DlsiteSearchCard(
              work: work,
              isGame: widget.games,
              highlighted:
                  favorites.matchesDlsite(work) || savedIds.contains(work.id),
              onTap: () => _openWork(work),
              onLongPress: () => _handleLongPress(work),
              onSecondaryTap: () => _handleLongPress(work),
            );
          },
        ),
      ),
    );
  }

  Widget _buildFooter(ThemeData theme) {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            Text(
              '加载下一页失败：$_error',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
            ),
            TextButton(onPressed: _loadMore, child: const Text('点击重试')),
          ],
        ),
      );
    }
    if (!_hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: Text(
            '已显示全部搜索结果',
            style: TextStyle(color: theme.colorScheme.outline),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: TextButton.icon(
          onPressed: _loadMore,
          icon: const Icon(Icons.expand_more),
          label: const Text('继续加载'),
        ),
      ),
    );
  }
}

class _DlsiteSearchCard extends StatelessWidget {
  final DlsiteWork work;
  final bool isGame;
  final bool highlighted;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSecondaryTap;

  const _DlsiteSearchCard({
    required this.work,
    required this.isGame,
    required this.highlighted,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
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
                  width: 120,
                  height: 90,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _cover(theme, work.imageUrl),
                      if (highlighted) const KikoFavoriteHeart(compact: true),
                      if (highlighted)
                        const Positioned(
                          left: 3,
                          top: 3,
                          child: KikoFavoriteBadge(),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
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
                          if (work.author.isNotEmpty)
                            isGame ? work.author : 'CV: ${work.author}',
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (work.sales != null)
                          _chip(
                            theme,
                            Icons.shopping_bag_outlined,
                            '${work.sales} 销量',
                            emphasized: true,
                          ),
                        if (work.rating != null)
                          _chip(
                            theme,
                            Icons.star_rounded,
                            work.rating!.toStringAsFixed(1),
                          ),
                        if (work.priceText.isNotEmpty)
                          _chip(theme, Icons.payments_outlined, work.priceText),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(
                          work.id,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '查看详情',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: theme.colorScheme.primary,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cover(ThemeData theme, String url) {
    final fallback = Container(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Icon(
        isGame ? Icons.sports_esports_outlined : Icons.audiotrack,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    if (url.isEmpty) return fallback;
    return SafeModeBlur(
      child: CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.contain,
        httpHeaders: const {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 Chrome/148.0.0.0 Safari/537.36',
          'Referer': 'https://www.dlsite.com/',
        },
        placeholder: (_, __) =>
            Container(color: theme.colorScheme.surfaceContainerHighest),
        errorWidget: (_, __, ___) => fallback,
      ),
    );
  }

  Widget _chip(
    ThemeData theme,
    IconData icon,
    String label, {
    bool emphasized = false,
  }) {
    final color = emphasized
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 2),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: color,
            fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

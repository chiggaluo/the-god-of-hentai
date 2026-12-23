import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../safe_mode.dart';
import '../shell/floating_section_nav.dart';
import '../western/western_detail_screen.dart';
import '../western/western_models.dart';
import '../western/western_playback.dart';
import '../western/western_store.dart';
import '../western/western_widgets.dart';
import 'irmlab_api.dart';
import 'irmlab_store.dart';

const Color kIrmAccent = Color(0xFFFF8AA8);

String irmCodeFromCover(String cover) {
  final match = RegExp(
    r'/(?:digital/video|mono/movie|digital/anime|amateur)/([a-z0-9_]+)/',
    caseSensitive: false,
  ).firstMatch(cover);
  return match?.group(1)?.toLowerCase() ?? '';
}

/// 视频 → 资讯 → IRMLAB（イラマチオ研究所）全作品一覧。
///
/// 视觉与交互以 DickDrainers 资讯页为模板：
/// · 打开时优先显示本地快照，只有手动刷新 / 下拉刷新才会重新抓 releasedate.php；
/// · 点击卡片进入复用详情页（简介 / 标签 / 厂牌 / 已开启片源识别 / 原网页）；
/// · 滚动到底部自动抓取 releasedate_2.php、releasedate_3.php … 并追加到本地快照。
class IrmlabView extends ConsumerStatefulWidget {
  const IrmlabView({super.key});

  @override
  ConsumerState<IrmlabView> createState() => _IrmlabViewState();
}

class _IrmlabViewState extends ConsumerState<IrmlabView> {
  final ScrollController _scroll = ScrollController();

  List<WesternWork> _works = const [];
  String _nextPageUrl = '';
  int _currentPage = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  bool _initialLoading = true;
  bool _refreshing = false;
  bool _loadingMore = false;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _bootstrap();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final snapshot = await IrmlabStore.read();
    if (!mounted) return;
    if (snapshot != null && snapshot.works.isNotEmpty) {
      setState(() {
        _works = snapshot.works;
        _nextPageUrl = snapshot.nextPageUrl;
        _currentPage = snapshot.currentPage;
        _totalPages = snapshot.totalPages;
        _totalCount = snapshot.totalCount;
        _initialLoading = false;
        _error = null;
      });
      return;
    }
    await _refreshFirstPage();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 700) {
      _loadMore();
    }
  }

  Future<void> _refreshFirstPage() async {
    if (_refreshing) return;
    final gen = ++_generation;
    if (mounted) {
      setState(() {
        _refreshing = true;
        if (_works.isEmpty) _initialLoading = true;
        _error = null;
      });
    }
    try {
      final page = await IrmlabApiService.fetchReleasedPage(
        IrmlabApiService.releaseUrl,
      );
      if (!mounted || gen != _generation) return;
      final snapshot = IrmlabSnapshot(
        works: page.works,
        nextPageUrl: page.nextPageUrl,
        fetchedAt: DateTime.now(),
        currentPage: page.currentPage,
        totalPages: page.totalPages,
        totalCount: page.totalCount,
      );
      try {
        await IrmlabStore.write(snapshot);
      } catch (_) {}
      if (!mounted || gen != _generation) return;
      setState(() {
        _works = snapshot.works;
        _nextPageUrl = snapshot.nextPageUrl;
        _currentPage = snapshot.currentPage;
        _totalPages = snapshot.totalPages;
        _totalCount = snapshot.totalCount;
        _initialLoading = false;
        _refreshing = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      final message = irmErrorMessage(e);
      if (_works.isEmpty) {
        // 首次加载失败时再给本地快照一次兜底机会（例如断网冷启动）。
        final snapshot = await IrmlabStore.read();
        if (!mounted || gen != _generation) return;
        if (snapshot != null && snapshot.works.isNotEmpty) {
          setState(() {
            _works = snapshot.works;
            _nextPageUrl = snapshot.nextPageUrl;
            _currentPage = snapshot.currentPage;
            _totalPages = snapshot.totalPages;
            _totalCount = snapshot.totalCount;
            _initialLoading = false;
            _refreshing = false;
            _loadingMore = false;
            _error = null;
          });
          return;
        }
        setState(() {
          _initialLoading = false;
          _refreshing = false;
          _loadingMore = false;
          _error = message;
        });
        return;
      }
      setState(() {
        _refreshing = false;
        _loadingMore = false;
      });
      showWesternSnack(context, 'IRMLAB 刷新失败：$message');
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore ||
        _refreshing ||
        _initialLoading ||
        _nextPageUrl.trim().isEmpty) {
      return;
    }
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await IrmlabApiService.fetchReleasedPage(_nextPageUrl);
      if (!mounted || gen != _generation) return;
      final seen = _works.map((e) => e.id).toSet();
      final merged = <WesternWork>[
        ..._works,
        ...page.works.where((e) => seen.add(e.id)),
      ];
      final snapshot = IrmlabSnapshot(
        works: merged,
        nextPageUrl: page.nextPageUrl,
        fetchedAt: DateTime.now(),
        currentPage: page.currentPage,
        totalPages: page.totalPages > 0 ? page.totalPages : _totalPages,
        totalCount: page.totalCount > 0 ? page.totalCount : _totalCount,
      );
      try {
        await IrmlabStore.write(snapshot);
      } catch (_) {}
      if (!mounted || gen != _generation) return;
      setState(() {
        _works = merged;
        _nextPageUrl = snapshot.nextPageUrl;
        _currentPage = snapshot.currentPage;
        _totalPages = snapshot.totalPages;
        _totalCount = snapshot.totalCount;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() => _loadingMore = false);
      showWesternSnack(context, 'IRMLAB 加载更多失败：${irmErrorMessage(e)}');
    }
  }

  void _openDetail(WesternWork work) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => WesternDetailScreen(work: work)));
  }

  Future<void> _toggleFavorite(WesternWork work) async {
    final nowFav = await ref
        .read(westernFavoritesProvider.notifier)
        .toggle(work);
    if (!mounted) return;
    showWesternSnack(context, nowFav ? '已加入喜欢' : '已取消喜欢');
  }

  Future<void> _toggleMark(WesternWork work) async {
    final nowMarked = await ref
        .read(westernMarksProvider.notifier)
        .toggle(work);
    if (!mounted) return;
    showWesternSnack(context, nowMarked ? '已标记' : '已取消标记');
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(westernAuthProvider);
    final favorites = ref.watch(westernFavoritesProvider);
    final marks = ref.watch(westernMarksProvider);
    final favIds = favorites.map((e) => e.id).toSet();
    final markIds = marks.map((e) => e.id).toSet();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: kWesternPanel,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.07),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 14,
                          color: kWesternMuted,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'IRMLAB 全作品 · 已加载 ${_works.length}'
                            '${_totalCount > 0 ? ' / $_totalCount' : ''}'
                            ' · 手动刷新更新',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: kWesternMuted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: '刷新 IRMLAB',
                onPressed: _refreshing ? null : _refreshFirstPage,
                icon: _refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: kIrmAccent,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded, color: kWesternText),
              ),
            ],
          ),
        ),
        Expanded(
          child: _buildBody(auth: auth, favIds: favIds, markIds: markIds),
        ),
      ],
    );
  }

  Widget _buildBody({
    required WesternAuthState auth,
    required Set<String> favIds,
    required Set<String> markIds,
  }) {
    if (_initialLoading && _works.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: kIrmAccent));
    }
    if (_error != null && _works.isEmpty) {
      return WesternErrorView(
        message: _error!,
        onRetry: _refreshFirstPage,
        extraLabel: '原网页',
        onExtra: () => openWesternExternalUrl(
          IrmlabApiService.releaseUrl,
          context: context,
        ),
        onRefresh: _refreshFirstPage,
      );
    }
    if (_works.isEmpty) {
      return WesternEmptyView(
        icon: Icons.science_outlined,
        title: 'IRMLAB 暂无作品',
        subtitle: '全作品页可能暂时无法访问，或页面结构发生了变化。',
        actionLabel: '刷新',
        onAction: _refreshFirstPage,
        onRefresh: _refreshFirstPage,
      );
    }

    final bottomInset = floatingSectionBottomInset(context, minimum: 32);
    return RefreshIndicator(
      color: kIrmAccent,
      backgroundColor: kWesternPanel,
      onRefresh: _refreshFirstPage,
      child: ListView.separated(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(14, 4, 14, bottomInset),
        itemCount: _works.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          if (index == _works.length) return _buildFooter();
          final work = _works[index];
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: _IrmlabWorkCard(
                work: work,
                blurred: SafeModeScope.enabledOf(context),
                headers: westernCoverHeaders(work, auth.effectiveUserAgent),
                favorite: favIds.contains(work.id),
                marked: markIds.contains(work.id),
                onTap: () => _openDetail(work),
                onMenu: () => showWesternWorkMenu(
                  context,
                  ref,
                  work,
                  onOpenDetail: () => _openDetail(work),
                ),
                onFavorite: () => _toggleFavorite(work),
                onMark: () => _toggleMark(work),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFooter() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 10),
          child: Column(
            children: [
              if (_loadingMore)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: kIrmAccent,
                        ),
                      ),
                      SizedBox(width: 8),
                      Text(
                        '正在加载下一页…',
                        style: TextStyle(color: kWesternMuted, fontSize: 12),
                      ),
                    ],
                  ),
                )
              else if (_nextPageUrl.isNotEmpty)
                TextButton.icon(
                  onPressed: _loadMore,
                  icon: const Icon(
                    Icons.expand_more_rounded,
                    color: kIrmAccent,
                    size: 20,
                  ),
                  label: Text(
                    '加载更多'
                    '${_totalPages > 1 ? '（第 ${_currentPage + 1} / $_totalPages 页）' : ''}',
                    style: const TextStyle(
                      color: kWesternText,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '已加载 IRMLAB 全部作品',
                    style: TextStyle(color: kWesternMuted, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 6),
              const Text(
                '内容来自 IRMLAB（イラマチオ研究所）全作品一覧 releasedate.php，按发售日排序；'
                '点击卡片进入详情可查看简介、标签与原网页。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: kWesternMuted,
                  fontSize: 11.5,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IrmlabWorkCard extends StatelessWidget {
  const _IrmlabWorkCard({
    required this.work,
    required this.blurred,
    required this.headers,
    required this.favorite,
    required this.marked,
    required this.onTap,
    required this.onMenu,
    required this.onFavorite,
    required this.onMark,
  });

  final WesternWork work;
  final bool blurred;
  final Map<String, String> headers;
  final bool favorite;
  final bool marked;
  final VoidCallback onTap;
  final VoidCallback onMenu;
  final VoidCallback onFavorite;
  final VoidCallback onMark;

  @override
  Widget build(BuildContext context) {
    final effectiveBlur = blurred || SafeModeScope.enabledOf(context);
    final code = irmCodeFromCover(work.cover);
    final chips = <Widget>[
      if (work.date.trim().isNotEmpty)
        _IrmInfoChip(
          icon: Icons.calendar_today_rounded,
          label: work.date.trim(),
        ),
      if (work.maker.trim().isNotEmpty)
        _IrmInfoChip(
          icon: Icons.storefront_outlined,
          label: work.maker.trim(),
          maxWidth: 160,
        ),
      if (work.tags.isNotEmpty)
        _IrmInfoChip(
          icon: Icons.sell_outlined,
          label: work.tags.take(2).join(' · '),
          maxWidth: 190,
        ),
    ];

    return Material(
      color: kWesternPanel,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMenu,
        onSecondaryTapDown: (_) => onMenu(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final posterWidth = constraints.maxWidth >= 700 ? 148.0 : 116.0;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: posterWidth,
                  child: AspectRatio(
                    aspectRatio: 147 / 200,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(
                          color: kWesternPanelHi,
                          child: _IrmNetworkImage(
                            url: work.cover,
                            headers: headers,
                            blurred: effectiveBlur,
                          ),
                        ),
                        Positioned(
                          left: 6,
                          top: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: kIrmAccent.withValues(alpha: 0.7),
                              ),
                            ),
                            child: const Text(
                              'IRMLAB',
                              style: TextStyle(
                                color: kIrmAccent,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 4,
                          top: 4,
                          child: Column(
                            children: [
                              _IrmCircleButton(
                                icon: favorite
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: favorite ? kIrmAccent : Colors.white,
                                tooltip: favorite ? '取消喜欢' : '喜欢',
                                onTap: onFavorite,
                              ),
                              const SizedBox(height: 4),
                              _IrmCircleButton(
                                icon: marked
                                    ? Icons.bookmark_rounded
                                    : Icons.bookmark_border_rounded,
                                color: marked ? kIrmAccent : Colors.white,
                                tooltip: marked ? '取消标记' : '标记',
                                onTap: onMark,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (code.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: kIrmAccent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: kIrmAccent.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Text(
                                  code.toUpperCase(),
                                  style: const TextStyle(
                                    color: kIrmAccent,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                            const Text(
                              'IRMLAB 资讯',
                              style: TextStyle(
                                color: kWesternMuted,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          work.title.trim().isEmpty
                              ? 'IRMLAB 作品'
                              : work.title.trim(),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: kWesternText,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            height: 1.35,
                          ),
                        ),
                        if (chips.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(spacing: 6, runSpacing: 5, children: chips),
                        ],
                        const SizedBox(height: 9),
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                '简介 / 标签 / 厂牌 / 原网页',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: kWesternMuted,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: onTap,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: kWesternText,
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                side: BorderSide(
                                  color: kIrmAccent.withValues(alpha: 0.65),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                              ),
                              label: const Text(
                                '详情',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _IrmInfoChip extends StatelessWidget {
  const _IrmInfoChip({
    required this.icon,
    required this.label,
    this.maxWidth = 220,
  });

  final IconData icon;
  final String label;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11.5, color: kWesternMuted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: kWesternMuted,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IrmCircleButton extends StatelessWidget {
  const _IrmCircleButton({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.58),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onTap,
          onSecondaryTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, size: 16, color: color),
          ),
        ),
      ),
    );
  }
}

class _IrmNetworkImage extends StatelessWidget {
  const _IrmNetworkImage({
    required this.url,
    required this.headers,
    required this.blurred,
  });

  final String url;
  final Map<String, String> headers;
  final bool blurred;

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (url.trim().isEmpty) {
      child = _placeholder();
    } else {
      child = Image.network(
        url.trim(),
        headers: headers,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _placeholder(),
        loadingBuilder: (context, imageChild, progress) {
          if (progress == null) return imageChild;
          return Stack(
            fit: StackFit.expand,
            children: [
              _placeholder(),
              const Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: kIrmAccent,
                  ),
                ),
              ),
            ],
          );
        },
      );
    }
    if (blurred) {
      child = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: child,
      );
    }
    return child;
  }

  Widget _placeholder() {
    return const ColoredBox(
      color: kWesternPanelHi,
      child: Center(
        child: Icon(
          Icons.movie_filter_outlined,
          color: Colors.white24,
          size: 28,
        ),
      ),
    );
  }
}

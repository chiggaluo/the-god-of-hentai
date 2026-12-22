import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/pull_load_more.dart';
import 'western_api.dart';
import 'western_detail_screen.dart';
import 'western_models.dart';
import 'western_playback.dart';
import 'western_settings_screen.dart';
import 'western_store.dart';
import 'western_widgets.dart';
import 'western_web.dart';

class AggregatorView extends ConsumerStatefulWidget {
  const AggregatorView({super.key});

  @override
  ConsumerState<AggregatorView> createState() => _AggregatorViewState();
}

class _AggregatorViewState extends ConsumerState<AggregatorView> {
  String? _selectedId;

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const WesternMineScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(westernSettingsProvider);
    final sources = settings.aggregators.where((e) => e.enabled).toList();
    if (sources.isEmpty) {
      return WesternEmptyView(
        icon: Icons.hub_outlined,
        title: '还没有配置聚合网站',
        subtitle: '在设置里添加你常看的聚合网址；默认自带 AllPornStream（DickDrainers）、XVideos、SpankBang。',
        actionLabel: '添加聚合网址',
        onAction: _openSettings,
      );
    }
    WesternAggregator? selected;
    for (final e in sources) {
      if (e.id == _selectedId) {
        selected = e;
        break;
      }
    }
    selected ??= sources.first;

    return Column(
      children: [
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 0, 12, 8),
            children: [
              for (final source in sources)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: WesternPillButton(
                    label: source.name,
                    icon: Icons.public,
                    active: source.id == selected.id,
                    compact: true,
                    onTap: () => setState(() => _selectedId = source.id),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(left: 2),
                child: WesternPillButton(
                  label: '管理网址',
                  icon: Icons.tune,
                  compact: true,
                  onTap: _openSettings,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _AggregatorFeed(
            key: ValueKey('${selected.id}|${selected.url}'),
            aggregator: selected,
          ),
        ),
      ],
    );
  }
}

class _AggregatorFeed extends ConsumerStatefulWidget {
  const _AggregatorFeed({super.key, required this.aggregator});

  final WesternAggregator aggregator;

  @override
  ConsumerState<_AggregatorFeed> createState() => _AggregatorFeedState();
}

class _AggregatorFeedState extends ConsumerState<_AggregatorFeed> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<WesternWork> _works = const [];
  String _nextPageUrl = '';
  String _currentUrl = '';
  String _activeQuery = '';
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  bool _needVerify = false;
  bool _errorOnMore = false;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.aggregator.url;
    Future<void>.microtask(_load);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({
    bool more = false,
    bool forceRefresh = false,
    String? targetUrl,
    bool silent = false,
  }) async {
    if (more) {
      if (_loadingMore || _nextPageUrl.trim().isEmpty) return;
      setState(() => _loadingMore = true);
    } else {
      setState(() {
        if (!silent) {
          _loading = true;
          _loadingMore = false;
        }
        _error = null;
        _needVerify = false;
      });
    }
    final target = more
        ? _nextPageUrl
        : (targetUrl ??
              (_activeQuery.trim().isEmpty
                  ? widget.aggregator.url
                  : WesternApiService.buildAggregatorSearchUrl(
                      widget.aggregator,
                      _activeQuery,
                    )));
    if (!more) _currentUrl = target;
    try {
      final result = await WesternApiService.fetchAggregatorPage(
        target,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        if (more) {
          final existing = _works.map((e) => e.id).toSet();
          _works = [
            ..._works,
            ...result.works.where((w) => existing.add(w.id)),
          ];
        } else {
          _works = result.works;
        }
        _nextPageUrl = result.nextPageUrl;
        _loading = false;
        _loadingMore = false;
        _error = null;
        _needVerify = false;
        _errorOnMore = false;
      });
    } on WesternApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.message;
        _errorOnMore = more;
        _needVerify =
            e is WesternChallengeException ||
            e.message.contains('拦截') ||
            e.message.contains('验证') ||
            e.message.contains('Cloudflare');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = westernErrorMessage(e, fallback: '聚合站加载失败，请稍后重试');
        _needVerify = false;
      });
    }
  }

  Future<void> _refresh() => _load(forceRefresh: true, silent: true);

  Future<void> _submitSearch() async {
    final q = _searchCtrl.text.trim();
    setState(() => _activeQuery = q);
    await _load(
      targetUrl: q.isEmpty
          ? widget.aggregator.url
          : WesternApiService.buildAggregatorSearchUrl(widget.aggregator, q),
    );
  }

  Future<void> _clearSearch() async {
    _searchCtrl.clear();
    setState(() => _activeQuery = '');
    await _load(targetUrl: widget.aggregator.url);
  }

  Future<void> _verify() async {
    final target = _errorOnMore && _nextPageUrl.trim().isNotEmpty
        ? _nextPageUrl
        : (_currentUrl.trim().isEmpty ? widget.aggregator.url : _currentUrl);
    final result = await Navigator.of(context, rootNavigator: true)
        .push<WesternWebResult>(
          MaterialPageRoute(
            builder: (_) => WesternVerifyScreen(
              initialUrl: target.trim().isEmpty ? widget.aggregator.url : target,
              title: '${widget.aggregator.name} 验证',
            ),
          ),
        );
    if (result == null || !mounted) return;
    await WesternBridgePool.instance.resetOrigin(widget.aggregator.url);
    if (!mounted) return;
    final parsed = WesternApiService.parseAggregatorList(
      result.html,
      result.url,
    );
    if (parsed.works.isNotEmpty) {
      setState(() {
        _works = parsed.works;
        _nextPageUrl = parsed.nextPageUrl;
        _loading = false;
        _loadingMore = false;
        _error = null;
        _needVerify = false;
      });
      showWesternSnack(context, '已提取 ${parsed.works.length} 条内容');
    } else {
      showWesternSnack(context, '当前页面未发现视频卡片，将重新通过内嵌浏览器加载');
      await _load();
    }
  }

  void _openDetail(WesternWork work) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => WesternDetailScreen(work: work)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(westernSettingsProvider);
    final favorites = ref.watch(westernFavoritesProvider);
    final marks = ref.watch(westernMarksProvider);
    final auth = ref.watch(westernAuthProvider);
    final favIds = favorites.map((e) => e.id).toSet();
    final markIds = marks.map((e) => e.id).toSet();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
          child: TextField(
            controller: _searchCtrl,
            style: const TextStyle(color: kWesternText, fontSize: 13),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _submitSearch(),
            decoration: InputDecoration(
              isDense: true,
              hintText: '只在「${widget.aggregator.name}」内搜索',
              hintStyle: const TextStyle(color: kWesternMuted, fontSize: 12.5),
              prefixIcon: const Icon(
                Icons.search,
                size: 18,
                color: kWesternMuted,
              ),
              suffixIcon: _activeQuery.isNotEmpty
                  ? IconButton(
                      tooltip: '退出搜索',
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: kWesternMuted,
                      ),
                      onPressed: _clearSearch,
                    )
                  : IconButton(
                      tooltip: '搜索当前聚合站',
                      icon: const Icon(
                        Icons.arrow_forward_rounded,
                        size: 18,
                        color: kWesternAccent,
                      ),
                      onPressed: _submitSearch,
                    ),
              filled: true,
              fillColor: kWesternPanel,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Expanded(child: _buildContent(
          settings: settings,
          favIds: favIds,
          markIds: markIds,
          auth: auth,
        )),
      ],
    );
  }

  Widget _buildContent({
    required WesternSettingsState settings,
    required Set<String> favIds,
    required Set<String> markIds,
    required WesternAuthState auth,
  }) {
    if (_loading && _works.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _works.isEmpty) {
      return WesternErrorView(
        message: _error!,
        onRetry: () => _load(forceRefresh: true),
        extraLabel: _needVerify ? '打开验证页' : '在外部浏览器打开',
        onExtra: _needVerify
            ? _verify
            : () => openWesternExternalUrl(_currentUrl, context: context),
        onRefresh: _refresh,
      );
    }
    if (_works.isEmpty) {
      return WesternEmptyView(
        icon: Icons.video_collection_outlined,
        title: _activeQuery.isNotEmpty
            ? '「${widget.aggregator.name}」没有搜索到结果'
            : '${widget.aggregator.name} 没有解析到视频卡片',
        subtitle: _activeQuery.isNotEmpty
            ? '只在这个聚合站内搜索；可换个关键词、刷新或打开验证页。'
            : '可尝试刷新、打开验证页，或在外部浏览器检查该网址是否可正常访问。',
        actionLabel: _activeQuery.isNotEmpty ? '清空搜索并刷新' : '刷新',
        onAction: _activeQuery.isNotEmpty
            ? _clearSearch
            : () => _load(forceRefresh: true),
        secondaryLabel: '打开验证页',
        onSecondary: _verify,
        onRefresh: _refresh,
      );
    }
    return PullLoadMore(
      hasMore: _nextPageUrl.isNotEmpty,
      loading: _loadingMore,
      onLoadMore: () => _load(more: true),
      child: RefreshIndicator(
        color: kWesternAccent,
        backgroundColor: kWesternPanel,
        onRefresh: _refresh,
        child: WesternCoverGrid(
          works: _works,
          blurred: false,
          headersBuilder: (work) =>
              westernCoverHeaders(work, auth.effectiveUserAgent),
          favoriteIds: favIds,
          markedIds: markIds,
          onTapWork: _openDetail,
          onMenuWork: (work) => showWesternWorkMenu(
            context,
            ref,
            work,
            onOpenDetail: () => _openDetail(work),
          ),
          onLoadMore: _nextPageUrl.isNotEmpty ? () => _load(more: true) : null,
          hasMore: _nextPageUrl.isNotEmpty,
          loadingMore: _loadingMore,
          footer: _error != null
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFFFF8A8A),
                          fontSize: 12,
                        ),
                      ),
                      if (_needVerify)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: WesternPillButton(
                            label: '打开验证页',
                            compact: true,
                            onTap: _verify,
                          ),
                        ),
                    ],
                  ),
                )
              : null,
        ),
      ),
    );
  }
}
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/pull_load_more.dart';
import 'jav_api.dart';
import 'jav_detail_screen.dart';
import 'jav_models.dart';
import 'jav_store.dart';
import 'jav_widgets.dart';
import 'missav_web_bridge.dart';

class MissAvView extends ConsumerStatefulWidget {
  const MissAvView({super.key});

  @override
  ConsumerState<MissAvView> createState() => _MissAvViewState();
}

class _MissAvViewState extends ConsumerState<MissAvView> {
  int _tab = 0; // 0 发现, 1 历史
  List<JavWork> _works = const [];
  String _nextPageUrl = '';
  String _currentQuery = '';
  bool _searchOpen = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _needsVerify = false;
  int _columns = 3;
  String? _error;
  final TextEditingController _searchCtrl = TextEditingController();
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDiscover());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  JavCustomSource? _customSource(JavSettingsState settings) {
    if (settings.missavSource == 'missav') return null;
    return ref.read(javCustomSourcesProvider.notifier).find(settings.missavSource);
  }

  String _sourceName(JavSettingsState settings) {
    final custom = _customSource(settings);
    if (custom != null) return custom.name;
    if (settings.missavSource != 'missav') return 'MissAV';
    return 'MissAV';
  }

  Future<void> _loadDiscover({bool silent = false}) async {
    final gen = ++_generation;
    final settings = ref.read(javSettingsProvider);
    final custom = _customSource(settings);
    setState(() {
      if (!silent) {
        _loading = true;
        _nextPageUrl = '';
      }
      _error = null;
      _needsVerify = false;
    });
    try {
      JavPageResult result;
      if (custom != null) {
        result = await JavApiService.fetchCustomSource(
          custom,
          query: _currentQuery,
        );
      } else {
        result = _currentQuery.isEmpty
            ? await JavApiService.fetchMissavHome()
            : await JavApiService.searchMissav(_currentQuery);
      }
      if (!mounted || gen != _generation) return;
      setState(() {
        _works = result.works;
        _nextPageUrl = result.nextPageUrl;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      final message = javErrorMessage(e, fallback: '加载失败，请检查网络后重试');
      final cloudflare = custom == null &&
          (message.contains('Cloudflare') || message.contains('拦截'));
      setState(() {
        _loading = false;
        _needsVerify = cloudflare;
        _error = message;
      });
    }
  }

  Future<void> _refresh() async {
    if (_tab == 1) {
      setState(() {});
      return;
    }
    await _loadDiscover(silent: true);
  }

  Future<void> _verifyMissAv() async {
    final target = _currentQuery.isEmpty
        ? 'https://missav123.com/dm247/cn/new'
        : '${JavApiService.missavSearchRoot}/${Uri.encodeComponent(_currentQuery)}';
    final result = await Navigator.of(context, rootNavigator: true)
        .push<MissAvWebResult>(
          MaterialPageRoute(builder: (_) => MissAvVerifyScreen(initialUrl: target)),
        );
    if (result == null || !mounted) return;
    await MissAvBridge.instance.reset();
    final parsed = JavApiService.parseMissavList(result.html, result.url);
    if (!mounted) return;
    if (parsed.works.isNotEmpty) {
      setState(() {
        _works = parsed.works;
        _nextPageUrl = parsed.nextPageUrl;
        _needsVerify = false;
        _error = null;
        _loading = false;
      });
    } else {
      await _loadDiscover();
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _nextPageUrl.isEmpty) return;
    final settings = ref.read(javSettingsProvider);
    final custom = _customSource(settings);
    setState(() => _loadingMore = true);
    try {
      final result = custom != null
          ? await JavApiService.fetchCustomSource(
              custom,
              pageUrl: _nextPageUrl,
            )
          : await JavApiService.fetchMissavUrl(_nextPageUrl);
      if (!mounted) return;
      final existing = _works.map((e) => e.id).toSet();
      setState(() {
        _works = [..._works, ...result.works.where((e) => existing.add(e.id))];
        _nextPageUrl = result.nextPageUrl;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(javErrorMessage(e, fallback: '加载更多失败，请稍后重试'))),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _submitSearch(String raw) {
    final q = raw.trim();
    setState(() {
      _currentQuery = q;
      _tab = 0;
      _searchOpen = true;
    });
    _loadDiscover();
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() {
      _currentQuery = '';
      _searchOpen = false;
    });
    _loadDiscover();
  }

  void _selectTab(int tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
  }

  Future<void> _selectSource(String value) async {
    if (value == 'add_source') {
      await _showAddSourceDialog();
      return;
    }
    if (value.startsWith('delete:')) {
      final id = value.substring('delete:'.length);
      final source = ref.read(javCustomSourcesProvider.notifier).find(id);
      if (source != null) await _onSourceLongPressMenu(source);
      return;
    }
    await ref.read(javSettingsProvider.notifier).setMissavSource(value);
    if (!mounted) return;
    setState(() {
      _currentQuery = '';
      _searchCtrl.clear();
      _tab = 0;
      _searchOpen = false;
    });
    await _loadDiscover();
  }

  Future<void> _showAddSourceDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final searchCtrl = TextEditingController();
    final added = await showDialog<JavCustomSource?>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1D1F2A),
          title: const Text(
            '添加自定义站源',
            style: TextStyle(color: Colors.white, fontSize: 16),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: '源名称（可选）',
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: urlCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '网站首页 / 列表页网址',
                    hintText: 'https://example.com/videos',
                    labelStyle: TextStyle(color: Colors.white54),
                    hintStyle: TextStyle(color: Colors.white24, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: searchCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '搜索地址模板（可选）',
                    hintText: 'https://example.com/search/{query}',
                    labelStyle: TextStyle(color: Colors.white54),
                    hintStyle: TextStyle(color: Colors.white24, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '保存时会把网址自动转换成 JSON 源文件（含 id / name / url / searchTemplate），在站源菜单里可随时切换。',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.45),
                    fontSize: 11.5,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final source = await ref
                    .read(javCustomSourcesProvider.notifier)
                    .add(
                      name: nameCtrl.text,
                      url: urlCtrl.text,
                      searchTemplate: searchCtrl.text,
                    );
                if (ctx.mounted) Navigator.of(ctx).pop(source);
              },
              child: const Text('生成源并添加'),
            ),
          ],
        );
      },
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
    searchCtrl.dispose();
    if (added == null || !mounted) return;
    await _selectSource(added.id);
  }

  Future<void> _onSourceLongPressMenu(JavCustomSource source) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1D1F2A),
        title: const Text('删除自定义源？', style: TextStyle(color: Colors.white)),
        content: Text(
          '将从 JSON 源文件中移除「${source.name}」。',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (remove != true || !mounted) return;
    final settings = ref.read(javSettingsProvider);
    await ref.read(javCustomSourcesProvider.notifier).remove(source.id);
    if (settings.missavSource == source.id) {
      await ref.read(javSettingsProvider.notifier).setMissavSource('missav');
      await _loadDiscover();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(javSettingsProvider);
    final customSources = ref.watch(javCustomSourcesProvider);
    final allFavorites = ref.watch(javFavoritesProvider);
    final allHistory = ref.watch(javHistoryProvider);
    final favorites =
        allFavorites.where((e) => e.source == 'missav').toList(growable: false);
    final history =
        allHistory.where((e) => e.source == 'missav').toList(growable: false);
    final sourceName = _sourceName(settings);
    final isCustom = _customSource(settings) != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 10, 4),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      JavPillButton(
                        label: '发现',
                        icon: Icons.explore_rounded,
                        selected: _tab == 0,
                        accent: javAccent,
                        onTap: () => _selectTab(0),
                      ),
                      const SizedBox(width: 8),
                      JavPillButton(
                        label: '历史 ${history.length}',
                        icon: Icons.history_rounded,
                        selected: _tab == 1,
                        accent: const Color(0xFF9EC5FF),
                        onTap: () => _selectTab(1),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: '搜索',
                onPressed: () {
                  setState(() => _searchOpen = !_searchOpen);
                },
                icon: Icon(
                  _searchOpen
                      ? Icons.search_off_rounded
                      : Icons.search_rounded,
                  size: 21,
                  color: _searchOpen
                      ? javAccent
                      : Colors.white.withValues(alpha: 0.72),
                ),
              ),
              const SizedBox(width: 2),
              PopupMenuButton<String>(
                tooltip: '站源',
                color: const Color(0xFF20222E),
                onSelected: _selectSource,
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'missav',
                    child: Row(
                      children: [
                        Icon(
                          settings.missavSource == 'missav'
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 17,
                          color: settings.missavSource == 'missav'
                              ? javAccent
                              : Colors.white54,
                        ),
                        const SizedBox(width: 8),
                        const Text('MissAV', style: TextStyle(color: Colors.white)),
                      ],
                    ),
                  ),
                  for (final s in customSources) ...[
                    PopupMenuItem(
                      value: s.id,
                      child: Row(
                        children: [
                          Icon(
                            settings.missavSource == s.id
                                ? Icons.check_circle_rounded
                                : Icons.language_rounded,
                            size: 17,
                            color: settings.missavSource == s.id
                                ? javAccent
                                : Colors.white70,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              s.name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete:${s.id}',
                      height: 34,
                      child: Row(
                        children: [
                          const SizedBox(width: 25),
                          const Icon(
                            Icons.delete_outline_rounded,
                            size: 14,
                            color: Colors.white38,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '删除「${s.name}」',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.5),
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const PopupMenuItem(
                    value: 'add_source',
                    child: Row(
                      children: [
                        Icon(Icons.add_rounded, size: 17, color: javAccent),
                        SizedBox(width: 8),
                        Text('添加自定义源…', style: TextStyle(color: Colors.white)),
                      ],
                    ),
                  ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: javAccent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: javAccent.withValues(alpha: 0.48),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.dns_rounded, size: 14, color: javAccent),
                      const SizedBox(width: 5),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 110),
                        child: Text(
                          '站源：$sourceName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.arrow_drop_down_rounded,
                        size: 16,
                        color: Colors.white70,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_searchOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 14, 6),
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: _submitSearch,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: isCustom
                      ? '在 $sourceName 内搜索…'
                      : '只在 MissAV 内搜索：番号、女优、系列或关键字',
                  hintStyle: TextStyle(
                    color: Colors.white.withValues(alpha: 0.36),
                    fontSize: 12,
                  ),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: Colors.white54,
                  ),
                  suffixIcon: (_searchCtrl.text.isEmpty && _currentQuery.isEmpty)
                      ? null
                      : IconButton(
                          icon: const Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: Colors.white54,
                          ),
                          onPressed: _clearSearch,
                        ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.055),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: _buildBody(settings, favorites, history, sourceName),
              ),
              Positioned(
                right: 14,
                bottom: 18,
                child: JavZoomControls(
                  columns: _columns,
                  onMinus: () => setState(() {
                    if (_columns < JavZoomControls.maxColumns) _columns++;
                  }),
                  onPlus: () => setState(() {
                    if (_columns > JavZoomControls.minColumns) _columns--;
                  }),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBody(
    JavSettingsState settings,
    List<JavWork> favorites,
    List<JavWork> history,
    String sourceName,
  ) {
    final marks = ref.watch(javMarksProvider);
    if (_tab == 1) {
      if (history.isEmpty) {
        return JavEmptyView(
          icon: Icons.history_rounded,
          title: '还没有播放历史',
          subtitle: '在 MissAV 点击播放后，会自动记录最近看过的作品，方便下次继续。',
          onRefresh: _refresh,
        );
      }
      return RefreshIndicator(
        onRefresh: _refresh,
        child: JavCoverGrid(
          works: history,
          blur: settings.coverBlur,
          favorites: favorites,
          marks: marks,
          crossAxisCount: _columns,
          onTap: _openDetail,
          onOpenMenu: (work) => showJavWorkMenu(
            context,
            ref,
            work,
            onOpenDetail: () => _openDetail(work),
          ),
        ),
      );
    }

    if (_loading) {
      return JavLoadingView(
        label: _currentQuery.isEmpty
            ? '正在加载 $sourceName…'
            : '正在搜索 $_currentQuery…',
      );
    }
    if (_needsVerify) {
      return JavEmptyView(
        icon: Icons.shield_outlined,
        title: 'MissAV 需要人机验证',
        subtitle: _error ?? '通过 Cloudflare 验证后会自动提取页面并展示。',
        onRefresh: _refresh,
        action: FilledButton.icon(
          onPressed: _verifyMissAv,
          icon: const Icon(Icons.verified_user_outlined, size: 18),
          label: const Text('打开 MissAV 验证页'),
        ),
      );
    }
    if (_error != null && _works.isEmpty) {
      return JavErrorView(
        message: _error!,
        onRetry: _loadDiscover,
        onRefresh: _refresh,
      );
    }
    if (_works.isEmpty) {
      return JavEmptyView(
        icon: _currentQuery.isEmpty
            ? Icons.wifi_tethering_error_rounded
            : Icons.search_off_rounded,
        title: _currentQuery.isEmpty
            ? '$sourceName 暂无内容'
            : '在 $sourceName 没有找到「$_currentQuery」',
        subtitle: _currentQuery.isEmpty
            ? '可以下拉刷新，或检查网络后重试。'
            : '可以尝试只输入番号（例如 SSIS-001），或换一个关键词。',
        onRefresh: _refresh,
        action: OutlinedButton.icon(
          onPressed: _currentQuery.isEmpty ? _loadDiscover : _clearSearch,
          icon: Icon(
            _currentQuery.isEmpty ? Icons.refresh_rounded : Icons.close_rounded,
            size: 18,
          ),
          label: Text(_currentQuery.isEmpty ? '重试' : '返回发现'),
        ),
      );
    }
    return PullLoadMore(
      hasMore: _nextPageUrl.isNotEmpty,
      loading: _loadingMore,
      onLoadMore: _loadMore,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: JavCoverGrid(
          works: _works,
          blur: settings.coverBlur,
          favorites: ref.watch(javFavoritesProvider),
          marks: marks,
          crossAxisCount: _columns,
          footer: _nextPageUrl.isEmpty
              ? null
              : JavLoadMoreFooter(
                  hasMore: true,
                  loading: _loadingMore,
                  onTap: _loadMore,
                ),
          onTap: _openDetail,
          onOpenMenu: (work) => showJavWorkMenu(
            context,
            ref,
            work,
            onOpenDetail: () => _openDetail(work),
          ),
        ),
      ),
    );
  }

  void _openDetail(JavWork work) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)),
    );
  }
}
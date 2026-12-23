import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'eh_client.dart';
import 'manga_block_rules.dart';
import 'manga_desktop.dart';
import 'manga_favorite_state.dart';
import 'manga_image_loader.dart';
import 'manga_models.dart';
import 'manga_search_query.dart';
import 'manga_store.dart';
import 'manga_widgets.dart';
import '../ui/widgets/pull_load_more.dart';

export 'manga_random_page.dart';

typedef MangaPageLoader =
    Future<MangaPageResult> Function(String? nextGid, {bool forceRefresh});

class MangaSearchRequest {
  const MangaSearchRequest({
    required this.query,
    required this.seq,
    this.name = '',
  });
  final String query;
  final int seq;
  final String name;
}

class MangaFeedPage extends StatefulWidget {
  const MangaFeedPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.loader,
    this.icon = Icons.auto_stories_rounded,
    this.extraHeader,
    this.footerBuilder,
    this.emptyTitle = '这里还没有内容',
    this.emptyMessage = '稍后再来看看吧。',
    this.historyHint = true,
    this.reloadOnReturn = false,
    this.forceInitialRefresh = true,
    this.sessionKey,
    this.resumeSavedOffset = false,
    this.trackLastSeen = false,
    this.ignoreBlockRules = false,
    this.showHeader = true,
    this.showQuickSearchAction = true,
  });

  final String title;
  final String subtitle;
  final MangaPageLoader loader;
  final IconData icon;
  final Widget? extraHeader;
  final String? Function(MangaGallery)? footerBuilder;
  final String emptyTitle;
  final String emptyMessage;
  final bool historyHint;
  final bool reloadOnReturn;

  /// 是否在列表顶部显示标题说明栏（主页已移除该栏位）。
  final bool showHeader;

  /// 标题栏右侧是否显示“快速搜索”按钮；快速搜索也可从屏幕右侧往左滑打开。
  final bool showQuickSearchAction;

  /// 首次打开列表时是否强制跳过页面缓存，直接拉取最新内容。
  /// 漫画主页、收藏、关注、搜索等列表默认都应为最新状态。
  final bool forceInitialRefresh;

  /// 非空时会把滚动位置保存到浏览会话（用于启动时“回溯之前的浏览位置”）。
  final String? sessionKey;
  final bool resumeSavedOffset;

  /// 仅漫画主页开启：记录上次打开时列表最顶部的画廊，并在本次瀑布流对应卡片上
  /// 显示“上次看到这里”标记；搜索、收藏等页面不显示该标记。
  final bool trackLastSeen;

  /// 搜索框搜索时完全不套用屏蔽规则（屏蔽 tag、屏蔽标题、屏蔽上传者均忽略）。
  final bool ignoreBlockRules;

  @override
  State<MangaFeedPage> createState() => _MangaFeedPageState();
}

class _MangaFeedPageState extends State<MangaFeedPage> {
  final ScrollController _scroll = ScrollController();
  final List<MangaGallery> _items = [];
  final Set<int> _selected = {};
  bool _selecting = false;
  bool _batchBusy = false;
  String? _nextGid;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _loadGeneration = 0;
  int _gridRevision = 0;
  List<Map<String, dynamic>> _blockRules = const [];
  List<Map<String, dynamic>> _blockedUsers = const [];
  bool _useBuiltInBlockedUsers = true;
  Timer? _saveTimer;
  bool _restoredOffset = false;
  double _savedOffset = 0;
  int? _lastSeenGid;
  bool _markerLoaded = false;
  bool _homeBoundaryRecorded = false;
  final Completer<void> _markerReady = Completer<void>();

  List<MangaGallery> get _visibleItems {
    if (widget.ignoreBlockRules) return _items;
    if (_blockRules.isEmpty &&
        (!_useBuiltInBlockedUsers || _blockedUsers.isEmpty)) {
      return _items;
    }
    return _items
        .where(
          (g) => !MangaBlockRules.isBlocked(
            g,
            _blockRules,
            builtInBlockedUsers: _blockedUsers,
            useBuiltInBlockedUsers: _useBuiltInBlockedUsers,
          ),
        )
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    MangaBlockRules.revision.addListener(_onRulesChanged);
    _loadRules();
    if (widget.resumeSavedOffset && widget.sessionKey != null) {
      JhentaiStore.instance.loadBrowsingSession().then((s) {
        if (!mounted) return;
        final off = s['offset'];
        if (off is num) {
          _savedOffset = off.toDouble();
          _restoreSavedOffsetIfReady();
        }
      });
    }
    if (widget.trackLastSeen) {
      _loadLastSeenMarker();
    }
    _load(reset: true, forceRefresh: widget.forceInitialRefresh);
  }

  /// 等最新列表和上次滚动偏移都准备好后再恢复位置，避免只恢复了列表却停在顶部。
  void _restoreSavedOffsetIfReady() {
    if (_restoredOffset ||
        !widget.resumeSavedOffset ||
        _savedOffset <= 0 ||
        _loading ||
        _items.isEmpty) {
      return;
    }
    _restoredOffset = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _savedOffset.clamp(0.0, _scroll.position.maxScrollExtent);
      _scroll.jumpTo(target);
    });
  }

  /// 读取上一次主页会话记录的最顶部画廊，用于在新会话瀑布流中标记边界。
  Future<void> _loadLastSeenMarker() async {
    try {
      final raw = await JhentaiStore.instance.readRawConfig(
        'homeLastSeenGallery',
      );
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final gid = decoded['gid'];
          if (gid is num) _lastSeenGid = gid.toInt();
        }
      }
    } catch (_) {}
    _markerLoaded = true;
    if (mounted) setState(() {});
    if (!_markerReady.isCompleted) _markerReady.complete();
  }

  /// 把本次会话列表最顶部的画廊记为下次打开时的“上次看到这里”边界。
  /// 先等旧标记读取完再写入，避免覆盖掉当前界面要显示的标记；本次会话只在首次
  /// 加载成功时记录一次，避免中途手动刷新把没看过的中间新内容也算成“已看到”。
  Future<void> _recordHomeBoundary(List<MangaGallery> galleries) async {
    if (!widget.trackLastSeen || galleries.isEmpty || _homeBoundaryRecorded)
      return;
    final top = galleries.first;
    if (!_markerLoaded) await _markerReady.future;
    if (_homeBoundaryRecorded) return;
    _homeBoundaryRecorded = true;
    try {
      await JhentaiStore.instance.writeRawConfig(
        'homeLastSeenGallery',
        jsonEncode({
          'gid': top.gid,
          'token': top.token,
          'title': top.title,
          'time': DateTime.now().toIso8601String(),
        }),
      );
    } catch (_) {
      _homeBoundaryRecorded = false;
    }
  }

  Future<void> _loadRules() async {
    try {
      final snap = await JhentaiStore.instance.loadSnapshot();
      if (!mounted) return;
      setState(() {
        _blockRules = snap.blockRules;
        _blockedUsers = snap.builtInBlockedUsers;
        _useBuiltInBlockedUsers = snap.useBuiltInBlockedUsers;
      });
    } catch (_) {}
  }

  void _onRulesChanged() {
    if (mounted) {
      _loadRules();
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    MangaBlockRules.revision.removeListener(_onRulesChanged);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    _scheduleSessionSave();
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 560) {
      _loadMore();
    }
  }

  void _scheduleSessionSave() {
    if (widget.sessionKey == null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _saveSessionNow);
  }

  Future<void> _saveSessionNow() async {
    if (widget.sessionKey == null || !_scroll.hasClients) return;
    final offset = _scroll.position.pixels;
    if (offset <= 0 && _savedOffset <= 0) return;
    await JhentaiStore.instance.saveBrowsingSession({
      'section': 0,
      'offset': offset,
      'key': widget.sessionKey,
      'title': widget.title,
      'time': DateTime.now().toIso8601String(),
    });
  }

  Future<void> _load({
    bool reset = false,
    bool silent = false,
    bool forceRefresh = false,
    bool notifyResult = false,
  }) async {
    final generation = ++_loadGeneration;
    final previousNextGid = _nextGid;
    final hadMore = _hasMore;
    if (reset) {
      if (!silent) {
        setState(() {
          _loading = true;
          _loadingMore = false;
          _error = null;
        });
      }
      if (!silent) {
        _items.clear();
      }
      _selected.clear();
      _selecting = false;
      _nextGid = null;
      _hasMore = true;
      if (silent) {
        setState(() => _loadingMore = false);
      }
    }
    try {
      final result = await widget.loader(
        reset ? null : _nextGid,
        forceRefresh: forceRefresh,
      );
      // 刷新和翻页可能并发返回；只接受最后一次发起的刷新/加载结果，
      // 避免较慢的旧请求把刚刷新出来的新画廊又覆盖回旧内容。
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _items
          ..clear()
          ..addAll(result.galleries);
        _nextGid = result.nextGid;
        _hasMore = result.nextGid != null;
        _error = null;
        _loading = false;
        if (reset) {
          // 刷新成功后整棵卡片网格换新，避免复用旧卡片元素导致旧封面
          // 继续显示到新图下载完成（名称和图片不再逐个缓慢替换）。
          _gridRevision++;
        }
      });
      if (notifyResult) {
        final count = result.galleries.length;
        showMangaResultSnack(
          context,
          count == 0 ? '刷新成功：当前列表暂时没有内容' : '刷新成功：已加载 $count 部作品',
          success: true,
        );
      }
      if (widget.trackLastSeen) {
        unawaited(_recordHomeBoundary(result.galleries));
      }
      // 对齐 JHenTai：列表一返回就把本页封面全部加入预载队列，
      // 不等待卡片滚入视口，打开列表/翻页时封面能尽快出来。
      unawaited(MangaImageLoader.instance.prefetchGalleries(result.galleries));
      _restoreSavedOffsetIfReady();
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        if (reset && silent) {
          _nextGid = previousNextGid;
          _hasMore = hadMore;
        }
        _error = e.toString();
        _loading = false;
      });
      showMangaResultSnack(context, '${forceRefresh ? '刷新失败' : '加载失败'}：$e');
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _loading || !_hasMore || _nextGid == null) return;
    final generation = _loadGeneration;
    final requestedNext = _nextGid;
    setState(() => _loadingMore = true);
    try {
      final result = await widget.loader(requestedNext, forceRefresh: false);
      if (!mounted ||
          generation != _loadGeneration ||
          requestedNext != _nextGid) {
        return;
      }
      final seen = _items.map((e) => e.gid).toSet();
      setState(() {
        for (final g in result.galleries) {
          if (seen.add(g.gid)) _items.add(g);
        }
        _nextGid = result.nextGid;
        _hasMore = result.nextGid != null;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted ||
          generation != _loadGeneration ||
          requestedNext != _nextGid) {
        return;
      }
      setState(() {
        _loadingMore = false;
        _error = e.toString();
      });
      showMangaResultSnack(context, '加载下一页失败：$e');
    }
  }

  Future<void> _open(MangaGallery g) async {
    if (_selecting) {
      setState(() {
        if (!_selected.remove(g.gid)) _selected.add(g.gid);
        if (_selected.isEmpty) _selecting = false;
      });
      return;
    }
    await openMangaGallery(context, g);
    if (mounted && widget.reloadOnReturn) {
      await _load(reset: true, silent: true);
    }
  }

  void _enterSelection(MangaGallery g) {
    setState(() {
      _selecting = true;
      _selected.add(g.gid);
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _selectAllLoaded() {
    setState(() => _selected.addAll(_visibleItems.map((e) => e.gid)));
  }

  Future<void> _batchFavorite() async {
    if (_selected.isEmpty || _batchBusy) return;
    final snap = await JhentaiStore.instance.loadSnapshot(force: true);
    if (!snap.isLoggedIn) {
      _snack('请先到「我的 → 漫画设置 → 账户」登录 ExHentai。');
      return;
    }
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: Text('批量操作（已选 ${_selected.length} 部）'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final cat in snap.favoriteCategories)
                  ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 6,
                      backgroundColor:
                          cat.index >= 0 && cat.index < _favoriteColors.length
                          ? _favoriteColors[cat.index]
                          : mangaAccent,
                    ),
                    title: Text('加入「${cat.name}」'),
                    onTap: () => Navigator.pop(ctx, cat.index),
                  ),
                const Divider(),
                ListTile(
                  dense: true,
                  leading: const Icon(
                    Icons.heart_broken_rounded,
                    color: Colors.white60,
                  ),
                  title: const Text('取消收藏所选画廊'),
                  onTap: () => Navigator.pop(ctx, -1),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    setState(() => _batchBusy = true);
    final remove = choice < 0;
    final name = remove
        ? null
        : (choice < snap.favoriteCategories.length
              ? snap.favoriteCategories[choice].name
              : null);
    var okCount = 0;
    var failCount = 0;
    for (final g in List<MangaGallery>.from(_items)) {
      if (!_selected.contains(g.gid)) continue;
      try {
        await EhClient.instance.setFavorite(
          g,
          categoryIndex: remove ? null : choice,
        );
        okCount++;
        setMangaFavoriteMark(
          g.gid,
          categoryIndex: remove ? null : choice,
          categoryName: remove ? null : name,
        );
        final idx = _items.indexWhere((e) => e.gid == g.gid);
        if (idx >= 0) {
          _items[idx] = _items[idx].copyWithFavorite(
            categoryIndex: remove ? null : choice,
            categoryName: remove ? null : name,
          );
        }
      } catch (_) {
        failCount++;
      }
    }
    if (!mounted) return;
    setState(() {
      _batchBusy = false;
      _selecting = false;
      _selected.clear();
    });
    _snack(failCount == 0 ? '已完成 $okCount 部' : '成功 $okCount 部，失败 $failCount 部');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _scrollTo(double target) {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _cornerButton({
    required IconData icon,
    required String tip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tip,
      child: Material(
        color: const Color(0xDD1A2030),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.20)),
        ),
        elevation: 4,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Icon(
              icon,
              color: Colors.white.withValues(alpha: 0.86),
              size: 22,
            ),
          ),
        ),
      ),
    );
  }

  Widget _selectActionButton({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    return Material(
      color: const Color(0xEE20283C),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
      ),
      elevation: 6,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: Colors.white.withValues(alpha: 0.9)),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleItems;
    return Stack(
      children: [
        Positioned.fill(
          child: PullLoadMore(
            hasMore: _hasMore,
            loading: _loadingMore,
            onLoadMore: _loadMore,
            child: RefreshIndicator(
              onRefresh: () => _load(
                reset: true,
                silent: true,
                forceRefresh: true,
                notifyResult: true,
              ),
              child: CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  if (widget.showHeader)
                    SliverToBoxAdapter(
                      child: MangaHeader(
                        title: widget.title,
                        subtitle: widget.subtitle,
                        icon: widget.icon,
                        actions: [
                          if (widget.showQuickSearchAction) ...[
                            MangaRoundButton(
                              icon: Icons.travel_explore_rounded,
                              tooltip: '快速搜索（也可从右往左滑）',
                              onTap: () =>
                                  Scaffold.maybeOf(context)?.openEndDrawer(),
                            ),
                            const SizedBox(width: 8),
                          ],
                          MangaRoundButton(
                            icon: Icons.refresh_rounded,
                            tooltip: '刷新',
                            busy: _loading,
                            onTap: () => _load(
                              reset: true,
                              forceRefresh: true,
                              notifyResult: true,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    const SliverToBoxAdapter(child: SizedBox(height: 10)),
                  if (widget.extraHeader != null)
                    SliverToBoxAdapter(child: widget.extraHeader!),
                  if (_error != null && _items.isEmpty)
                    SliverToBoxAdapter(
                      child: MangaErrorPanel(
                        message: _error!,
                        onRetry: () => _load(
                          reset: true,
                          forceRefresh: true,
                          notifyResult: true,
                        ),
                        isHistoryHint: widget.historyHint,
                      ),
                    )
                  else if (_loading && _items.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (visible.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: MangaEmptyView(
                        title: _items.isEmpty
                            ? widget.emptyTitle
                            : '内容已被屏蔽规则过滤',
                        message: _items.isEmpty
                            ? widget.emptyMessage
                            : '可在「漫画设置 → 偏好设置 / 屏蔽规则」调整。',
                      ),
                    )
                  else
                    MangaGallerySliverGrid(
                      key: ValueKey('manga-grid-$_gridRevision'),
                      galleries: visible,
                      onTap: _open,
                      onLongPress: _enterSelection,
                      selectedGids: _selected,
                      selecting: _selecting,
                      footerBuilder: widget.footerBuilder,
                      lastSeenGid: widget.trackLastSeen ? _lastSeenGid : null,
                      bottomPadding: _selecting ? 230 : 150,
                      onItemBuilt: (i) {
                        if (visible.length - i <= 15) {
                          // Masonry 的 itemBuilder 在布局阶段被调用，这里不能直接
                          // setState 触发加载更多，必须推迟到当前帧结束之后。
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _loadMore();
                          });
                        }
                      },
                    ),
                  if (_items.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 136),
                        child: Center(
                          child: _loadingMore
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : _error != null
                              ? TextButton.icon(
                                  onPressed: _loadMore,
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 17,
                                  ),
                                  label: Text('加载失败，点击重试：$_error'),
                                )
                              : Text(
                                  _hasMore ? '继续上拉加载下一页' : '已经到底了',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white.withValues(alpha: 0.42),
                                  ),
                                ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          right: 20,
          bottom: MediaQuery.paddingOf(context).bottom + 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_selecting) ...[
                _selectActionButton(
                  icon: Icons.close_rounded,
                  label: '取消选择',
                  onTap: _exitSelection,
                ),
                const SizedBox(height: 8),
                _selectActionButton(
                  icon: Icons.select_all_rounded,
                  label: '全选（已加载 ${visible.length}）',
                  onTap: _selectAllLoaded,
                ),
                const SizedBox(height: 8),
                _selectActionButton(
                  icon: _batchBusy
                      ? Icons.hourglass_top_rounded
                      : Icons.favorite_rounded,
                  label: _batchBusy ? '处理中…' : '收藏 / 取消收藏（${_selected.length}）',
                  onTap: _batchBusy ? null : _batchFavorite,
                ),
                const SizedBox(height: 12),
              ],
              _cornerButton(
                icon: Icons.vertical_align_top_rounded,
                tip: '回到顶部',
                onTap: () => _scrollTo(0),
              ),
              const SizedBox(height: 8),
              _cornerButton(
                icon: Icons.vertical_align_bottom_rounded,
                tip: '回到底部',
                onTap: () => _scrollTo(
                  _scroll.hasClients ? _scroll.position.maxScrollExtent : 0,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class MangaHomePage extends StatelessWidget {
  const MangaHomePage({super.key, this.resumeSavedOffset = false});

  final bool resumeSavedOffset;

  @override
  Widget build(BuildContext context) {
    return MangaFeedPage(
      title: '漫画主页',
      subtitle: '读取 ExHentai（里站）首页内容；长按画廊可进入多选，向下滚动继续翻页。',
      icon: Icons.home_rounded,
      showHeader: false,
      loader: (nextGid, {bool forceRefresh = false}) => EhClient.instance
          .fetchFrontPage(nextGid: nextGid, forceRefresh: forceRefresh),
      emptyTitle: '主页暂时没有作品',
      emptyMessage: '检查网络或稍后下拉刷新。',
      sessionKey: 'home',
      resumeSavedOffset: resumeSavedOffset,
      trackLastSeen: true,
    );
  }
}

class MangaSearchPage extends StatefulWidget {
  const MangaSearchPage({super.key, this.request});

  final ValueNotifier<MangaSearchRequest?>? request;

  @override
  State<MangaSearchPage> createState() => _MangaSearchPageState();
}

class _MangaSearchPageState extends State<MangaSearchPage> {
  final TextEditingController _controller = TextEditingController();
  String _submitted = '';
  String _requestName = '';
  int _searchSeed = 0;

  @override
  void initState() {
    super.initState();
    widget.request?.addListener(_onExternalRequest);
    _onExternalRequest();
  }

  @override
  void dispose() {
    widget.request?.removeListener(_onExternalRequest);
    _controller.dispose();
    super.dispose();
  }

  void _onExternalRequest() {
    final req = widget.request?.value;
    if (req == null || req.query.trim().isEmpty) return;
    _controller.text = req.query;
    _requestName = req.name;
    _submit(req.query);
  }

  Future<void> _refreshLanding() async {
    await JhentaiStore.instance.loadSnapshot(force: true);
    if (mounted) setState(() {});
  }

  void _submit([String? value]) {
    final q = (value ?? _controller.text).trim();
    if (q.isEmpty) return;
    if (q != _submitted) _requestName = '';
    setState(() {
      _submitted = q;
      _searchSeed++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasQuery = _submitted.isNotEmpty;
    final searchBar = Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 50,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(
                    Icons.search_rounded,
                    size: 21,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: _submit,
                      textInputAction: TextInputAction.search,
                      style: const TextStyle(fontSize: 14.5),
                      decoration: InputDecoration(
                        hintText: '搜索标题、标签、画师、社团、语言…',
                        hintStyle: TextStyle(
                          color: Colors.white.withValues(alpha: 0.36),
                        ),
                        border: InputBorder.none,
                        isCollapsed: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 15,
                        ),
                      ),
                    ),
                  ),
                  if (_controller.text.isNotEmpty)
                    IconButton(
                      tooltip: '清空',
                      onPressed: () {
                        _controller.clear();
                        setState(() {});
                      },
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Colors.white.withValues(alpha: 0.5),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilledButton(
                      onPressed: _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: mangaAccent.withValues(alpha: 0.30),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.26),
                          ),
                        ),
                      ),
                      child: const Text(
                        '搜索',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (!hasQuery) {
      return RefreshIndicator(
        onRefresh: _refreshLanding,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: MangaHeader(
                title: '漫画搜索',
                subtitle: '搜索 ExHentai（里站）全站作品；从屏幕右侧往左滑可打开快速搜索，保存常用搜索并按名称筛选。',
                icon: Icons.search_rounded,
              ),
            ),
            SliverToBoxAdapter(child: searchBar),
            SliverFillRemaining(
              hasScrollBody: false,
              child: MangaEmptyView(
                title: '输入关键词开始搜索',
                message:
                    '普通词同时匹配标题与标签；例如 f:big breasts、language:chinese、title:summer、artist:name，支持 - 排除、~ OR 和 * 通配。',
                icon: Icons.manage_search_rounded,
              ),
            ),
          ],
        ),
      );
    }

    return MangaFeedPage(
      key: ValueKey('$_submitted#$_searchSeed'),
      title: '漫画搜索',
      subtitle: _requestName.isEmpty
          ? '关键词：$_submitted'
          : '快速搜索「${_requestName}」：$_submitted',
      icon: Icons.search_rounded,
      extraHeader: searchBar,
      showQuickSearchAction: false,
      loader: (nextGid, {bool forceRefresh = false}) => EhClient.instance
          .search(_submitted, nextGid: nextGid, forceRefresh: forceRefresh),
      ignoreBlockRules: true,
      emptyTitle: '没有找到匹配的作品',
      emptyMessage: '换一个关键词，或检查标签拼写。',
    );
  }
}

/// 判断收藏画廊是否匹配搜索词，本地规则对齐 ExHentai / EHWiki：
/// 普通词同时匹配标题（英文/日文）与标签；支持 title:、tag:、命名空间、
/// - 排除、~ OR、引号/下划线短语、$ 精确标签与 * / % 通配。
bool mangaFavoriteMatchesQuery(MangaGallery gallery, String query) {
  return MangaSearchQuery.parse(query).matches(gallery);
}

class MangaFavoritePage extends StatefulWidget {
  const MangaFavoritePage({super.key});

  @override
  State<MangaFavoritePage> createState() => _MangaFavoritePageState();
}

class _MangaFavoritePageState extends State<MangaFavoritePage> {
  MangaSettingsSnapshot? _snap;
  int? _category;
  bool _loading = true;

  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  bool _searchMode = false;
  String _searchQuery = '';
  List<MangaGallery>? _allFavorites;
  Future<void>? _loadingAllFuture;
  bool _loadingAll = false;
  String? _allError;
  int _loadedCategories = 0;
  int _totalCategories = 0;
  String _loadingCategoryName = '';

  @override
  void initState() {
    super.initState();
    _loadSnap();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSnap({bool showLoading = false}) async {
    if (showLoading && mounted) setState(() => _loading = true);
    final snap = await JhentaiStore.instance.loadSnapshot(force: true);
    if (!mounted) return;
    setState(() {
      _snap = snap;
      _loading = false;
    });
  }

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value);
    _searchDebounce?.cancel();
    if (!_searchMode) return;
    if (value.trim().isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      if (mounted && _searchMode) unawaited(_loadAllFavorites());
    });
  }

  void _submitSearch() {
    _searchDebounce?.cancel();
    final q = _searchController.text.trim();
    if (q.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _searchMode = true;
      _searchQuery = q;
    });
    unawaited(_loadAllFavorites());
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _searchMode = false;
      _searchQuery = '';
    });
  }

  Future<void> _loadAllFavorites({bool forceRefresh = false}) {
    if (!forceRefresh && _allFavorites != null) return Future.value();
    final running = _loadingAllFuture;
    if (running != null) return running;
    final future = _doLoadAllFavorites(forceRefresh: forceRefresh);
    _loadingAllFuture = future;
    return future.whenComplete(() {
      if (identical(_loadingAllFuture, future)) _loadingAllFuture = null;
    });
  }

  Future<void> _doLoadAllFavorites({required bool forceRefresh}) async {
    final previous = _allFavorites;
    if (!mounted) return;
    setState(() {
      _loadingAll = true;
      _allError = null;
      _loadedCategories = 0;
      _totalCategories = 0;
      _loadingCategoryName = '';
      if (forceRefresh) _allFavorites = null;
    });
    try {
      final snap = await JhentaiStore.instance.loadSnapshot(force: true);
      final categories = snap.favoriteCategories
          .where((c) => c.count > 0)
          .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _totalCategories = categories.length;
      });
      final out = <MangaGallery>[];
      final seen = <int>{};
      for (var i = 0; i < categories.length; i++) {
        if (!mounted) return;
        final cat = categories[i];
        setState(() {
          _loadingCategoryName = cat.name;
          _loadedCategories = i;
        });
        final list = await EhClient.instance.fetchAllFavorites(
          cat.index,
          forceRefresh: forceRefresh,
          pageDelay: const Duration(milliseconds: 120),
        );
        for (final g in list) {
          if (!seen.add(g.gid)) continue;
          out.add(
            g.favoriteTagIndex == null || g.favoriteTagName == null
                ? g.copyWithFavorite(
                    categoryIndex: cat.index,
                    categoryName: cat.name,
                  )
                : g,
          );
        }
        if (!mounted) return;
        setState(() => _loadedCategories = i + 1);
      }
      if (!mounted) return;
      setState(() {
        _allFavorites = out;
        _loadingAll = false;
        _allError = null;
      });
      if (forceRefresh) {
        showMangaResultSnack(
          context,
          '刷新全部收藏成功：共 ${out.length} 部作品',
          success: true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _allFavorites = previous;
        _loadingAll = false;
        _allError = previous == null ? e.toString() : null;
      });
      showMangaResultSnack(
        context,
        '${forceRefresh ? '刷新全部收藏失败' : '读取全部收藏失败'}：$e',
      );
    }
  }

  List<MangaGallery> get _filteredFavorites {
    final list = _allFavorites ?? const <MangaGallery>[];
    final q = _searchQuery.trim();
    if (q.isEmpty) return list;
    final parsed = MangaSearchQuery.parse(q);
    return list.where(parsed.matches).toList(growable: false);
  }

  String _subtitle(MangaSettingsSnapshot snap) {
    final total = snap.favoriteCategories.fold<int>(0, (a, b) => a + b.count);
    final q = _searchQuery.trim();
    if (!_searchMode) {
      return '${snap.userName} · 共 $total 部收藏，可按收藏夹筛选，或按 EHWiki 规则搜索全部收藏夹的标题与 tag。';
    }
    if (q.isEmpty) {
      return '${snap.userName} · 输入关键词、标签或 EH 语法，搜索全部收藏夹（不受当前收藏夹筛选限制）。';
    }
    if (_allFavorites == null) {
      if (_allError != null) return '读取全部收藏失败，可点击重试。';
      if (_loadingAll && _totalCategories > 0) {
        return '正在读取全部收藏夹 $_loadedCategories/$_totalCategories'
            '${_loadingCategoryName.isEmpty ? '' : '（$_loadingCategoryName）'}…';
      }
      return '正在准备读取全部收藏夹，用于跨收藏夹搜索标题 / tag…';
    }
    return '${snap.userName} · 全部收藏夹搜索「$q」· 命中 ${_filteredFavorites.length} / ${_allFavorites!.length} 部';
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
      child: Container(
        height: 50,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: Row(
          children: [
            const SizedBox(width: 14),
            Icon(
              Icons.search_rounded,
              size: 21,
              color: Colors.white.withValues(alpha: 0.55),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _searchController,
                onChanged: _onSearchChanged,
                onSubmitted: (_) => _submitSearch(),
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 14.5),
                decoration: InputDecoration(
                  hintText: '搜索标题 / tag（支持 EH 语法 f:、title:、-、~、*）…',
                  hintStyle: TextStyle(
                    color: Colors.white.withValues(alpha: 0.36),
                  ),
                  border: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 15),
                ),
              ),
            ),
            if (_searchController.text.isNotEmpty || _searchMode)
              IconButton(
                tooltip: _searchMode ? '退出搜索' : '清空搜索',
                onPressed: _clearSearch,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.5),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilledButton(
                onPressed: _submitSearch,
                style: FilledButton.styleFrom(
                  backgroundColor: mangaAccent.withValues(alpha: 0.30),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.26),
                    ),
                  ),
                ),
                child: const Text(
                  '搜索',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _controls(MangaSettingsSnapshot snap) {
    final searching = _searchMode;
    final chips = <Widget>[
      _CategoryChip(
        label: '全部',
        count: null,
        selected: _category == null,
        onTap: () => setState(() => _category = null),
      ),
      for (final cat in snap.favoriteCategories)
        _CategoryChip(
          label: cat.name,
          count: cat.count,
          color: cat.index >= 0 && cat.index < 10
              ? _favoriteColors[cat.index]
              : null,
          selected: _category == cat.index,
          onTap: () => setState(() => _category = cat.index),
        ),
    ];
    if (!searching) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _searchBar(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Wrap(spacing: 8, runSpacing: 8, children: chips),
          ),
        ],
      );
    }
    final loaded = _allFavorites != null;
    final queryEmpty = _searchQuery.trim().isEmpty;
    final status = queryEmpty
        ? '搜索范围：全部 ${snap.favoriteCategories.length} 个收藏夹（标题 + tag，EHWiki 语法）'
        : !loaded
        ? (_loadingAll && _totalCategories > 0
              ? '正在读取全部收藏夹 $_loadedCategories/$_totalCategories…'
              : '准备读取全部收藏夹…')
        : _loadingAll
        ? '正在刷新全部收藏夹…'
        : '搜索范围：全部 ${snap.favoriteCategories.length} 个收藏夹（标题 + tag，EHWiki 语法）';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchBar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: mangaAccent.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: mangaAccent.withValues(alpha: 0.32)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.favorite_rounded,
                  size: 16,
                  color: mangaAccent.withValues(alpha: 0.9),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    status,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.78),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _searchBody(MangaSettingsSnapshot snap) {
    final q = _searchQuery.trim();
    if (q.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: MangaEmptyView(
          title: '输入关键词搜索全部收藏夹',
          message:
              '普通词同时匹配标题与 tag；支持 title:、tag:、f:/language: 等命名空间、- 排除、~ OR、引号短语、\$ 精确标签、* 通配。',
          icon: Icons.search_rounded,
        ),
      );
    }
    if (_allFavorites == null) {
      if (_allError != null) {
        return SliverToBoxAdapter(
          child: MangaErrorPanel(
            message: _allError!,
            onRetry: () => unawaited(_loadAllFavorites(forceRefresh: true)),
          ),
        );
      }
      final progress = _totalCategories > 0
          ? '正在读取全部收藏夹 $_loadedCategories/$_totalCategories'
                '${_loadingCategoryName.isEmpty ? '' : ' · $_loadingCategoryName'}'
          : '正在准备读取全部收藏夹…';
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
                const SizedBox(height: 16),
                Text(
                  progress,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '首次搜索会把全部收藏夹载入一次，之后输入标题或 tag 会即时筛选。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final results = _filteredFavorites;
    if (results.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: MangaEmptyView(
          title: '没有找到匹配的收藏',
          message:
              '已在全部 ${snap.favoriteCategories.length} 个收藏夹中按标题和 tag 搜索「$q」，可以换个关键词试试。',
          icon: Icons.search_off_rounded,
        ),
      );
    }
    return MangaGallerySliverGrid(
      galleries: results,
      footerBuilder: (g) => g.favoriteLabel.isEmpty ? null : g.favoriteLabel,
      onTap: (g) => openMangaGallery(context, g),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final snap = _snap!;
    if (!snap.isLoggedIn) {
      return RefreshIndicator(
        onRefresh: () => _loadSnap(showLoading: false),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            const SliverToBoxAdapter(
              child: MangaHeader(
                title: '我的收藏',
                subtitle: '登录状态保存在本软件自己的数据库中。',
                icon: Icons.favorite_rounded,
              ),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: MangaEmptyView(
                title: '尚未登录 ExHentai',
                message:
                    '请进入「我的 → 漫画设置 → 账户」登录 ExHentai（里站）；登录后可查看收藏并同步收藏夹到随机卡池。',
                icon: Icons.lock_outline_rounded,
                action: OutlinedButton.icon(
                  onPressed: () => _loadSnap(showLoading: true),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('重新检查登录态'),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_searchMode) {
      return RefreshIndicator(
        onRefresh: () => _loadAllFavorites(forceRefresh: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: MangaHeader(
                title: '我的收藏',
                subtitle: _subtitle(snap),
                icon: Icons.favorite_rounded,
                actions: [
                  MangaRoundButton(
                    icon: Icons.travel_explore_rounded,
                    tooltip: '快速搜索（也可从右往左滑）',
                    onTap: () => Scaffold.maybeOf(context)?.openEndDrawer(),
                  ),
                  const SizedBox(width: 8),
                  MangaRoundButton(
                    icon: Icons.refresh_rounded,
                    tooltip: '刷新全部收藏',
                    busy: _loadingAll,
                    onTap: () =>
                        unawaited(_loadAllFavorites(forceRefresh: true)),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(child: _controls(snap)),
            _searchBody(snap),
          ],
        ),
      );
    }

    return MangaFeedPage(
      key: ValueKey('fav-${_category ?? 'all'}'),
      title: '我的收藏',
      subtitle: _subtitle(snap),
      icon: Icons.favorite_rounded,
      extraHeader: _controls(snap),
      loader: (nextGid, {bool forceRefresh = false}) =>
          EhClient.instance.fetchFavorites(
            categoryIndex: _category,
            nextGid: nextGid,
            forceRefresh: forceRefresh,
          ),
      emptyTitle: '这个收藏夹是空的',
      emptyMessage: '在作品详情页点击收藏按钮，即可加入当前选择。',
      historyHint: false,
    );
  }
}

const _favoriteColors = [
  Color(0xFF9E9E9E),
  Color(0xFFFC4E4E),
  Color(0xFFFCB417),
  Color(0xFFDDE500),
  Color(0xFF17B91B),
  Color(0xFF36B940),
  Color(0xFF68C9DE),
  Color(0xFF5050D7),
  Color(0xFF9755F5),
  Color(0xFFFE93FF),
];

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.color,
  });

  final String label;
  final int? count;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = color ?? mangaAccent;
    return Material(
      color: selected
          ? c.withValues(alpha: 0.26)
          : Colors.white.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: selected
              ? c.withValues(alpha: 0.72)
              : Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (color != null) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                count == null ? label : '$label ${count!}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: Colors.white.withValues(alpha: selected ? 0.95 : 0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MangaWatchedPage extends StatelessWidget {
  const MangaWatchedPage({super.key});

  @override
  Widget build(BuildContext context) {
    return MangaFeedPage(
      title: '漫画关注',
      subtitle: '读取 ExHentai Watched 列表；新作和更新会出现在这里。',
      icon: Icons.visibility_rounded,
      loader: (nextGid, {bool forceRefresh = false}) => EhClient.instance
          .fetchWatched(nextGid: nextGid, forceRefresh: forceRefresh),
      emptyTitle: '关注列表为空',
      emptyMessage: '在网页端或作品页关注作品后，这里会显示。',
      historyHint: false,
    );
  }
}

class MangaHistoryPage extends StatefulWidget {
  const MangaHistoryPage({super.key});

  @override
  State<MangaHistoryPage> createState() => _MangaHistoryPageState();
}

class _MangaHistoryPageState extends State<MangaHistoryPage> {
  List<MangaHistoryEntry> _entries = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await JhentaiStore.instance.loadHistory(limit: 800);
      if (!mounted) return;
      setState(() {
        _entries = list;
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

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161D2D),
        title: const Text('清空漫画历史？'),
        content: const Text('只会清空本软件自己的阅读历史，不会修改其他软件的数据。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await JhentaiStore.instance.clearHistory();
      await _load();
    }
  }

  String _fmt(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: MangaHeader(
              title: '阅读历史',
              subtitle: _loading
                  ? '读取本软件独立数据库中的阅读历史。'
                  : '本软件独立保存的阅读历史（当前显示最近 ${_entries.length} 条），打开作品后会继续记录。',
              icon: Icons.history_rounded,
              actions: [
                MangaRoundButton(
                  icon: Icons.delete_sweep_outlined,
                  tooltip: '清空历史',
                  onTap: _clear,
                ),
                const SizedBox(width: 8),
                MangaRoundButton(
                  icon: Icons.refresh_rounded,
                  tooltip: '刷新',
                  busy: _loading,
                  onTap: _load,
                ),
              ],
            ),
          ),
          if (_error != null)
            SliverToBoxAdapter(
              child: MangaErrorPanel(message: _error!, onRetry: _load),
            )
          else if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_entries.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: MangaEmptyView(
                title: '还没有阅读历史',
                message: '打开任意作品详情或阅读后，会自动记录在这里。',
                icon: Icons.history_toggle_off_rounded,
              ),
            )
          else
            MangaGallerySliverGrid(
              galleries: _entries.map((e) => e.gallery).toList(),
              footerBuilder: (g) {
                for (final e in _entries) {
                  if (e.gallery.gid == g.gid) return _fmt(e.lastReadTime);
                }
                return null;
              },
              onTap: (g) async {
                await openMangaGallery(context, g);
                if (mounted &&
                    MangaDesktopScope.maybeControllerOf(context) == null)
                  _load();
              },
            ),
        ],
      ),
    );
  }
}

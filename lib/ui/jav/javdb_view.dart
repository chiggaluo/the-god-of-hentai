import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/pull_load_more.dart';
import 'jav_api.dart';
import 'jav_cloudflare.dart';
import 'jav_detail_screen.dart';
import 'jav_local_list_screen.dart';
import 'jav_local_snapshot.dart';
import 'jav_missav_library_sync.dart';
import 'jav_models.dart';
import 'jav_page_cache.dart';
import 'jav_store.dart';
import 'jav_web.dart';
import 'jav_widgets.dart';
import 'javdb_source.dart';

String _formatLocalSyncTime(DateTime? dt) {
  if (dt == null) return '';
  final local = dt.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

class JavDbView extends ConsumerStatefulWidget {
  const JavDbView({super.key});

  @override
  ConsumerState<JavDbView> createState() => _JavDbViewState();
}

class _JavDbViewState extends ConsumerState<JavDbView> {
  int _mode = 0; // 0 最新, 1 想看, 2 我的清单
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  List<JavWork> _works = const [];
  List<JavListItem> _lists = const [];
  String _nextPageUrl = '';
  bool _sourcePaged = false;
  int _page = 1;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _needsAuth = false;
  String? _error;
  int _generation = 0;
  DateTime? _wantSyncedAt;
  DateTime? _listsSyncedAt;
  bool _syncing = false;
  String _syncProgress = '';

  bool get _hasMorePages => _sourcePaged ? _hasMore : _nextPageUrl.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrapSession());
  }

  Future<void> _bootstrapSession() async {
    try {
      await ref.read(javDbAuthProvider.notifier).ready;
      await JavCloudflareSession.applySavedToWebView(
        JavCloudflareSession.siteJavdb,
      );
    } catch (_) {}
    if (!mounted) return;
    await _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    final gen = ++_generation;
    final isSearch = _query.isNotEmpty;
    // 我的清单 / 想看 / 搜索全部走本地数据，不发起网络请求。
    if (!isSearch && (_mode == 1 || _mode == 2)) {
      setState(() {
        if (!silent) {
          _loading = true;
          _error = null;
          _needsAuth = false;
        }
        _nextPageUrl = '';
        _sourcePaged = false;
        _page = 1;
        _hasMore = false;
      });
      if (_mode == 2) {
        final lists = await JavLocalSnapshotService.readAccountLists();
        final syncedAt = await JavLocalSnapshotService.readListsSyncedAt();
        if (!mounted || gen != _generation) return;
        setState(() {
          _lists = lists;
          _listsSyncedAt = syncedAt;
          _loading = false;
          _error = null;
          _needsAuth = false;
        });
        return;
      }
      await ref.read(javLocalWantProvider.notifier).reload();
      final works = ref.read(javLocalWantProvider);
      final syncedAt = await JavLocalSnapshotService.readWantSyncedAt();
      if (!mounted || gen != _generation) return;
      setState(() {
        _works = works;
        _wantSyncedAt = syncedAt;
        _loading = false;
        _error = null;
        _needsAuth = false;
      });
      return;
    }

    final cacheId = isSearch
        ? 'javdb:search:${_query.trim().toLowerCase()}:1'
        : 'javdb:latest:1';

    setState(() {
      if (!silent) {
        _loading = true;
        _error = null;
        _needsAuth = false;
      }
      _nextPageUrl = '';
      _sourcePaged = false;
      _page = 1;
      _hasMore = false;
    });

    // 有持久缓存时先秒开展示，后台静默刷新（stale-while-revalidate）。
    final cached = await JavPageCache.read(cacheId);
    if (!mounted || gen != _generation) return;
    if (cached != null && cached.works.isNotEmpty) {
      setState(() {
        _works = cached.works;
        _nextPageUrl = cached.nextPageUrl;
        _sourcePaged = cached.sourcePaged;
        _page = 1;
        _hasMore = cached.hasMore;
        _loading = false;
        _error = null;
        _needsAuth = false;
      });
      unawaited(
        _fetchPublicList(
          gen,
          isSearch: isSearch,
          cacheId: cacheId,
          silent: true,
          hadCache: true,
        ),
      );
      return;
    }

    await _fetchPublicList(
      gen,
      isSearch: isSearch,
      cacheId: cacheId,
      silent: silent,
      hadCache: false,
    );
  }

  Future<void> _fetchPublicList(
    int gen, {
    required bool isSearch,
    required String cacheId,
    required bool silent,
    required bool hadCache,
  }) async {
    Future<void> keepCacheOnError(Object e, String fallback) async {
      if (!mounted || gen != _generation) return;
      if (hadCache) {
        if (silent) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(
                '后台刷新失败：${javErrorMessage(e, fallback: fallback)}，已保留本地缓存',
              ),
            ),
          );
        }
        return;
      }
      setState(() {
        _loading = false;
        _error = javErrorMessage(e, fallback: fallback);
      });
      if (silent && (_works.isNotEmpty || _lists.isNotEmpty)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(javErrorMessage(e, fallback: fallback))),
        );
      }
    }

    try {
      // 公开列表/搜索优先走轻量 HTTP 直取，不携带可能失效的登录 Cookie，
      // 避免被服务端 302 到登录页，也省掉 IDJ 隐藏 WebView 的启动耗时。
      JavPageResult? direct;
      var directOk = false;
      try {
        direct = isSearch
            ? await JavApiService.searchJavDb(
                _query,
                cookie: '',
                userAgent: javBrowserUserAgent,
                page: 1,
              )
            : await JavApiService.fetchJavDbLatest(
                page: 1,
                cookie: '',
                userAgent: javBrowserUserAgent,
              );
        directOk = true;
      } catch (_) {
        direct = null;
      }
      if (!mounted || gen != _generation) return;

      if (direct != null && direct.works.isNotEmpty) {
        final page = JavCachedPage(
          works: direct.works,
          nextPageUrl: direct.nextPageUrl,
          sourceUrl: direct.sourceUrl,
          hasMore: direct.nextPageUrl.isNotEmpty,
          sourcePaged: false,
          at: DateTime.now(),
        );
        unawaited(JavPageCache.write(cacheId, page));
        setState(() {
          _works = direct!.works;
          _nextPageUrl = direct.nextPageUrl;
          _sourcePaged = false;
          _page = 1;
          _hasMore = direct.nextPageUrl.isNotEmpty;
          _loading = false;
          _error = null;
          _needsAuth = false;
        });
        return;
      }

      // 搜索直取成功但结果为空：确实没有匹配项，不必再等插件一轮。
      if (isSearch && directOk) {
        if (hadCache) {
          // 保留旧缓存，避免把用户已经看到的结果清空。
          return;
        }
        setState(() {
          _works = const [];
          _nextPageUrl = '';
          _sourcePaged = false;
          _page = 1;
          _hasMore = false;
          _loading = false;
          _error = null;
          _needsAuth = false;
        });
        return;
      }

      // 直取失败/被拦截时回退到内置只读 IDJ 源。
      final pluginPage = isSearch
          ? await JavDbReadOnlySource.search(_query, page: 1)
          : await JavDbReadOnlySource.latest(page: 1);
      if (!mounted || gen != _generation) return;
      if (pluginPage.works.isNotEmpty) {
        unawaited(
          JavPageCache.write(
            cacheId,
            JavCachedPage(
              works: pluginPage.works,
              nextPageUrl: '',
              sourceUrl: '',
              hasMore: pluginPage.hasMore,
              sourcePaged: true,
              at: DateTime.now(),
            ),
          ),
        );
        setState(() {
          _works = pluginPage.works;
          _nextPageUrl = '';
          _sourcePaged = true;
          _page = 1;
          _hasMore = pluginPage.hasMore;
          _loading = false;
          _error = null;
          _needsAuth = false;
        });
        return;
      }
      if (hadCache) {
        if (silent) {
          ScaffoldMessenger.maybeOf(
            context,
          )?.showSnackBar(const SnackBar(content: Text('后台刷新未获取到新内容，已保留本地缓存')));
        }
        return;
      }
      setState(() {
        _works = const [];
        _nextPageUrl = '';
        _sourcePaged = false;
        _page = 1;
        _hasMore = false;
        _loading = false;
        _error = null;
        _needsAuth = false;
      });
    } on JavAuthRequiredException {
      if (!mounted || gen != _generation) return;
      if (hadCache) return;
      setState(() {
        _works = const [];
        _lists = const [];
        _loading = false;
        _needsAuth = true;
        _error = 'JavDB 登录已失效，请重新登录。';
      });
    } catch (e) {
      await keepCacheOnError(e, '加载失败，请检查网络后重试');
    }
  }

  Future<void> _refresh() => _load(silent: true);

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMorePages) return;
    if (_query.isEmpty && _mode != 0) return;
    setState(() => _loadingMore = true);
    try {
      if (_sourcePaged) {
        final nextPage = _page + 1;
        final result = _query.isNotEmpty
            ? await JavDbReadOnlySource.search(_query, page: nextPage)
            : await JavDbReadOnlySource.latest(page: nextPage);
        if (!mounted) return;
        final existing = _works.map((e) => e.id).toSet();
        setState(() {
          _works = [
            ..._works,
            ...result.works.where((e) => existing.add(e.id)),
          ];
          _page = nextPage;
          _hasMore = result.hasMore;
        });
        return;
      }
      final result = await JavApiService.fetchJavDbPage(
        _nextPageUrl,
        cookie: '',
        userAgent: javBrowserUserAgent,
      );
      if (!mounted) return;
      final existing = _works.map((e) => e.id).toSet();
      setState(() {
        _works = [..._works, ...result.works.where((e) => existing.add(e.id))];
        _nextPageUrl = result.nextPageUrl;
        _hasMore = result.nextPageUrl.isNotEmpty;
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

  Future<void> _login() async {
    final result = await Navigator.of(context, rootNavigator: true)
        .push<JavWebLoginResult>(
          MaterialPageRoute(builder: (_) => const JavLoginWebScreen()),
        );
    if (result == null || !mounted) return;
    await ref
        .read(javDbAuthProvider.notifier)
        .save(cookie: result.cookie, userAgent: result.userAgent);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('JavDB 登录成功，Cookie 已保存')));
    await _load();
  }

  Future<void> _verifyCloudflare() async {
    final result = await Navigator.of(context, rootNavigator: true)
        .push<JavDbVerifyResult>(
          MaterialPageRoute(builder: (_) => const JavDbVerifyScreen()),
        );
    if (result == null || !mounted) return;
    final existing = ref.read(javDbAuthProvider);
    final mergedCookie = _mergeCookieHeader(existing.cookie, result.cookie);
    final ua = result.userAgent.trim().isEmpty
        ? existing.userAgent
        : result.userAgent.trim();
    await ref
        .read(javDbAuthProvider.notifier)
        .save(cookie: mergedCookie, userAgent: ua);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('JavDB Cloudflare 验证完成，会话已保存')),
    );
    await _load();
  }

  String _mergeCookieHeader(String existing, String fresh) {
    final jar = <String, String>{};
    for (final part in existing.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final name = part.substring(0, idx).trim();
      final value = part.substring(idx + 1).trim();
      if (name.isNotEmpty && value.isNotEmpty) jar[name] = value;
    }
    for (final part in fresh.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final name = part.substring(0, idx).trim();
      final value = part.substring(idx + 1).trim();
      if (name.isNotEmpty && value.isNotEmpty) jar[name] = value;
    }
    return jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  Future<void> _syncAccountLists() async {
    if (_syncing) return;
    final auth = ref.read(javDbAuthProvider);
    if (!auth.isLoggedIn) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('请先登录 JavDB，再同步清单')));
      return;
    }
    setState(() {
      _syncing = true;
      _syncProgress = '正在同步 JavDB 清单…';
    });
    try {
      final result = await JavLocalSnapshotService.syncJavDbAccount(
        cookie: auth.cookieHeader,
        userAgent: auth.effectiveUserAgent,
        onProgress: (text) {
          if (mounted) setState(() => _syncProgress = text);
        },
      );
      if (!mounted) return;
      await ref.read(javLocalWantProvider.notifier).reload();
      if (!mounted) return;
      setState(() => _syncing = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            '同步完成：我想看的 ${result.wantCount} 部，'
            '清单 ${result.listCount} 个（共 ${result.listWorkCount} 部）已本地化',
          ),
        ),
      );
      await _load();
    } on JavAuthRequiredException {
      if (mounted) {
        setState(() => _syncing = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('JavDB 登录已失效，本次未完成同步；已保存的本地清单仍然保留')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _syncing = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(javErrorMessage(e, fallback: '同步清单失败，请稍后重试'))),
        );
      }
    }
  }

  Future<void> _logout() async {
    await ref.read(javDbAuthProvider.notifier).clear();
    if (!mounted) return;
    await _load();
  }

  void _selectMode(int mode) {
    if (_mode == mode && _query.isEmpty) return;
    _searchCtrl.clear();
    setState(() {
      _mode = mode;
      _query = '';
    });
    _load();
  }

  void _submitSearch(String raw) {
    final q = raw.trim();
    setState(() {
      _query = q;
      _mode = 0;
      _loading = true;
      _error = null;
      _needsAuth = false;
    });
    _load();
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _query = '');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(javDbAuthProvider);
    final settings = ref.watch(javSettingsProvider);
    final favorites = ref.watch(javFavoritesProvider);
    final marks = ref.watch(javMarksProvider);
    final localWant = ref.watch(javLocalWantProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 14, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              JavPillButton(
                label: '最新',
                icon: Icons.bolt_rounded,
                selected: _mode == 0,
                accent: const Color(0xFFFFB454),
                onTap: () => _selectMode(0),
              ),
              JavPillButton(
                label: '我想看的',
                icon: Icons.visibility_outlined,
                selected: _mode == 1,
                accent: const Color(0xFFFFB454),
                onTap: () => _selectMode(1),
              ),
              JavPillButton(
                label: '我的清单',
                icon: Icons.playlist_play_rounded,
                selected: _mode == 2,
                accent: const Color(0xFFFFB454),
                onTap: () => _selectMode(2),
              ),
              const SizedBox(width: 4),
              if (auth.isLoggedIn)
                PopupMenuButton<String>(
                  tooltip: 'JavDB 账号',
                  color: const Color(0xFF20222E),
                  onSelected: (value) {
                    if (value == 'logout') _logout();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'logout',
                      child: Row(
                        children: [
                          Icon(
                            Icons.logout_rounded,
                            size: 18,
                            color: Colors.white70,
                          ),
                          SizedBox(width: 8),
                          Text(
                            '退出 JavDB 登录',
                            style: TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF58D68D).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: const Color(0xFF58D68D).withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          size: 14,
                          color: Color(0xFF58D68D),
                        ),
                        SizedBox(width: 5),
                        Text(
                          '已登录 JavDB',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF8FE7B4),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                JavPillButton(
                  label: '登录 JavDB',
                  icon: Icons.login_rounded,
                  accent: const Color(0xFF58D68D),
                  onTap: _login,
                ),
              if (auth.isLoggedIn)
                JavPillButton(
                  label: _syncing ? '同步中…' : '同步清单',
                  icon: Icons.cloud_sync_rounded,
                  accent: const Color(0xFF7CE0A3),
                  onTap: _syncing ? null : _syncAccountLists,
                ),
              JavPillButton(
                label: 'Cloudflare 验证',
                icon: Icons.verified_user_outlined,
                accent: const Color(0xFFFFB454),
                onTap: _verifyCloudflare,
              ),
              IconButton(
                tooltip: '刷新',
                onPressed: _loading ? null : _load,
                icon: const Icon(
                  Icons.refresh_rounded,
                  color: Colors.white70,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
        if (_syncing)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 14, 6),
            child: Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _syncProgress,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.62),
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 14, 6),
          child: SizedBox(
            height: 38,
            child: TextField(
              controller: _searchCtrl,
              textInputAction: TextInputAction.search,
              onSubmitted: _submitSearch,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: '只在 JavDB 内搜索：番号、标题、演员…',
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.36),
                  fontSize: 12,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 18,
                  color: Colors.white54,
                ),
                suffixIcon: _query.isEmpty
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
            ),
          ),
        ),
        Expanded(
          child: _buildBody(auth, settings, favorites, marks, localWant),
        ),
      ],
    );
  }

  Widget _buildBody(
    JavDbAuthState auth,
    JavSettingsState settings,
    List<JavWork> favorites,
    List<JavWork> marks,
    List<JavWork> localWant,
  ) {
    if (_loading) return const JavLoadingView(label: '正在加载 JavDB…');
    if (_needsAuth) {
      return JavEmptyView(
        icon: Icons.lock_person_rounded,
        title: auth.isLoggedIn ? 'JavDB 登录已失效' : '需要登录 JavDB',
        subtitle: _error ?? '「我想看的」「我的清单」依赖 JavDB 账号会话；登录后会自动同步。',
        onRefresh: _refresh,
        action: FilledButton.icon(
          onPressed: _login,
          icon: const Icon(Icons.login_rounded, size: 18),
          label: Text(auth.isLoggedIn ? '重新登录 JavDB' : '登录 JavDB'),
        ),
      );
    }
    if (_error != null && _works.isEmpty && _lists.isEmpty) {
      return JavErrorView(
        message: _error!,
        onRetry: _load,
        onRefresh: _refresh,
      );
    }
    if (_query.isEmpty && _mode == 2) {
      return _buildMyListsBody(favorites, marks, localWant);
    }
    if (_works.isEmpty) {
      final wantMode = _mode == 1 && _query.isEmpty;
      final localSynced = _wantSyncedAt != null;
      return JavEmptyView(
        icon: _query.isNotEmpty
            ? Icons.search_off_rounded
            : (wantMode
                  ? Icons.visibility_outlined
                  : Icons.movie_filter_outlined),
        title: _query.isNotEmpty
            ? '在 JavDB 没有找到「$_query」'
            : (wantMode ? '「我想看的」暂时为空' : 'JavDB 暂无内容'),
        subtitle: _query.isNotEmpty
            ? '可以换个番号、标题或演员名再搜，或清空搜索返回列表。'
            : wantMode
            ? (localSynced
                  ? '本地清单里暂时没有作品，可登录后点击「同步清单」更新本地数据。'
                  : (auth.isLoggedIn
                        ? '点击「同步清单」，把我想看的作品详情爬取并保存到本地。'
                        : '登录 JavDB 后点击「同步清单」；同步后即使登录失效也能离线查看。'))
            : '下拉刷新重试，或检查网络与 Cloudflare 是否拦截了请求。',
        onRefresh: _refresh,
        action: _query.isNotEmpty
            ? OutlinedButton.icon(
                onPressed: _clearSearch,
                icon: const Icon(Icons.close_rounded, size: 18),
                label: const Text('清空搜索'),
              )
            : wantMode && auth.isLoggedIn
            ? FilledButton.icon(
                onPressed: _syncing ? null : _syncAccountLists,
                icon: const Icon(Icons.cloud_sync_rounded, size: 18),
                label: Text(_syncing ? '同步中…' : '同步清单'),
              )
            : OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('刷新'),
              ),
      );
    }
    final grid = PullLoadMore(
      hasMore: _hasMorePages,
      loading: _loadingMore,
      onLoadMore: _loadMore,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: JavCoverGrid(
          works: _works,
          blur: settings.coverBlur,
          favorites: favorites,
          marks: marks,
          crossAxisCount: javDbDefaultGridColumns(context),
          coverFit: BoxFit.cover,
          showDate: true,
          dynamicCoverRatio: true,
          footer: JavLoadMoreFooter(
            hasMore: _hasMorePages,
            loading: _loadingMore,
            onTap: _loadMore,
          ),
          onTap: (work) {
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)),
            );
          },
          onOpenMenu: (work) => showJavWorkMenu(
            context,
            ref,
            work,
            onOpenDetail: () {
              Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)),
              );
            },
          ),
        ),
      ),
    );
    if (_mode == 1 && _query.isEmpty) {
      final syncedAt = _wantSyncedAt;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 14, 8),
            child: Row(
              children: [
                const Icon(
                  Icons.cloud_done_outlined,
                  size: 15,
                  color: Color(0xFF7CE0A3),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    syncedAt == null
                        ? '我想看的 · 本地离线清单（右键/长按可移除）'
                        : '本地化清单（含离线添加） · 上次同步 ${_formatLocalSyncTime(syncedAt)} · 离线可用',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.5),
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: grid),
        ],
      );
    }
    return grid;
  }

  Widget _buildMyListsBody(
    List<JavWork> favorites,
    List<JavWork> marks,
    List<JavWork> localWant,
  ) {
    final favAll = favorites;
    final markAll = marks;
    final localCount = {
      ...favorites.map((e) => e.id),
      ...marks.map((e) => e.id),
    }.length;
    final auth = ref.read(javDbAuthProvider);

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(4, 6, 14, 120),
        children: [
          _ListSectionTitle(
            title: 'JavDB 账号清单',
            subtitle: _listsSyncedAt != null
                ? '本地化清单 · 上次同步 ${_formatLocalSyncTime(_listsSyncedAt)} · 离线可用'
                : (auth.isLoggedIn
                      ? '点击「同步清单」把账号里的清单和作品详情保存到本地'
                      : '登录 JavDB 并同步清单后，可离线保留账号清单'),
          ),
          if (auth.isLoggedIn)
            _LocalListCard(
              icon: _syncing ? Icons.sync_rounded : Icons.cloud_sync_rounded,
              color: const Color(0xFF7CE0A3),
              title: _syncing ? _syncProgress : '同步清单',
              subtitle: _syncing
                  ? '正在爬取并本地化作品详情，请稍候…'
                  : '同步「我想看的」与全部账号清单作品信息到本地',
              onTap: _syncing ? () {} : _syncAccountLists,
            )
          else
            _LocalListCard(
              icon: Icons.login_rounded,
              title: '登录 JavDB',
              subtitle: _listsSyncedAt != null
                  ? '当前显示本地化清单；重新登录后可再次同步更新'
                  : '登录后点击「同步清单」，并支持「存入清单」',
              onTap: _login,
            ),
          if (_lists.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final item in _lists) ...[
              _JavDbListCard(
                item: item,
                onTap: () async {
                  await Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute(
                      builder: (_) => JavDbListScreen(list: item),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
            ],
          ] else ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
              child: Text(
                _listsSyncedAt != null
                    ? '本地暂无已同步清单；请重新登录后点击「同步清单」读取账号清单。'
                    : '还没有本地化清单；登录 JavDB 后点击「同步清单」即可保存到本地。',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: 12,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _ListSectionTitle(
            title: '我的收藏列表',
            subtitle: 'JavLib / JavDB / MissAV 本地收藏、标记与想看，离线可编辑',
          ),
          _LocalListCard(
            icon: Icons.favorite_rounded,
            color: const Color(0xFFFF7B98),
            title: '本地收藏（${favAll.length}）',
            subtitle: favAll.isEmpty
                ? '还没有本地收藏；在卡片右键/长按或详情页可直接离线加入'
                : favAll.take(4).map((e) => e.displayCode).join(' · '),
            onTap: () => _openLocalList(JavLocalListKind.favorites, '本地收藏'),
          ),
          const SizedBox(height: 10),
          _LocalListCard(
            icon: Icons.bookmark_rounded,
            color: const Color(0xFFFFD166),
            title: '本地标记（${markAll.length}）',
            subtitle: markAll.isEmpty
                ? '还没有本地标记'
                : markAll.take(4).map((e) => e.displayCode).join(' · '),
            onTap: () => _openLocalList(JavLocalListKind.marks, '本地标记'),
          ),
          const SizedBox(height: 10),
          _LocalListCard(
            icon: Icons.visibility_rounded,
            color: const Color(0xFF58D68D),
            title: '我想看的 · 本地（${localWant.length}）',
            subtitle: localWant.isEmpty
                ? '还没有想看的作品；卡片右键/长按或详情页可离线加入'
                : localWant.take(4).map((e) => e.displayCode).join(' · '),
            onTap: () => _openLocalList(JavLocalListKind.localWant, '我想看的'),
          ),
          const SizedBox(height: 10),
          _LocalListCard(
            icon: Icons.video_library_rounded,
            color: const Color(0xFF7CC4FF),
            title: '全部本地收藏（$localCount）',
            subtitle: '本地收藏与标记合并列表',
            onTap: () => _openLocalList(JavLocalListKind.allLocal, '全部本地收藏'),
          ),
        ],
      ),
    );
  }

  void _openLocalList(JavLocalListKind kind, String title) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => JavLocalListScreen(kind: kind, title: title),
      ),
    );
  }
}

class _ListSectionTitle extends StatelessWidget {
  const _ListSectionTitle({required this.title, this.subtitle = ''});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.42),
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LocalListCard extends StatelessWidget {
  const _LocalListCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.color = const Color(0xFFFFB454),
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.46),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}

class _JavDbListCard extends StatelessWidget {
  const _JavDbListCard({required this.item, required this.onTap});

  final JavListItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFB454).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  Icons.video_library_rounded,
                  color: Color(0xFFFFB454),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.count.trim().isEmpty
                          ? '点击查看清单'
                          : '共 ${item.count} 部',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.46),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单个 JavDB 清单页面：三列封面 + 随机播放按钮。
class JavDbListScreen extends ConsumerStatefulWidget {
  const JavDbListScreen({super.key, required this.list});

  final JavListItem list;

  @override
  ConsumerState<JavDbListScreen> createState() => _JavDbListScreenState();
}

class _JavDbListScreenState extends ConsumerState<JavDbListScreen> {
  List<JavWork> _works = const [];
  bool _loading = true;
  bool _randomizing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool silent = false}) async {
    setState(() {
      if (!silent) {
        _loading = true;
      }
      _error = null;
    });
    try {
      final works = await JavLocalSnapshotService.readListWorks(widget.list);
      if (!mounted) return;
      setState(() {
        _works = works;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取本地清单失败，请稍后重试';
      });
    }
  }

  Future<void> _randomPlay() async {
    if (_randomizing) return;
    if (_works.isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('这个清单暂无可播放的作品')));
      return;
    }
    setState(() => _randomizing = true);
    try {
      final work = _works[math.Random().nextInt(_works.length)];
      // 视频板块的「随机播放」统一只打开作品详情页，不直接开始播放。
      // 已做 MissAV 本地同步的作品会直接打开对应的 MissAV 详情快照。
      final synced = await JavMissavLibrarySync.lookupSyncedWork(work.id);
      if (!mounted) return;
      final target = synced ?? work;
      Navigator.of(
        context,
        rootNavigator: true,
      ).push(MaterialPageRoute(builder: (_) => JavDetailScreen(work: target)));
    } finally {
      if (mounted) setState(() => _randomizing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(javSettingsProvider);
    final favorites = ref.watch(javFavoritesProvider);
    final marks = ref.watch(javMarksProvider);
    return Scaffold(
      backgroundColor: const Color(0xFF11121A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF12131C),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          widget.list.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FilledButton.icon(
              onPressed: _randomizing ? null : _randomPlay,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFFB454),
                foregroundColor: const Color(0xFF1C160D),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: _randomizing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.shuffle_rounded, size: 18),
              label: const Text('随机播放'),
            ),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _buildBody(settings, favorites, marks),
    );
  }

  Widget _buildBody(
    JavSettingsState settings,
    List<JavWork> favorites,
    List<JavWork> marks,
  ) {
    if (_loading) return const JavLoadingView(label: '正在加载清单…');
    if (_error != null && _works.isEmpty) {
      return JavErrorView(
        message: _error!,
        onRetry: _load,
        onRefresh: () => _load(silent: true),
      );
    }
    if (_works.isEmpty) {
      return JavEmptyView(
        icon: Icons.video_library_outlined,
        title: '本地清单里还没有作品',
        subtitle: '请返回上一页，登录 JavDB 后点击「同步清单」，作品详情会保存在本地离线可用。',
        onRefresh: () => _load(silent: true),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: JavCoverGrid(
        works: _works,
        blur: settings.coverBlur,
        favorites: favorites,
        marks: marks,
        crossAxisCount: javDbDefaultGridColumns(context),
        coverFit: BoxFit.cover,
        showDate: true,
        dynamicCoverRatio: true,
        onTap: (work) {
          Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)),
          );
        },
        onOpenMenu: (work) => showJavWorkMenu(
          context,
          ref,
          work,
          onOpenDetail: () {
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)),
            );
          },
        ),
      ),
    );
  }
}

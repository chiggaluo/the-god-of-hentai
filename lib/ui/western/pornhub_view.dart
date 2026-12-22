import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/pull_load_more.dart';
import 'western_api.dart';
import 'western_detail_screen.dart';
import 'western_models.dart';
import 'western_sites.dart';
import 'western_store.dart';
import 'western_widgets.dart';
import 'western_web.dart';

class PornhubView extends ConsumerStatefulWidget {
  const PornhubView({super.key});

  @override
  ConsumerState<PornhubView> createState() => _PornhubViewState();
}

class _PornhubViewState extends ConsumerState<PornhubView> {
  int _tab = 0; // 0 = 推荐，1 = 订阅更新
  final List<WesternWork> _works = [];
  String _nextPageUrl = '';
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  bool _needsAuth = false;
  int _generation = 0;
  int _recommendedPage = 1;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  Future<void> _load({bool more = false}) async {
    if (more) {
      if (_loadingMore || _nextPageUrl.trim().isEmpty) return;
    } else {
      if (_loading && _works.isNotEmpty) return;
    }
    final gen = more ? _generation : ++_generation;
    final auth = ref.read(westernAuthProvider);
    if (!more) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _needsAuth = false;
      });
    } else {
      setState(() => _loadingMore = true);
    }

    if (!more && _tab == 1 && !auth.hasSession) {
      if (mounted && gen == _generation) {
        setState(() {
          _loading = false;
          _loadingMore = false;
          _works.clear();
          _nextPageUrl = '';
          _needsAuth = true;
        });
      }
      return;
    }

    try {
      final WesternPageResult result;
      if (more && _tab == 0) {
        result = await WesternApiService.fetchPornhubRecommended(
          page: _recommendedPage + 1,
          cookie: auth.cookieHeader,
          userAgent: auth.effectiveUserAgent,
        );
      } else if (more) {
        result = await WesternApiService.fetchPornhubUrl(
          _nextPageUrl,
          cookie: auth.cookieHeader,
          userAgent: auth.effectiveUserAgent,
        );
      } else if (_tab == 0) {
        result = await WesternApiService.fetchPornhubRecommended(
          page: 1,
          cookie: auth.cookieHeader,
          userAgent: auth.effectiveUserAgent,
        );
      } else {
        result = await WesternApiService.fetchPornhubSubscriptions(
          cookie: auth.cookieHeader,
          userAgent: auth.effectiveUserAgent,
        );
      }
      if (!mounted || gen != _generation) return;
      var addedAny = true;
      setState(() {
        if (more) {
          final existing = _works.map((e) => e.id).toSet();
          final newItems = result.works.where((w) => existing.add(w.id)).toList();
          addedAny = newItems.isNotEmpty;
          _works.addAll(newItems);
          if (_tab == 0) {
            if (newItems.isEmpty) {
              _nextPageUrl = '';
            } else {
              _recommendedPage++;
              _nextPageUrl = WesternSites.phRecommendedPage(_recommendedPage + 1);
            }
          } else {
            _nextPageUrl = newItems.isEmpty ? '' : result.nextPageUrl;
          }
        } else {
          _works
            ..clear()
            ..addAll(result.works);
          if (_tab == 0) {
            _recommendedPage = 1;
            _nextPageUrl = result.works.isEmpty
                ? ''
                : WesternSites.phRecommendedPage(2);
          } else {
            _nextPageUrl = result.nextPageUrl;
          }
        }
        _loading = false;
        _loadingMore = false;
        _error = null;
        _needsAuth = false;
      });
      if (more && !addedAny && mounted) {
        showWesternSnack(context, '没有更多推荐内容了');
      }
    } on WesternAuthRequiredException catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.message;
        _needsAuth = true;
      });
    } on WesternApiException catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = westernErrorMessage(e, fallback: 'Pornhub 推荐加载失败，请稍后重试');
      });
    }
  }

  
  Future<void> _login() async {
    final ok = await loginPornhubWithWebView(context, ref);
    if (!ok || !mounted) return;
    await _load();
  }

  Future<void> _logout() async {
    await ref.read(westernAuthProvider.notifier).clear();
    if (!mounted) return;
    showWesternSnack(context, '已退出 Pornhub 本地登录状态');
    if (_tab == 1) {
      setState(() {
        _works.clear();
        _nextPageUrl = '';
        _needsAuth = true;
        _error = null;
      });
    } else {
      await _load();
    }
  }

  Future<void> _verify() async {
    final auth = ref.read(westernAuthProvider);
    final target = _tab == 1
        ? WesternSites.phSubscriptionsUrl
        : WesternSites.phRecommendedUrl;
    final result = await Navigator.of(context, rootNavigator: true)
        .push<WesternWebResult>(
          MaterialPageRoute(
            builder: (_) => WesternVerifyScreen(
              initialUrl: target,
              title: _tab == 1 ? 'Pornhub 订阅验证' : 'Pornhub 推荐验证',
              contentSelector:
                  'li[data-video-vkey], .videoBox, .videoList, #videoList, main',
            ),
          ),
        );
    if (result == null || !mounted) return;
    if (result.cookie.trim().isNotEmpty && !auth.hasSession) {
      // 仅保存在登录页完成登录的会话；验证页匿名 Cookie 不写入账号态。
    }
    final parsed = WesternApiService.parsePornhubList(result.html, result.url);
    if (!mounted) return;
    if (parsed.works.isNotEmpty) {
      setState(() {
        _works
          ..clear()
          ..addAll(parsed.works);
        if (_tab == 0) {
          _recommendedPage = 1;
          _nextPageUrl = WesternSites.phRecommendedPage(2);
        } else {
          _nextPageUrl = parsed.nextPageUrl;
        }
        _loading = false;
        _error = null;
        _needsAuth = false;
      });
      showWesternSnack(context, '已提取 ${parsed.works.length} 条内容');
    } else {
      showWesternSnack(context, '当前页面未发现视频列表，将重新请求');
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
    ref.listen<WesternAuthState>(westernAuthProvider, (prev, next) {
      if ((prev?.cookie ?? '') != next.cookie) {
        _load();
      }
    });
    final auth = ref.watch(westernAuthProvider);
    final settings = ref.watch(westernSettingsProvider);
    final favorites = ref.watch(westernFavoritesProvider);
    final marks = ref.watch(westernMarksProvider);
    final favIds = favorites.map((e) => e.id).toSet();
    final markIds = marks.map((e) => e.id).toSet();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 12, 8),
          child: Row(
            children: [
              WesternPillButton(
                label: '推荐',
                icon: Icons.thumb_up_alt_outlined,
                active: _tab == 0,
                compact: true,
                onTap: () {
                  if (_tab == 0) return;
                  setState(() {
                    _tab = 0;
                    _works.clear();
                    _nextPageUrl = '';
                  });
                  _load();
                },
              ),
              const SizedBox(width: 8),
              WesternPillButton(
                label: '订阅更新',
                icon: Icons.subscriptions_outlined,
                active: _tab == 1,
                compact: true,
                onTap: () {
                  if (_tab == 1) return;
                  setState(() {
                    _tab = 1;
                    _works.clear();
                    _nextPageUrl = '';
                  });
                  _load();
                },
              ),
              const Spacer(),
              Flexible(
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: auth.hasSession ? null : _login,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: kWesternPanel,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: auth.hasSession
                            ? const Color(0xFF42C58A).withValues(alpha: 0.55)
                            : kWesternMuted.withValues(alpha: 0.28),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          auth.hasSession
                              ? Icons.verified_user_outlined
                              : Icons.person_outline,
                          size: 14,
                          color: auth.hasSession
                              ? const Color(0xFF42C58A)
                              : kWesternMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          auth.hasSession ? '已登录' : '未登录',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: auth.hasSession
                                ? const Color(0xFF8DE8BC)
                                : kWesternMuted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: auth.hasSession ? '退出 Pornhub 登录' : '登录 Pornhub',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  auth.hasSession ? Icons.logout : Icons.login,
                  size: 18,
                  color: kWesternText,
                ),
                onPressed: auth.hasSession ? _logout : _login,
              ),
              IconButton(
                tooltip: '刷新',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.refresh, size: 19, color: kWesternText),
                onPressed: _loading ? null : () => _load(),
              ),
            ],
          ),
        ),
        Expanded(child: _buildBody(auth, settings, favIds, markIds)),
      ],
    );
  }

  Widget _buildBody(
    WesternAuthState auth,
    WesternSettingsState settings,
    Set<String> favIds,
    Set<String> markIds,
  ) {
    if (_loading && _works.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_needsAuth) {
      return WesternEmptyView(
        icon: Icons.lock_outline,
        title: '查看订阅更新需要登录 Pornhub',
        subtitle: '请先在「我的 → 欧美设置」或右上角登录 Pornhub，登录后会保存 Cookie 并加载订阅更新。',
        actionLabel: '登录 Pornhub',
        onAction: _login,
        onRefresh: () => _load(),
      );
    }
    if (_error != null && _works.isEmpty) {
      return WesternErrorView(
        message: _error!,
        onRetry: () => _load(),
        extraLabel: _error!.contains('验证') || _error!.contains('拦截')
            ? '打开验证页'
            : null,
        onExtra: _verify,
        onRefresh: () => _load(),
      );
    }
    if (_works.isEmpty) {
      return WesternEmptyView(
        icon: Icons.video_library_outlined,
        title: _tab == 0 ? '推荐列表为空' : '订阅更新为空',
        subtitle: _tab == 0
            ? 'Pornhub 推荐页当前未返回视频，可刷新或去设置确认网络。'
            : '账号下暂时没有订阅画面更新，或者页面需要一次验证。',
        actionLabel: '刷新',
        onAction: () => _load(),
        secondaryLabel: '打开验证页',
        onSecondary: _verify,
        onRefresh: () => _load(),
      );
    }
    return PullLoadMore(
      hasMore: _nextPageUrl.isNotEmpty,
      loading: _loadingMore,
      onLoadMore: () => _load(more: true),
      child: RefreshIndicator(
        color: kWesternAccent,
        backgroundColor: kWesternPanel,
        onRefresh: () => _load(),
        child: WesternCoverGrid(
          works: _works,
          blurred: settings.coverBlur,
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
                  child: Center(
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: Color(0xFFFF8A8A),
                        fontSize: 12,
                      ),
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}
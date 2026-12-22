import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shell/floating_section_nav.dart';
import '../widgets/pull_load_more.dart';
import 'jav_api.dart';
import 'jav_detail_screen.dart';
import 'jav_models.dart';
import 'jav_page_cache.dart';
import 'jav_store.dart';
import 'jav_web.dart';
import 'jav_widgets.dart';

class JavLibView extends ConsumerStatefulWidget {
  const JavLibView({super.key});

  @override
  ConsumerState<JavLibView> createState() => _JavLibViewState();
}

class _JavLibViewState extends ConsumerState<JavLibView> {
  static const _categories = [
    ('最新上架', 'https://www.javlibrary.com/cn/vl_newrelease.php'),
    ('最近更新', 'https://www.javlibrary.com/cn/vl_update.php'),
    ('高评分', 'https://www.javlibrary.com/cn/vl_bestrated.php'),
    ('最想要', 'https://www.javlibrary.com/cn/vl_mostwanted.php'),
  ];

  final TextEditingController _searchCtrl = TextEditingController();

  int _mode = 0; // 0..3 分类, 4 本地喜欢, 5 本地标记
  List<JavWork> _works = const [];
  String _currentUrl = 'https://www.javlibrary.com/cn/vl_newrelease.php';
  String _pendingVerifyUrl = 'https://www.javlibrary.com/cn/main.php';
  String _nextPageUrl = '';
  String _searchUrl = '';
  bool _loading = true;
  bool _loadingMore = false;
  bool _needVerify = false;
  String? _error;
  int _generation = 0;
  int _columns = 3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({String? url, bool silent = false}) async {
    if (_mode >= 4) {
      setState(() {
        _loading = false;
        _error = null;
        _needVerify = false;
      });
      return;
    }
    final gen = ++_generation;
    final target =
        url ?? (_searchUrl.isNotEmpty ? _searchUrl : _categories[_mode].$2);
    final cacheId = 'javlib:$target';
    setState(() {
      if (!silent) {
        _loading = true;
        _nextPageUrl = '';
      }
      _error = null;
      _needVerify = false;
      _pendingVerifyUrl = target;
      _currentUrl = target;
    });

    // 先读本地缓存，有就先展示，再后台刷新。
    final cached = await JavPageCache.read(cacheId);
    if (!mounted || gen != _generation) return;
    if (cached != null && cached.works.isNotEmpty) {
      setState(() {
        _works = cached.works;
        _nextPageUrl = cached.nextPageUrl;
        _currentUrl = cached.sourceUrl.isEmpty ? target : cached.sourceUrl;
        _pendingVerifyUrl = _currentUrl;
        _loading = false;
        _error = null;
        _needVerify = false;
      });
      unawaited(
        _fetchPage(gen, target: target, cacheId: cacheId, hadCache: true),
      );
      return;
    }
    await _fetchPage(gen, target: target, cacheId: cacheId, hadCache: false);
  }

  Future<void> _fetchPage(
    int gen, {
    required String target,
    required String cacheId,
    required bool hadCache,
  }) async {
    try {
      final result = await JavLibBridge.instance.tryFetch(
        target,
        force: !hadCache,
      );
      if (!mounted || gen != _generation) return;
      if (result == null) {
        if (hadCache) return;
        setState(() {
          _works = const [];
          _loading = false;
          _needVerify = true;
          _error = 'JavLib 需要先在内置浏览器通过一次 Cloudflare 验证；验证后会自动提取当前页面并以三列封面展示。';
        });
        return;
      }
      final parsed = JavApiService.parseJavLibList(result.html, result.url);
      if (!mounted || gen != _generation) return;
      if (parsed.works.isNotEmpty) {
        unawaited(
          JavPageCache.write(
            cacheId,
            JavCachedPage(
              works: parsed.works,
              nextPageUrl: parsed.nextPageUrl,
              sourceUrl: result.url,
              hasMore: parsed.nextPageUrl.isNotEmpty,
              sourcePaged: false,
              at: DateTime.now(),
            ),
          ),
        );
      }
      setState(() {
        _works = parsed.works;
        _nextPageUrl = parsed.nextPageUrl;
        _currentUrl = result.url;
        _loading = false;
        _error = null;
        _needVerify = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      if (hadCache) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              'JavLib 后台刷新失败：${javErrorMessage(e, fallback: '请检查网络或先完成验证')}，已保留本地缓存',
            ),
          ),
        );
        return;
      }
      setState(() {
        _loading = false;
        _error = javErrorMessage(e, fallback: 'JavLib 加载失败，请检查网络或先完成验证');
      });
    }
  }

  Future<void> _refresh() async {
    if (_mode >= 4) {
      setState(() {});
      return;
    }
    await _load(url: _currentUrl, silent: true);
  }

  Future<void> _verify({bool append = false, String? url}) async {
    final target = url ?? _pendingVerifyUrl;
    final result = await Navigator.of(context, rootNavigator: true)
        .push<JavLibWebResult>(
          MaterialPageRoute(
            builder: (_) => JavLibVerifyScreen(initialUrl: target),
          ),
        );
    if (result == null || !mounted) return;
    final parsed = JavApiService.parseJavLibList(result.html, result.url);
    setState(() {
      final existing = append ? _works.map((e) => e.id).toSet() : <String>{};
      final merged = append
          ? [..._works, ...parsed.works.where((e) => existing.add(e.id))]
          : parsed.works;
      _works = merged;
      _nextPageUrl = parsed.nextPageUrl;
      _currentUrl = result.url;
      _pendingVerifyUrl = result.url;
      _needVerify = false;
      _error = null;
      _loading = false;
    });
    if (parsed.works.isNotEmpty) {
      unawaited(
        JavPageCache.write(
          'javlib:${append ? target : result.url}',
          JavCachedPage(
            works: _works,
            nextPageUrl: parsed.nextPageUrl,
            sourceUrl: result.url,
            hasMore: parsed.nextPageUrl.isNotEmpty,
            sourcePaged: false,
            at: DateTime.now(),
          ),
        ),
      );
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _nextPageUrl.isEmpty) return;
    final target = _nextPageUrl;
    setState(() => _loadingMore = true);
    try {
      final result = await JavLibBridge.instance.tryFetch(target);
      if (!mounted) return;
      if (result == null) {
        setState(() {
          _pendingVerifyUrl = target;
          _needVerify = true;
        });
        await _verify(append: true, url: target);
        return;
      }
      final parsed = JavApiService.parseJavLibList(result.html, result.url);
      if (!mounted) return;
      final existing = _works.map((e) => e.id).toSet();
      setState(() {
        _works = [..._works, ...parsed.works.where((e) => existing.add(e.id))];
        _nextPageUrl = parsed.nextPageUrl;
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

  void _selectMode(int mode) {
    if (_mode == mode) return;
    setState(() {
      _mode = mode;
      _searchUrl = '';
      if (mode < 4) {
        _loading = true;
        _error = null;
        _needVerify = false;
      }
    });
    if (mode < 4) _load();
  }

  void _submitSearch(String raw) {
    final q = raw.trim();
    if (q.isEmpty) {
      _searchUrl = '';
      _load();
      return;
    }
    setState(() {
      _mode = 0;
      _searchUrl =
          'https://www.javlibrary.com/cn/vl_searchbyid.php?keyword=${Uri.encodeQueryComponent(q)}';
    });
    _load(url: _searchUrl);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(javSettingsProvider);
    final allFavorites = ref.watch(javFavoritesProvider);
    final allMarks = ref.watch(javMarksProvider);
    final localFavorites = allFavorites;
    final localMarks = allMarks;
    final displayWorks = switch (_mode) {
      4 => localFavorites,
      5 => localMarks,
      _ => _works,
    };
    final displayFavorites = _mode == 4 ? localFavorites : allFavorites;
    final displayMarks = _mode == 5 ? localMarks : allMarks;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 14, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < _categories.length; i++)
                JavPillButton(
                  label: _categories[i].$1,
                  selected: _mode == i,
                  accent: const Color(0xFF7CC4FF),
                  dense: true,
                  onTap: () => _selectMode(i),
                ),
              JavPillButton(
                label: '本地喜欢 ${localFavorites.length}',
                icon: Icons.favorite_rounded,
                selected: _mode == 4,
                accent: const Color(0xFFFF7B98),
                dense: true,
                onTap: () => _selectMode(4),
              ),
              JavPillButton(
                label: '本地标记 ${localMarks.length}',
                icon: Icons.bookmark_rounded,
                selected: _mode == 5,
                accent: const Color(0xFFFFD166),
                dense: true,
                onTap: () => _selectMode(5),
              ),
              JavPillButton(
                label: '验证会话',
                icon: Icons.verified_user_outlined,
                accent: const Color(0xFF7CC4FF),
                dense: true,
                onTap: () => _verify(url: _currentUrl),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _searchCtrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: _submitSearch,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: '按番号搜索 JavLib（例如 SSIS-001）',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.36),
                        fontSize: 12,
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: Colors.white54,
                      ),
                      suffixIcon: _searchCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: Colors.white54,
                              ),
                              onPressed: () {
                                _searchCtrl.clear();
                                _searchUrl = '';
                                _load();
                                setState(() {});
                              },
                            ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.05),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: '刷新',
                onPressed: _loading ? null : () => _load(url: _currentUrl),
                icon: const Icon(
                  Icons.refresh_rounded,
                  color: Colors.white70,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: _buildBody(
                  displayWorks,
                  displayFavorites,
                  displayMarks,
                  settings,
                ),
              ),
              Positioned(
                right: 14,
                bottom: floatingSectionBottomInset(context, minimum: 18),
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
    List<JavWork> displayWorks,
    List<JavWork> favorites,
    List<JavWork> marks,
    JavSettingsState settings,
  ) {
    if (_mode >= 4) {
      if (displayWorks.isEmpty) {
        return JavEmptyView(
          icon: _mode == 4
              ? Icons.favorite_border_rounded
              : Icons.bookmark_border_rounded,
          title: _mode == 4 ? '还没有本地喜欢' : '还没有本地标记',
          subtitle: '本地收藏与标记汇总（未登录也能用）：在详情页或卡片右键 / 长按即可离线加入。',
          onRefresh: _refresh,
        );
      }
      return RefreshIndicator(
        onRefresh: _refresh,
        child: JavCoverGrid(
          works: displayWorks,
          blur: settings.coverBlur,
          favorites: favorites,
          marks: marks,
          crossAxisCount: _columns,
          onTap: (work) => _openDetail(work),
          onOpenMenu: (work) => showJavWorkMenu(
            context,
            ref,
            work,
            onOpenDetail: () => _openDetail(work),
          ),
        ),
      );
    }
    if (_loading) return const JavLoadingView(label: '正在连接 JavLib…');
    if (_needVerify) {
      return JavEmptyView(
        icon: Icons.shield_outlined,
        title: 'JavLib 需要人机验证',
        subtitle: _error ?? '通过 Cloudflare 验证后会自动返回并展示当前页。',
        onRefresh: _refresh,
        action: FilledButton.icon(
          onPressed: () => _verify(),
          icon: const Icon(Icons.verified_user_outlined, size: 18),
          label: const Text('打开验证页'),
        ),
      );
    }
    if (_error != null && displayWorks.isEmpty) {
      return JavErrorView(
        message: _error!,
        onRetry: () => _load(url: _currentUrl),
        onVerify: () => _verify(),
        onRefresh: _refresh,
      );
    }
    if (displayWorks.isEmpty) {
      return JavEmptyView(
        icon: Icons.video_library_outlined,
        title: _searchUrl.isNotEmpty ? '没有找到相关作品' : 'JavLib 暂无内容',
        subtitle: '可以换一个番号搜索，或切换其他分类查看。',
        onRefresh: _refresh,
        action: OutlinedButton.icon(
          onPressed: () => _load(url: _currentUrl),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重试'),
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
          works: displayWorks,
          blur: settings.coverBlur,
          favorites: favorites,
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
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)));
  }
}

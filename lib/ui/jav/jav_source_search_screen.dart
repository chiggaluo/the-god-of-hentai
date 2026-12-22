import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'jav_api.dart';
import 'jav_detail_screen.dart';
import 'jav_models.dart';
import 'jav_store.dart';
import 'jav_web.dart';
import 'jav_widgets.dart';

/// 某个子站内部搜索结果页：从详情页点击番号、演员、片商、系列、导演时
/// 在对应来源里搜索，不会跨站聚合。
class JavSourceSearchScreen extends ConsumerStatefulWidget {
  const JavSourceSearchScreen({
    super.key,
    required this.source,
    required this.initialQuery,
    this.sourceName = '',
  });

  final String source;
  final String initialQuery;
  final String sourceName;

  @override
  ConsumerState<JavSourceSearchScreen> createState() =>
      _JavSourceSearchScreenState();
}

class _JavSourceSearchScreenState extends ConsumerState<JavSourceSearchScreen> {
  late final TextEditingController _ctrl;
  List<JavWork> _works = const [];
  String _query = '';
  String _nextPageUrl = '';
  bool _loading = true;
  bool _loadingMore = false;
  bool _needVerify = false;
  String? _error;
  int _generation = 0;

  String get _sourceLabel {
    if (widget.sourceName.isNotEmpty) return widget.sourceName;
    return javSourceLabel(widget.source);
  }

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery.trim();
    _ctrl = TextEditingController(text: _query);
    WidgetsBinding.instance.addPostFrameCallback((_) => _search(_query));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<JavPageResult> _fetchPage(String query, {String pageUrl = ''}) async {
    if (pageUrl.isNotEmpty) {
      switch (widget.source) {
        case 'javdb':
          final auth = ref.read(javDbAuthProvider);
          return JavApiService.fetchJavDbPage(
            pageUrl,
            cookie: auth.cookieHeader,
            userAgent: auth.effectiveUserAgent,
          );
        case 'javlib':
          final res = await JavLibBridge.instance.tryFetch(pageUrl);
          if (res == null) throw const JavLibChallengeException();
          return JavApiService.parseJavLibList(res.html, res.url);
        case 'missav':
          return JavApiService.fetchMissavUrl(pageUrl);
        default:
          final list = ref.read(javCustomSourcesProvider);
          JavCustomSource? source;
          for (final s in list) {
            if (s.id == widget.source) source = s;
          }
          if (source == null) {
            throw const JavApiException('自定义源不存在');
          }
          return JavApiService.fetchCustomSource(source, pageUrl: pageUrl);
      }
    }
    switch (widget.source) {
      case 'javdb':
        final auth = ref.read(javDbAuthProvider);
        return JavApiService.searchJavDb(
          query,
          cookie: auth.cookieHeader,
          userAgent: auth.effectiveUserAgent,
        );
      case 'javlib':
        final url =
            'https://www.javlibrary.com/cn/vl_searchbyid.php?keyword=${Uri.encodeQueryComponent(query)}';
        final res = await JavLibBridge.instance.tryFetch(url);
        if (res == null) throw const JavLibChallengeException();
        return JavApiService.parseJavLibList(res.html, res.url);
      case 'missav':
        return JavApiService.searchMissav(query);
      default:
        final list = ref.read(javCustomSourcesProvider);
        JavCustomSource? source;
        for (final s in list) {
          if (s.id == widget.source) source = s;
        }
        if (source == null) {
          throw const JavApiException('自定义源不存在');
        }
        return JavApiService.fetchCustomSource(source, query: query);
    }
  }

  Future<void> _search(String raw) async {
    final q = raw.trim();
    _query = q;
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _needVerify = false;
      _nextPageUrl = '';
    });
    if (q.isEmpty &&
        (widget.source == 'javdb' ||
            widget.source == 'javlib' ||
            widget.source == 'missav')) {
      setState(() {
        _works = const [];
        _loading = false;
      });
      return;
    }
    try {
      final result = await _fetchPage(q);
      if (!mounted || gen != _generation) return;
      setState(() {
        _works = result.works;
        _nextPageUrl = result.nextPageUrl;
        _loading = false;
      });
    } on JavLibChallengeException {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _works = const [];
        _needVerify = true;
        _error = 'JavLib 需要先在内置浏览器通过一次验证，之后会自动搜索。';
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      final message = javErrorMessage(e, fallback: '搜索失败，请稍后重试');
      setState(() {
        _loading = false;
        _error = message;
        _needVerify =
            widget.source == 'missav' &&
            (message.contains('Cloudflare') || message.contains('拦截'));
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _nextPageUrl.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final result = await _fetchPage(_query, pageUrl: _nextPageUrl);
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

  Future<void> _verifyJavLib() async {
    final url =
        'https://www.javlibrary.com/cn/vl_searchbyid.php?keyword=${Uri.encodeQueryComponent(_query)}';
    final result = await Navigator.of(context, rootNavigator: true)
        .push<JavLibWebResult>(
          MaterialPageRoute(
            builder: (_) => JavLibVerifyScreen(initialUrl: url),
          ),
        );
    if (result == null || !mounted) return;
    await JavLibBridge.instance.reset();
    await _search(_query);
  }

  void _openDetail(JavWork work) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)));
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(javSettingsProvider);
    final favorites = ref.watch(javFavoritesProvider);
    final marks = ref.watch(javMarksProvider);
    final color = javSourceColor(widget.source);
    return Scaffold(
      backgroundColor: const Color(0xFF11121A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF12131C),
        foregroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 4,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _sourceLabel,
                style: const TextStyle(
                  color: Color(0xFF14151B),
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '站内搜索',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _ctrl,
              textInputAction: TextInputAction.search,
              onSubmitted: _search,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: '在 $_sourceLabel 内搜索…',
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.36),
                  fontSize: 12,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 18,
                  color: Colors.white54,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(
                    Icons.arrow_forward_rounded,
                    size: 18,
                    color: Colors.white70,
                  ),
                  onPressed: () => _search(_ctrl.text),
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
          Expanded(child: _buildBody(settings, favorites, marks)),
        ],
      ),
    );
  }

  Widget _buildBody(
    JavSettingsState settings,
    List<JavWork> favorites,
    List<JavWork> marks,
  ) {
    if (_loading) return const JavLoadingView(label: '正在站内搜索…');
    if (_needVerify) {
      return JavEmptyView(
        icon: Icons.shield_outlined,
        title: '需要人机验证',
        subtitle: _error ?? '通过验证后会自动搜索。',
        action: FilledButton.icon(
          onPressed: _verifyJavLib,
          icon: const Icon(Icons.verified_user_outlined, size: 18),
          label: const Text('打开验证页'),
        ),
      );
    }
    if (_error != null && _works.isEmpty) {
      return JavErrorView(message: _error!, onRetry: () => _search(_query));
    }
    if (_works.isEmpty) {
      return JavEmptyView(
        icon: Icons.search_off_rounded,
        title: '没有找到「$_query」',
        subtitle: '这是 $_sourceLabel 的站内搜索，可以换个关键词再试。',
      );
    }
    return RefreshIndicator(
      onRefresh: () => _search(_query),
      child: JavCoverGrid(
        works: _works,
        blur: settings.coverBlur,
        favorites: favorites,
        marks: marks,
        crossAxisCount: widget.source == 'javdb'
            ? javDbDefaultGridColumns(context)
            : 3,
        coverFit: BoxFit.cover,
        showDate: widget.source == 'javdb',
        dynamicCoverRatio: widget.source == 'javdb',
        childAspectRatio: widget.source == 'javdb' ? 0.51 : 0.56,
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
    );
  }
}

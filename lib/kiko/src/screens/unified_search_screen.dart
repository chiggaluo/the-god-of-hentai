import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/dlsite_work.dart';
import '../models/jasmr_work.dart';
import '../models/work.dart';
import '../providers/auth_provider.dart';
import '../providers/content_favorites_provider.dart';
import '../providers/dlsite_saved_provider.dart';
import '../providers/local_marks_provider.dart';
import '../providers/dlsite_provider.dart';
import '../providers/jasmr_providers.dart';
import '../services/jasmr_api_service.dart';
import '../services/jasmr_session.dart';
import '../utils/rj_code_utils.dart';
import '../utils/work_cover_prefetch.dart';
import '../widgets/dlsite_image_gallery.dart';
import '../widgets/kiko_favorite_marker.dart';
import 'dlsite_detail_screen.dart';
import 'jasmr_verify_screen.dart';
import 'jasmr_work_detail_screen.dart';
import 'work_detail_screen.dart';

/// 一次搜索同时查询 ASMR.one 与 Japanese ASMR，并把结果合并成同一个列表。
///
/// 合并规则：优先按 RJ 编号配对，其次按规范化标题配对。同一部作品在两个站点
/// 都出现时只显示一张卡片，卡片上会同时挂两个来源标识；点开时优先进入
/// ASMR.one 的详情页（信息更全），只有 Japanese ASMR 收录的作品进入本地详情页。
class UnifiedSearchScreen extends ConsumerStatefulWidget {
  /// 传给 ASMR.one 的关键词（可能包含 `$rate:4$` 之类的筛选语法）。
  final String keyword;

  /// 纯文本关键词，用于 Japanese ASMR 站内搜索。
  final String textQuery;

  const UnifiedSearchScreen({
    super.key,
    required this.keyword,
    required this.textQuery,
  });

  @override
  ConsumerState<UnifiedSearchScreen> createState() =>
      _UnifiedSearchScreenState();
}

class _UnifiedSearchScreenState extends ConsumerState<UnifiedSearchScreen> {
  final List<_UnifiedHit> _hits = [];
  bool _loading = false;
  bool _loadingMore = false;
  String? _asmrError;
  String? _jasmrError;
  String? _dlsiteError;
  int _asmrPage = 0;
  int _jasmrPage = 0;
  int _dlsitePage = 0;
  bool _asmrHasMore = true;
  bool _jasmrHasMore = true;
  bool _dlsiteHasMore = true;

  @override
  void initState() {
    super.initState();
    JasmrSession.revision.addListener(_onSessionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadFirstPage());
  }

  @override
  void dispose() {
    JasmrSession.revision.removeListener(_onSessionChanged);
    super.dispose();
  }

  /// 用户在设置里通过站点验证后，如果这个搜索页之前因为人机验证失败，
  /// 自动重新搜一次，不需要用户手动退出或点刷新。
  void _onSessionChanged() {
    if (!mounted || _loading || _jasmrError == null) return;
    _loadFirstPage();
  }

  String get _jasmrQuery {
    final text = widget.textQuery.trim();
    return text.isEmpty ? widget.keyword.trim() : text;
  }

  Future<void> _loadFirstPage() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _hits.clear();
      _asmrError = null;
      _jasmrError = null;
      _dlsiteError = null;
      _asmrPage = 0;
      _jasmrPage = 0;
      _dlsitePage = 0;
      _asmrHasMore = true;
      _jasmrHasMore = true;
      _dlsiteHasMore = true;
    });
    await Future.wait([
      _loadAsmrPage(),
      _loadJasmrPage(),
      _loadDlsitePage(),
    ]);
    if (!mounted) return;
    _interleave();
    setState(() => _loading = false);
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    await Future.wait([
      if (_asmrHasMore) _loadAsmrPage(),
      if (_jasmrHasMore) _loadJasmrPage(),
      if (_dlsiteHasMore) _loadDlsitePage(),
    ]);
    if (!mounted) return;
    _interleave();
    setState(() => _loadingMore = false);
  }

  Future<void> _loadAsmrPage() async {
    final api = ref.read(kikoeruApiServiceProvider);
    final auth = ref.read(authProvider);
    if ((auth.host ?? '').isEmpty || (auth.token ?? '').isEmpty) {
      // 未登录时跳过 ASMR.one，只显示 Japanese ASMR 的结果。
      _asmrHasMore = false;
      return;
    }
    try {
      final result = await api.searchWorks(
        keyword: widget.keyword,
        page: _asmrPage + 1,
        pageSize: 20,
      );
      final works = (result['works'] as List)
          .map((json) => Work.fromJson(json as Map<String, dynamic>))
          .toList();
      final pagination = result['pagination'] as Map<String, dynamic>?;
      final total = (pagination?['totalCount'] as num?)?.toInt();
      _asmrPage += 1;
      _asmrHasMore = works.isNotEmpty && (total == null || _asmrPage * 20 < total);
      _addAsmr(works);
      _asmrError = null;
    } catch (e) {
      _asmrError = e.toString();
      _asmrHasMore = false;
    }
  }

  Future<void> _loadJasmrPage() async {
    final query = _jasmrQuery;
    if (query.isEmpty) {
      _jasmrHasMore = false;
      return;
    }
    try {
      final page = await ref
          .read(jasmrApiServiceProvider)
          .search(query, page: _jasmrPage + 1);
      _jasmrPage += 1;
      _jasmrHasMore = page.works.isNotEmpty && page.nextPageUrl != null;
      _addJasmr(page.works);
      _jasmrError = null;
    } catch (e) {
      _jasmrError = e.toString();
      _jasmrHasMore = false;
    }
  }

  void _addAsmr(List<Work> works) {
    for (final work in works) {
      final hit = _findMatch(
        rj: _rjOf(work.sourceId ?? work.title),
        title: work.title,
      );
      if (hit == null) {
        _hits.add(_UnifiedHit(work: work));
      } else {
        hit.work ??= work;
      }
    }
  }

  void _addJasmr(List<JasmrWork> works) {
    for (final work in works) {
      final hit = _findMatch(rj: _rjOf(work.id) ?? _rjOf(work.title), title: work.title);
      if (hit == null) {
        _hits.add(_UnifiedHit(jasmr: work));
      } else {
        hit.jasmr ??= work;
      }
    }
  }

  Future<void> _loadDlsitePage() async {
    final query = _jasmrQuery;
    if (query.isEmpty) {
      _dlsiteHasMore = false;
      return;
    }
    try {
      final api = ref.read(dlsiteApiServiceProvider);
      // 输入本身就是一个 RJ/RE/VJ/BJ 编号时，走 DLsite 精确编号搜索
      // （关键词搜索接口 + 直达作品页兜底），不再受类型过滤影响漏掉作品。
      final exactCode = _exactCodeQuery(query);
      if (exactCode != null && _dlsitePage == 0) {
        final work = await api.searchByCode(exactCode);
        _dlsitePage = 1;
        _dlsiteHasMore = false;
        _addDlsite(work == null ? const [] : [work]);
        _dlsiteError = null;
        return;
      }
      final page = await api.searchWorks(query, page: _dlsitePage + 1);
      _dlsitePage += 1;
      _dlsiteHasMore = page.works.isNotEmpty && page.hasNextPage;
      _addDlsite(page.works);
      _dlsiteError = null;
    } catch (e) {
      _dlsiteError = e.toString();
      _dlsiteHasMore = false;
    }
  }

  static String? _exactCodeQuery(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final code = RjCodeUtils.normalizeInput(trimmed);
    if (code == null) return null;
    return RjCodeUtils.normalize(trimmed) == code ? code : null;
  }

  void _addDlsite(List<DlsiteWork> works) {
    for (final work in works) {
      final hit = _findMatch(
        rj: _rjOf(work.id) ?? _rjOf(work.title),
        title: work.title,
      );
      if (hit == null) {
        _hits.add(_UnifiedHit(dlsite: work));
      } else {
        hit.dlsite ??= work;
      }
    }
  }

  _UnifiedHit? _findMatch({String? rj, required String title}) {
    final normalized = _normalizeTitle(title);
    for (final hit in _hits) {
      if (rj != null &&
          hit.rjCode != null &&
          hit.rjCode!.toUpperCase() == rj.toUpperCase()) {
        return hit;
      }
    }
    if (normalized.isEmpty) return null;
    for (final hit in _hits) {
      if (_normalizeTitle(hit.title) == normalized) return hit;
    }
    return null;
  }

  /// 让不同来源的结果交替出现，避免一屏全是同一个站点。
  void _interleave() {
    if (_hits.length < 3) return;
    final asmrOnly = _hits
        .where((h) => h.work != null && h.jasmr == null)
        .toList();
    final jasmrOnly = _hits
        .where((h) => h.jasmr != null && h.work == null)
        .toList();
    final dlsiteOnly = _hits
        .where((h) => h.work == null && h.jasmr == null)
        .toList();
    final both = _hits
        .where((h) => h.work != null && h.jasmr != null)
        .toList();
    if (asmrOnly.isEmpty && jasmrOnly.isEmpty && dlsiteOnly.isEmpty) return;
    final merged = <_UnifiedHit>[...both];
    var i = 0;
    while (i < asmrOnly.length ||
        i < jasmrOnly.length ||
        i < dlsiteOnly.length) {
      if (i < asmrOnly.length) merged.add(asmrOnly[i]);
      if (i < jasmrOnly.length) merged.add(jasmrOnly[i]);
      if (i < dlsiteOnly.length) merged.add(dlsiteOnly[i]);
      i++;
    }
    _hits
      ..clear()
      ..addAll(merged);
  }

  static String? _rjOf(String? raw) => RjCodeUtils.extract(raw);

  static String _normalizeTitle(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .replaceAll(RegExp(r'[^0-9a-z\u3040-\u30ff\u4e00-\u9fff]+'), '');

  bool get _hasMore => _asmrHasMore || _jasmrHasMore || _dlsiteHasMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = S.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _jasmrQuery.isEmpty ? widget.keyword : _jasmrQuery,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: s.refresh,
            icon: const Icon(Icons.refresh),
            onPressed: _loadFirstPage,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadFirstPage,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (_asmrError != null ||
                _jasmrError != null ||
                _dlsiteError != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_asmrError != null)
                        _SourceErrorBanner(
                          label: s.sourceAsmrOne,
                          message: _asmrError!,
                        ),
                      if (_jasmrError != null)
                        _SourceErrorBanner(
                          label: s.sourceJapaneseAsmr,
                          message: _jasmrError!,
                          trailing: _jasmrError ==
                                  JasmrApiService.challengeRequiredMessage
                              ? TextButton(
                                  onPressed: _openVerify,
                                  child: Text(s.jasmrVerify),
                                )
                              : null,
                        ),
                      if (_dlsiteError != null)
                        _SourceErrorBanner(
                          label: 'DLsite',
                          message: _dlsiteError!,
                        ),
                    ],
                  ),
                ),
              ),
            if (!_loading &&
                _hits.isNotEmpty &&
                _hits.every((h) => h.isDlsiteOnly))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: _DlsiteInfoOnlyBanner(),
                ),
              ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_hits.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    s.noResults,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.all(12),
                sliver: SliverGrid(
                  gridDelegate:
                      const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 180,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.58,
                      ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    return _UnifiedWorkCard(
                      hit: _hits[index],
                      onTap: () => _openDetail(_hits[index]),
                    );
                  }, childCount: _hits.length),
                ),
              ),
            if (!_loading && _hits.isNotEmpty && _hasMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  child: Center(
                    child: _loadingMore
                        ? const Padding(
                            padding: EdgeInsets.all(8),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed: _loadMore,
                            icon: const Icon(Icons.expand_more),
                            label: Text(s.jasmrLoadMore),
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openVerify() async {
    final before = JasmrSession.revision.value;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const JasmrVerifyScreen()),
    );
    if (!mounted) return;
    if (JasmrSession.revision.value != before || _jasmrError != null) {
      await _loadFirstPage();
    }
  }

  void _openDetail(_UnifiedHit hit) {
    if (hit.work != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WorkDetailScreen(work: hit.work!),
        ),
      );
      return;
    }
    final jasmr = hit.jasmr;
    if (jasmr != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => JasmrWorkDetailScreen(
            workId: jasmr.id,
            initialWork: jasmr,
          ),
        ),
      );
      return;
    }
    final dlsite = hit.dlsite;
    if (dlsite != null) {
      Navigator.of(context).push(DlsiteDetailScreen.route(dlsite));
    }
  }
}

class _UnifiedHit {
  Work? work;
  JasmrWork? jasmr;
  DlsiteWork? dlsite;

  _UnifiedHit({this.work, this.jasmr, this.dlsite});

  bool get hasAsmr => work != null;
  bool get hasJasmr => jasmr != null;
  bool get hasDlsite => dlsite != null;
  bool get isDlsiteOnly => work == null && jasmr == null && dlsite != null;

  String get title => work?.title ?? jasmr?.title ?? dlsite?.title ?? '';

  String? get rjCode =>
      _UnifiedSearchScreenState._rjOf(work?.sourceId ?? work?.title) ??
      _UnifiedSearchScreenState._rjOf(jasmr?.id) ??
      _UnifiedSearchScreenState._rjOf(jasmr?.title) ??
      _UnifiedSearchScreenState._rjOf(dlsite?.id) ??
      _UnifiedSearchScreenState._rjOf(dlsite?.title);

  String? get circle => work?.name ?? jasmr?.circle ?? dlsite?.circle;

  String? get cast {
    final vas = work?.vas;
    if (vas != null && vas.isNotEmpty) {
      return vas.map((va) => va.name).whereType<String>().join('、');
    }
    if (jasmr?.cv != null && jasmr!.cv!.trim().isNotEmpty) return jasmr!.cv;
    final author = dlsite?.author;
    return (author != null && author.trim().isNotEmpty) ? author : null;
  }
}

class _UnifiedWorkCard extends ConsumerWidget {
  final _UnifiedHit hit;
  final VoidCallback onTap;

  const _UnifiedWorkCard({required this.hit, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final s = S.of(context);
    final auth = ref.watch(authProvider);
    final favorites = ref.watch(contentFavoritesProvider);
    final localMarks = ref.watch(localMarksProvider);
    final savedDlsiteIds = ref
        .watch(dlsiteSavedWorksProvider)
        .map((w) => w.id)
        .toSet();
    final rj = (hit.work == null && hit.jasmr != null) ? hit.rjCode : null;
    final dl = rj == null
        ? null
        : ref.watch(dlsiteDetailByIdProvider(rj)).valueOrNull;
    final baseHighlighted = hit.work != null
        ? favorites.matchesWork(hit.work!)
        : hit.jasmr != null
        ? (dl != null
              ? favorites.matchesDlsiteDetail(dl)
              : favorites.matchesJasmr(hit.jasmr!))
        : (hit.dlsite != null && favorites.matchesDlsite(hit.dlsite!));
    var highlighted = baseHighlighted;
    if (hit.work != null) {
      highlighted = workIsMarkedOrFavorite(
        hit.work!,
        favorites: favorites,
        marks: localMarks,
      );
    } else if (hit.jasmr != null) {
      highlighted =
          jasmrIsMarkedOrFavorite(
            hit.jasmr!,
            favorites: favorites,
            marks: localMarks,
            matchedContentFavorite: baseHighlighted,
          ) ||
          (hit.rjCode != null && savedDlsiteIds.contains(hit.rjCode)) ||
          (dl != null && savedDlsiteIds.contains(dl.id));
    } else if (hit.dlsite != null) {
      highlighted =
          baseHighlighted || savedDlsiteIds.contains(hit.dlsite!.id);
    }
    final title = (dl?.title.trim().isNotEmpty ?? false) ? dl!.title : hit.title;
    final circle = dl?.circle ?? hit.circle;
    final cast = dl != null ? dl.voiceActors.join('、') : hit.cast;

    Widget cover;
    if (hit.work != null && (auth.host ?? '').isNotEmpty) {
      cover = Image(
        image: createWorkCoverImageProvider(
          work: hit.work!,
          host: auth.host ?? '',
          token: auth.token ?? '',
        ),
        fit: BoxFit.contain,
        errorBuilder: (context, error, stack) => _coverFallback(theme),
      );
    } else if (dl != null && dl.images.isNotEmpty) {
      cover = CachedNetworkImage(
        imageUrl: dl.images.first,
        httpHeaders: DlsiteDetailImage.networkHeaders,
        fit: BoxFit.contain,
        errorWidget: (context, url, error) => _coverFallback(theme),
      );
    } else if (hit.dlsite != null && hit.dlsite!.imageUrl.isNotEmpty) {
      cover = CachedNetworkImage(
        imageUrl: hit.dlsite!.imageUrl,
        httpHeaders: DlsiteDetailImage.networkHeaders,
        fit: BoxFit.contain,
        errorWidget: (context, url, error) => _coverFallback(theme),
      );
    } else if ((hit.jasmr?.coverUrl ?? '').isNotEmpty) {
      cover = CachedNetworkImage(
        imageUrl: hit.jasmr!.coverUrl!,
        httpHeaders: JasmrApiService.headersForUrl(hit.jasmr!.coverUrl),
        fit: BoxFit.contain,
        errorWidget: (context, url, error) => _coverFallback(theme),
      );
    } else {
      cover = _coverFallback(theme);
    }
    cover = SafeModeBlur(child: cover);

    return Container(
      padding: highlighted ? const EdgeInsets.all(2) : EdgeInsets.zero,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: highlighted
            ? Border.all(color: kikoFavoriteBorder, width: 2.4)
            : null,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  cover,
                  if (highlighted)
                    const Positioned.fill(
                      child: KikoFavoriteHeart(compact: true),
                    ),
                  if (highlighted)
                    const Positioned(
                      right: 6,
                      top: 6,
                      child: KikoFavoriteBadge(),
                    ),
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (hit.hasAsmr) _SourcePill(label: s.sourceAsmrOne),
                        if (hit.hasJasmr) _SourcePill(label: s.sourceJapaneseAsmr),
                        if (hit.hasDlsite)
                          const _SourcePill(
                            label: 'DLsite',
                            color: Color(0xFFE8873A),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              height: 1.25,
            ),
          ),
          if ((cast ?? '').isNotEmpty || (circle ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                [circle, cast].whereType<String>().where((e) => e.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
      ),
    );
  }

  Widget _coverFallback(ThemeData theme) => Container(
    color: theme.colorScheme.surfaceContainerHighest,
    child: Icon(Icons.audiotrack, color: theme.colorScheme.onSurfaceVariant),
  );
}

class _SourcePill extends StatelessWidget {
  final String label;
  final Color? color;

  const _SourcePill({required this.label, this.color});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: (color ?? theme.colorScheme.primary).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color != null
              ? Colors.white
              : theme.colorScheme.onPrimary,
          fontSize: 9,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _DlsiteInfoOnlyBanner extends StatelessWidget {
  const _DlsiteInfoOnlyBanner();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFE8873A).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFE8873A).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: Color(0xFFF2A45C),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              '仅找到 DLsite 作品：目前只提供作品信息与简介翻译，暂不支持在线播放。点击卡片可查看详情。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: const Color(0xFFF6C28B),
                height: 1.45,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceErrorBanner extends StatelessWidget {
  final String label;
  final String message;
  final Widget? trailing;

  const _SourceErrorBanner({
    required this.label,
    required this.message,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$label: $message',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}
import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models.dart';
import '../../safe_mode.dart';
import '../idj/idj_playback.dart';
import '../idj/idj_source.dart';
import '../idj/idj_source_resolver.dart';
import '../jav/jav_api.dart';
import '../jav/jav_models.dart';
import '../jav/jav_playback.dart';
import '../jav/missav_plugin_service.dart';
import 'western_api.dart';
import 'western_models.dart';
import 'western_playback.dart';
import 'western_store.dart';
import 'western_widgets.dart';
import 'western_web.dart';

enum _WesternSourceState { checking, available, unavailable }

class WesternDetailScreen extends ConsumerStatefulWidget {
  const WesternDetailScreen({super.key, required this.work});

  final WesternWork work;

  @override
  ConsumerState<WesternDetailScreen> createState() =>
      _WesternDetailScreenState();
}

class _WesternDetailScreenState extends ConsumerState<WesternDetailScreen> {
  late WesternWork _work;
  List<IdjSourceMatch> _sourceMatches = const [];
  JavWork? _missavMatch;
  Drama? _missavDrama;
  _WesternSourceState _sourceState = _WesternSourceState.checking;
  String _probedSourceSignature = '';
  int _probeGeneration = 0;
  bool _loading = true;
  bool _refreshingDetail = false;
  String? _error;
  bool _needVerify = false;
  bool _needLogin = false;

  @override
  void initState() {
    super.initState();
    _work = widget.work;
    ref.listenManual<IdjSourcesState>(idjSourcesProvider, (prev, next) {
      final before = (prev?.westernEnabled.toList() ?? const <String>[])
        ..sort();
      final after = (next.westernEnabled.toList())..sort();
      if (before.join(',') != after.join(',')) {
        _probeSources(force: true);
      }
    });
    _loading = false;
    Future<void>.microtask(() => _load(silent: true));
  }

  Future<void> _load({bool silent = false, bool forceProbe = false}) async {
    if (mounted) {
      setState(() {
        _refreshingDetail = true;
        if (!silent) _error = null;
        _needVerify = false;
        _needLogin = false;
      });
    }
    unawaited(_probeSources(force: forceProbe));
    if (_work.source == 'dickdrainers' || _work.previewOnly) {
      if (mounted) setState(() => _refreshingDetail = false);
      return;
    }
    try {
      final auth = ref.read(westernAuthProvider);
      final detail = await WesternApiService.fetchDetail(
        _work,
        cookie: auth.cookieHeader,
        userAgent: auth.effectiveUserAgent,
      );
      if (!mounted) return;
      setState(() {
        _work = detail.work;
        _refreshingDetail = false;
        _error = null;
        _needVerify = false;
        _needLogin = false;
      });
      unawaited(_probeSources());
    } on WesternAuthRequiredException catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshingDetail = false;
        _error = e.message;
        _needLogin = true;
        _needVerify = false;
      });
    } on WesternApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshingDetail = false;
        _error = e.message;
        _needVerify =
            e is WesternChallengeException ||
            e.message.contains('拦截') ||
            e.message.contains('验证') ||
            e.message.contains('Cloudflare');
        _needLogin = e.message.contains('登录');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshingDetail = false;
        _error = westernErrorMessage(e, fallback: '原站详情加载失败，请稍后重试');
      });
    }
  }

  bool get _isIrmMissavSource => _work.source == 'irm' || _work.site == 'irm';

  Future<void> _probeSources({bool force = false}) async {
    final title = _work.title.trim();
    if (_isIrmMissavSource) {
      final signature = 'missav|$title';
      if (!force && signature == _probedSourceSignature) return;
      _probedSourceSignature = signature;
      final gen = ++_probeGeneration;
      if (!mounted) return;
      setState(() {
        _sourceMatches = const [];
        _missavMatch = null;
        _missavDrama = null;
        _sourceState = title.isEmpty
            ? _WesternSourceState.unavailable
            : _WesternSourceState.checking;
      });
      if (title.isEmpty) return;
      unawaited(() async {
        try {
          final pluginMatch = await MissavPluginService.find(title);
          if (!mounted || gen != _probeGeneration) return;
          if (pluginMatch != null) {
            setState(() {
              _missavDrama = pluginMatch;
              _missavMatch = null;
              _sourceState = _WesternSourceState.available;
            });
            return;
          }
        } catch (_) {}
        try {
          final match = await JavApiService.findMissavForTitle(title);
          if (!mounted || gen != _probeGeneration) return;
          setState(() {
            _missavDrama = null;
            _missavMatch = match;
            _sourceState = match == null
                ? _WesternSourceState.unavailable
                : _WesternSourceState.available;
          });
        } catch (_) {
          if (!mounted || gen != _probeGeneration) return;
          setState(() {
            _missavDrama = null;
            _missavMatch = null;
            _sourceState = _WesternSourceState.unavailable;
          });
        }
      }());
      return;
    }
    final sources = ref.read(idjSourcesProvider).enabledFor('western');
    final signature = '${sources.map((e) => e.id).join(',')}|$title';
    if (!force && signature == _probedSourceSignature) return;
    _probedSourceSignature = signature;
    final gen = ++_probeGeneration;
    if (!mounted) return;
    setState(() {
      _sourceMatches = const [];
      _missavMatch = null;
      _sourceState = sources.isEmpty || title.isEmpty
          ? _WesternSourceState.unavailable
          : _WesternSourceState.checking;
    });
    if (sources.isEmpty || title.isEmpty) return;
    final cached = IdjSourceResolver.instance.cachedMatches(
      module: 'western',
      sources: sources,
      code: '',
      title: title,
    );
    if (cached != null &&
        cached.isNotEmpty &&
        mounted &&
        gen == _probeGeneration) {
      setState(() {
        _sourceMatches = cached;
        _sourceState = _WesternSourceState.available;
      });
    }
    unawaited(() async {
      try {
        final matches = await IdjSourceResolver.instance.probe(
          module: 'western',
          code: '',
          title: title,
          sources: sources,
          force: force,
          onMatch: (match) {
            if (!mounted || gen != _probeGeneration) return;
            if (_sourceMatches.any(
              (m) => m.source.id == match.source.id && m.itemId == match.itemId,
            )) {
              return;
            }
            setState(() {
              _sourceMatches = [..._sourceMatches, match];
              _sourceState = _WesternSourceState.available;
            });
          },
        );
        if (!mounted || gen != _probeGeneration) return;
        setState(() {
          _sourceMatches = matches;
          _sourceState = matches.isEmpty
              ? _WesternSourceState.unavailable
              : _WesternSourceState.available;
        });
      } catch (_) {}
    }());
  }

  Future<void> _playFromSources() async {
    if (_sourceState == _WesternSourceState.checking) return;
    if (_isIrmMissavSource) {
      if (_missavDrama == null && _missavMatch == null) {
        await _probeSources(force: true);
        if (!mounted) return;
      }
      final title = _work.title.trim();
      unawaited(ref.read(westernHistoryProvider.notifier).add(_work));
      final playedFromPlugin = await playJavViaMissavPlugin(
        context,
        query: title,
        matchedDrama: _missavDrama,
        fallbackTitle: title,
        fallbackCover: _work.cover,
        fallbackDescription: _work.description,
      );
      if (playedFromPlugin || !mounted) return;
      final match = _missavMatch;
      final playableWork =
          match ??
          JavWork(
            id: 'missav:${_work.id}',
            source: 'missav',
            code: '',
            title: title,
            cover: _work.cover,
            description: _work.description,
          );
      await playJavOnMissav(context, ref, playableWork);
      return;
    }
    if (_sourceMatches.isEmpty) {
      await _probeSources(force: true);
      if (!mounted) return;
      if (_sourceMatches.isEmpty) {
        final hasSources = ref
            .read(idjSourcesProvider)
            .enabledFor('western')
            .isNotEmpty;
        showWesternSnack(
          context,
          hasSources ? '已开启的片源中没有找到本片' : '请先在「片源」中开启至少一个片源',
        );
        return;
      }
    }
    final match = await pickIdjSourceMatch(context, _sourceMatches);
    if (match == null || !mounted) return;
    unawaited(ref.read(westernHistoryProvider.notifier).add(_work));
    await playIdjSourceMatch(
      context,
      match,
      fallbackTitle: _work.title.trim().isEmpty
          ? match.title
          : _work.title.trim(),
      fallbackCover: _work.cover,
      fallbackDescription: _work.description,
    );
  }

  Future<void> _login() async {
    final ok = await loginPornhubWithWebView(context, ref);
    if (ok && mounted) await _load();
  }

  Future<void> _verify() async {
    final result = await Navigator.of(context, rootNavigator: true)
        .push<WesternWebResult>(
          MaterialPageRoute(
            builder: (_) => WesternVerifyScreen(
              initialUrl: _work.pageUrl,
              title: _work.source == 'pornhub'
                  ? 'Pornhub 验证'
                  : '${_work.siteName} 验证',
              contentSelector: _work.source == 'pornhub'
                  ? 'li[data-video-vkey], .videoBox, #videoList, video, main'
                  : 'video, iframe, main, article, #content, .video-item, .entry',
            ),
          ),
        );
    if (result == null || !mounted) return;
    try {
      WesternDetailData detail;
      if (_work.source == 'pornhub') {
        final auth = ref.read(westernAuthProvider);
        detail = WesternApiService.parsePornhubDetailHtml(
          result.html,
          result.url,
          _work,
          cookie: auth.cookieHeader,
          userAgent: auth.effectiveUserAgent,
        );
      } else {
        await WesternBridgePool.instance.resetOrigin(_work.pageUrl);
        detail = await WesternApiService.parseAggregatorDetailFromHtml(
          result.html,
          result.url,
          _work,
        );
      }
      if (!mounted) return;
      setState(() {
        _work = detail.work;
        _loading = false;
        _error = null;
        _needVerify = false;
        _needLogin = false;
      });
      showWesternSnack(
        context,
        detail.media != null && detail.media!.variants.isNotEmpty
            ? '已提取播放地址'
            : '已提取详情，但未发现直接视频地址',
      );
    } catch (e) {
      if (mounted) {
        showWesternSnack(
          context,
          '解析失败：${westernErrorMessage(e, fallback: '请稍后重试或换一个来源')}',
        );
      }
    }
  }

  Future<void> _showStreamSheet() async {
    if (_isIrmMissavSource) {
      showWesternSnack(context, '当前 MissAV 片源暂不支持选集下载');
      return;
    }
    if (_sourceMatches.isEmpty) {
      await _probeSources(force: true);
      if (!mounted) return;
    }
    if (_sourceMatches.isEmpty) {
      final hasSources = ref
          .read(idjSourcesProvider)
          .enabledFor('western')
          .isNotEmpty;
      showWesternSnack(
        context,
        hasSources ? '已开启的片源中没有找到本片' : '请先在「片源」中开启至少一个片源',
      );
      return;
    }
    final match = await pickIdjSourceMatch(context, _sourceMatches);
    if (match == null || !mounted) return;
    await showIdjStreamsForMatch(context, match);
  }

  Future<void> _toggleFavorite() async {
    final added = await ref
        .read(westernFavoritesProvider.notifier)
        .toggle(_work);
    if (mounted) showWesternSnack(context, added ? '已加入喜欢' : '已取消喜欢');
  }

  Future<void> _toggleMark() async {
    final added = await ref.read(westernMarksProvider.notifier).toggle(_work);
    if (mounted) showWesternSnack(context, added ? '已标记' : '已取消标记');
  }

  @override
  Widget build(BuildContext context) {
    final safeBlur = SafeModeScope.enabledOf(context);
    final settings = ref.watch(westernSettingsProvider);
    final favorites = ref.watch(westernFavoritesProvider);
    final marks = ref.watch(westernMarksProvider);
    final auth = ref.watch(westernAuthProvider);
    final isFav = favorites.any((w) => w.id == _work.id);
    final isMarked = marks.any((w) => w.id == _work.id);
    final previewOnly = _work.previewOnly || _work.source == 'dickdrainers';
    final headers = westernCoverHeaders(_work, auth.effectiveUserAgent);

    return Scaffold(
      backgroundColor: kWesternBg,
      appBar: AppBar(
        backgroundColor: kWesternBg,
        foregroundColor: kWesternText,
        surfaceTintColor: Colors.transparent,
        title: Text(
          _work.siteName,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _refreshingDetail ? null : () => _load(forceProbe: true),
            icon: _refreshingDetail
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 20),
          ),
          IconButton(
            tooltip: '原网页',
            onPressed: () =>
                openWesternExternalUrl(_work.pageUrl, context: context),
            icon: const Icon(Icons.open_in_new, size: 19),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 780;
                final cover = _buildCover(safeBlur, headers);
                final info = _buildInfo(
                  settings: settings,
                  isFav: isFav,
                  isMarked: isMarked,
                  previewOnly: previewOnly,
                );
                return RefreshIndicator(
                  color: kWesternAccent,
                  backgroundColor: kWesternPanel,
                  onRefresh: () => _load(silent: true, forceProbe: true),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1080),
                          child: wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(width: 380, child: cover),
                                    const SizedBox(width: 20),
                                    Expanded(child: info),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    cover,
                                    const SizedBox(height: 14),
                                    info,
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Future<void> _openCoverPreview(
    Map<String, String> headers,
    bool blurred,
  ) async {
    final url = _work.cover.trim();
    if (url.isEmpty) return;
    await showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: '关闭图片预览',
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, _, _) => _WesternCoverViewer(
        imageUrl: url,
        headers: headers,
        blurred: blurred,
      ),
      transitionBuilder: (ctx, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );
  }

  Widget _buildCover(bool blurred, Map<String, String> headers) {
    final hasCover = _work.cover.trim().isNotEmpty;
    Widget child = !hasCover
        ? Container(
            color: kWesternPanel,
            alignment: Alignment.center,
            child: const Icon(
              Icons.movie_creation_outlined,
              color: kWesternMuted,
              size: 44,
            ),
          )
        : Image.network(
            _work.cover,
            headers: headers,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Container(
              color: kWesternPanel,
              alignment: Alignment.center,
              child: const Icon(
                Icons.broken_image_outlined,
                color: kWesternMuted,
                size: 40,
              ),
            ),
          );
    if (hasCover) {
      if (blurred) {
        child = ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: child,
        );
      }
      child = Stack(
        fit: StackFit.expand,
        children: [
          child,
          Positioned(
            top: 9,
            right: 9,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.52),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white24),
                ),
                child: const Icon(
                  Icons.zoom_in_rounded,
                  size: 18,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      );
    } else if (blurred) {
      child = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: child,
      );
    }
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        // IRMLAB 使用 DMM 竖版包装图（约 295:400），其余站点保持横版 16:9。
        aspectRatio: _work.source == 'irm' ? 295 / 400 : 16 / 9,
        child: ColoredBox(color: kWesternPanel, child: child),
      ),
    );
    if (!hasCover) return cover;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Semantics(
        button: true,
        label: '查看大图',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openCoverPreview(headers, blurred),
          child: cover,
        ),
      ),
    );
  }

  Widget _buildInfo({
    required WesternSettingsState settings,
    required bool isFav,
    required bool isMarked,
    required bool previewOnly,
  }) {
    final meta = <String>[
      if (_work.duration.trim().isNotEmpty) _work.duration.trim(),
      if (_work.date.trim().isNotEmpty) _work.date.trim(),
      if (_work.maker.trim().isNotEmpty) _work.maker.trim(),
      if (_work.score.trim().isNotEmpty) '评分 ${_work.score.trim()}',
    ];
    final checking = _sourceState == _WesternSourceState.checking;
    final missavOnly = _isIrmMissavSource;
    final sourceAvailable =
        _sourceState == _WesternSourceState.available &&
        (missavOnly || _sourceMatches.isNotEmpty);
    final sourceNames = missavOnly
        ? (sourceAvailable ? const ['MissAV'] : const <String>[])
        : _sourceMatches.map((e) => e.source.name).toList(growable: false);
    final sourceLabel = checking
        ? (missavOnly ? '正在 MissAV 识别片源…' : '正在识别片源…')
        : sourceAvailable
        ? (missavOnly
              ? '片源播放 · MissAV'
              : (_sourceMatches.length == 1
                    ? '片源播放 · ${sourceNames.first}'
                    : '片源播放 · ${_sourceMatches.length} 个源'))
        : (missavOnly ? '无可用片源（MissAV 未找到）' : '无可用片源');
    final green = const Color(0xFF3DDC84);
    final red = const Color(0xFFFF5D6C);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: [
            _tag(_work.siteName, kWesternAccent),
            if (previewOnly) _tag('官方导览预览', const Color(0xFFFFC857)),
            _tag(
              '默认清晰度：${westernQualityLabel(settings.defaultQuality)}',
              kWesternMuted,
            ),
          ],
        ),
        const SizedBox(height: 9),
        SelectableText(
          _work.title.trim().isEmpty ? '未命名视频' : _work.title,
          style: const TextStyle(
            color: kWesternText,
            fontSize: 19,
            fontWeight: FontWeight.w800,
            height: 1.32,
          ),
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            meta.join(' · '),
            style: const TextStyle(
              color: kWesternMuted,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 9,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: checking
                    ? Colors.white24
                    : (sourceAvailable ? green : red),
                foregroundColor: sourceAvailable
                    ? const Color(0xFF0D2417)
                    : Colors.white,
                disabledBackgroundColor: Colors.white24,
                disabledForegroundColor: Colors.white70,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 11,
                ),
              ),
              onPressed: checking ? null : _playFromSources,
              icon: checking
                  ? const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      sourceAvailable
                          ? Icons.play_arrow_rounded
                          : Icons.error_outline_rounded,
                      size: 20,
                    ),
              label: Text(
                sourceLabel,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            if (previewOnly)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: kWesternText,
                  side: BorderSide(
                    color: kWesternMuted.withValues(alpha: 0.35),
                  ),
                ),
                onPressed: () =>
                    openWesternExternalUrl(_work.pageUrl, context: context),
                icon: const Icon(Icons.open_in_browser, size: 18),
                label: const Text('打开官方导览'),
              ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: isFav ? const Color(0xFFFF7A94) : kWesternText,
                side: BorderSide(
                  color: isFav
                      ? const Color(0xFFFF7A94).withValues(alpha: 0.6)
                      : kWesternMuted.withValues(alpha: 0.35),
                ),
              ),
              onPressed: _toggleFavorite,
              icon: Icon(
                isFav ? Icons.favorite : Icons.favorite_border,
                size: 18,
              ),
              label: Text(isFav ? '已喜欢' : '喜欢'),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: isMarked
                    ? const Color(0xFFFFC857)
                    : kWesternText,
                side: BorderSide(
                  color: isMarked
                      ? const Color(0xFFFFC857).withValues(alpha: 0.6)
                      : kWesternMuted.withValues(alpha: 0.35),
                ),
              ),
              onPressed: _toggleMark,
              icon: Icon(
                isMarked ? Icons.bookmark : Icons.bookmark_border,
                size: 18,
              ),
              label: Text(isMarked ? '已标记' : '标记'),
            ),
            if (sourceAvailable && !missavOnly)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: kWesternText,
                  side: BorderSide(
                    color: kWesternMuted.withValues(alpha: 0.35),
                  ),
                ),
                onPressed: _showStreamSheet,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('选集下载'),
              ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: kWesternText,
                side: BorderSide(color: kWesternMuted.withValues(alpha: 0.35)),
              ),
              onPressed: () =>
                  openWesternExternalUrl(_work.pageUrl, context: context),
              icon: const Icon(Icons.language, size: 18),
              label: const Text('原网页'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          checking
              ? (missavOnly ? '正在 MissAV 中按标题搜索…' : '正在已开启的片源中按标题搜索…')
              : sourceAvailable
              ? '已识别片源：${sourceNames.join('、')}'
              : (missavOnly ? 'MissAV 中未找到本片，点按播放可重新尝试识别' : '已开启的片源中未找到本片'),
          style: TextStyle(
            fontSize: 11.5,
            color: checking
                ? kWesternMuted
                : (sourceAvailable
                      ? green.withValues(alpha: 0.9)
                      : red.withValues(alpha: 0.85)),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFC857).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: const Color(0xFFFFC857).withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '原站详情未加载：$_error',
                  style: const TextStyle(
                    color: Color(0xFFFFE0A3),
                    fontSize: 12.5,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (_needLogin)
                      WesternPillButton(
                        label: '登录 Pornhub',
                        compact: true,
                        active: true,
                        onTap: _login,
                      ),
                    if (_needVerify || _work.source == 'aggregator')
                      WesternPillButton(
                        label: '打开验证页',
                        compact: true,
                        onTap: _verify,
                      ),
                    WesternPillButton(label: '重试', compact: true, onTap: _load),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_work.description.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            '简介',
            style: TextStyle(
              color: kWesternText,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          SelectableText(
            _work.description,
            style: const TextStyle(
              color: Color(0xFFCBD4E1),
              fontSize: 12.8,
              height: 1.6,
            ),
          ),
        ],
        if (_work.tags.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            '标签',
            style: TextStyle(
              color: kWesternText,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [for (final tag in _work.tags) _tag(tag, kWesternMuted)],
          ),
        ],
        if (_work.actresses.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text(
            '演员',
            style: TextStyle(
              color: kWesternText,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final name in _work.actresses) _tag(name, kWesternAccent),
            ],
          ),
        ],
      ],
    );
  }

  Widget _tag(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color == kWesternMuted ? const Color(0xFFB9C3D3) : color,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _WesternCoverViewer extends StatefulWidget {
  const _WesternCoverViewer({
    required this.imageUrl,
    required this.headers,
    required this.blurred,
  });

  final String imageUrl;
  final Map<String, String> headers;
  final bool blurred;

  @override
  State<_WesternCoverViewer> createState() => _WesternCoverViewerState();
}

class _WesternCoverViewerState extends State<_WesternCoverViewer> {
  final TransformationController _controller = TransformationController();
  Offset _doubleTapPosition = Offset.zero;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    final currentScale = _controller.value.getMaxScaleOnAxis();
    if (currentScale > 1.05) {
      _controller.value = Matrix4.identity();
      return;
    }
    const scale = 2.5;
    final p = _doubleTapPosition;
    _controller.value = Matrix4.identity()
      ..translateByDouble(p.dx, p.dy, 0, 1)
      ..scaleByDouble(scale, scale, scale, 1)
      ..translateByDouble(-p.dx, -p.dy, 0, 1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).pop(),
            onDoubleTapDown: (details) {
              _doubleTapPosition = details.localPosition;
            },
            onDoubleTap: _toggleZoom,
            child: InteractiveViewer(
              transformationController: _controller,
              minScale: 1,
              maxScale: 5,
              clipBehavior: Clip.none,
              child: SizedBox.expand(
                child: Image.network(
                  widget.imageUrl,
                  headers: widget.headers,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                  loadingBuilder: (context, child, progress) {
                    if (progress != null) {
                      return const Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white70,
                        ),
                      );
                    }
                    if (!widget.blurred) return child;
                    return ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: child,
                    );
                  },
                  errorBuilder: (_, _, _) => const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 52,
                        ),
                        SizedBox(height: 10),
                        Text(
                          '图片加载失败',
                          style: TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 8,
            top: 0,
            child: SafeArea(
              child: IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Text(
                          '双指缩放 · 双击放大 · 点击关闭',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

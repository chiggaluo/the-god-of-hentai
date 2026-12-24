import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models.dart';
import '../idj/idj_playback.dart';
import '../idj/idj_source.dart';
import '../idj/idj_source_resolver.dart';
import 'jav_api.dart';
import 'jav_local_snapshot.dart';
import 'jav_models.dart';
import 'jav_playback.dart';
import 'jav_source_search_screen.dart';
import 'jav_store.dart';
import 'jav_web.dart';
import 'jav_widgets.dart';
import 'javdb_source.dart';
import 'missav_plugin_service.dart';
import 'missav_web_bridge.dart';

enum _PlaybackSourceState { checking, available, unavailable }

class JavDetailScreen extends ConsumerStatefulWidget {
  const JavDetailScreen({super.key, required this.work, this.initialPlaylist});

  final JavWork work;
  final JavPlaylistInfo? initialPlaylist;

  @override
  ConsumerState<JavDetailScreen> createState() => _JavDetailScreenState();
}

class _JavDetailScreenState extends ConsumerState<JavDetailScreen> {
  late JavWork _work;
  List<IdjSourceMatch> _sourceMatches = const [];
  _PlaybackSourceState _sourceState = _PlaybackSourceState.checking;
  JavDetailData? _missavDetail;
  Drama? _missavDrama;
  String _probedSourceSignature = '';
  bool _loading = true;
  bool _refreshing = false;
  bool _needJavLibVerify = false;
  bool _needMissAvVerify = false;
  bool _wantBusy = false;
  String? _error;
  int _probeGeneration = 0;

  @override
  void initState() {
    super.initState();
    _work = widget.work;
    ref.listenManual<IdjSourcesState>(idjSourcesProvider, (prev, next) {
      String playableKey(IdjSourcesState? state) {
        if (state == null) return '';
        final ids =
            state
                .enabledFor('jav')
                .where((s) => s.canPlay)
                .map((s) => s.id)
                .toList()
              ..sort();
        return ids.join(',');
      }

      if (playableKey(prev) != playableKey(next)) {
        _probeSources(force: true);
      }
    });
    _loadDetail(initial: true);
  }

  Future<void> _loadDetail({bool initial = false, bool force = false}) async {
    if (mounted) {
      setState(() {
        if (initial) {
          _loading = true;
        } else {
          _refreshing = true;
        }
        _error = null;
        _needJavLibVerify = false;
        _needMissAvVerify = false;
      });
    }
    // 不阻塞详情加载：并行在已启用的片源站点中按番号/标题识别。
    unawaited(_probeSources());
    if (!force) {
      final cached = await JavLocalSnapshotService.readDetail(_work.id);
      if (cached != null) {
        if (!mounted) return;
        setState(() {
          _work = cached;
          _loading = false;
          _refreshing = false;
          _error = null;
        });
        unawaited(_probeSources());
        return;
      }
    }
    try {
      final source = _work.source;
      if (source == 'javdb') {
        final auth = ref.read(javDbAuthProvider);
        JavWork detail;
        try {
          detail = await JavApiService.fetchJavDbDetail(
            _work,
            cookie: auth.cookieHeader,
            userAgent: auth.effectiveUserAgent,
          );
        } catch (_) {
          final fallback = await JavDbReadOnlySource.fetchDetail(_work);
          if (fallback == null) rethrow;
          detail = fallback;
        }
        if (!mounted) return;
        setState(() => _work = detail);
        unawaited(JavLocalSnapshotService.saveDetail(detail));
      } else if (source == 'javlib') {
        final fetched = await JavLibBridge.instance.tryFetch(_work.pageUrl);
        if (!mounted) return;
        if (fetched == null) {
          setState(() => _needJavLibVerify = true);
        } else {
          final detail = JavApiService.parseJavLibDetailWithFallback(
            fetched.html,
            fetched.url,
            _work,
          );
          setState(() => _work = detail);
          unawaited(JavLocalSnapshotService.saveDetail(detail));
        }
      } else if (source == 'missav') {
        final detail = await JavApiService.fetchMissavDetail(_work);
        if (!mounted) return;
        setState(() => _work = detail.work);
        unawaited(JavLocalSnapshotService.saveDetail(detail.work));
      } else {
        // 自定义源的作品：列表页已经给出标题/封面/链接，无需额外详情接口。
      }
    } catch (e) {
      if (mounted) {
        final message = javErrorMessage(e, fallback: '详情加载失败，请检查网络后重试');
        setState(() {
          _error = message;
          _needMissAvVerify =
              _work.source == 'missav' &&
              (message.contains('Cloudflare') || message.contains('拦截'));
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
        unawaited(_probeSources());
      }
    }
  }

  bool get _prefersMissavSource =>
      _work.source == 'javdb' ||
      _work.source == 'javlib' ||
      _work.source == 'missav';

  Future<void> _probeSources({bool force = false}) async {
    final code = _work.displayCode.trim();
    final title = _work.title.trim();
    if (_prefersMissavSource) {
      final signature = 'missav|$code|$title';
      if (!force && signature == _probedSourceSignature) return;
      _probedSourceSignature = signature;
      final gen = ++_probeGeneration;
      if (!mounted) return;
      setState(() {
        _sourceMatches = const [];
        _missavDetail = null;
        _missavDrama = null;
        _sourceState = (code.isEmpty && title.isEmpty)
            ? _PlaybackSourceState.unavailable
            : _PlaybackSourceState.checking;
      });
      if (code.isEmpty && title.isEmpty) return;
      unawaited(() async {
        try {
          final pluginMatch = await MissavPluginService.find(
            code.isNotEmpty ? code : title,
            code: code.isNotEmpty ? code : null,
            fallbackQuery: code.isNotEmpty && title.isNotEmpty ? title : null,
          );
          if (!mounted || gen != _probeGeneration) return;
          if (pluginMatch != null) {
            setState(() {
              _missavDrama = pluginMatch;
              _missavDetail = null;
              _sourceState = _PlaybackSourceState.available;
            });
            return;
          }
        } catch (_) {}
        try {
          JavDetailData? detail;
          try {
            if (code.isNotEmpty) {
              detail = await JavApiService.resolveMissavForCode(code);
            } else {
              detail = await JavApiService.resolveMissavForTitle(title);
            }
          } catch (_) {
            if (code.isNotEmpty && title.isNotEmpty) {
              detail = await JavApiService.resolveMissavForTitle(title);
            } else {
              rethrow;
            }
          }
          if (!mounted || gen != _probeGeneration) return;
          final playable = detail.playlist != null;
          setState(() {
            _missavDrama = null;
            _missavDetail = playable ? detail : null;
            _sourceState = playable
                ? _PlaybackSourceState.available
                : _PlaybackSourceState.unavailable;
          });
        } catch (_) {
          if (!mounted || gen != _probeGeneration) return;
          setState(() {
            _missavDrama = null;
            _missavDetail = null;
            _sourceState = _PlaybackSourceState.unavailable;
          });
        }
      }());
      return;
    }
    final sources = ref
        .read(idjSourcesProvider)
        .enabledFor('jav')
        .where((s) => s.canPlay)
        .toList(growable: false);
    final signature = '${sources.map((e) => e.id).join(',')}|$code|$title';
    if (!force && signature == _probedSourceSignature) return;
    _probedSourceSignature = signature;
    final gen = ++_probeGeneration;
    if (!mounted) return;
    setState(() {
      _sourceMatches = const [];
      _missavDetail = null;
      _sourceState = sources.isEmpty || (code.isEmpty && title.isEmpty)
          ? _PlaybackSourceState.unavailable
          : _PlaybackSourceState.checking;
    });
    if (sources.isEmpty || (code.isEmpty && title.isEmpty)) return;
    final cached = IdjSourceResolver.instance.cachedMatches(
      module: 'jav',
      sources: sources,
      code: code,
      title: title,
    );
    if (cached != null &&
        cached.isNotEmpty &&
        mounted &&
        gen == _probeGeneration) {
      setState(() {
        _sourceMatches = cached;
        _sourceState = _PlaybackSourceState.available;
      });
    }
    unawaited(() async {
      try {
        final matches = await IdjSourceResolver.instance.probe(
          module: 'jav',
          code: code,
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
              _sourceState = _PlaybackSourceState.available;
            });
          },
        );
        if (!mounted || gen != _probeGeneration) return;
        setState(() {
          _sourceMatches = matches;
          _sourceState = matches.isEmpty
              ? _PlaybackSourceState.unavailable
              : _PlaybackSourceState.available;
        });
      } catch (_) {}
    }());
  }

  Future<void> _verifyJavLib() async {
    final result = await Navigator.of(context, rootNavigator: true)
        .push<JavLibWebResult>(
          MaterialPageRoute(
            builder: (_) => JavLibVerifyScreen(initialUrl: _work.pageUrl),
          ),
        );
    if (result == null || !mounted) return;
    final detail = JavApiService.parseJavLibDetailWithFallback(
      result.html,
      result.url,
      _work,
    );
    setState(() {
      _work = detail;
      _needJavLibVerify = false;
      _error = null;
    });
    unawaited(JavLocalSnapshotService.saveDetail(detail));
    await JavLibBridge.instance.reset();
  }

  Future<void> _verifyMissAv() async {
    final initialUrl = _work.pageUrl.trim().isNotEmpty
        ? _work.pageUrl
        : 'https://missav123.com/dm247/cn/new';
    final result = await Navigator.of(context, rootNavigator: true)
        .push<MissAvWebResult>(
          MaterialPageRoute(
            builder: (_) => MissAvVerifyScreen(initialUrl: initialUrl),
          ),
        );
    if (result == null || !mounted) return;
    await MissAvBridge.instance.reset();
    JavDetailData? parsed;
    try {
      parsed = JavApiService.parseMissavDetailHtml(
        result.html,
        result.url,
        _work,
      );
    } catch (_) {}
    if (!mounted) return;
    if (parsed != null) {
      JavApiService.cacheMissavDetail(parsed);
      setState(() {
        _needMissAvVerify = false;
        _error = null;
        if (_work.source == 'missav') _work = parsed!.work;
      });
      unawaited(JavLocalSnapshotService.saveDetail(parsed.work));
      unawaited(_probeSources(force: true));
      return;
    }
    setState(() {
      _needMissAvVerify = false;
      _error = null;
    });
    await _loadDetail(force: true);
  }

  Future<void> _toggleFavorite() async {
    final added = await ref.read(javFavoritesProvider.notifier).toggle(_work);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(added ? '已加入本地收藏（离线）' : '已取消本地收藏')));
  }

  Future<void> _toggleMark() async {
    final added = await ref.read(javMarksProvider.notifier).toggle(_work);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(added ? '已添加本地标记（离线）' : '已取消本地标记')));
  }

  Future<void> _toggleWantWatch() async {
    if (_wantBusy) return;
    setState(() => _wantBusy = true);
    try {
      final next = await ref.read(javLocalWantProvider.notifier).toggle(_work);
      if (!mounted) return;
      final count = int.tryParse(_work.wantCount) ?? 0;
      final newCount = next
          ? (count + 1).toString()
          : (count > 0 ? (count - 1).toString() : '0');
      setState(() {
        _work = _work.copyWith(wantWatched: next, wantCount: newCount);
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(next ? '已加入「我想看的」（离线本地）' : '已取消想看')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(javErrorMessage(e, fallback: '保存想看失败，请稍后重试'))),
        );
      }
    } finally {
      if (mounted) setState(() => _wantBusy = false);
    }
  }

  Future<void> _openDownloadSheet() async {
    if (_prefersMissavSource) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('当前 MissAV 片源暂不支持选集下载')));
      return;
    }
    if (_sourceMatches.isEmpty) {
      await _probeSources(force: true);
      if (!mounted) return;
    }
    if (_sourceMatches.isEmpty) {
      final hasSources = ref
          .read(idjSourcesProvider)
          .enabledFor('jav')
          .where((s) => s.canPlay)
          .isNotEmpty;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(hasSources ? '已开启的片源中没有找到这部作品' : '请先在「片源」中开启至少一个可播放片源'),
        ),
      );
      return;
    }
    final match = await pickIdjSourceMatch(context, _sourceMatches);
    if (match == null || !mounted) return;
    await showIdjStreamsForMatch(context, match);
  }

  Future<void> _playFromSources() async {
    if (_sourceState == _PlaybackSourceState.checking) return;
    if (_prefersMissavSource) {
      final code = _work.displayCode.trim();
      final title = _work.title.trim();
      final displayTitle = title.isEmpty
          ? _work.displayCode
          : '${_work.displayCode}  $title';
      unawaited(ref.read(javHistoryProvider.notifier).add(_work));
      final playedFromPlugin = await playJavViaMissavPlugin(
        context,
        query: code.isNotEmpty ? code : title,
        matchedDrama: _missavDrama,
        code: code.isNotEmpty ? code : null,
        fallbackQuery: code.isNotEmpty && title.isNotEmpty ? title : null,
        fallbackTitle: displayTitle,
        fallbackCover: _work.cover,
        fallbackDescription: _work.description,
      );
      if (playedFromPlugin || !mounted) return;
      final detail = _missavDetail;
      if (detail != null && detail.playlist != null) {
        await playResolvedJavDetail(context, ref, detail);
      } else {
        await playJavOnMissav(context, ref, _work);
      }
      return;
    }
    if (_sourceMatches.isEmpty) {
      await _probeSources(force: true);
      if (!mounted) return;
      if (_sourceMatches.isEmpty) {
        final hasSources = ref
            .read(idjSourcesProvider)
            .enabledFor('jav')
            .where((s) => s.canPlay)
            .isNotEmpty;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              hasSources ? '已开启的片源中仍然没有找到本片' : '请先在「片源」中开启至少一个可播放片源',
            ),
          ),
        );
        return;
      }
    }
    final match = await pickIdjSourceMatch(context, _sourceMatches);
    if (match == null || !mounted) return;
    unawaited(ref.read(javHistoryProvider.notifier).add(_work));
    final displayTitle = _work.title.trim().isEmpty
        ? _work.displayCode
        : '${_work.displayCode}  ${_work.title}';
    await playIdjSourceMatch(
      context,
      match,
      fallbackTitle: displayTitle,
      fallbackCover: _work.cover,
      fallbackDescription: _work.description,
    );
  }

  void _searchInSource(String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    var sourceName = javSourceLabel(_work.source);
    if (_work.source.startsWith('custom')) {
      for (final s in ref.read(javCustomSourcesProvider)) {
        if (s.id == _work.source && s.name.trim().isNotEmpty) {
          sourceName = s.name;
          break;
        }
      }
    }
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => JavSourceSearchScreen(
          source: _work.source,
          initialQuery: q,
          sourceName: sourceName,
        ),
      ),
    );
  }

  void _openStills(int index) {
    final stills = _work.stills;
    if (stills.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (ctx) {
        var i = index.clamp(0, stills.length - 1);
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return GestureDetector(
              onTap: () => Navigator.of(ctx).pop(),
              child: Scaffold(
                backgroundColor: Colors.black,
                body: Stack(
                  children: [
                    Center(
                      child: InteractiveViewer(
                        child: CachedNetworkImage(
                          imageUrl: stills[i],
                          httpHeaders: javCoverHeaders(_work),
                          fit: BoxFit.contain,
                          errorWidget: (_, _, _) => const Icon(
                            Icons.broken_image_outlined,
                            color: Colors.white30,
                            size: 60,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      top: 48,
                      child: IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (stills.length > 1) ...[
                      Positioned(
                        left: 8,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: IconButton(
                            onPressed: i <= 0
                                ? null
                                : () => setLocal(() => i--),
                            icon: const Icon(
                              Icons.chevron_left_rounded,
                              size: 36,
                            ),
                            color: Colors.white70,
                          ),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: IconButton(
                            onPressed: i >= stills.length - 1
                                ? null
                                : () => setLocal(() => i++),
                            icon: const Icon(
                              Icons.chevron_right_rounded,
                              size: 36,
                            ),
                            color: Colors.white70,
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 24,
                        left: 0,
                        right: 0,
                        child: Text(
                          '${i + 1} / ${stills.length}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(javFavoritesProvider);
    final marks = ref.watch(javMarksProvider);
    final localWant = ref.watch(javLocalWantProvider);
    final settings = ref.watch(javSettingsProvider);
    final isFavorite = favorites.any((e) => e.id == _work.id);
    final isMarked = marks.any((e) => e.id == _work.id);
    final isWant = _work.wantWatched || localWant.any((e) => e.id == _work.id);
    final sourceColor = javSourceColor(_work.source);
    var sourceName = javSourceLabel(_work.source);
    if (_work.source.startsWith('custom')) {
      for (final s in ref.watch(javCustomSourcesProvider)) {
        if (s.id == _work.source) sourceName = s.name;
      }
    }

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
                color: sourceColor.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                sourceName,
                style: const TextStyle(
                  color: Color(0xFF14151B),
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      _work.displayCode.isEmpty ? '详情' : _work.displayCode,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (_work.hasMagnet) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2E9E5B),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        '有磁链',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '在外部浏览器打开',
            onPressed: _work.pageUrl.trim().isEmpty
                ? null
                : () => openJavExternalUrl(_work.pageUrl),
            icon: const Icon(Icons.open_in_browser_rounded),
          ),
          IconButton(
            tooltip: '刷新详情',
            onPressed: _refreshing ? null : () => _loadDetail(force: true),
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _loadDetail(force: true),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 40),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 60),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else ...[
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 720;
                        final cover = _DetailCover(
                          work: _work,
                          blur: settings.coverBlur,
                        );
                        final info = _DetailInfo(
                          work: _work,
                          sourceName: sourceName,
                          error: _error,
                          needJavLibVerify: _needJavLibVerify,
                          needMissAvVerify: _needMissAvVerify,
                          sourceColor: sourceColor,
                          onVerify: _needMissAvVerify
                              ? _verifyMissAv
                              : _verifyJavLib,
                          onRetry: () => _loadDetail(force: true),
                          onSearch: _searchInSource,
                        );
                        if (wide) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(width: 260, child: cover),
                              const SizedBox(width: 22),
                              Expanded(child: info),
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 300,
                                ),
                                child: cover,
                              ),
                            ),
                            const SizedBox(height: 18),
                            info,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    _DetailActions(
                      work: _work,
                      sourceState: _sourceState,
                      sourceMatches: _sourceMatches,
                      isFavorite: isFavorite,
                      isMarked: isMarked,
                      isWant: isWant,
                      wantBusy: _wantBusy,
                      onSourcePlay: _playFromSources,
                      onDownload: _openDownloadSheet,
                      onFavorite: _toggleFavorite,
                      onMark: _toggleMark,
                      onWantWatch: _toggleWantWatch,
                      onStoredList: () =>
                          showJavStoredListSheet(context, ref, _work),
                    ),
                    if (_work.trailerUrl.trim().isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _TrailerCard(work: _work),
                    ],
                    if (_work.stills.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      _SectionTitle(
                        title: '剧照（${_work.stills.length}）',
                        icon: Icons.photo_library_rounded,
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 128,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _work.stills.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (context, index) {
                            final url = _work.stills[index];
                            return GestureDetector(
                              onTap: () => _openStills(index),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: CachedNetworkImage(
                                  imageUrl: url,
                                  httpHeaders: javCoverHeaders(_work),
                                  width: 170,
                                  height: 128,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, _, _) => Container(
                                    width: 170,
                                    height: 128,
                                    color: Colors.white10,
                                    child: const Icon(
                                      Icons.broken_image_outlined,
                                      color: Colors.white30,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (_work.magnets.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      _SectionTitle(
                        title: '磁力链接（${_work.magnets.length}）',
                        icon: Icons.link_rounded,
                      ),
                      const SizedBox(height: 10),
                      _MagnetSection(magnets: _work.magnets),
                    ],
                    const SizedBox(height: 20),
                    _SectionTitle(
                      title: '评论（${_work.reviews.length}）',
                      icon: Icons.comment_rounded,
                    ),
                    const SizedBox(height: 10),
                    if (_work.reviews.isEmpty)
                      Text(
                        _work.source == 'javdb'
                            ? '暂无评论；登录 JavDB 后会自动加载最新评论。'
                            : '该来源暂无可展示的评论。',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.45),
                        ),
                      )
                    else
                      _ReviewSection(reviews: _work.reviews),
                    if (_work.source == 'missav' && _needMissAvVerify) ...[
                      const SizedBox(height: 14),
                      Text(
                        'MissAV 需要在内置浏览器通过一次 Cloudflare 验证。',
                        style: const TextStyle(
                          color: Color(0xFFFFC46B),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailCover extends StatelessWidget {
  const _DetailCover({required this.work, required this.blur});

  final JavWork work;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 0.70,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Colors.white.withValues(alpha: 0.06),
              child: work.cover.trim().isEmpty
                  ? const Center(
                      child: Icon(
                        Icons.movie_creation_outlined,
                        size: 46,
                        color: Colors.white24,
                      ),
                    )
                  : ImageFiltered(
                      enabled: blur,
                      imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: CachedNetworkImage(
                        imageUrl: work.cover,
                        httpHeaders: javCoverHeaders(work),
                        fit: BoxFit.contain,
                        placeholder: (_, _) => const Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        errorWidget: (_, _, _) => const Center(
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: Colors.white30,
                            size: 42,
                          ),
                        ),
                      ),
                    ),
            ),
            if (blur)
              const Center(
                child: Icon(
                  Icons.visibility_off_rounded,
                  color: Colors.white70,
                  size: 38,
                ),
              ),
            if (work.duration.trim().isNotEmpty)
              Positioned(
                right: 10,
                bottom: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    work.duration.trim(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DetailInfo extends StatelessWidget {
  const _DetailInfo({
    required this.work,
    required this.sourceName,
    required this.error,
    required this.needJavLibVerify,
    required this.needMissAvVerify,
    required this.sourceColor,
    required this.onVerify,
    required this.onRetry,
    required this.onSearch,
  });

  final JavWork work;
  final String sourceName;
  final String? error;
  final bool needJavLibVerify;
  final bool needMissAvVerify;
  final Color sourceColor;
  final VoidCallback onVerify;
  final VoidCallback onRetry;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '资讯来源：$sourceName',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: sourceColor,
              ),
            ),
            if (work.displayCode.isNotEmpty)
              _ClickableChip(
                label: work.displayCode,
                icon: Icons.tag_rounded,
                color: sourceColor,
                onTap: () => onSearch(work.codePrefix),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          work.title.trim().isEmpty ? '（无标题）' : work.title.trim(),
          style: const TextStyle(
            fontSize: 19,
            height: 1.35,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (work.date.trim().isNotEmpty)
              _MetaChip(label: '发行日期', value: work.date.trim()),
            if (work.duration.trim().isNotEmpty)
              _MetaChip(label: '时长', value: work.duration.trim()),
            if (work.score.trim().isNotEmpty)
              _MetaChip(
                label: '大家评分',
                value: work.ratingCount.trim().isEmpty
                    ? work.score.trim()
                    : '${work.score.trim()}（${work.ratingCount.trim()}人）',
              ),
            if (work.wantCount.trim().isNotEmpty)
              _MetaChip(label: '想看', value: '${work.wantCount.trim()} 人'),
            if (work.watchedCount.trim().isNotEmpty)
              _MetaChip(label: '看过', value: '${work.watchedCount.trim()} 人'),
          ],
        ),
        if (work.maker.trim().isNotEmpty ||
            work.series.trim().isNotEmpty ||
            work.director.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (work.director.trim().isNotEmpty)
                _ClickableChip(
                  label: '导演：${work.director.trim()}',
                  icon: Icons.movie_filter_rounded,
                  color: const Color(0xFFC9B6FF),
                  onTap: () => onSearch(work.director.trim()),
                ),
              if (work.maker.trim().isNotEmpty)
                _ClickableChip(
                  label: '片商：${work.maker.trim()}',
                  icon: Icons.business_rounded,
                  color: const Color(0xFFFFB454),
                  onTap: () => onSearch(work.maker.trim()),
                ),
              if (work.series.trim().isNotEmpty)
                _ClickableChip(
                  label: '系列：${work.series.trim()}',
                  icon: Icons.collections_bookmark_rounded,
                  color: const Color(0xFF7CC4FF),
                  onTap: () => onSearch(work.series.trim()),
                ),
            ],
          ),
        ],
        if (work.actresses.isNotEmpty) ...[
          const SizedBox(height: 12),
          _InfoLine(
            label: '演员',
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final a in work.actresses)
                  _ClickableChip(
                    label: a,
                    icon: Icons.person_rounded,
                    color: const Color(0xFF9EC5FF),
                    onTap: () => onSearch(a),
                  ),
              ],
            ),
          ),
        ],
        if (work.tags.isNotEmpty) ...[
          const SizedBox(height: 10),
          _InfoLine(
            label: '标签',
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in work.tags)
                  _ClickableChip(
                    label: tag,
                    color: const Color(0xFFFFC78A),
                    onTap: () => onSearch(tag),
                  ),
              ],
            ),
          ),
        ],
        if (work.description.trim().isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            '简介',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            work.description.trim(),
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: Colors.white.withValues(alpha: 0.82),
            ),
          ),
        ],
        if (needJavLibVerify || needMissAvVerify) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFC46B).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFFFC46B).withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.verified_user_outlined,
                  color: Color(0xFFFFC46B),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    needMissAvVerify
                        ? 'MissAV 需要在内置浏览器中通过一次 Cloudflare 验证，之后详情与播放会自动解析。'
                        : 'JavLib 需要在内置浏览器中通过一次 Cloudflare 验证，之后详情会自动提取。',
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: Colors.white70,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: onVerify,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('去验证'),
                ),
              ],
            ),
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFC46B).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: Color(0xFFFFC46B),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    error!,
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
                TextButton(onPressed: onRetry, child: const Text('重试')),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 38,
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: Text(
        '$label · $value',
        style: TextStyle(
          fontSize: 11.5,
          color: Colors.white.withValues(alpha: 0.78),
        ),
      ),
    );
  }
}

class _ClickableChip extends StatelessWidget {
  const _ClickableChip({
    required this.label,
    required this.color,
    required this.onTap,
    this.icon,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: color.withValues(alpha: 0.28),
              width: 0.7,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12, color: color.withValues(alpha: 0.9)),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color.withValues(alpha: 0.95),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailActions extends StatelessWidget {
  const _DetailActions({
    required this.work,
    required this.sourceState,
    required this.sourceMatches,
    required this.isFavorite,
    required this.isMarked,
    required this.isWant,
    required this.wantBusy,
    required this.onSourcePlay,
    required this.onDownload,
    required this.onFavorite,
    required this.onMark,
    required this.onWantWatch,
    required this.onStoredList,
  });

  final JavWork work;
  final _PlaybackSourceState sourceState;
  final List<IdjSourceMatch> sourceMatches;
  final bool isFavorite;
  final bool isMarked;
  final bool isWant;
  final bool wantBusy;
  final VoidCallback onSourcePlay;
  final VoidCallback onDownload;
  final VoidCallback onFavorite;
  final VoidCallback onMark;
  final VoidCallback onWantWatch;
  final VoidCallback onStoredList;

  @override
  Widget build(BuildContext context) {
    final isJavDb = work.source == 'javdb';
    final missavOnly =
        work.source == 'javdb' ||
        work.source == 'javlib' ||
        work.source == 'missav';
    final green = const Color(0xFF3DDC84);
    final red = const Color(0xFFFF5D6C);
    final checking = sourceState == _PlaybackSourceState.checking;
    final available =
        sourceState == _PlaybackSourceState.available &&
        (sourceMatches.isNotEmpty || missavOnly);
    final sourceBtnColor = checking
        ? Colors.white24
        : (available ? green : red);
    final sourceNames = missavOnly
        ? (available ? const ['MissAV'] : const <String>[])
        : sourceMatches.map((e) => e.source.name).toList(growable: false);
    final sourceLabel = checking
        ? (missavOnly ? '正在 MissAV 识别片源…' : '正在识别片源…')
        : available
        ? (missavOnly
              ? '片源播放 · MissAV'
              : (sourceMatches.length == 1
                    ? '片源播放 · ${sourceNames.first}'
                    : '片源播放 · ${sourceMatches.length} 个源'))
        : '无可用片源';
    final buttons = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: checking ? null : onSourcePlay,
          style: FilledButton.styleFrom(
            backgroundColor: sourceBtnColor,
            foregroundColor: available ? const Color(0xFF0D2417) : Colors.white,
            disabledBackgroundColor: sourceBtnColor,
            disabledForegroundColor: Colors.white70,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w900,
            ),
          ),
          icon: checking
              ? const SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  available
                      ? Icons.play_arrow_rounded
                      : Icons.error_outline_rounded,
                  size: 21,
                ),
          label: Text(sourceLabel),
        ),
        if (available && !missavOnly)
          OutlinedButton.icon(
            onPressed: onDownload,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
            icon: const Icon(Icons.download_rounded, size: 19),
            label: const Text('选集下载'),
          ),
        if (isJavDb)
          OutlinedButton.icon(
            onPressed: wantBusy ? null : onWantWatch,
            style: OutlinedButton.styleFrom(
              foregroundColor: isWant
                  ? const Color(0xFFFFB454)
                  : Colors.white70,
              side: BorderSide(
                color: isWant
                    ? const Color(0xFFFFB454).withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.16),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            ),
            icon: wantBusy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    isWant
                        ? Icons.visibility_rounded
                        : Icons.visibility_outlined,
                    size: 18,
                  ),
            label: Text(isWant ? '已想看（本地）' : '想看'),
          ),
        OutlinedButton.icon(
          onPressed: onFavorite,
          style: OutlinedButton.styleFrom(
            foregroundColor: isFavorite
                ? const Color(0xFFFF7B98)
                : Colors.white70,
            side: BorderSide(
              color: isFavorite
                  ? const Color(0xFFFF7B98).withValues(alpha: 0.7)
                  : Colors.white.withValues(alpha: 0.16),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
          icon: Icon(
            isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            size: 18,
          ),
          label: Text(isFavorite ? '已本地收藏' : '本地收藏'),
        ),
        OutlinedButton.icon(
          onPressed: onMark,
          style: OutlinedButton.styleFrom(
            foregroundColor: isMarked
                ? const Color(0xFFFFD166)
                : Colors.white70,
            side: BorderSide(
              color: isMarked
                  ? const Color(0xFFFFD166).withValues(alpha: 0.7)
                  : Colors.white.withValues(alpha: 0.16),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
          icon: Icon(
            isMarked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            size: 18,
          ),
          label: Text(isMarked ? '已标记' : '标记'),
        ),
        OutlinedButton.icon(
          onPressed: onStoredList,
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFFFB454),
            side: BorderSide(
              color: const Color(0xFFFFB454).withValues(alpha: 0.55),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
          icon: const Icon(Icons.playlist_add_rounded, size: 19),
          label: const Text('存入清单'),
        ),
        if (work.pageUrl.trim().isNotEmpty)
          OutlinedButton.icon(
            onPressed: () => openJavExternalUrl(work.pageUrl),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white70,
              side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            ),
            icon: const Icon(Icons.open_in_browser_rounded, size: 17),
            label: const Text('原网页'),
          ),
      ],
    );
    final hint = checking
        ? (missavOnly ? '正在 MissAV 中识别本片…' : '正在已开启的片源中按番号或标题搜索…')
        : available
        ? (missavOnly ? '已识别片源：MissAV' : '已识别片源：${sourceNames.join('、')}')
        : (missavOnly ? 'MissAV 中未找到本片' : '已开启的片源中未找到本片');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        buttons,
        const SizedBox(height: 8),
        Text(
          hint,
          style: TextStyle(
            fontSize: 11.5,
            color: checking
                ? Colors.white54
                : (available
                      ? green.withValues(alpha: 0.9)
                      : red.withValues(alpha: 0.85)),
          ),
        ),
      ],
    );
  }
}

class _TrailerCard extends StatelessWidget {
  const _TrailerCard({required this.work});

  final JavWork work;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.movie_creation_rounded,
            color: Color(0xFFFFB454),
            size: 20,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              '预告片',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: () =>
                openJavExternalUrl(work.trailerUrl, context: context),
            icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
            label: const Text('播放预告片'),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.icon});

  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 17, color: Colors.white70),
        const SizedBox(width: 7),
        Text(
          title,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
      ],
    );
  }
}

class _MagnetSection extends StatelessWidget {
  const _MagnetSection({required this.magnets});

  final List<JavMagnet> magnets;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final m in magnets.take(20))
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.link_rounded,
                  size: 16,
                  color: Color(0xFF9EC5FF),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                        ),
                      ),
                      if (m.size.isNotEmpty || m.date.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          [
                            m.size,
                            m.date,
                          ].where((e) => e.isNotEmpty).join(' · '),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.45),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '复制磁力链接',
                  icon: const Icon(
                    Icons.copy_rounded,
                    size: 17,
                    color: Colors.white70,
                  ),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: m.url));
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(
                        context,
                      )?.showSnackBar(const SnackBar(content: Text('已复制磁力链接')));
                    }
                  },
                ),
                IconButton(
                  tooltip: '外部打开磁力链接',
                  icon: const Icon(
                    Icons.open_in_new_rounded,
                    size: 17,
                    color: Colors.white70,
                  ),
                  onPressed: () => openJavExternalUrl(m.url, context: context),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ReviewSection extends StatelessWidget {
  const _ReviewSection({required this.reviews});

  final List<JavReview> reviews;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final r in reviews.take(12))
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        r.author.isEmpty ? '匿名用户' : r.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (r.score.isNotEmpty)
                      Text(
                        '${r.score} 分',
                        style: const TextStyle(
                          color: Color(0xFFFFB454),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    if (r.date.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        r.date,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.4),
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  r.content,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 12.5,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({required this.label, required this.url});

  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 74,
            padding: const EdgeInsets.symmetric(vertical: 5),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: javAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: javAccent,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                color: Colors.white.withValues(alpha: 0.52),
              ),
            ),
          ),
          IconButton(
            tooltip: '复制地址',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(
                  context,
                )?.showSnackBar(SnackBar(content: Text('已复制 $label 下载地址')));
              }
            },
            icon: const Icon(
              Icons.copy_rounded,
              size: 17,
              color: Colors.white70,
            ),
          ),
          IconButton(
            tooltip: '外部浏览器打开',
            onPressed: () => openJavExternalUrl(url, context: context),
            icon: const Icon(
              Icons.open_in_new_rounded,
              size: 17,
              color: Colors.white70,
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/dlsite_work.dart';
import '../models/jasmr_work.dart';
import '../providers/audio_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/content_favorites_provider.dart';
import '../providers/dlsite_provider.dart';
import '../providers/dlsite_source_search_provider.dart';
import '../providers/jasmr_providers.dart';
import '../providers/playlists_provider.dart';
import '../services/asmr_one_favorite_service.dart';
import '../services/jasmr_api_service.dart';
import '../services/jasmr_session.dart';
import '../services/live_caption_service.dart';
import 'dlsite_detail_screen.dart';
import 'jasmr_verify_screen.dart';
import '../../../ui/player/builtin_video_player.dart';
import '../utils/chapter_time.dart';
import '../utils/local_file_url.dart';
import '../utils/rj_code_utils.dart';
import '../utils/snackbar_util.dart';
import '../utils/video_url_utils.dart';
import '../widgets/add_local_to_playlist_dialog.dart';
import '../widgets/dlsite_image_gallery.dart';
import '../widgets/entity_favorite_sheet.dart';
import '../widgets/jasmr_bookmark_manager.dart';
import '../widgets/translatable_description_section.dart';
import '../widgets/user_star_rating.dart';
import '../widgets/review_progress_dialog.dart';
import '../widgets/work_detail/work_detail_responsive_layout.dart';
import '../widgets/work_detail/work_selection_status_panel.dart';
import '../../l10n/app_localizations.dart';
import 'audio_player_screen.dart';

/// Japanese ASMR 作品详情页：支持整轨播放、时间戳章节、本地收藏/评分/分类。
class JasmrWorkDetailScreen extends ConsumerStatefulWidget {
  final String workId;
  final JasmrWork? initialWork;

  /// 进入页面后自动开始播放（用于歌单随机播放等场景）。
  final bool autoplayOnOpen;

  const JasmrWorkDetailScreen({
    super.key,
    required this.workId,
    this.initialWork,
    this.autoplayOnOpen = false,
  });

  @override
  ConsumerState<JasmrWorkDetailScreen> createState() =>
      _JasmrWorkDetailScreenState();
}

class _JasmrWorkDetailScreenState extends ConsumerState<JasmrWorkDetailScreen> {
  bool _isOpeningPlayer = false;
  bool _isTransferringToAsmr = false;

  Future<void> _handleAsmrOneTransfer(
    AsyncValue<DlsiteSourceSearchResult> async,
    String rjCode,
  ) async {
    if (_isTransferringToAsmr || rjCode.isEmpty) return;
    final result = async.valueOrNull;
    if (result == null) {
      if (async.hasError) {
        SnackBarUtil.showError(
          context,
          async.error?.toString() ?? 'ASMR.one 检测失败',
        );
      }
      return;
    }
    if (result.error != null && result.error!.isNotEmpty) {
      SnackBarUtil.showWarning(context, result.error!);
      return;
    }
    if (!result.found || result.asmrWorks.isEmpty) {
      SnackBarUtil.showWarning(context, 'ASMR.one 没有找到 $rjCode');
      return;
    }
    final auth = ref.read(authProvider);
    if ((auth.host ?? '').trim().isEmpty || (auth.token ?? '').trim().isEmpty) {
      SnackBarUtil.showError(context, '尚未登录 ASMR.one，无法转存收藏');
      return;
    }
    setState(() => _isTransferringToAsmr = true);
    try {
      final api = ref.read(kikoeruApiServiceProvider);
      final res = await addAsmrOneWorkToFavorites(api, result.asmrWorks.first);
      if (!mounted) return;
      ref.read(playlistsProvider.notifier).refresh();
      SnackBarUtil.showSuccess(context, res.message);
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(context, '转存到 ASMR.one 失败：$e');
      }
    } finally {
      if (mounted) {
        setState(() => _isTransferringToAsmr = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initialWork;
    if (initial != null) {
      // 从歌单/标记列表直接打开时，入口带来的作品数据（可能含音频地址和章节）
      // 先填补本地缓存，避免缓存缺失或被列表摘要冲掉后无法播放/报 Bad state。
      ref
          .read(jasmrDatabaseProvider)
          .upsertWork(initial)
          .catchError((Object _) {});
    }
    if (widget.autoplayOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoPlay());
    }
  }

  Future<void> _autoPlay() async {
    if (!mounted) return;
    try {
      var work = widget.initialWork;
      if (work == null || work.audioUrl == null || work.audioUrl!.isEmpty) {
        work = await ref.read(jasmrDetailProvider(widget.workId).future);
      }
      if (!mounted) return;
      final resolved = work;
      if (resolved == null ||
          resolved.audioUrl == null ||
          resolved.audioUrl!.isEmpty) {
        return;
      }
      // 随机播放从作品开头开始，不沿用上次听到的位置。
      await _play(resolved, null);
    } catch (_) {
      // 详情加载失败由页面本身展示错误，这里不重复提示。
    }
  }

  Future<void> _play(
    JasmrWork work,
    JasmrUserState? state, {
    int? startMs,
  }) async {
    if (_isOpeningPlayer) return;
    setState(() => _isOpeningPlayer = true);

    try {
      var playable = work;
      final fallback = widget.initialWork;
      if ((playable.audioUrl == null || playable.audioUrl!.isEmpty) &&
          fallback != null &&
          fallback.audioUrl != null &&
          fallback.audioUrl!.isNotEmpty) {
        playable = playable.copyWith(audioUrl: fallback.audioUrl);
      }
      if (playable.audioUrl == null || playable.audioUrl!.isEmpty) {
        // 如果详情页正在后台加载，直接复用同一次请求，避免重复等待。
        if (!ref.read(jasmrDetailProvider(widget.workId)).isLoading) {
          ref.invalidate(jasmrDetailProvider(widget.workId));
        }
        final refreshed = await ref.read(
          jasmrDetailProvider(widget.workId).future,
        );
        playable = refreshed;
        if (playable.audioUrl == null || playable.audioUrl!.isEmpty) {
          if (mounted) {
            SnackBarUtil.showError(
              context,
              S.of(context).jasmrAudioUnavailable,
            );
          }
          return;
        }
      }

      // MP3/WAV/FLAC 等纯音频文件始终走音频播放器；MP4 等视频或没有
      // 扩展名的媒体再按上游标记交给内置视频播放器。
      final mediaSource = playable.audioUrl!;
      final useVideoPlayer = VideoUrlUtils.shouldUseVideoPlayer(
        mediaSource,
        fallbackIsVideo: playable.isVideo,
      );
      if (useVideoPlayer) {
        try {
          await ref.read(jasmrDatabaseProvider).recordPlayStart(playable.id);
        } catch (_) {
          // 本地记录失败不阻塞播放。
        }
        ref.read(jasmrLocalRevisionProvider.notifier).state++;
        if (!mounted) return;
        final localPath = LocalFileUrl.pathFromUrl(mediaSource);
        await BuiltinVideoPlayer.open(
          context,
          BuiltinVideoRequest(
            title: playable.title,
            episodeTitle: playable.displayId,
            description: playable.synopsis ?? '',
            cover: playable.coverUrl ?? '',
            source: localPath ?? mediaSource,
            local: localPath != null,
            headers: localPath == null
                ? JasmrApiService.mediaHeaders
                : const {},
          ),
        );
        return;
      }

      final track = buildJasmrAudioTrack(playable);
      try {
        await ref.read(jasmrDatabaseProvider).recordPlayStart(playable.id);
      } catch (_) {
        // 本地记录失败不阻塞播放。
      }
      ref.read(jasmrLocalRevisionProvider.notifier).state++;

      final controller = ref.read(audioPlayerControllerProvider.notifier);
      await controller.playTracks(
        [track],
        hasSubtitle: LiveCaptionService.hasBuiltInSubtitle(
          title: playable.title,
        ),
      );
      final targetMs = startMs ?? (state?.positionMs ?? 0);
      if (targetMs > 0) {
        await controller.seek(Duration(milliseconds: targetMs));
      }

      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          settings: const RouteSettings(name: AudioPlayerScreen.routeName),
          builder: (_) => const AudioPlayerScreen(),
        ),
      );
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(
          context,
          S.of(context).operationFailedWithError(e.toString()),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isOpeningPlayer = false);
      }
    }
  }

  Future<void> _openSource(JasmrWork work) async {
    final pageUrl = work.pageUrl;
    if (pageUrl == null || pageUrl.isEmpty) return;
    try {
      final launched = await launchUrl(
        Uri.parse(pageUrl),
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        SnackBarUtil.showWarning(context, S.of(context).cannotOpenLink);
      }
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(
          context,
          S.of(context).openLinkFailed(e.toString()),
        );
      }
    }
  }

  Future<void> _openDlsite(DlsiteWorkDetail detail) async {
    final work = DlsiteWork.fromDetail(detail);
    await Navigator.of(context).push(DlsiteDetailScreen.route(work));
  }

  Future<void> _refresh() async {
    final db = ref.read(jasmrDatabaseProvider);
    final api = ref.read(jasmrApiServiceProvider);
    try {
      final cached = await db.getWork(widget.workId);
      if (cached != null) {
        final detailed = await api.fetchWorkDetails(cached);
        await db.upsertWork(detailed);
      }
    } catch (_) {
      // 强制刷新失败时保留已有缓存。
    }
    ref.invalidate(jasmrDetailProvider(widget.workId));
    final rj =
        RjCodeUtils.extract(widget.workId) ??
        RjCodeUtils.extract(widget.initialWork?.id ?? '') ??
        RjCodeUtils.extract(widget.initialWork?.title ?? '');
    if (rj != null) {
      ref.read(dlsiteDetailCacheProvider).invalidate(rj);
      ref.invalidate(dlsiteDetailByIdProvider(rj));
    }
    try {
      await ref.read(jasmrDetailProvider(widget.workId).future);
    } catch (_) {
      // 错误已在页面中展示。
    }
  }

  Future<void> _showMark(JasmrWork work, JasmrUserState? state) async {
    final manager = JasmrBookmarkManager(ref: ref, context: context);
    await manager.showMarkDialog(work: work, state: state);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _showAddToPlaylist(JasmrWork work) async {
    final s = S.of(context);
    final playlist = await AddLocalToPlaylistDialog.show(
      context: context,
      source: 'jasmr',
      refId: work.id,
      title: work.title,
      coverUrl: work.coverUrl,
      payload: work.toJsonString(),
    );
    if (playlist != null && mounted) {
      SnackBarUtil.showSuccess(context, s.addedToPlaylist(playlist.name));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = S.of(context);
    final detailAsync = ref.watch(jasmrDetailProvider(widget.workId));
    final stateAsync = ref.watch(jasmrWorkStateProvider(widget.workId));

    final work = detailAsync.valueOrNull ?? widget.initialWork;
    final state = stateAsync.hasValue ? stateAsync.value : null;
    final display = work?.withState(state);
    final rjId = work == null
        ? null
        : (RjCodeUtils.extract(work.id) ??
              RjCodeUtils.extract(widget.workId) ??
              RjCodeUtils.extract(work.title) ??
              RjCodeUtils.extract(work.displayId));
    final dlAsync = rjId == null
        ? null
        : ref.watch(dlsiteDetailByIdProvider(rjId));
    final dl = dlAsync?.valueOrNull;
    final dlFailed = dlAsync?.hasError == true;
    final appBarTitle = (dl != null && dl.title.trim().isNotEmpty)
        ? dl.title.trim()
        : (display?.title ?? widget.workId);

    return Scaffold(
      appBar: AppBar(
        title: Text(display?.displayId ?? widget.workId),
        actions: [
          if (display != null)
            WorkPlaylistActionButton(
              title: appBarTitle,
              sourceId: rjId ?? display.id,
              onPressed: () => _showAddToPlaylist(display),
            ),
          if (display?.pageUrl != null && display!.pageUrl!.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.open_in_new),
              tooltip: s.jasmrOpenSource,
              onPressed: () => _openSource(display),
            ),
        ],
      ),
      body: _buildBody(
        context,
        theme,
        s,
        detailAsync,
        display,
        state,
        dl,
        dlFailed,
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    S s,
    AsyncValue<JasmrWork> detailAsync,
    JasmrWork? work,
    JasmrUserState? state,
    DlsiteWorkDetail? dl,
    bool dlFailed,
  ) {
    if (work == null) {
      if (detailAsync.isLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 56,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(s.loadFailed, style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                detailAsync.error?.toString() ?? '',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  ref.invalidate(jasmrDetailProvider(widget.workId));
                },
                icon: const Icon(Icons.refresh),
                label: Text(s.retry),
              ),
              if (detailAsync.error?.toString() ==
                  JasmrApiService.challengeRequiredMessage) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final before = JasmrSession.revision.value;
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const JasmrVerifyScreen(),
                      ),
                    );
                    if (JasmrSession.revision.value != before && mounted) {
                      ref.invalidate(jasmrDetailProvider(widget.workId));
                    }
                  },
                  icon: const Icon(Icons.verified_user_outlined),
                  label: Text(s.jasmrVerify),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final bottomPadding = MediaQuery.paddingOf(context).bottom + 32;
    final resumePosition = state?.positionMs ?? 0;
    final hasResume = resumePosition > 1000;
    final hasDlId =
        (RjCodeUtils.extract(work.id) ??
            RjCodeUtils.extract(widget.workId) ??
            RjCodeUtils.extract(work.title) ??
            RjCodeUtils.extract(work.displayId)) !=
        null;
    final dlTitle = dl?.title.trim() ?? '';
    final pageTitle = dlTitle.isNotEmpty ? dlTitle : work.title;
    final dlCircle = dl?.circle.trim() ?? '';
    final circleText = dl != null
        ? dlCircle
        : (hasDlId ? '' : (work.circle ?? '').trim());
    final cvs = dl != null
        ? dl.voiceActors
        : (hasDlId
              ? const <String>[]
              : [if ((work.cv ?? '').trim().isNotEmpty) work.cv!]);
    final dlDate = dl?.info['販売日']?.trim() ?? '';
    final releaseDate = dlDate.isNotEmpty ? dlDate : work.releaseDate;
    final dlAge = dl?.info['年齢指定']?.trim() ?? '';
    final ageRating = dlAge.isNotEmpty ? dlAge : work.ageRating;
    final description = dl?.description.trim() ?? '';
    final rjForAsmr = (dl != null && dl.id.trim().isNotEmpty)
        ? dl.id.trim()
        : (RjCodeUtils.extract(work.id) ??
              RjCodeUtils.extract(widget.workId) ??
              RjCodeUtils.extract(work.title) ??
              RjCodeUtils.extract(work.displayId));
    final asmrAsync = (rjForAsmr != null && rjForAsmr.isNotEmpty)
        ? ref.watch(
            dlsiteSourceSearchProvider(
              DlsiteSourceSearchQuery(
                rjCode: rjForAsmr,
                source: DlsiteCrossSource.asmrOne,
              ),
            ),
          )
        : const AsyncData(DlsiteSourceSearchResult.empty(error: '无法识别 RJ 号'));

    final infoWidget = Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (detailAsync.isLoading) const LinearProgressIndicator(),
          Text(
            pageTitle,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                work.displayId,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (dl != null && dl.id.trim().isNotEmpty)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                  tooltip: '复制 RJ 号',
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: dl.id));
                    if (context.mounted) {
                      SnackBarUtil.showSuccess(context, '已复制 ${dl.id}');
                    }
                  },
                ),
              if (releaseDate != null && releaseDate.isNotEmpty)
                Text(
                  releaseDate,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (ageRating != null && ageRating.isNotEmpty)
                _infoChip(theme, ageRating),
              if (state?.progress != null)
                _infoChip(
                  theme,
                  ReviewProgressDialog.getProgressLabel(
                    state!.progress,
                    context,
                  ),
                ),
              if (state?.category != null && state!.category!.isNotEmpty)
                _infoChip(theme, state.category!),
              if (state?.rating != null) _stars(theme, state!.rating!),
            ],
          ),
          if (dl != null &&
              (dl.priceText.trim().isNotEmpty ||
                  dl.sales != null ||
                  dl.favorites != null)) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (dl.priceText.trim().isNotEmpty)
                  _priceChip(theme, dl.priceText),
                if (dl.sales != null) _infoChip(theme, '销量 ${dl.sales}'),
                if (dl.favorites != null)
                  _infoChip(theme, '收藏 ${dl.favorites}'),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (circleText.isNotEmpty)
            _detailRow(theme, Icons.groups_outlined, circleText),
          if (cvs.isNotEmpty)
            _detailRow(
              theme,
              Icons.mic_none_outlined,
              'CV: ${cvs.join(' / ')}',
            ),
          if (dl != null && dl.genres.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final genre in dl.genres.take(20))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer.withValues(
                        alpha: 0.65,
                      ),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      genre,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          WorkSelectionStatusPanel(
            title: pageTitle,
            sourceId: rjForAsmr ?? work.id,
            rating: state?.rating,
            progress: state?.progress,
            onEditMark: () => _showMark(work, state),
            onAddToPlaylist: () => _showAddToPlaylist(work),
          ),
          _AsmrOneTransferButton(
            rjCode: rjForAsmr ?? '',
            async: asmrAsync,
            busy: _isTransferringToAsmr,
            onPressed: () => _handleAsmrOneTransfer(asmrAsync, rjForAsmr ?? ''),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isOpeningPlayer ? null : () => _play(work, state),
              icon: _isOpeningPlayer
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(hasResume ? s.jasmrResume : s.jasmrPlay),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            s.jasmrChapters(work.chapters.length),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          if (work.chapters.isEmpty && !detailAsync.isLoading)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                s.jasmrNoChapters,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final chapter in work.chapters)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: SizedBox(
                width: 64,
                child: Text(
                  formatChapterTime(chapter.startMs),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              title: Text(
                chapter.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.play_circle_outline),
              onTap: _isOpeningPlayer
                  ? null
                  : () => _play(work, state, startMs: chapter.startMs),
            ),
          // 本地兴趣收藏放在音源与章节之后，进入详情页先看到音频内容。
          if (dl != null) ...[
            const SizedBox(height: 16),
            EntityFavoriteInlineSection(
              circle: dl.circle,
              cvs: dl.voiceActors,
              tags: dl.genres,
            ),
          ] else if (!hasDlId) ...[
            const SizedBox(height: 16),
            EntityFavoriteInlineSection(
              circle: work.circle,
              cvs: [if ((work.cv ?? '').trim().isNotEmpty) work.cv!],
              tags: ContentFavoritesNotifier.jasmrTagNames(work),
            ),
          ],
          if (dl != null) ...[
            if (description.isNotEmpty) ...[
              const SizedBox(height: 16),
              TranslatableDescriptionSection(
                title: '作品介绍',
                description: description,
                translateLabel: '翻译作品介绍为中文',
              ),
            ],
            if (dl.info.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                '作品情报',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              _dlsiteInfoCard(theme, dl.info),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _openDlsite(dl),
                icon: const Icon(Icons.open_in_new),
                label: const Text('在 DLsite 打开原页面（试听 / 购买）'),
              ),
            ],
          ] else if (!hasDlId &&
              work.synopsis != null &&
              work.synopsis!.isNotEmpty) ...[
            const SizedBox(height: 16),
            TranslatableDescriptionSection(
              title: '作品介绍',
              description: work.synopsis!.trim(),
              translateLabel: '翻译作品介绍为中文',
            ),
          ] else if (hasDlId) ...[
            const SizedBox(height: 16),
            if (dlFailed)
              Row(
                children: [
                  Icon(
                    Icons.cloud_off_outlined,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'DLsite 信息获取失败',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _retryDlsite(work),
                    child: const Text('重试'),
                  ),
                ],
              )
            else
              Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '正在从 DLsite 获取作品信息…',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
          ],
        ],
      ),
    );

    return WorkDetailResponsiveLayout(
      onRefresh: _refresh,
      coverBuilder: (context, isLandscape) =>
          _buildJasmrCover(context, work, dl, isLandscape),
      info: infoWidget,
    );
  }

  Widget _buildJasmrCover(
    BuildContext context,
    JasmrWork work,
    DlsiteWorkDetail? dl,
    bool isLandscape,
  ) {
    final media = MediaQuery.sizeOf(context);
    final targetWidth = (isLandscape ? media.width * 0.40 : media.width - 32)
        .clamp(220.0, 640.0)
        .toDouble();

    if (dl != null && dl.images.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Center(
          child: SizedBox(
            width: targetWidth,
            child: DlsiteImageGallery(images: dl.images),
          ),
        ),
      );
    }

    if (work.coverUrl != null && work.coverUrl!.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Center(
          child: SizedBox(
            width: targetWidth,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SafeModeBlur(
                child: CachedNetworkImage(
                  imageUrl: work.coverUrl!,
                  httpHeaders: JasmrApiService.headersForUrl(work.coverUrl),
                  fit: BoxFit.contain,
                  width: targetWidth,
                  placeholder: (context, url) => const SizedBox(
                    height: 220,
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  errorWidget: (context, url, error) => const SizedBox(
                    height: 160,
                    child: Center(
                      child: Icon(Icons.image_not_supported_outlined),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  void _retryDlsite(JasmrWork work) {
    final rj =
        RjCodeUtils.extract(work.id) ??
        RjCodeUtils.extract(widget.workId) ??
        RjCodeUtils.extract(work.title) ??
        RjCodeUtils.extract(work.displayId);
    if (rj == null) return;
    ref.read(dlsiteDetailCacheProvider).invalidate(rj);
    ref.invalidate(dlsiteDetailByIdProvider(rj));
  }

  Widget _detailRow(ThemeData theme, IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }

  Widget _infoChip(ThemeData theme, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _stars(ThemeData theme, int rating) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: UserStarRating(rating: rating, size: 20, showLabel: true),
    );
  }

  Widget _priceChip(ThemeData theme, String price) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFB71C1C).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFFB71C1C).withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        '价格 $price',
        style: theme.textTheme.labelSmall?.copyWith(
          color: const Color(0xFFB71C1C),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _dlsiteInfoCard(ThemeData theme, Map<String, String> info) {
    const labelMap = {
      'サークル名': '社团',
      '販売日': '发售日',
      '声優': '声优',
      '音楽': '音乐',
      '年齢指定': '年龄指定',
      '作品形式': '作品形式',
      'ファイル形式': '文件格式',
      'ファイル容量': '文件大小',
      'ジャンル': '类型',
      'その他': '其他',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          for (final entry in info.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 74,
                    child: Text(
                      labelMap[entry.key] ?? entry.key,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      entry.value,
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AsmrOneTransferButton extends StatelessWidget {
  final String rjCode;
  final AsyncValue<DlsiteSourceSearchResult> async;
  final bool busy;
  final VoidCallback onPressed;

  const _AsmrOneTransferButton({
    required this.rjCode,
    required this.async,
    required this.busy,
    required this.onPressed,
  });

  static const _foundColor = Color(0xFF2E7D32);
  static const _missingColor = Color(0xFFC62828);
  static const _loadingColor = Color(0xFF757575);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = async.valueOrNull;
    final loading = busy || (async.isLoading && result == null);
    final errorText = async.hasError
        ? (async.error?.toString() ?? '')
        : (result?.error ?? '');
    final found =
        !busy &&
        errorText.isEmpty &&
        result?.found == true &&
        result!.asmrWorks.isNotEmpty;

    Color color;
    String status;
    IconData icon;
    if (busy) {
      color = _loadingColor;
      status = '正在转存到 ASMR.one 收藏…';
      icon = Icons.hourglass_top_rounded;
    } else if (async.isLoading && result == null) {
      color = _loadingColor;
      status = '正在检查 ASMR.one…';
      icon = Icons.hourglass_top_rounded;
    } else if (errorText.isNotEmpty) {
      color = _missingColor;
      status = '检测失败';
      icon = Icons.error_outline_rounded;
    } else if (found) {
      color = _foundColor;
      status = '有收录 · 点按转存收藏';
      icon = Icons.check_circle_rounded;
    } else {
      color = _missingColor;
      status = 'ASMR.one 未找到';
      icon = Icons.cancel_rounded;
    }

    final tooltip = [
      'ASMR.one',
      status,
      if (errorText.isNotEmpty) errorText,
    ].join('\n');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Tooltip(
          message: tooltip,
          child: FilledButton(
            onPressed: loading || !found ? null : onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              disabledBackgroundColor: color,
              disabledForegroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                else
                  Icon(icon, size: 17, color: Colors.white),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'ASMR.one · $status',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          rjCode.isEmpty
              ? '无法识别当前作品的 RJ 号，不能检测 ASMR.one。'
              : '用 $rjCode 检查 ASMR.one：绿色=有收录，点按可直接转存到「我喜欢的」；红色=未找到。',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}

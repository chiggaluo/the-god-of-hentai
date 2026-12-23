import 'dart:math';

import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../providers/playlist_detail_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/dlsite_source_search_provider.dart';
import '../providers/jasmr_providers.dart';
import '../providers/playlist_display_provider.dart';
import '../providers/local_marks_provider.dart';
import '../widgets/user_star_rating.dart';
import '../widgets/review_progress_dialog.dart';
import '../providers/work_card_display_provider.dart';
import '../models/playlist.dart';
import '../models/work.dart';
import '../services/storage_service.dart';
import '../widgets/playlist_add_works_dialog.dart';
import '../widgets/playlist_edit_dialog.dart';
import '../widgets/playlist_metadata_section.dart';
import '../widgets/scrollable_appbar.dart';
import '../utils/snackbar_util.dart';
import '../screens/work_detail_screen.dart';
import '../widgets/privacy_blur_cover.dart';
import '../widgets/enhanced_work_card.dart';
import '../widgets/virtualized_sliver_collection.dart';
import '../utils/responsive_grid_helper.dart';
import '../utils/work_cover_prefetch.dart';
import '../utils/scroll_optimization.dart';
import '../utils/age_rating.dart';
import '../utils/rj_code_utils.dart';
import '../../l10n/app_localizations.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/age_rating_chip.dart';
import '../models/jasmr_work.dart';
import '../services/jasmr_database.dart';
import 'jasmr_work_detail_screen.dart';

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  final String playlistId;
  final String? playlistName;

  const PlaylistDetailScreen({
    super.key,
    required this.playlistId,
    this.playlistName,
  });

  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  bool _isRandomStarting = false;
  List<Map<String, Object?>> _localItems = const [];
  Map<String, JasmrUserState?> _localStates = const {};
  int? _ratingFilter; // null=全部，1~5=精确星数
  bool _loadingAllWorks = false;
  bool _allWorksLoaded = false;

  Future<void> _loadLocalItems() async {
    final db = JasmrDatabase.instance;
    final rows = await db.getPlaylistItems(widget.playlistId);
    final states = <String, JasmrUserState?>{};
    for (final row in rows) {
      final refId = '${row['ref_id']}';
      try {
        states[refId] = await db.getUserState(refId);
      } catch (_) {
        states[refId] = null;
      }
    }
    if (!mounted) return;
    setState(() {
      _localItems = rows;
      _localStates = states;
    });
  }

  LocalMarkEntry? _findAsmrMark(LocalMarksState marks, int workId) {
    final id = '$workId';
    for (final entry in marks.entries) {
      if (entry.isAsmr && entry.refId == id) return entry;
    }
    return null;
  }

  Work _enrichWork(Work work, LocalMarksState marks) {
    final entry = _findAsmrMark(marks, work.id);
    final localRating = entry?.rating;
    final rating = (localRating != null && localRating > 0)
        ? localRating
        : ((work.userRating != null && work.userRating! > 0)
              ? work.userRating
              : null);
    final progress = (entry?.state != null && entry!.state!.isNotEmpty)
        ? entry.state
        : work.progress;
    if (rating == work.userRating && progress == work.progress) return work;
    return work.copyWith(userRating: rating, progress: progress);
  }

  Future<void> _selectRatingFilter(
    int? value,
    PlaylistDetailNotifier notifier,
  ) async {
    if (_ratingFilter == value) return;
    setState(() => _ratingFilter = value);
    if (value != null) {
      await _ensureAllWorksLoaded(notifier, force: false);
    }
  }

  Future<void> _ensureAllWorksLoaded(
    PlaylistDetailNotifier notifier, {
    bool force = false,
  }) async {
    final current = ref.read(playlistDetailProvider(widget.playlistId));
    if (!force && _allWorksLoaded) return;
    if (current.totalCount <= current.works.length && current.totalCount > 0) {
      _allWorksLoaded = true;
      return;
    }
    if (current.totalCount <= 0 && !current.hasMore) return;
    if (_loadingAllWorks) return;
    setState(() => _loadingAllWorks = true);
    await notifier.loadAllWorks();
    if (!mounted) return;
    setState(() {
      _loadingAllWorks = false;
      _allWorksLoaded = true;
    });
  }

  @override
  void initState() {
    super.initState();
    _loadLocalItems();
    // 首次加载数据
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(playlistDetailProvider(widget.playlistId).notifier).load();
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _playRandomWork() async {
    if (_isRandomStarting) return;

    setState(() => _isRandomStarting = true);
    SnackBarUtil.showLoading(context, S.of(context).randomPlaylistStarting);

    try {
      // 每次随机都重新读本地条目，确保刚加进来的 Japanese ASMR 作品也在池子里。
      final localRows = (await JasmrDatabase.instance.getPlaylistItems(
        widget.playlistId,
      )).where((row) => row['source'] == 'jasmr').toList();
      if (mounted) setState(() => _localItems = localRows);

      final detailState = ref.read(playlistDetailProvider(widget.playlistId));
      final serverCount = detailState.totalCount > 0
          ? detailState.totalCount
          : (detailState.metadata?.worksCount ?? 0);
      final random = Random();
      final totalCount = localRows.length + serverCount;

      // 本地 Japanese ASMR 条目和服务器作品按数量比例一起参与随机。
      if (totalCount > 0 &&
          localRows.isNotEmpty &&
          (serverCount <= 0 || random.nextInt(totalCount) < localRows.length)) {
        final row = localRows[random.nextInt(localRows.length)];
        if (!mounted) return;
        SnackBarUtil.hide(context);
        final refId = '${row['ref_id']}';
        final jasmrWork = JasmrWork.fromJsonString(row['payload'] as String?);
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => JasmrWorkDetailScreen(
              workId: refId,
              initialWork: jasmrWork,
              autoplayOnOpen: true,
            ),
          ),
        );
        return;
      }

      final work = await ref
          .read(playlistDetailProvider(widget.playlistId).notifier)
          .randomWork();

      if (!mounted) return;
      SnackBarUtil.hide(context);

      if (work == null) {
        SnackBarUtil.showWarning(
          context,
          S.of(context).playlistNoWorksDescription,
        );
        return;
      }

      final auth = ref.read(authProvider);
      final host = auth.host ?? '';
      final token = auth.token ?? '';
      final cover = host.isEmpty
          ? null
          : createWorkCoverImageProvider(work: work, host: host, token: token);

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => WorkDetailScreen(
            work: work,
            initialCoverImageProvider: cover,
            autoplayFirstAudio: true,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      SnackBarUtil.hide(context);
      SnackBarUtil.showError(
        context,
        S.of(context).randomPlaylistFailed(e.toString()),
      );
    } finally {
      if (mounted) {
        setState(() => _isRandomStarting = false);
      }
    }
  }

  /// 显示删除播放列表确认对话框
  Future<void> _showDeleteConfirmDialog() async {
    final state = ref.read(playlistDetailProvider(widget.playlistId));
    final playlist = state.metadata;
    if (playlist == null) return;

    final authState = ref.read(authProvider);
    final currentUserName = authState.currentUser?.name ?? '';
    final isOwner = playlist.userName == currentUserName;

    // 系统播放列表不能删除
    if (playlist.isSystemPlaylist && isOwner) {
      SnackBarUtil.showError(context, S.of(context).systemPlaylistCannotDelete);
      return;
    }

    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: isOwner
          ? S.of(context).deletePlaylist
          : S.of(context).unfavoritePlaylist,
      content: Text(
        isOwner
            ? S.of(context).deletePlaylistConfirm
            : S.of(context).unfavoritePlaylistConfirm(playlist.displayName),
      ),
      confirmLabel: isOwner ? S.of(context).delete : S.of(context).unfavorite,
      variant: ConfirmationDialogVariant.danger,
    );

    if (confirmed == true) {
      await _deletePlaylist();
    }
  }

  /// 删除播放列表
  Future<void> _deletePlaylist() async {
    final authState = ref.read(authProvider);
    final currentUserName = authState.currentUser?.name ?? '';

    try {
      // 显示加载提示
      if (!mounted) return;
      SnackBarUtil.showLoading(context, S.of(context).deleting);

      await ref
          .read(playlistDetailProvider(widget.playlistId).notifier)
          .deletePlaylist(currentUserName);

      if (!mounted) return;

      // 隐藏加载提示
      SnackBarUtil.hide(context);

      // 显示成功提示并返回上一页
      SnackBarUtil.showSuccess(context, S.of(context).deleteSuccess);

      // 延迟一点返回，让用户看到成功提示
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
      Navigator.of(context).pop(true); // 返回 true 表示已删除
    } catch (e) {
      if (!mounted) return;

      // 隐藏加载提示
      SnackBarUtil.hide(context);

      // 显示错误提示
      SnackBarUtil.showError(
        context,
        S.of(context).deleteFailedWithError(e.toString()),
      );
    }
  }

  /// 显示编辑对话框
  void _showEditDialog(metadata) {
    // 检查权限：只有作者才能编辑
    final authState = ref.read(authProvider);
    final currentUserName = authState.currentUser?.name ?? '';
    final isOwner = metadata.userName == currentUserName;

    if (!isOwner) {
      SnackBarUtil.showError(context, S.of(context).onlyOwnerCanEdit);
      return;
    }

    showDialog(
      context: context,
      builder: (dialogContext) => PlaylistEditDialog(
        initialName: metadata.displayName,
        initialPrivacy: metadata.privacy,
        initialDescription: metadata.description,
        onSave: (draft) {
          _updateMetadata(
            name: draft.name,
            privacy: draft.privacy,
            description: draft.description,
          );
        },
      ),
    );
  }

  /// 显示添加作品对话框
  void _showAddWorksDialog() {
    showDialog(
      context: context,
      builder: (dialogContext) => PlaylistAddWorksDialog(
        onAddWorks: (ids) {
          _addWorks(ids);
        },
        onAddJasmrWorks: (ids) {
          _addJasmrWorks(ids);
        },
      ),
    );
  }

  /// 添加作品到播放列表
  Future<void> _addWorks(List<String> workIds) async {
    if (workIds.isEmpty) {
      SnackBarUtil.showWarning(context, S.of(context).noValidWorkIds);
      return;
    }

    try {
      // 显示加载提示
      if (!mounted) return;
      SnackBarUtil.showLoading(
        context,
        S.of(context).addingNWorks(workIds.length),
      );

      await ref
          .read(playlistDetailProvider(widget.playlistId).notifier)
          .addWorks(workIds);

      if (!mounted) return;

      // 隐藏加载提示
      SnackBarUtil.hide(context);

      // 显示成功提示
      SnackBarUtil.showSuccess(
        context,
        S.of(context).addedNWorksSuccess(workIds.length),
      );
    } catch (e) {
      if (!mounted) return;

      // 隐藏加载提示
      SnackBarUtil.hide(context);

      // 显示错误提示
      SnackBarUtil.showError(
        context,
        S.of(context).addFailedWithError(e.toString()),
      );
    }
  }

  static String? _rjOf(String? raw) {
    if (raw == null) return null;
    final match = RegExp(
      r'(RJ|RE|VJ|BJ)\d{5,}',
      caseSensitive: false,
    ).firstMatch(raw);
    return match?.group(0)?.toUpperCase();
  }

  /// 通过 RJ 号批量解析 Japanese ASMR 作品并作为本地条目加入歌单。
  Future<void> _addJasmrWorks(List<String> workIds) async {
    if (workIds.isEmpty) {
      SnackBarUtil.showWarning(context, S.of(context).noValidWorkIds);
      return;
    }
    if (!mounted) return;
    SnackBarUtil.showLoading(
      context,
      S.of(context).addingNWorks(workIds.length),
    );

    final api = ref.read(jasmrApiServiceProvider);
    final db = JasmrDatabase.instance;
    var added = 0;
    for (final rawId in workIds) {
      final id = rawId.toUpperCase();
      try {
        JasmrWork? match = await db.getWork(id);
        if (match == null) {
          final page = await api.search(id);
          for (final work in page.works) {
            if (_rjOf(work.id) == id || _rjOf(work.title) == id) {
              match = work;
              break;
            }
          }
        }
        if (match == null) continue;
        var resolved = match;

        // 尽量补全详情（音频/章节/封面），保证之后离线也能直接打开播放。
        if ((resolved.audioUrl ?? '').isEmpty || resolved.chapters.isEmpty) {
          try {
            final detailed = await api.fetchWorkDetails(resolved);
            await db.upsertWork(detailed);
            resolved = await db.getWork(detailed.id) ?? detailed;
          } catch (_) {
            await db.upsertWork(resolved);
          }
        } else {
          await db.upsertWork(resolved);
        }

        await db.addPlaylistItem(
          playlistId: widget.playlistId,
          source: 'jasmr',
          refId: resolved.id,
          title: resolved.title,
          coverUrl: resolved.coverUrl,
          payload: resolved.toJsonString(),
        );
        added++;
      } catch (_) {
        // 单个作品解析失败不影响整批其余作品。
      }
    }

    if (!mounted) return;
    ref.read(jasmrLocalRevisionProvider.notifier).state++;
    await _loadLocalItems();
    if (!mounted) return;
    SnackBarUtil.hide(context);
    if (added > 0) {
      SnackBarUtil.showSuccess(
        context,
        S.of(context).addedNWorksSuccess(added),
      );
    } else {
      SnackBarUtil.showWarning(context, S.of(context).noValidWorkIds);
    }
  }

  /// 显示移除作品确认对话框
  Future<void> _showRemoveWorkConfirmDialog(Work work) async {
    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: S.of(context).removeWork,
      content: Text(S.of(context).removeWorkConfirm(work.title)),
      confirmLabel: S.of(context).remove,
      variant: ConfirmationDialogVariant.danger,
    );

    if (confirmed == true) {
      await _removeWork(work.id);
    }
  }

  /// 移除作品
  Future<void> _removeWork(int workId) async {
    try {
      // 乐观更新，UI会立即反应，不需要显示"正在移除"的阻塞式提示
      // 这样可以避免快速操作时SnackBar堆积导致显示延迟

      await ref
          .read(playlistDetailProvider(widget.playlistId).notifier)
          .removeWork(workId);

      if (!mounted) return;

      // 清除之前的提示，避免堆积
      SnackBarUtil.clearAll(context);

      // 显示成功提示，缩短显示时间
      SnackBarUtil.showSuccess(
        context,
        S.of(context).removeSuccess,
        duration: const Duration(seconds: 1),
      );
    } catch (e) {
      if (!mounted) return;

      // 隐藏加载提示
      SnackBarUtil.hide(context);

      // 显示错误提示
      SnackBarUtil.showError(
        context,
        S.of(context).removeFailedWithError(e.toString()),
      );
    }
  }

  /// 更新播放列表元数据
  Future<void> _updateMetadata({
    required String name,
    required int privacy,
    required String description,
  }) async {
    try {
      // 显示加载提示
      if (!mounted) return;
      SnackBarUtil.showLoading(context, S.of(context).saving);

      await ref
          .read(playlistDetailProvider(widget.playlistId).notifier)
          .updateMetadata(
            name: name,
            privacy: privacy,
            description: description,
          );

      if (!mounted) return;

      // 隐藏加载提示
      SnackBarUtil.hide(context);

      // 显示成功提示
      SnackBarUtil.showSuccess(context, S.of(context).saveSuccess);
    } catch (e) {
      if (!mounted) return;

      // 隐藏加载提示
      SnackBarUtil.hide(context);

      // 显示错误提示
      SnackBarUtil.showError(
        context,
        S.of(context).saveFailedWithError(e.toString()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playlistDetailProvider(widget.playlistId));

    return Scaffold(
      appBar: ScrollableAppBar(
        actions: [
          IconButton(
            icon: _isRandomStarting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.shuffle),
            tooltip: S.of(context).randomPlay,
            onPressed: _isRandomStarting ? null : _playRandomWork,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref
                  .read(playlistDetailProvider(widget.playlistId).notifier)
                  .refresh();
            },
            tooltip: S.of(context).refresh,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddWorksDialog,
        tooltip: S.of(context).addWorks,
        child: const Icon(Icons.add),
      ),
      body: ScrollNotificationObserver(child: _buildBody(state)),
    );
  }

  Widget _refreshableError(Widget child) {
    return RefreshIndicator(
      onRefresh: () => ref
          .read(playlistDetailProvider(widget.playlistId).notifier)
          .refresh(),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: constraints.maxHeight,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(PlaylistDetailState state) {
    if (state.error != null && state.metadata == null) {
      return _refreshableError(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 16),
            Text(
              S.of(context).loadFailed,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              state.error!,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () => ref
                  .read(playlistDetailProvider(widget.playlistId).notifier)
                  .refresh(),
              icon: const Icon(Icons.refresh),
              label: Text(S.of(context).retry),
            ),
          ],
        ),
      );
    }

    if (state.isLoading && state.metadata == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final auth = ref.watch(
      authProvider.select(
        (value) => (
          host: value.host ?? '',
          token: value.token ?? '',
          userName: value.currentUser?.name ?? '',
        ),
      ),
    );
    final notifier = ref.read(
      playlistDetailProvider(widget.playlistId).notifier,
    );
    final isOwner = state.metadata?.userName == auth.userName;
    final layoutType = ref.watch(playlistDisplayProvider);
    final isMasonry = layoutType == PlaylistLayoutType.masonry;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final spacing = isLandscape ? 24.0 : 8.0;
    final crossAxisCount = isMasonry
        ? ref
              .watch(workCardDisplayProvider)
              .applyCardSize(
                ResponsiveGridHelper.getBigGridCrossAxisCount(context),
              )
        : 1;
    final contentPadding = isMasonry ? spacing : 8.0;

    ref.listen<int>(jasmrLocalRevisionProvider, (previous, next) {
      _loadLocalItems();
    });

    final localMarks = ref.watch(localMarksProvider);
    final enrichedWorks = state.works
        .map((work) => _enrichWork(work, localMarks))
        .toList();
    final filteredWorks = _ratingFilter == null
        ? enrichedWorks
        : enrichedWorks.where((work) {
            final rating = work.userRating;
            if (rating == null || rating <= 0) return false;
            return rating == _ratingFilter;
          }).toList();
    final filteredLocalItems = _ratingFilter == null
        ? _localItems
        : _localItems.where((row) {
            final st = _localStates['${row['ref_id']}'];
            final rating = st?.rating;
            return rating != null && rating == _ratingFilter;
          }).toList();

    return VirtualizedSliverCollection(
      controller: _scrollController,
      items: filteredWorks,
      itemId: (work) => work.id,
      layout: isMasonry
          ? VirtualizedCollectionLayout.masonry
          : VirtualizedCollectionLayout.list,
      masonryCrossAxisCount: isMasonry ? crossAxisCount : null,
      masonryMainAxisSpacing: spacing,
      masonryCrossAxisSpacing: spacing,
      padding: EdgeInsets.all(contentPadding),
      physics: ScrollOptimization.physics,
      sliversBefore: [
        if (state.metadata != null)
          _buildMetadataSection(
            state.metadata!,
            auth.userName,
            isMasonry: isMasonry,
          ),
        if (state.metadata != null || _localItems.isNotEmpty)
          _buildRatingFilterBar(notifier),
        if (filteredLocalItems.isNotEmpty)
          _buildLocalItemsSection(filteredLocalItems),
      ],
      isInitialLoading:
          state.isLoading && state.works.isEmpty && state.metadata == null,
      isRefreshing: false,
      isLoadingMore: state.isLoadingMore,
      hasMore: state.hasMore,
      error: null,
      loadMoreError: null,
      onRefresh: () async {
        _allWorksLoaded = false;
        await notifier.refresh();
        if (_ratingFilter != null && mounted) {
          await _ensureAllWorksLoaded(notifier, force: true);
        }
      },
      pagination: VirtualizedPagination(
        currentPage: state.currentPage,
        pageSize: state.pageSize,
        totalCount: state.totalCount,
        hasMore: state.hasMore,
        isLoading: state.isLoading || state.isRefreshing,
        onPreviousPage: notifier.previousPage,
        onNextPage: notifier.nextPage,
        onGoToPage: notifier.goToPage,
        nextPageOnOverscroll: true,
        scrollDuration: const Duration(milliseconds: 500),
        scrollCurve: Curves.easeInOut,
        padding: EdgeInsets.fromLTRB(
          contentPadding,
          contentPadding,
          contentPadding,
          24,
        ),
      ),
      onRetry: notifier.refresh,
      onPrefetch: (works) => prefetchWorkCovers(
        context,
        works,
        host: auth.host,
        token: auth.token,
        crossAxisCount: isMasonry ? crossAxisCount : 1,
        isListCard: !isMasonry,
      ),
      emptyBuilder: (context) => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.music_note,
              size: 64,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              S.of(context).noWorks,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              S.of(context).playlistNoWorksDescription,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      itemBuilder: (context, work, index) => isMasonry
          ? _buildPlaylistWorkCardMasonry(
              work,
              isOwner,
              crossAxisCount: crossAxisCount,
            )
          : Padding(
              key: ValueKey(work.id),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: _buildPlaylistWorkCard(
                work,
                isOwner,
                auth.host,
                auth.token,
              ),
            ),
    );
  }

  /// 只在本地保存的条目（Japanese ASMR 等无法写回服务器来源的作品）。
  /// 按用户自己的星数筛选：全部 / 5★ / 4★ / 3★ / 2★ / 1★（精确匹配）。
  Widget _buildRatingFilterBar(PlaylistDetailNotifier notifier) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    Widget chip({required int? value, required Widget label}) {
      final selected = _ratingFilter == value;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: label,
          selected: selected,
          onSelected: (_) => _selectRatingFilter(value, notifier),
        ),
      );
    }

    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(
              children: [
                Icon(Icons.star_rounded, size: 18, color: colorScheme.primary),
                const SizedBox(width: 4),
                Text(
                  '${s.ratingLabel} (${s.all})',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (_loadingAllWorks) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Row(
              children: [
                chip(value: null, label: Text(s.all)),
                for (final star in const [5, 4, 3, 2, 1])
                  chip(
                    value: star,
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('$star'),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.star_rounded,
                          size: 16,
                          color: Color(0xFFFFB300),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalItemsSection(List<Map<String, Object?>> items) {
    final theme = Theme.of(context);
    final s = S.of(context);
    // 注意：这个列表被放进 VirtualizedSliverCollection 的 sliversBefore，
    // 必须是 sliver，否则播放列表一打开就白屏（RenderSliver 断言失败）。
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Icon(
                  Icons.offline_pin_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  '${s.jasmrLibrary} · ${items.length}',
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
          ),
          for (final row in items)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _JasmrLocalPlaylistRow(
                row: row,
                userState: _localStates['${row['ref_id']}'],
                onTap: () async {
                  final work = JasmrWork.fromJsonString(
                    row['payload'] as String?,
                  );
                  if (work != null) {
                    // 歌单里保存的是完整作品数据（含音频地址），先写回本地缓存，
                    // 详情页优先命中缓存，不再因为摘要覆盖或联网失败变成不可播放。
                    try {
                      await JasmrDatabase.instance.upsertWork(work);
                    } catch (_) {}
                  }
                  if (!mounted) return;
                  final refId = '${row['ref_id']}';
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => JasmrWorkDetailScreen(
                        workId: refId,
                        initialWork: work,
                      ),
                    ),
                  );
                },
                onLongPress: () => _removeLocalItem(row),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _miniChip(ThemeData theme, String text, {required bool primary}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: primary
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: primary
              ? theme.colorScheme.primary
              : theme.colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }

  Future<void> _removeLocalItem(Map<String, Object?> row) async {
    final s = S.of(context);
    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: s.remove,
      content: Text('${row['title'] ?? row['ref_id']}'),
      confirmLabel: s.remove,
      variant: ConfirmationDialogVariant.danger,
    );
    if (!confirmed) return;
    await JasmrDatabase.instance.removePlaylistItem(
      playlistId: widget.playlistId,
      source: '${row['source']}',
      refId: '${row['ref_id']}',
    );
    ref.read(jasmrLocalRevisionProvider.notifier).state++;
    await _loadLocalItems();
  }

  Widget _buildMetadataSection(
    Playlist metadata,
    String currentUserName, {
    required bool isMasonry,
  }) {
    return SliverToBoxAdapter(
      child: PlaylistMetadataSection(
        metadata: metadata,
        extraWorksCount: _localItems.length,
        isOwner: metadata.userName == currentUserName,
        isMasonry: isMasonry,
        onToggleLayout: () =>
            ref.read(playlistDisplayProvider.notifier).toggleLayout(),
        onEdit: () => _showEditDialog(metadata),
        onDelete: _showDeleteConfirmDialog,
      ),
    );
  }

  Widget _buildPlaylistWorkCardMasonry(
    Work work,
    bool isOwner, {
    required int crossAxisCount,
  }) {
    return EnhancedWorkCard(
      key: ValueKey(work.id),
      work: work,
      crossAxisCount: crossAxisCount,
      isListLayout: false,
      trailingAction: isOwner ? _buildPlaylistRemoveAction(work) : null,
    );
  }

  Widget _buildPlaylistRemoveAction(Work work) {
    final colorScheme = Theme.of(context).colorScheme;
    return IconButton(
      icon: const Icon(Icons.remove_circle_outline, size: 17),
      tooltip: S.of(context).removeFromPlaylist,
      onPressed: () => _showRemoveWorkConfirmDialog(work),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        foregroundColor: colorScheme.error,
        backgroundColor: colorScheme.errorContainer.withValues(alpha: 0.72),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  // 扁平播放列表风格的作品卡片
  Widget _buildPlaylistWorkCard(
    Work work,
    bool isOwner,
    String host,
    String token,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final displaySettings = ref.watch(workCardDisplayProvider);

    final httpHeaders = StorageService.serverCookieHeaders;
    final initialCoverImageProvider = host.isEmpty
        ? null
        : createWorkCoverImageProvider(work: work, host: host, token: token);

    return InkWell(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => WorkDetailScreen(
              work: work,
              initialCoverImageProvider: initialCoverImageProvider,
            ),
          ),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          color: colorScheme.surface,
          border: Border(
            bottom: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              width: 1,
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 封面图 - 使用 Hero 动画和统一的图片源
            Hero(
              tag: 'work_cover_${work.id}',
              child: PrivacyBlurCover(
                borderRadius: BorderRadius.circular(4),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: CachedNetworkImage(
                    imageUrl: work.getCoverImageUrl(host, token: token),
                    httpHeaders: httpHeaders,
                    cacheKey: 'work_cover_${work.id}',
                    width: 56,
                    height: 56,
                    fit: BoxFit.contain,
                    placeholder: (context, url) => Container(
                      color: colorScheme.surfaceContainerHighest,
                      child: Center(
                        child: Icon(
                          Icons.image,
                          color: colorScheme.onSurfaceVariant,
                          size: 24,
                        ),
                      ),
                    ),
                    errorWidget: (context, url, error) => Container(
                      color: colorScheme.surfaceContainerHighest,
                      child: Center(
                        child: Icon(
                          Icons.broken_image,
                          color: colorScheme.onSurfaceVariant,
                          size: 24,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),

            // 信息区域
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 标题
                  Text(
                    work.title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),

                  // 作品编号、社团名和用户评分
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        work.displayId,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (displaySettings.showAgeRating &&
                          AgeRatingFormatter.hasValue(work.age))
                        AgeRatingChip(age: work.age, compact: true),
                      if (work.name != null && work.name!.isNotEmpty)
                        Text(
                          work.name!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (work.userRating != null && work.userRating! > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: UserStarRating(
                            rating: work.userRating!,
                            size: 16,
                            showLabel: true,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            // 移除按钮（仅作者可见）
            if (isOwner) ...[
              const SizedBox(width: 8),
              _buildPlaylistRemoveAction(work),
            ],
          ],
        ),
      ),
    );
  }
}

/// 播放列表里的 Japanese ASMR 本地条目：
/// 自动用 RJ 号到 ASMR.one 检查是否存在完全一致的作品；
/// 存在时用绿色边框、绿色标题和「ASMR.one 可收藏」角标提醒。
class _JasmrLocalPlaylistRow extends ConsumerWidget {
  final Map<String, Object?> row;
  final JasmrUserState? userState;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _JasmrLocalPlaylistRow({
    required this.row,
    required this.userState,
    required this.onTap,
    required this.onLongPress,
  });

  static const _green = Color(0xFF2E7D32);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final refId = '${row['ref_id']}';
    final title = '${row['title'] ?? refId}';
    final cover = row['cover_url'] as String?;
    final payload = row['payload'] as String?;
    final rj =
        RjCodeUtils.extract(refId) ??
        RjCodeUtils.extract(title) ??
        RjCodeUtils.extract(payload);
    final asmrAsync = rj == null
        ? const AsyncData(DlsiteSourceSearchResult.empty())
        : ref.watch(
            dlsiteSourceSearchProvider(
              DlsiteSourceSearchQuery(
                rjCode: rj,
                source: DlsiteCrossSource.asmrOne,
              ),
            ),
          );
    final foundOnAsmr =
        rj != null &&
        !asmrAsync.isLoading &&
        asmrAsync.valueOrNull?.found == true;
    final rating = userState?.rating;
    final progress = userState?.progress;
    final category = userState?.category;

    Widget miniChip(String text, {required bool primary}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: primary
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: primary
                ? theme.colorScheme.primary
                : theme.colorScheme.onSecondaryContainer,
          ),
        ),
      );
    }

    return Material(
      color: foundOnAsmr
          ? _green.withValues(alpha: 0.09)
          : theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: foundOnAsmr
            ? const BorderSide(color: _green, width: 2)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: cover != null && cover.isNotEmpty
                      ? SafeModeBlur(
                          child: CachedNetworkImage(
                            imageUrl: cover,
                            fit: BoxFit.contain,
                            placeholder: (_, __) => Container(
                              color: theme.colorScheme.surfaceContainerHighest,
                            ),
                            errorWidget: (_, __, ___) => Container(
                              color: theme.colorScheme.surfaceContainerHighest,
                              child: const Icon(Icons.music_note),
                            ),
                          ),
                        )
                      : Container(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: const Icon(Icons.music_note),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: foundOnAsmr ? _green : null,
                        fontWeight: foundOnAsmr ? FontWeight.w700 : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          refId,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: foundOnAsmr
                                ? _green
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (foundOnAsmr)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _green.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _green.withValues(alpha: 0.5),
                              ),
                            ),
                            child: Text(
                              'ASMR.one 可收藏',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: _green,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        if (progress != null && progress.isNotEmpty)
                          miniChip(
                            ReviewProgressDialog.getProgressLabel(
                              progress,
                              context,
                            ),
                            primary: true,
                          ),
                        if (category != null && category.isNotEmpty)
                          miniChip(category, primary: false),
                      ],
                    ),
                    if (rating != null && rating > 0) ...[
                      const SizedBox(height: 4),
                      UserStarRating(rating: rating, size: 17, showLabel: true),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                color: foundOnAsmr
                    ? _green
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

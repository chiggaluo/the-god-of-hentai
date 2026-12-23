import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../../ui/shell/floating_section_nav.dart';
import '../providers/asmr_online_collection_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/my_reviews_provider.dart';
import '../providers/work_card_display_provider.dart';
import '../utils/l10n_extensions.dart';
import '../utils/work_cover_prefetch.dart';
import 'work_detail_screen.dart';

/// “我的 → 在线标记”。
///
/// 数据来源改为 ASMR.one 的 Favourites（收藏）与用户播放列表，
/// 不再把所有打分过的作品都抓进来。支持星级、CV/社团搜索与播放列表筛选。
class LocalMarksView extends ConsumerStatefulWidget {
  final double topInset;

  const LocalMarksView({super.key, this.topInset = 0});

  @override
  ConsumerState<LocalMarksView> createState() => _LocalMarksViewState();
}

class _LocalMarksViewState extends ConsumerState<LocalMarksView> {
  static const String _allPlaylists = '__all__';
  static const String _favoritesOnly = '__favorites__';

  final TextEditingController _searchController = TextEditingController();
  int? _starFilter;
  String _playlistFilter = _allPlaylists;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = ref.read(asmrOnlineCollectionProvider);
      if (!state.isLoading) {
        ref.read(asmrOnlineCollectionProvider.notifier).load();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    final notifier = ref.read(asmrOnlineCollectionProvider.notifier);
    final count = await notifier.sync();
    if (!mounted) return;
    final error = ref.read(asmrOnlineCollectionProvider).error;
    final s = S.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error != null
              ? '${s.syncFailed}: $error'
              : '已同步 ASMR.one 收藏与播放列表：$count 部作品',
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
  }

  List<AsmrOnlineEntry> _applyFilters(
    List<AsmrOnlineEntry> entries,
    String effectivePlaylistFilter,
  ) {
    final tokens = _searchQuery
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    return entries
        .where((entry) {
          if (_starFilter != null && entry.rating != _starFilter) {
            return false;
          }
          if (effectivePlaylistFilter == _favoritesOnly) {
            if (!entry.isFavorite) return false;
          } else if (effectivePlaylistFilter != _allPlaylists) {
            final inPlaylist = entry.playlists.any(
              (p) => p.id == effectivePlaylistFilter,
            );
            if (!inPlaylist) return false;
          }
          if (tokens.isNotEmpty) {
            final work = entry.work;
            final haystack = [
              work.title,
              work.name ?? '',
              work.displayId,
              ...?work.vas?.map((va) => va.name),
              ...?work.tags?.map((tag) => tag.name),
              ...entry.playlists.map((p) => p.name),
            ].join(' ').toLowerCase();
            if (!tokens.every(haystack.contains)) return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = S.of(context);
    final state = ref.watch(asmrOnlineCollectionProvider);
    final gridColumns = ref.watch(
      workCardDisplayProvider.select((settings) => settings.gridColumns),
    );

    final validPlaylistIds = state.playlists.map((p) => p.id).toSet();
    final effectivePlaylistFilter =
        (_playlistFilter == _allPlaylists ||
            _playlistFilter == _favoritesOnly ||
            validPlaylistIds.contains(_playlistFilter))
        ? _playlistFilter
        : _allPlaylists;
    final entries = _applyFilters(state.entries, effectivePlaylistFilter);

    return RefreshIndicator(
      onRefresh: () => ref.read(asmrOnlineCollectionProvider.notifier).load(),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(12, widget.topInset + 52, 12, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.lastSyncAt == null
                              ? '读取 ASMR.one Favourites 收藏与播放列表内容，不是全部打分作品。点右侧按钮同步。'
                              : '${s.lastSync}: ${_formatTime(state.lastSyncAt!)} · 收藏 ${state.entries.where((e) => e.isFavorite).length} 部 / 共 ${state.entries.length} 部',
                          maxLines: 2,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonalIcon(
                        onPressed: state.isSyncing ? null : _sync,
                        icon: state.isSyncing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sync, size: 18),
                        label: Text(
                          state.isSyncing && state.syncTotal > 0
                              ? '同步中 ${state.syncDone}/${state.syncTotal}'
                              : s.syncAsmrOne,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() => _searchQuery = value),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '搜索 CV、社团、标签或标题…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _searchQuery.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空搜索',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: const Text('全部星级'),
                            selected: _starFilter == null,
                            onSelected: (_) =>
                                setState(() => _starFilter = null),
                          ),
                        ),
                        for (var star = 1; star <= 5; star++)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              avatar: Icon(
                                Icons.star_rounded,
                                size: 16,
                                color: _starFilter == star
                                    ? theme.colorScheme.onSecondaryContainer
                                    : theme.colorScheme.tertiary,
                              ),
                              label: Text('$star 星'),
                              selected: _starFilter == star,
                              onSelected: (_) => setState(
                                () => _starFilter = _starFilter == star
                                    ? null
                                    : star,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.playlist_play_rounded,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: effectivePlaylistFilter,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF1A2334),
                          borderRadius: BorderRadius.circular(12),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: '显示范围（收藏 / 播放列表）',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: _allPlaylists,
                              child: Text('全部收藏与播放列表'),
                            ),
                            const DropdownMenuItem(
                              value: _favoritesOnly,
                              child: Text('仅 ASMR.one Favourites（收藏）'),
                            ),
                            for (final playlist in state.playlists)
                              DropdownMenuItem(
                                value: playlist.id,
                                child: Text(
                                  '播放列表：${playlist.name}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _playlistFilter = value);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '当前显示 ${entries.length} 部'
                    '${_starFilter != null ? ' · ${_starFilter} 星' : ''}'
                    '${_searchQuery.trim().isNotEmpty ? ' · 搜索「${_searchQuery.trim()}」' : ''}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (state.isLoading && state.entries.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (entries.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    state.entries.isEmpty
                        ? (state.lastSyncAt == null
                              ? '还没有同步。点击右上角「同步 ASMR.one」读取收藏与播放列表。'
                              : 'ASMR.one 收藏和播放列表里还没有作品。')
                        : s.marksEmpty,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                12,
                8,
                12,
                floatingSectionBottomInset(context, minimum: 100),
              ),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: gridColumns,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 0.62,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _OnlineMarkCard(entry: entries[index]),
                  childCount: entries.length,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _stateLabel(BuildContext context, String? state) {
  if (state == null || state.isEmpty) return '';
  for (final filter in MyReviewFilter.values) {
    if (filter.value == state) return filter.localizedLabel(context);
  }
  return state;
}

class _OnlineMarkCard extends ConsumerWidget {
  final AsmrOnlineEntry entry;

  const _OnlineMarkCard({required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final auth = ref.watch(authProvider);
    final work = entry.work;

    final Widget cover;
    if ((auth.host ?? '').isNotEmpty) {
      cover = Image(
        image: createWorkCoverImageProvider(
          work: work,
          host: auth.host ?? '',
          token: auth.token ?? '',
        ),
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    } else {
      cover = ColoredBox(
        color: const Color(0xFF223047),
        child: Icon(
          Icons.audiotrack,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }

    final stateLabel = _stateLabel(context, entry.state);
    final cvText = (work.vas ?? const [])
        .map((va) => va.name)
        .where((name) => name.isNotEmpty)
        .join(' / ');
    final circleName = work.name ?? '';
    final playlistText = entry.playlists.map((p) => p.name).join(' · ');
    final rating = entry.rating;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: const Color(0xF2161F31),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => WorkDetailScreen(work: work)),
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              // ASMR.one 封面原图为 4:3，完整显示不裁剪。
              aspectRatio: 4 / 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  cover,
                  Positioned(
                    left: 6,
                    top: 6,
                    right: 52,
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (entry.isFavorite)
                          const _Pill(label: '已收藏', color: Color(0xFF66D683)),
                        if (stateLabel.isNotEmpty)
                          _Pill(
                            label: stateLabel,
                            color: theme.colorScheme.primary,
                          ),
                      ],
                    ),
                  ),
                  if (rating > 0)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.star_rounded,
                              size: 14,
                              color: Color(0xFFFFC857),
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '$rating',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      work.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.22,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    _InfoLine(
                      icon: Icons.groups_2_outlined,
                      text: circleName.isEmpty ? '未知社团' : circleName,
                    ),
                    const SizedBox(height: 2),
                    _InfoLine(
                      icon: Icons.mic_none_rounded,
                      text: cvText.isEmpty ? '未知 CV' : cvText,
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        for (var star = 1; star <= 5; star++)
                          Icon(
                            star <= rating
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            size: 13,
                            color: star <= rating
                                ? const Color(0xFFFFC857)
                                : Colors.white.withValues(alpha: 0.28),
                          ),
                        const SizedBox(width: 4),
                        Text(
                          rating > 0 ? '$rating.0' : '未评分',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: Colors.white.withValues(alpha: 0.68),
                          ),
                        ),
                        if (playlistText.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          Expanded(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Icon(
                                  Icons.playlist_play_rounded,
                                  size: 13,
                                  color: Colors.white.withValues(alpha: 0.55),
                                ),
                                const SizedBox(width: 2),
                                Flexible(
                                  child: Text(
                                    playlistText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.right,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 9.5,
                                      color: Colors.white.withValues(
                                        alpha: 0.55,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;

  const _InfoLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 12, color: Colors.white.withValues(alpha: 0.52)),
        const SizedBox(width: 3),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;

  const _Pill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

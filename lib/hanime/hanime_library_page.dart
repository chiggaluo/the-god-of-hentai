import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../app_language.dart';
import '../local_store.dart';
import '../models.dart';
import '../ui/app_scope.dart';
import '../ui/detail/detail_page.dart' show openDramaDetail;
import '../ui/jav/jav_detail_screen.dart';
import '../ui/jav/jav_local_snapshot.dart';
import '../ui/jav/jav_missav_library_sync.dart';
import '../ui/widgets/cover_zoom_control.dart';
import '../ui/widgets/drama_grid.dart'
    show GridColumnsRef, naturalCoverColumns, wrapGridRow;
import '../ui/widgets/drama_tile.dart' show DramaTile;
import '../ui/widgets/search_field.dart';
import '../ui/widgets/status_view.dart';
import 'hanime_library.dart';
import 'hanime_playlist_ui.dart';

enum _ItemAction { details, playlists, removeFromPlaylist, toggleFavorite }

String _errorText(Object error) {
  final raw = error.toString();
  if (raw.startsWith('Bad state: ')) return raw.substring(11);
  return raw;
}

void _toast(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Hanime1 模块的「我的喜爱」页：本地收藏 + 本地播放列表（默认 2D / 3D）。
class HanimeLibraryPage extends StatefulWidget {
  const HanimeLibraryPage({
    super.key,
    required this.store,
    required this.library,
  });

  final LocalStore store;
  final HanimeLibraryStore library;

  @override
  State<HanimeLibraryPage> createState() => _HanimeLibraryPageState();
}

class _HanimeLibraryPageState extends State<HanimeLibraryPage> {
  static const _favoritesKey = '__favorites__';

  final _search = TextEditingController();
  final _columns = GridColumnsRef();
  late Listenable _listenable;
  String _selected = _favoritesKey;
  String _query = '';
  bool _syncing = false;
  String _syncProgress = '';
  bool _randomizing = false;

  bool _isMissavDrama(Drama drama) =>
      drama.source == 'missav' || drama.id.startsWith('missav:');

  @override
  void initState() {
    super.initState();
    _listenable = _buildListenable();
  }

  @override
  void didUpdateWidget(HanimeLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store ||
        oldWidget.library != widget.library) {
      _listenable = _buildListenable();
    }
  }

  Listenable _buildListenable() =>
      Listenable.merge([widget.store, widget.library, _search]);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _createPlaylist() async {
    final created = await showCreateHanimePlaylistDialog(
      context,
      widget.library,
    );
    if (created == null || !mounted) return;
    _search.clear();
    setState(() {
      _selected = created.id;
      _query = '';
    });
  }

  Future<void> _openDrama(Drama drama, {bool detailOnly = false}) async {
    if (!_isMissavDrama(drama)) {
      await openDramaDetail(
        context,
        widget.store,
        drama,
        allowDirectPlay: !detailOnly,
      );
      return;
    }
    final cached = await JavLocalSnapshotService.readDetail(drama.id);
    final work = cached ?? JavMissavLibrarySync.dramaToJavWork(drama);
    if (!mounted) return;
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)));
  }

  Future<void> _randomOpen(List<Drama> items) async {
    if (_randomizing) return;
    if (items.isEmpty) {
      _toast(context, tr('当前列表还没有作品'));
      return;
    }
    setState(() => _randomizing = true);
    try {
      final drama = items[math.Random().nextInt(items.length)];
      if (!mounted) return;
      await _openDrama(drama, detailOnly: true);
    } finally {
      if (mounted) setState(() => _randomizing = false);
    }
  }

  Future<void> _syncJavDbLists() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _syncProgress = tr('正在读取 JavDB 本地清单…');
    });
    try {
      final result = await JavMissavLibrarySync.syncToLibrary(
        widget.library,
        onProgress: (text) {
          if (!mounted) return;
          setState(() => _syncProgress = text);
        },
      );
      if (!mounted) return;
      _toast(
        context,
        tr('已同步 JavDB 清单到 MissAV：{0} 个清单，匹配 {1} / {2} 部', [
          result.listCount,
          result.matchedCount,
          result.workCount,
        ]),
      );
    } catch (error) {
      if (mounted) _toast(context, _errorText(error));
    } finally {
      if (mounted) {
        setState(() {
          _syncing = false;
          _syncProgress = '';
        });
      }
    }
  }

  Future<void> _openPlaylistActions(HanimePlaylist playlist) async {
    await showHanimePlaylistActions(
      context,
      library: widget.library,
      playlist: playlist,
      onDeleted: () {
        if (!mounted) return;
        if (_selected == playlist.id) {
          setState(() => _selected = _favoritesKey);
        }
      },
    );
  }

  Future<void> _toggleFavorite(Drama drama) async {
    final wasFavorite = widget.store.isFavorite(drama.id);
    try {
      await widget.store.toggleFavorite(drama);
      if (!mounted) return;
      _toast(
        context,
        wasFavorite
            ? tr('已从我的喜爱移除「{0}」', [drama.title])
            : tr('已加入我的喜爱「{0}」', [drama.title]),
      );
    } catch (error) {
      if (mounted) _toast(context, _errorText(error));
    }
  }

  Future<void> _showItemActions(
    Drama drama, {
    HanimePlaylist? currentPlaylist,
  }) async {
    final favorite = widget.store.isFavorite(drama.id);
    final action = await showModalBottomSheet<_ItemAction>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.movie_outlined),
                    title: Text(
                      drama.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      drama.tags.isEmpty
                          ? tr('{0} 集', [drama.episodes])
                          : drama.tags.take(3).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: Text(tr('查看详情')),
                    onTap: () =>
                        Navigator.of(sheetContext).pop(_ItemAction.details),
                  ),
                  ListTile(
                    leading: const Icon(Icons.playlist_add_rounded),
                    title: Text(tr('添加到播放列表…')),
                    onTap: () =>
                        Navigator.of(sheetContext).pop(_ItemAction.playlists),
                  ),
                  if (currentPlaylist != null)
                    ListTile(
                      leading: const Icon(Icons.playlist_remove_rounded),
                      title: Text(
                        tr('从「{0}」移除', [currentPlaylist.name]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.of(
                        sheetContext,
                      ).pop(_ItemAction.removeFromPlaylist),
                    ),
                  ListTile(
                    leading: Icon(
                      favorite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: favorite ? theme.colorScheme.primary : null,
                    ),
                    title: Text(favorite ? tr('从我的喜爱移除') : tr('加入我的喜爱')),
                    onTap: () => Navigator.of(
                      sheetContext,
                    ).pop(_ItemAction.toggleFavorite),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _ItemAction.details:
        await _openDrama(drama);
      case _ItemAction.playlists:
        await showHanimePlaylistSheet(
          context,
          library: widget.library,
          drama: drama,
        );
      case _ItemAction.removeFromPlaylist:
        final playlist = currentPlaylist;
        if (playlist == null) return;
        try {
          await widget.library.removeDramaFromPlaylist(playlist.id, drama.id);
          if (!mounted) return;
          _toast(context, tr('已从「{0}」移除「{1}」', [playlist.name, drama.title]));
        } catch (error) {
          if (mounted) _toast(context, _errorText(error));
        }
      case _ItemAction.toggleFavorite:
        await _toggleFavorite(drama);
    }
  }

  List<Drama> _filterItems(Iterable<Drama> source, String query) {
    final tokens = query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return source.toList(growable: false);
    return source
        .where((drama) {
          final haystack = [
            drama.title,
            drama.sourceId,
            drama.category,
            drama.description,
            ...drama.tags,
          ].join(' ').toLowerCase();
          return tokens.every(haystack.contains);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenable,
    builder: (context, _) {
      final favorites = widget.store.favorites;
      final playlists = widget.library.playlists;
      HanimePlaylist? selectedPlaylist;
      for (final playlist in playlists) {
        if (playlist.id == _selected) {
          selectedPlaylist = playlist;
          break;
        }
      }
      if (_selected != _favoritesKey && selectedPlaylist == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.library.byId(_selected) == null) {
            setState(() => _selected = _favoritesKey);
          }
        });
      }
      final showingFavorites = selectedPlaylist == null;
      final allItems = showingFavorites
          ? favorites
          : selectedPlaylist.items.values.toList(growable: false);
      final items = _filterItems(allItems, _query);
      final form = AppScope.formFactorOf(context);
      final phone = form == FormFactor.phone;
      final inset = phone ? 16.0 : 28.0;
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final filtered = _query.trim().isNotEmpty;

      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              RefreshIndicator(
                onRefresh: () async {
                  await widget.store.reload();
                },
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        inset,
                        phone ? 14 : 18,
                        inset,
                        0,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tr('我的喜爱'),
                                        style: TextStyle(
                                          fontSize: phone ? 24 : 28,
                                          fontWeight: FontWeight.w700,
                                          height: 1.2,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        tr('本地收藏与播放列表 · 无需登录 · 共 {0} 部', [
                                          favorites.length,
                                        ]),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: items.isEmpty || _randomizing
                                      ? null
                                      : () => _randomOpen(items),
                                  icon: _randomizing
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.shuffle_rounded,
                                          size: 19,
                                        ),
                                  label: Text(tr('随机播放')),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: _syncing ? null : _syncJavDbLists,
                                  icon: _syncing
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.cloud_sync_rounded,
                                          size: 19,
                                        ),
                                  label: Text(
                                    _syncing ? tr('同步中…') : tr('同步 JavDB 清单'),
                                  ),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: _createPlaylist,
                                  icon: const Icon(
                                    Icons.playlist_add_rounded,
                                    size: 19,
                                  ),
                                  label: Text(phone ? tr('新建') : tr('新建播放列表')),
                                ),
                              ],
                            ),
                            if (_syncing && _syncProgress.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                _syncProgress,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.primary,
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            SearchField(
                              hint: showingFavorites
                                  ? tr('搜索我的喜爱')
                                  : tr('搜索当前播放列表'),
                              controller: _search,
                              letterKeyboard: widget.store.televisionKeyboard,
                              onChanged: (value) =>
                                  setState(() => _query = value),
                              onSubmitted: (_) {},
                            ),
                            const SizedBox(height: 12),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  _LibraryChip(
                                    key: const ValueKey(
                                      'hanime-library-chip-favorites',
                                    ),
                                    label: tr('我的喜爱'),
                                    icon: Icons.favorite_rounded,
                                    count: favorites.length,
                                    selected: showingFavorites,
                                    onTap: () => setState(
                                      () => _selected = _favoritesKey,
                                    ),
                                  ),
                                  for (final playlist in playlists) ...[
                                    const SizedBox(width: 8),
                                    _LibraryChip(
                                      key: ValueKey(
                                        'hanime-library-chip-${playlist.id}',
                                      ),
                                      label: playlist.name,
                                      icon: Icons.playlist_play_rounded,
                                      count: playlist.items.length,
                                      selected:
                                          selectedPlaylist?.id == playlist.id,
                                      showManage:
                                          selectedPlaylist?.id == playlist.id,
                                      onTap: () => setState(
                                        () => _selected = playlist.id,
                                      ),
                                      onActions: () =>
                                          _openPlaylistActions(playlist),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    showingFavorites
                                        ? filtered
                                              ? tr(
                                                  '我的喜爱 · 匹配 {0} / {1} 部 · 长按/右键作品可管理',
                                                  [
                                                    items.length,
                                                    allItems.length,
                                                  ],
                                                )
                                              : tr(
                                                  '本地收藏 · 共 {0} 部 · 长按/右键作品可管理',
                                                  [allItems.length],
                                                )
                                        : filtered
                                        ? tr(
                                            '播放列表「{0}」· 匹配 {1} / {2} 部 · 长按/右键可管理',
                                            [
                                              selectedPlaylist.name,
                                              items.length,
                                              allItems.length,
                                            ],
                                          )
                                        : tr('播放列表「{0}」· 共 {1} 部 · 长按/右键可管理', [
                                            selectedPlaylist.name,
                                            allItems.length,
                                          ]),
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                                if (!showingFavorites) ...[
                                  const SizedBox(width: 8),
                                  TextButton.icon(
                                    onPressed: () =>
                                        _openPlaylistActions(selectedPlaylist!),
                                    icon: const Icon(
                                      Icons.tune_rounded,
                                      size: 18,
                                    ),
                                    label: Text(tr('管理')),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (items.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: StatusView(
                          title: filtered
                              ? tr('没有匹配的作品')
                              : showingFavorites
                              ? tr('还没有喜爱的作品')
                              : tr('「{0}」还是空的', [selectedPlaylist.name]),
                          message: filtered
                              ? tr('换个关键词试试，或者切换到其他播放列表。')
                              : showingFavorites
                              ? tr(
                                  '在作品详情页点「我的喜爱」；也可以长按/右键作品，把它加入「2D」或「3D」播放列表。',
                                )
                              : tr('在作品详情页点「添加到播放列表」，或长按/右键作品把它加入这里。'),
                          icon: filtered
                              ? Icons.search_off_rounded
                              : showingFavorites
                              ? Icons.favorite_border_rounded
                              : Icons.playlist_add_rounded,
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          inset,
                          4,
                          inset,
                          MediaQuery.paddingOf(context).bottom + 92,
                        ),
                        sliver: SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final columns = naturalCoverColumns(
                              context,
                              constraints.crossAxisExtent,
                              widget.store.coverScale,
                            );
                            _columns.value = columns;
                            return SliverMasonryGrid.count(
                              crossAxisCount: columns,
                              mainAxisSpacing: 16,
                              crossAxisSpacing: phone ? 10 : 14,
                              childCount: items.length,
                              itemBuilder: (context, index) {
                                final drama = items[index];
                                return Focus(
                                  key: ValueKey('hanime-library-${drama.id}'),
                                  canRequestFocus: false,
                                  skipTraversal: true,
                                  onKeyEvent: (_, event) => wrapGridRow(
                                    index,
                                    columns,
                                    items.length,
                                    event,
                                  ),
                                  child: DramaTile(
                                    drama: drama,
                                    naturalCoverAspect: true,
                                    onTap: () => _openDrama(drama),
                                    onMore: () => _showItemActions(
                                      drama,
                                      currentPlaylist: showingFavorites
                                          ? null
                                          : selectedPlaylist,
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
              CoverZoomControl(
                store: widget.store,
                right: inset + 2,
                bottom: MediaQuery.paddingOf(context).bottom + 16,
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _LibraryChip extends StatelessWidget {
  const _LibraryChip({
    super.key,
    required this.label,
    required this.icon,
    required this.count,
    required this.selected,
    required this.onTap,
    this.onActions,
    this.showManage = false,
  });

  final String label;
  final IconData icon;
  final int count;
  final bool selected;
  final bool showManage;
  final VoidCallback onTap;
  final VoidCallback? onActions;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = selected
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;
    return Material(
      color: selected ? colors.primaryContainer : colors.surfaceContainerLow,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected
              ? colors.primary.withValues(alpha: 0.36)
              : colors.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onActions,
        onSecondaryTap: onActions,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 0, showManage ? 4 : 12, 0),
          child: SizedBox(
            height: 38,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? colors.primary : foreground,
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? colors.onPrimaryContainer
                          : colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.primary.withValues(alpha: 0.16)
                        : colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: foreground,
                    ),
                  ),
                ),
                if (showManage && onActions != null) ...[
                  const SizedBox(width: 2),
                  Tooltip(
                    message: tr('管理播放列表'),
                    child: InkResponse(
                      onTap: onActions,
                      radius: 18,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          Icons.more_horiz_rounded,
                          size: 18,
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

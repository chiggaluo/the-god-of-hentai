import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/playlist.dart';
import '../models/work.dart';
import '../services/jasmr_database.dart';
import 'asmr_family_cache_provider.dart';
import 'auth_provider.dart';
import 'recommendation_provider.dart';

/// 在线收藏集合里的播放列表引用（用于筛选）。
class AsmrPlaylistRef {
  final String id;
  final String name;

  const AsmrPlaylistRef({required this.id, required this.name});

  Map<String, Object?> toJson() => {'id': id, 'name': name};

  factory AsmrPlaylistRef.fromJson(Map<String, dynamic> json) {
    return AsmrPlaylistRef(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
    );
  }
}

/// “在线标记”里展示的一条 ASMR.one 收藏 / 播放列表作品。
class AsmrOnlineEntry {
  final Work work;
  final String? state; // 原评分/标记状态，如 marked/listening...
  final int rating; // 0 表示未评分，1-5 表示实际星级
  final bool isFavorite;
  final List<AsmrPlaylistRef> playlists;
  final int updatedAt;

  const AsmrOnlineEntry({
    required this.work,
    this.state,
    this.rating = 0,
    this.isFavorite = false,
    this.playlists = const [],
    this.updatedAt = 0,
  });

  Map<String, Object?> toJson() => {
    'work': work.toJson(),
    'state': state,
    'rating': rating,
    'isFavorite': isFavorite,
    'playlists': playlists.map((e) => e.toJson()).toList(),
    'updatedAt': updatedAt,
  };

  factory AsmrOnlineEntry.fromJson(Map<String, dynamic> json) {
    final workJson = json['work'];
    final rawPlaylists = (json['playlists'] as List?) ?? const [];
    return AsmrOnlineEntry(
      work: Work.fromJson(Map<String, dynamic>.from(workJson as Map)),
      state: json['state'] as String?,
      rating: (json['rating'] as num?)?.toInt() ?? 0,
      isFavorite: json['isFavorite'] == true,
      playlists: rawPlaylists
          .whereType<Map>()
          .map((e) => AsmrPlaylistRef.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .toList(growable: false),
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class AsmrOnlineCollectionState {
  final List<AsmrOnlineEntry> entries;
  final List<AsmrPlaylistRef> playlists;
  final bool isLoading;
  final bool isSyncing;
  final int syncDone;
  final int syncTotal;
  final DateTime? lastSyncAt;
  final String? error;

  const AsmrOnlineCollectionState({
    this.entries = const [],
    this.playlists = const [],
    this.isLoading = false,
    this.isSyncing = false,
    this.syncDone = 0,
    this.syncTotal = 0,
    this.lastSyncAt,
    this.error,
  });

  AsmrOnlineCollectionState copyWith({
    List<AsmrOnlineEntry>? entries,
    List<AsmrPlaylistRef>? playlists,
    bool? isLoading,
    bool? isSyncing,
    int? syncDone,
    int? syncTotal,
    DateTime? lastSyncAt,
    String? error,
    bool clearError = false,
  }) {
    return AsmrOnlineCollectionState(
      entries: entries ?? this.entries,
      playlists: playlists ?? this.playlists,
      isLoading: isLoading ?? this.isLoading,
      isSyncing: isSyncing ?? this.isSyncing,
      syncDone: syncDone ?? this.syncDone,
      syncTotal: syncTotal ?? this.syncTotal,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// ASMR.one “收藏 / Favorites + 播放列表”集合。
///
/// 只同步收藏夹与播放列表里的作品，不再把所有打过分的作品都当成在线标记。
/// 评分/标记状态只作为作品的附加信息，用于星级筛选和展示。
class AsmrOnlineCollectionNotifier
    extends StateNotifier<AsmrOnlineCollectionState> {
  final Ref _ref;
  static const String _metaKey = 'asmr_online_collection_v1';
  static const String _lastSyncKey = 'asmr_online_collection_last_sync';
  static const String _likedSystemPlaylist = '__SYS_PLAYLIST_LIKED';

  AsmrOnlineCollectionNotifier(this._ref)
    : super(const AsmrOnlineCollectionState()) {
    load();
  }

  JasmrDatabase get _db => JasmrDatabase.instance;

  Future<void> load() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final raw = await _db.getMeta(_metaKey);
      final lastSyncRaw = await _db.getMeta(_lastSyncKey);
      var entries = <AsmrOnlineEntry>[];
      var playlists = <AsmrPlaylistRef>[];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final rawEntries = (decoded['entries'] as List?) ?? const [];
          entries = rawEntries
              .whereType<Map>()
              .map(
                (e) => AsmrOnlineEntry.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList(growable: false);
          final rawPlaylists = (decoded['playlists'] as List?) ?? const [];
          playlists = rawPlaylists
              .whereType<Map>()
              .map(
                (e) => AsmrPlaylistRef.fromJson(Map<String, dynamic>.from(e)),
              )
              .where((e) => e.id.isNotEmpty)
              .toList(growable: false);
        }
      }
      state = AsmrOnlineCollectionState(
        entries: entries,
        playlists: playlists,
        isLoading: false,
        lastSyncAt: DateTime.tryParse(lastSyncRaw ?? ''),
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  String _playlistDisplayName(String rawName) {
    if (rawName == _likedSystemPlaylist) return '我喜欢的';
    if (rawName == '__SYS_PLAYLIST_MARKED') return '想听';
    return rawName;
  }

  /// 手动同步 ASMR.one 的 Favourites（收藏页面）与全部播放列表内容。
  /// 返回同步到的作品数量。
  Future<int> sync() async {
    final auth = _ref.read(authProvider);
    if ((auth.host ?? '').isEmpty || (auth.token ?? '').isEmpty) {
      state = state.copyWith(error: 'ASMR.one 未登录，无法同步');
      return 0;
    }
    state = state.copyWith(
      isSyncing: true,
      clearError: true,
      syncDone: 0,
      syncTotal: 0,
    );
    try {
      final api = _ref.read(kikoeruApiServiceProvider);

// 1. 同步 ASMR.one 的 Favourites 页面内容。
      // 网站 /favourites 实际调用的是 /api/review：
      // - 默认「我的评价」= 不带 filter 的 /api/review
      // - 「我的进度」= 带 marked/listening/listened/replay/postponed 的 /api/review
      // 注意：没有 /api/favourites 这个旧接口，调用会 404。
      final favoriteWorksById = <int, Work>{};
      final reviewByWorkId = <int, Map<String, Object?>>{};
      const pageSize = 100;

      Future<void> fetchReviewPages(
        String? filter, {
        int maxPages = 50,
      }) async {
        for (var page = 1; page <= maxPages; page++) {
          final result = await api.getMyReviews(
            page: page,
            pageSize: pageSize,
            filter: filter,
          );
          final rawList =
              (result['works'] as List?) ??
              (result['reviews'] as List?) ??
              (result['data'] as List?) ??
              const [];
          if (rawList.isEmpty) break;
          for (final item in rawList) {
            if (item is! Map) continue;
            final workMap = item.containsKey('work') && item['work'] is Map
                ? Map<String, dynamic>.from(item['work'] as Map)
                : Map<String, dynamic>.from(item);
            try {
              final work = Work.fromJson(workMap);
              final rating =
                  (item['userRating'] as num?)?.toInt() ??
                  (item['rating'] as num?)?.toInt() ??
                  work.userRating ??
                  0;
              final state =
                  (item['progress'] as String?) ??
                  (item['state'] as String?) ??
                  work.progress ??
                  filter;
              favoriteWorksById[work.id] = work;
              final existing = reviewByWorkId[work.id];
              final existingRating = (existing?['rating'] as int?) ?? 0;
              final mergedRating = rating > 0 ? rating : existingRating;
              reviewByWorkId[work.id] = {
                'state': state ?? existing?['state'],
                'rating': mergedRating,
              };
            } catch (_) {}
          }
          if (rawList.length < pageSize) break;
        }
      }

      // 默认「我的评价」页
      await fetchReviewPages(null);
      // 「我的进度」各状态页；这些请求失败不影响已经拿到的评价数据。
      const reviewFilters = [
        'marked',
        'listening',
        'listened',
        'replay',
        'postponed',
      ];
      for (final filter in reviewFilters) {
        try {
          await fetchReviewPages(filter, maxPages: 10);
        } catch (_) {}
      }      // 3. 同步用户播放列表与每个播放列表里的作品。
      // 播放列表接口失败不影响已经同步到的 Favourites 内容。
      final playlistRefs = <AsmrPlaylistRef>[];
      final playlistIdSet = <String>{};
      const playlistPageSize = 96;
      try {
        for (var page = 1; page <= 20; page++) {
          final result = await api.getUserPlaylists(
            page: page,
            pageSize: playlistPageSize,
            filterBy: 'all',
          );
          final rawList = (result['playlists'] as List?) ?? const [];
          final playlists = rawList
              .whereType<Map>()
              .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
              .toList(growable: false);
          for (final playlist in playlists) {
            if (!playlistIdSet.add(playlist.id)) continue;
            playlistRefs.add(
              AsmrPlaylistRef(
                id: playlist.id,
                name: _playlistDisplayName(playlist.name),
              ),
            );
          }
          if (playlists.length < playlistPageSize) break;
        }
      } catch (_) {}

      final worksById = <int, Work>{...favoriteWorksById};
      final memberships = <int, Map<String, AsmrPlaylistRef>>{};
      AsmrPlaylistRef? likedRef;
      for (final playlist in playlistRefs) {
        if (playlist.name == '我喜欢的') {
          likedRef = playlist;
          break;
        }
      }
      // 系统“我喜欢的”就是 Favorites 收藏夹，直接把收藏作品归入该列表，
      // 避免重复请求一个可能非常大的播放列表。
      if (likedRef != null) {
        final liked = likedRef;
        for (final work in favoriteWorksById.values) {
          memberships.putIfAbsent(work.id, () => {})[liked.id] = liked;
        }
      }

      for (final playlist in playlistRefs) {
        // 系统“我喜欢的”已由 Favourites 页面覆盖。
        if (playlist.name == '我喜欢的') continue;
        const workPageSize = 96;
        try {
          for (var page = 1; page <= 100; page++) {
            final result = await api.getPlaylistWorks(
              playlistId: playlist.id,
              page: page,
              pageSize: workPageSize,
            );
            final rawList =
                (result['works'] as List?) ??
                (result['data'] as List?) ??
                const [];
            for (final item in rawList) {
              if (item is! Map) continue;
              try {
                final work = Work.fromJson(Map<String, dynamic>.from(item));
                worksById[work.id] = work;
                memberships
                    .putIfAbsent(work.id, () => {})[playlist.id] = playlist;
              } catch (_) {}
            }
            if (rawList.length < workPageSize) break;
          }
        } catch (_) {}
      }

      // 4. 组装条目：收藏夹与播放列表的并集。
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final entries = <AsmrOnlineEntry>[];
      for (final work in worksById.values) {
        final review = reviewByWorkId[work.id];
        final rating =
            (review?['rating'] as int?) ?? work.userRating ?? 0;
        entries.add(
          AsmrOnlineEntry(
            work: work,
            state: review?['state'] as String?,
            rating: rating,
            isFavorite: favoriteWorksById.containsKey(work.id),
            playlists: memberships[work.id]?.values.toList(growable: false) ??
                const [],
            updatedAt: nowMs,
          ),
        );
      }
      entries.sort((a, b) => b.work.id.compareTo(a.work.id));

      // 把「当前收藏 + 播放列表」的作品以及同作品不同语言的 RJ 号缓存到本地，
      // 相关推荐过滤时直接查内存集合，不再逐部请求详情。
      try {
        await _ref
            .read(asmrFamilyCacheProvider.notifier)
            .rebuildFromWorks(
              entries.map((e) => e.work).toList(growable: false),
              api,
              onProgress: (done, total) {
                if (!mounted) return;
                state = state.copyWith(syncDone: done, syncTotal: total);
              },
            );
        _ref.invalidate(recommendationProvider);
      } catch (_) {
        // 家族缓存失败不影响收藏与播放列表本身的同步结果。
      }

      await _db.setMeta(
        _metaKey,
        jsonEncode({
          'entries': entries.map((e) => e.toJson()).toList(),
          'playlists': playlistRefs.map((e) => e.toJson()).toList(),
        }),
      );
      final now = DateTime.now();
      await _db.setMeta(_lastSyncKey, now.toIso8601String());
      state = AsmrOnlineCollectionState(
        entries: entries,
        playlists: playlistRefs,
        isLoading: false,
        isSyncing: false,
        lastSyncAt: now,
      );
      return entries.length;
    } catch (e) {
      state = state.copyWith(
        isSyncing: false,
        syncDone: 0,
        syncTotal: 0,
        error: e.toString(),
      );
      return 0;
    }
  }
}

final asmrOnlineCollectionProvider =
    StateNotifierProvider<
      AsmrOnlineCollectionNotifier,
      AsmrOnlineCollectionState
    >((ref) {
      return AsmrOnlineCollectionNotifier(ref);
    });
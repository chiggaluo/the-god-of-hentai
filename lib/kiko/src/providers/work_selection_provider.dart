import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/playlist.dart';
import '../models/work.dart';
import '../services/jasmr_database.dart';
import '../utils/rj_code_utils.dart';
import 'auth_provider.dart';
import 'local_marks_provider.dart';

/// 统一的「作品是否已挑选」判断：
/// - ASMR.one 标记 / 评分（本地缓存 + 接口返回）
/// - ASMR.one 任意远程播放列表
/// - Japanese ASMR 本地播放列表
/// - 同一作品的不同语言版本（通过详情里的 other_language_editions 或标题归一化关联）
class WorkSelectionState {
  final Set<int> playlistWorkIds;
  final Set<String> playlistSourceIds;
  final Set<String> playlistTitleKeys;
  final Map<int, Set<String>> playlistIdsByWork;
  final Map<String, Set<String>> playlistIdsBySourceId;
  final Map<String, Set<String>> localPlaylistIdsByRefId;
  final Set<String> localPlaylistTitleKeys;
  final Map<int, Set<int>> familyIdsByWork;
  final bool remoteLoading;
  final bool remoteLoaded;
  final String? error;

  const WorkSelectionState({
    this.playlistWorkIds = const {},
    this.playlistSourceIds = const {},
    this.playlistTitleKeys = const {},
    this.playlistIdsByWork = const {},
    this.playlistIdsBySourceId = const {},
    this.localPlaylistIdsByRefId = const {},
    this.localPlaylistTitleKeys = const {},
    this.familyIdsByWork = const {},
    this.remoteLoading = false,
    this.remoteLoaded = false,
    this.error,
  });

  WorkSelectionState copyWith({
    Set<int>? playlistWorkIds,
    Set<String>? playlistSourceIds,
    Set<String>? playlistTitleKeys,
    Map<int, Set<String>>? playlistIdsByWork,
    Map<String, Set<String>>? playlistIdsBySourceId,
    Map<String, Set<String>>? localPlaylistIdsByRefId,
    Set<String>? localPlaylistTitleKeys,
    Map<int, Set<int>>? familyIdsByWork,
    bool? remoteLoading,
    bool? remoteLoaded,
    String? error,
  }) {
    return WorkSelectionState(
      playlistWorkIds: playlistWorkIds ?? this.playlistWorkIds,
      playlistSourceIds: playlistSourceIds ?? this.playlistSourceIds,
      playlistTitleKeys: playlistTitleKeys ?? this.playlistTitleKeys,
      playlistIdsByWork: playlistIdsByWork ?? this.playlistIdsByWork,
      playlistIdsBySourceId:
          playlistIdsBySourceId ?? this.playlistIdsBySourceId,
      localPlaylistIdsByRefId:
          localPlaylistIdsByRefId ?? this.localPlaylistIdsByRefId,
      localPlaylistTitleKeys:
          localPlaylistTitleKeys ?? this.localPlaylistTitleKeys,
      familyIdsByWork: familyIdsByWork ?? this.familyIdsByWork,
      remoteLoading: remoteLoading ?? this.remoteLoading,
      remoteLoaded: remoteLoaded ?? this.remoteLoaded,
      error: error,
    );
  }
}

class WorkSelectionNotifier extends StateNotifier<WorkSelectionState> {
  final Ref ref;
  Future<void>? _loadingFuture;

  WorkSelectionNotifier(this.ref) : super(const WorkSelectionState()) {
    unawaited(reloadLocalPlaylists());
  }

  static String normalizeSourceId(String? raw) {
    final value = (raw ?? '').trim().toUpperCase().replaceAll(' ', '');
    if (value.isEmpty) return '';
    // 优先统一成 RJ/BJ/VJ 等编号。
    return RjCodeUtils.extract(value) ?? value;
  }

  static final RegExp _langMarkerPattern = RegExp(
    r'(简体中文版?|簡體中文版?|简体中文字幕|簡體中文字幕|繁體中文版?|繁体中文版?|繁體中文字幕|中文字幕版?|中文版|简中版?|簡中版?|繁中版?|日文版?|日本語版?|日语版?|日語版?|中国語版?|中国语版?|英語版?|英语版?|英文版?|simplified\s*chinese|traditional\s*chinese|chinese|japanese|english|jpn|chs|cht|ja|zh|jp|cn)',
    caseSensitive: false,
  );

  static final RegExp _bracketPattern = RegExp(r'[\[【（(][^\[\]【】（）()]{0,32}[\]】）)]');

  /// 归一化标题，用于把同一作品的不同语言版本归到同一个 key。
  static String familyTitleKey(String? rawTitle) {
    var text = (rawTitle ?? '').trim();
    if (text.isEmpty) return '';
    final original = text;

    // 去掉仅含语言标记的括号段，例如 [简体中文版]、【繁體中文版】、（配音版）。
    text = text.replaceAllMapped(_bracketPattern, (match) {
      final inner = match.group(0) ?? '';
      final hasLang = _langMarkerPattern.hasMatch(inner);
      final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(inner);
      if (hasLang && hasCjk) return ' ';
      if (RegExp(
        r'^(simplified|traditional|chinese|japanese|english|chs|cht|ja|zh|jp|cn)$',
        caseSensitive: false,
      ).hasMatch(inner.replaceAll(RegExp(r'[\[\]【】（）()\s]'), ''))) {
        return ' ';
      }
      return inner;
    });
    text = text.replaceAll(_langMarkerPattern, ' ');
    text = text.replaceAll(RegExp(r'[\s\-_·:：/|~～]+'), '').toLowerCase();
    if (text.isEmpty) {
      return original.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    }
    return text;
  }

  Future<void> reloadLocalPlaylists() async {
    try {
      final rows = await JasmrDatabase.instance.getAllPlaylistItems();
      final byRef = <String, Set<String>>{};
      final titleKeys = <String>{};
      for (final row in rows) {
        final playlistId = (row['playlist_id'] ?? '').toString();
        if (playlistId.isEmpty) continue;
        final refId = normalizeSourceId(row['ref_id']?.toString());
        if (refId.isNotEmpty) {
          byRef.putIfAbsent(refId, () => <String>{}).add(playlistId);
        }
        final key = familyTitleKey(row['title']?.toString());
        if (key.isNotEmpty) titleKeys.add(key);
      }
      if (!mounted) return;
      state = state.copyWith(
        localPlaylistIdsByRefId: byRef,
        localPlaylistTitleKeys: titleKeys,
      );
    } catch (_) {
      // 本地歌单读取失败不影响远程歌单状态。
    }
  }

  Future<void> ensureLoaded({bool force = false}) {
    if (force) {
      _loadingFuture = null;
    }
    if (state.remoteLoaded && !force) return Future.value();
    if (_loadingFuture != null) return _loadingFuture!;
    final future = _loadRemote();
    _loadingFuture = future;
    return future.whenComplete(() {
      if (identical(_loadingFuture, future)) _loadingFuture = null;
    });
  }

  Future<void> _loadRemote() async {
    final auth = ref.read(authProvider);
    final host = (auth.host ?? '').trim();
    final token = (auth.token ?? '').trim();
    if (host.isEmpty || token.isEmpty) {
      // 未登录 ASMR.one 时仍可使用本地缓存与本地标记。
      if (mounted) {
        state = state.copyWith(
          remoteLoading: false,
          remoteLoaded: false,
          error: 'ASMR.one 未登录',
        );
      }
      return;
    }

    state = state.copyWith(remoteLoading: true, error: null);
    try {
      final api = ref.read(kikoeruApiServiceProvider);
      final playlists = <Playlist>[];
      const pageSize = 96;
      for (var page = 1; page <= 50; page++) {
        final result = await api.getUserPlaylists(
          page: page,
          pageSize: pageSize,
          filterBy: 'all',
        );
        final rawList = result['playlists'] as List? ?? const [];
        final batch = rawList
            .whereType<Map>()
            .map(
              (item) => Playlist.fromJson(
                Map<String, dynamic>.from(item),
              ),
            )
            .toList();
        playlists.addAll(batch);
        if (batch.length < pageSize) break;
      }

      final workIds = <int>{};
      final sourceIds = <String>{};
      final titleKeys = <String>{};
      final idsByWork = <int, Set<String>>{};
      final idsBySource = <String, Set<String>>{};

      // 并行抓取每个播放列表的全部作品，只保留 id / source_id / title。
      Future<void> loadPlaylist(Playlist playlist) async {
        var page = 1;
        var fetched = 0;
        while (page <= 30) {
          final response = await api.getPlaylistWorks(
            playlistId: playlist.id,
            page: page,
            pageSize: pageSize,
          );
          final works = response['works'] as List? ?? const [];
          for (final raw in works) {
            if (raw is! Map) continue;
            final workId = int.tryParse('${raw['id'] ?? ''}');
            if (workId != null) {
              workIds.add(workId);
              idsByWork.putIfAbsent(workId, () => <String>{}).add(playlist.id);
            }
            final sid = normalizeSourceId(raw['source_id']?.toString());
            if (sid.isNotEmpty) {
              sourceIds.add(sid);
              idsBySource.putIfAbsent(sid, () => <String>{}).add(playlist.id);
            }
            final tk = familyTitleKey(raw['title']?.toString());
            if (tk.isNotEmpty) titleKeys.add(tk);
          }
          fetched += works.length;
          final pagination = response['pagination'];
          final totalCount = pagination is Map
              ? (pagination['totalCount'] as num?)?.toInt()
              : null;
          if (works.isEmpty || works.length < pageSize) break;
          if (totalCount != null && fetched >= totalCount) break;
          page++;
        }
      }

      // 限制并发，避免一次开太多请求。
      var cursor = 0;
      Future<void> worker() async {
        while (true) {
          final index = cursor++;
          if (index >= playlists.length) return;
          try {
            await loadPlaylist(playlists[index]);
          } catch (_) {
            // 单个歌单失败不影响其他歌单。
          }
        }
      }

      final workerCount = playlists.length < 4 ? playlists.length : 4;
      if (workerCount > 0) {
        await Future.wait(List.generate(workerCount, (_) => worker()));
      }

      if (mounted) {
        state = state.copyWith(
          playlistWorkIds: workIds,
          playlistSourceIds: sourceIds,
          playlistTitleKeys: titleKeys,
          playlistIdsByWork: idsByWork,
          playlistIdsBySourceId: idsBySource,
          remoteLoading: false,
          remoteLoaded: true,
          error: null,
        );
      }
    } catch (e) {
      if (mounted) {
        state = state.copyWith(
          remoteLoading: false,
          remoteLoaded: false,
          error: e.toString(),
        );
      }
    }
  }

  /// 注册某作品及其所有语言版本（详情接口返回的 other_language_editions）。
  void registerWorkFamily(Work work) {
    final ids = <int>{work.id};
    for (final edition in work.otherLanguageEditions ?? const []) {
      ids.add(edition.id);
    }
    if (ids.length <= 1) return;

    final merged = <int, Set<int>>{...state.familyIdsByWork};
    final union = <int>{};
    for (final id in ids) {
      union.addAll(merged[id] ?? const <int>{});
    }
    union.addAll(ids);
    for (final id in union) {
      merged[id] = union;
    }
    state = state.copyWith(familyIdsByWork: merged);
  }

  void markPlaylistAdded(int workId, String playlistId, {String? sourceId}) {
    final ids = {...state.playlistWorkIds}..add(workId);
    final sids = {...state.playlistSourceIds};
    final byWork = <int, Set<String>>{...state.playlistIdsByWork};
    final bySource = <String, Set<String>>{...state.playlistIdsBySourceId};
    byWork.putIfAbsent(workId, () => <String>{}).add(playlistId);
    final sid = normalizeSourceId(sourceId);
    if (sid.isNotEmpty) {
      sids.add(sid);
      bySource.putIfAbsent(sid, () => <String>{}).add(playlistId);
    }
    state = state.copyWith(
      playlistWorkIds: ids,
      playlistSourceIds: sids,
      playlistIdsByWork: byWork,
      playlistIdsBySourceId: bySource,
    );
  }

  void markPlaylistRemoved(int workId, String playlistId, {String? sourceId}) {
    final byWork = <int, Set<String>>{...state.playlistIdsByWork};
    final set = {...(byWork[workId] ?? const <String>{})}..remove(playlistId);
    if (set.isEmpty) {
      byWork.remove(workId);
    } else {
      byWork[workId] = set;
    }
    final ids = {...state.playlistWorkIds};
    if (!byWork.containsKey(workId)) ids.remove(workId);
    // 注：同一 work 的 source_id 可能在别的歌单里；重新计算太贵，
    // 这里只更新计数相关字段，下次 ensureLoaded(force:true) 修正。
    state = state.copyWith(playlistWorkIds: ids, playlistIdsByWork: byWork);
    unawaited(ensureLoaded(force: true));
  }

  static bool isInPlaylist(
    WorkSelectionState state, {
    int? workId,
    String? sourceId,
    Iterable<int> extraIds = const [],
    Iterable<String> extraSourceIds = const [],
    String? title,
  }) {
    if (workId != null && state.playlistWorkIds.contains(workId)) return true;
    for (final id in extraIds) {
      if (state.playlistWorkIds.contains(id)) return true;
    }
    final sid = normalizeSourceId(sourceId);
    if (sid.isNotEmpty && state.playlistSourceIds.contains(sid)) return true;
    for (final extra in extraSourceIds) {
      final esid = normalizeSourceId(extra);
      if (esid.isEmpty) continue;
      if (state.playlistSourceIds.contains(esid)) return true;
      if (state.localPlaylistIdsByRefId.containsKey(esid)) return true;
    }
    if (sid.isNotEmpty && state.localPlaylistIdsByRefId.containsKey(sid)) {
      return true;
    }
    final key = familyTitleKey(title);
    if (key.isNotEmpty &&
        (state.playlistTitleKeys.contains(key) ||
            state.localPlaylistTitleKeys.contains(key))) {
      return true;
    }
    if (workId != null) {
      final family = state.familyIdsByWork[workId];
      if (family != null) {
        for (final id in family) {
          if (state.playlistWorkIds.contains(id)) return true;
        }
      }
    }
    return false;
  }

  /// 已加入的远程/本地播放列表名称（用于状态区提示）。
  Set<String> playlistLabelsFor({
    int? workId,
    String? sourceId,
    Iterable<int> extraIds = const [],
    Iterable<String> extraSourceIds = const [],
    String? title,
  }) {
    final ids = <String>{};
    if (workId != null) {
      ids.addAll(state.playlistIdsByWork[workId] ?? const <String>{});
    }
    for (final id in extraIds) {
      ids.addAll(state.playlistIdsByWork[id] ?? const <String>{});
    }
    final sid = normalizeSourceId(sourceId);
    if (sid.isNotEmpty) {
      ids.addAll(state.playlistIdsBySourceId[sid] ?? const <String>{});
      ids.addAll(state.localPlaylistIdsByRefId[sid] ?? const <String>{});
    }
    for (final extra in extraSourceIds) {
      final esid = normalizeSourceId(extra);
      if (esid.isEmpty) continue;
      ids.addAll(state.playlistIdsBySourceId[esid] ?? const <String>{});
      ids.addAll(state.localPlaylistIdsByRefId[esid] ?? const <String>{});
    }
    return ids;
  }
}

final workSelectionProvider =
    StateNotifierProvider<WorkSelectionNotifier, WorkSelectionState>((ref) {
      return WorkSelectionNotifier(ref);
    });

/// 把本地标记与播放列表组合成「该作品是否已经挑选过」。
bool isAsmrWorkMarked(
  Work work,
  LocalMarksState marks, {
  Iterable<int> extraIds = const [],
  Iterable<String> extraSourceIds = const [],
}) {
  if ((work.progress ?? '').trim().isNotEmpty) return true;
  if ((work.userRating ?? 0) > 0) return true;
  final workId = '${work.id}';
  final sid = WorkSelectionNotifier.normalizeSourceId(work.sourceId);
  final titleKey = WorkSelectionNotifier.familyTitleKey(work.title);
  final allExtraIds = extraIds.map((e) => '$e').toSet();
  final allExtraSids = extraSourceIds
      .map(WorkSelectionNotifier.normalizeSourceId)
      .where((e) => e.isNotEmpty)
      .toSet();

  for (final entry in marks.entries) {
    final active =
        (entry.state ?? '').trim().isNotEmpty || (entry.rating ?? 0) > 0;
    if (!active) continue;
    if (entry.isAsmr) {
      if (entry.refId == workId || allExtraIds.contains(entry.refId)) {
        return true;
      }
      final entryWork = entry.work;
      if (entryWork != null) {
        if (entryWork.id == work.id || extraIds.contains(entryWork.id)) {
          return true;
        }
        final esid = WorkSelectionNotifier.normalizeSourceId(
          entryWork.sourceId,
        );
        if (esid.isNotEmpty &&
            (esid == sid || allExtraSids.contains(esid))) {
          return true;
        }
        final eKey = WorkSelectionNotifier.familyTitleKey(entryWork.title);
        if (eKey.isNotEmpty && eKey == titleKey) return true;
      }
    }
    final refSid = WorkSelectionNotifier.normalizeSourceId(entry.refId);
    if (refSid.isNotEmpty &&
        (refSid == sid || allExtraSids.contains(refSid))) {
      return true;
    }
    final entryKey = WorkSelectionNotifier.familyTitleKey(entry.title);
    if (entryKey.isNotEmpty && entryKey == titleKey) return true;
  }
  return false;
}

bool isAsmrWorkSelected(
  Work work,
  LocalMarksState marks,
  WorkSelectionState selection, {
  Iterable<int> extraIds = const [],
  Iterable<String> extraSourceIds = const [],
}) {
  final extraIdList = <int>{...extraIds};
  final extraSidList = <String>{
    if ((work.sourceId ?? '').trim().isNotEmpty) work.sourceId!.trim(),
    ...extraSourceIds,
  };
  if (isAsmrWorkMarked(
    work,
    marks,
    extraIds: extraIdList,
    extraSourceIds: extraSidList,
  )) {
    return true;
  }
  return WorkSelectionNotifier.isInPlaylist(
    selection,
    workId: work.id,
    sourceId: work.sourceId,
    extraIds: extraIdList,
    extraSourceIds: extraSidList,
    title: work.title,
  );
}

bool isJasmrWorkSelected(
  String rjCode, {
  required String? title,
  required LocalMarksState marks,
  required WorkSelectionState selection,
  String? progress,
  int? rating,
}) {
  if ((progress ?? '').trim().isNotEmpty || (rating ?? 0) > 0) return true;
  final sid = WorkSelectionNotifier.normalizeSourceId(rjCode);
  final titleKey = WorkSelectionNotifier.familyTitleKey(title);
  for (final entry in marks.entries) {
    final active =
        (entry.state ?? '').trim().isNotEmpty || (entry.rating ?? 0) > 0;
    if (!active) continue;
    final entrySid = WorkSelectionNotifier.normalizeSourceId(entry.refId);
    if (sid.isNotEmpty && entrySid == sid) return true;
    final entryKey = WorkSelectionNotifier.familyTitleKey(entry.title);
    if (titleKey.isNotEmpty && entryKey == titleKey) return true;
  }
  return WorkSelectionNotifier.isInPlaylist(
    selection,
    sourceId: sid,
    title: title,
    extraSourceIds: [sid],
  );
}
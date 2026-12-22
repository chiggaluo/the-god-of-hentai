import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work.dart';
import '../services/jasmr_database.dart';
import '../services/kikoeru_api_service.dart' hide kikoeruApiServiceProvider;
import 'work_selection_provider.dart';

/// 本地缓存的 ASMR.one 作品家族记录：一部作品 + 它的所有语言版本。
class _FamilyRecord {
  final int id;
  final String? sourceId;
  final String title;
  final List<OtherLanguageEdition> editions;
  final bool editionsFetched;
  final int fetchedAtMs;

  const _FamilyRecord({
    required this.id,
    required this.sourceId,
    required this.title,
    required this.editions,
    required this.editionsFetched,
    required this.fetchedAtMs,
  });

  _FamilyRecord copyWithMeta(Work work) {
    final inline = work.otherLanguageEditions ?? const <OtherLanguageEdition>[];
    return _FamilyRecord(
      id: work.id,
      sourceId: work.sourceId ?? sourceId,
      title: work.title.isNotEmpty ? work.title : title,
      editions: inline.isNotEmpty ? inline : editions,
      editionsFetched: editionsFetched || inline.isNotEmpty,
      fetchedAtMs: fetchedAtMs,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'sourceId': sourceId,
    'title': title,
    'editionsFetched': editionsFetched,
    'fetchedAtMs': fetchedAtMs,
    'editions': editions
        .map(
          (e) => {
            'id': e.id,
            'lang': e.lang,
            'title': e.title,
            'source_id': e.sourceId,
            'is_original': e.isOriginal,
            'source_type': e.sourceType,
          },
        )
        .toList(growable: false),
  };

  factory _FamilyRecord.fromJson(Map<String, dynamic> json) {
    final rawEditions = (json['editions'] as List?) ?? const [];
    final editions = <OtherLanguageEdition>[];
    for (final raw in rawEditions) {
      if (raw is! Map) continue;
      try {
        editions.add(
          OtherLanguageEdition.fromJson(Map<String, dynamic>.from(raw)),
        );
      } catch (_) {}
    }
    return _FamilyRecord(
      id: (json['id'] as num?)?.toInt() ?? 0,
      sourceId: json['sourceId'] as String?,
      title: '${json['title'] ?? ''}',
      editions: editions,
      editionsFetched: json['editionsFetched'] == true,
      fetchedAtMs: (json['fetchedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 已同步的 ASMR.one 收藏 / 播放列表作品索引。
///
/// 相关推荐只需要判断「候选作品是否已经挑选过（含其它语言版本）」，
/// 这个索引把作品自身 + 所有其它语言版本的 id / RJ 号 / 标题归一化 key
/// 都放进内存集合里，过滤时无需再发任何网络请求。
class AsmrFamilyCacheState {
  final Set<int> workIds;
  final Set<String> sourceIds;
  final Set<String> titleKeys;
  final Map<int, Set<int>> familyIdsByWork;
  final Map<int, Set<String>> familySourceIdsByWork;
  final bool loaded;
  final int workCount;
  final int editionCount;
  final DateTime? updatedAt;

  const AsmrFamilyCacheState({
    this.workIds = const {},
    this.sourceIds = const {},
    this.titleKeys = const {},
    this.familyIdsByWork = const {},
    this.familySourceIdsByWork = const {},
    this.loaded = false,
    this.workCount = 0,
    this.editionCount = 0,
    this.updatedAt,
  });

  bool matchesWork(Work work) {
    if (workIds.contains(work.id)) return true;
    final sid = WorkSelectionNotifier.normalizeSourceId(work.sourceId);
    if (sid.isNotEmpty && sourceIds.contains(sid)) return true;
    final key = WorkSelectionNotifier.familyTitleKey(work.title);
    if (key.isNotEmpty && titleKeys.contains(key)) return true;
    final family = familyIdsByWork[work.id];
    if (family != null && family.any(workIds.contains)) return true;
    return false;
  }

  Set<int> familyIdsFor(int workId) => familyIdsByWork[workId] ?? const {};
}

class AsmrFamilyCacheNotifier extends StateNotifier<AsmrFamilyCacheState> {
  AsmrFamilyCacheNotifier() : super(const AsmrFamilyCacheState()) {
    unawaited(load());
  }

  static const String _metaKey = 'asmr_work_family_cache_v1';
  static const Duration _staleAfter = Duration(days: 7);

  final Map<int, _FamilyRecord> _records = {};
  Future<void>? _loadFuture;
  bool _loaded = false;

  JasmrDatabase get _db => JasmrDatabase.instance;

  Future<void> load() {
    if (_loaded) return Future.value();
    final existing = _loadFuture;
    if (existing != null) return existing;
    final future = _load();
    _loadFuture = future;
    return future.whenComplete(() {
      if (identical(_loadFuture, future)) _loadFuture = null;
    });
  }

  Future<void> _load() async {
    DateTime? updatedAt;
    try {
      final raw = await _db.getMeta(_metaKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final rawRecords = (decoded['records'] as List?) ?? const [];
          for (final item in rawRecords) {
            if (item is! Map) continue;
            final record = _FamilyRecord.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (record.id > 0) _records[record.id] = record;
          }
          updatedAt = DateTime.tryParse('${decoded['updatedAt'] ?? ''}');
        }
      }
    } catch (_) {
      _records.clear();
    }
    _loaded = true;
    if (mounted) {
      state = _buildState(_records, updatedAt: updatedAt);
    }
  }

  AsmrFamilyCacheState _buildState(
    Map<int, _FamilyRecord> records, {
    DateTime? updatedAt,
  }) {
    final workIds = <int>{};
    final sourceIds = <String>{};
    final titleKeys = <String>{};
    final familyIds = <int, Set<int>>{};
    final familySids = <int, Set<String>>{};
    var editionCount = 0;

    void addKeys(
      Iterable<int> ids,
      Iterable<String?> rawSids,
      Iterable<String> titles,
      Set<int> allIds,
      Set<String> allSids,
      Set<String> allKeys,
    ) {
      for (final id in ids) {
        if (id > 0) {
          allIds.add(id);
          workIds.add(id);
        }
      }
      for (final raw in rawSids) {
        final sid = WorkSelectionNotifier.normalizeSourceId(raw);
        if (sid.isNotEmpty) {
          allSids.add(sid);
          sourceIds.add(sid);
        }
      }
      for (final title in titles) {
        final key = WorkSelectionNotifier.familyTitleKey(title);
        if (key.isNotEmpty) {
          allKeys.add(key);
          titleKeys.add(key);
        }
      }
    }

    for (final record in records.values) {
      final ids = <int>{record.id};
      final sids = <String>{};
      final keys = <String>{};
      addKeys(
        [record.id],
        [record.sourceId],
        [record.title],
        ids,
        sids,
        keys,
      );
      for (final edition in record.editions) {
        editionCount++;
        addKeys(
          [edition.id],
          [edition.sourceId],
          [edition.title],
          ids,
          sids,
          keys,
        );
      }
      for (final id in ids) {
        familyIds[id] = ids;
        familySids[id] = sids;
      }
    }

    return AsmrFamilyCacheState(
      workIds: workIds,
      sourceIds: sourceIds,
      titleKeys: titleKeys,
      familyIdsByWork: familyIds,
      familySourceIdsByWork: familySids,
      loaded: true,
      workCount: records.length,
      editionCount: editionCount,
      updatedAt: updatedAt,
    );
  }

  /// 用当前同步到的收藏 / 播放列表作品刷新本地缓存。
  ///
  /// 只对缓存中没有（或已过期）的作品补抓一次详情以取得其它语言 RJ 号；
  /// 局域网/网络失败时保留作品自身 key，不影响相关推荐过滤。
  Future<void> rebuildFromWorks(
    List<Work> works,
    KikoeruApiService api, {
    void Function(int done, int total)? onProgress,
  }) async {
    await load();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final next = <int, _FamilyRecord>{};
    final queue = <Work>[];
    final seen = <int>{};
    for (final work in works) {
      if (!seen.add(work.id)) continue;
      final inline = work.otherLanguageEditions ?? const <OtherLanguageEdition>[];
      final prev = _records[work.id];
      final isStale =
          prev == null ||
          !prev.editionsFetched ||
          nowMs - prev.fetchedAtMs > _staleAfter.inMilliseconds;
      if (inline.isNotEmpty) {
        next[work.id] = _FamilyRecord(
          id: work.id,
          sourceId: work.sourceId,
          title: work.title,
          editions: inline,
          editionsFetched: true,
          fetchedAtMs: nowMs,
        );
      } else if (!isStale) {
        next[work.id] = prev.copyWithMeta(work);
      } else {
        next[work.id] = _FamilyRecord(
          id: work.id,
          sourceId: work.sourceId,
          title: work.title,
          editions: prev?.editions ?? const [],
          editionsFetched: false,
          fetchedAtMs: nowMs,
        );
        queue.add(work);
      }
    }

    final total = queue.length;
    if (total == 0) {
      onProgress?.call(0, 0);
    } else {
      onProgress?.call(0, total);
      var done = 0;
      var cursor = 0;
      Future<void> worker() async {
        while (true) {
          final index = cursor++;
          if (index >= total) return;
          final source = queue[index];
          try {
            final json = await api.getWork(source.id);
            final detail = Work.fromJson(json);
            next[source.id] = _FamilyRecord(
              id: source.id,
              sourceId: detail.sourceId ?? source.sourceId,
              title: detail.title.isNotEmpty ? detail.title : source.title,
              editions:
                  detail.otherLanguageEditions ?? const <OtherLanguageEdition>[],
              editionsFetched: true,
              fetchedAtMs: nowMs,
            );
          } catch (_) {
            // 单部作品失败不阻塞同步；保留当前记录，下次同步再补。
            next[source.id] = _FamilyRecord(
              id: source.id,
              sourceId: source.sourceId,
              title: source.title,
              editions: next[source.id]?.editions ?? const [],
              editionsFetched: false,
              fetchedAtMs: nowMs,
            );
          }
          done++;
          onProgress?.call(done, total);
        }
      }

      final workers = min(4, total);
      await Future.wait(List.generate(workers, (_) => worker()));
    }

    _records
      ..clear()
      ..addAll(next);
    final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    if (mounted) {
      state = _buildState(_records, updatedAt: now);
    }
    try {
      await _db.setMeta(
        _metaKey,
        jsonEncode({
          'updatedAt': now.toIso8601String(),
          'records': _records.values.map((e) => e.toJson()).toList(),
        }),
      );
    } catch (_) {
      // 本地缓存写入失败不影响本次会话内的过滤。
    }
  }
}

final asmrFamilyCacheProvider =
    StateNotifierProvider<AsmrFamilyCacheNotifier, AsmrFamilyCacheState>((ref) {
      return AsmrFamilyCacheNotifier();
    });
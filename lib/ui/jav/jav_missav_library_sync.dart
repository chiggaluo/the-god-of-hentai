import 'dart:convert';

import '../../hanime/hanime_library.dart';
import '../../models.dart';
import 'jav_api.dart';
import 'jav_local_snapshot.dart';
import 'jav_models.dart';
import 'jav_store.dart';

class JavMissavSyncResult {
  const JavMissavSyncResult({
    required this.listCount,
    required this.matchedCount,
    required this.workCount,
  });

  final int listCount;
  final int matchedCount;
  final int workCount;

  int get unmatchedCount =>
      workCount > matchedCount ? workCount - matchedCount : 0;
}

/// 把 JavDB 已同步到本地的账号清单映射到 MissAV，并写入「我的喜爱」的播放列表。
///
/// 每个 JavDB 清单会对应一个同名播放列表，列表内保存 MissAV 作品快照；
/// 同时把 MissAV 详情写入本地详情缓存，后续打开详情或随机播放可直接命中。
class JavMissavLibrarySync {
  const JavMissavLibrarySync._();

  static const _mappingKey = 'jav_missav_library_map_v1';

  static Future<Map<String, String>> _readMapping() async {
    final raw = await JavMetaStore.read(_mappingKey);
    if (raw == null || raw.trim().isEmpty) return <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      return {
        for (final entry in decoded.entries)
          if (entry.key.toString().trim().isNotEmpty &&
              entry.value.toString().trim().isNotEmpty)
            entry.key.toString(): entry.value.toString(),
      };
    } catch (_) {
      return <String, String>{};
    }
  }

  static Future<void> _writeMapping(Map<String, String> mapping) {
    return JavMetaStore.write(_mappingKey, jsonEncode(mapping));
  }

  /// 查询某个 JavDB / JavLib 作品已同步到的 MissAV 本地详情。
  static Future<JavWork?> lookupSyncedWork(String originalWorkId) async {
    final id = originalWorkId.trim();
    if (id.isEmpty) return null;
    final mapping = await _readMapping();
    final missavId = mapping[id];
    if (missavId == null || missavId.trim().isEmpty) return null;
    return JavLocalSnapshotService.readDetail(missavId);
  }

  /// 同步本地已缓存的 JavDB 账号清单到「我的喜爱」播放列表。
  static Future<JavMissavSyncResult> syncToLibrary(
    HanimeLibraryStore library, {
    void Function(String text)? onProgress,
  }) async {
    final lists = await JavLocalSnapshotService.readAccountLists();
    if (lists.isEmpty) {
      throw StateError('本地没有 JavDB 清单，请先在 JavDB「我的清单」点击同步清单');
    }

    final mapping = await _readMapping();
    var workCount = 0;
    var matchedCount = 0;

    for (var listIndex = 0; listIndex < lists.length; listIndex++) {
      final list = lists[listIndex];
      final title = list.title.trim().isEmpty ? 'JavDB 清单' : list.title.trim();
      final works = await JavLocalSnapshotService.readListWorks(list);
      if (works.isEmpty) {
        onProgress?.call('正在同步「$title」0/0');
        continue;
      }

      workCount += works.length;
      final matched = List<JavWork?>.filled(works.length, null);
      var cursor = 0;
      var done = 0;
      onProgress?.call('正在同步「$title」0/${works.length}');

      Future<void> worker() async {
        while (true) {
          final index = cursor++;
          if (index >= works.length) return;
          final origin = works[index];
          try {
            final found = await _resolveMissav(
              origin,
            ).timeout(const Duration(seconds: 40));
            if (found != null) {
              await JavLocalSnapshotService.saveDetail(found);
              mapping[origin.id] = found.id;
              matched[index] = found;
            }
          } catch (_) {
            // 单部识别失败不影响整个清单同步。
          }
          done++;
          onProgress?.call('正在同步「$title」$done/${works.length}');
          await Future<void>.delayed(Duration.zero);
        }
      }

      final workerCount = works.length < 4 ? works.length : 4;
      await Future.wait(List.generate(workerCount, (_) => worker()));

      final seen = <String>{};
      final dramas = <Drama>[];
      for (final work in matched.whereType<JavWork>()) {
        if (!seen.add(work.id)) continue;
        dramas.add(_workToDrama(work));
      }
      matchedCount += dramas.length;

      if (dramas.isNotEmpty) {
        await library.replacePlaylistItemsByName(title, dramas);
      }
    }

    await _writeMapping(mapping);
    return JavMissavSyncResult(
      listCount: lists.length,
      matchedCount: matchedCount,
      workCount: workCount,
    );
  }

  static Future<JavWork?> _resolveMissav(JavWork origin) async {
    final code = origin.displayCode.trim();
    if (code.isNotEmpty) {
      try {
        final detail = await JavApiService.resolveMissavForCode(code);
        if (detail.playlist != null && detail.work.id.isNotEmpty) {
          return detail.work;
        }
      } catch (_) {}
    }
    final title = origin.title.trim();
    if (title.isNotEmpty) {
      try {
        final detail = await JavApiService.resolveMissavForTitle(title);
        if (detail.playlist != null && detail.work.id.isNotEmpty) {
          return detail.work;
        }
      } catch (_) {}
    }
    return null;
  }

  static Drama _workToDrama(JavWork work) {
    final code = work.displayCode.trim();
    return Drama(
      id: work.id,
      source: 'missav',
      sourceId: code,
      title: work.title.trim().isEmpty ? code : work.title.trim(),
      description: work.description,
      cover: work.cover,
      episodes: 1,
      category: 'MissAV',
      heat: work.wantCount,
      views: work.watchedCount,
      onlineDate: work.date,
      score: work.score,
      tags: work.tags,
      badge: 'MissAV',
    );
  }

  /// 当本地详情快照缺失时，根据播放列表里的 MissAV 作品快照重建可打开详情的占位数据。
  static JavWork dramaToJavWork(Drama drama) {
    final rawCode = drama.sourceId.trim().isNotEmpty
        ? drama.sourceId.trim()
        : drama.id.startsWith('missav:')
        ? drama.id.substring('missav:'.length)
        : '';
    final code = normalizeJavCode(rawCode);
    return JavWork(
      id: drama.id.startsWith('missav:') || code.isEmpty
          ? drama.id
          : 'missav:$code',
      source: 'missav',
      code: code,
      title: drama.title,
      cover: drama.cover,
      pageUrl: code.isEmpty
          ? ''
          : '${JavApiService.missavBase}/dm247/cn/${Uri.encodeComponent(code.toLowerCase())}',
      date: drama.onlineDate,
      description: drama.description,
      score: drama.score,
      tags: drama.tags,
      wantCount: drama.heat,
      watchedCount: drama.views,
    );
  }
}

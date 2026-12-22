import 'dart:convert';

import 'jav_api.dart';
import 'jav_models.dart';
import 'jav_store.dart';
import 'jav_web.dart';
import 'javdb_source.dart';

class JavDbSyncResult {
  const JavDbSyncResult({
    required this.wantCount,
    required this.listCount,
    required this.listWorkCount,
  });

  final int wantCount;
  final int listCount;
  final int listWorkCount;
}

/// JavDB 账号清单与作品详情的本地快照，以及 JavLib 本地收藏的详情本地化。
class JavLocalSnapshotService {
  const JavLocalSnapshotService._();

  static Future<DateTime?> readWantSyncedAt() async {
    final raw = await JavMetaStore.read(JavMetaStore.javdbWantSyncedAtKey);
    return DateTime.tryParse((raw ?? '').trim());
  }

  static Future<DateTime?> readListsSyncedAt() async {
    final raw = await JavMetaStore.read(JavMetaStore.javdbListsSyncedAtKey);
    return DateTime.tryParse((raw ?? '').trim());
  }

  static Future<List<JavWork>> readWantWatch() {
    return JavMetaStore.readWorks(JavMetaStore.javdbWantSnapshotKey);
  }

  static Future<void> _saveWantWatch(List<JavWork> works) async {
    await JavMetaStore.writeWorks(JavMetaStore.javdbWantSnapshotKey, works);
    await JavMetaStore.write(
      JavMetaStore.javdbWantSyncedAtKey,
      DateTime.now().toIso8601String(),
    );
  }

  static Future<List<JavListItem>> readAccountLists() async {
    final raw = await JavMetaStore.read(JavMetaStore.javdbListsSnapshotKey);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => JavListItem.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.title.isNotEmpty && e.url.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _saveAccountLists(List<JavListItem> lists) async {
    await JavMetaStore.write(
      JavMetaStore.javdbListsSnapshotKey,
      jsonEncode(lists.map((e) => e.toJson()).toList(growable: false)),
    );
    await JavMetaStore.write(
      JavMetaStore.javdbListsSyncedAtKey,
      DateTime.now().toIso8601String(),
    );
  }

  static String _listKey(JavListItem list) =>
      list.id.isNotEmpty ? list.id : list.url;

  static Future<List<JavWork>> readListWorks(JavListItem list) {
    return JavMetaStore.readWorks(
      JavMetaStore.listWorksKey(_listKey(list)),
    );
  }

  static Future<void> _saveListWorks(
    JavListItem list,
    List<JavWork> works,
  ) {
    return JavMetaStore.writeWorks(
      JavMetaStore.listWorksKey(_listKey(list)),
      works,
    );
  }

  static Future<JavWork?> readDetail(String workId) async {
    if (workId.trim().isEmpty) return null;
    final raw = await JavMetaStore.read(
      JavMetaStore.localDetailKey(workId),
    );
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final work = JavWork.fromJson(Map<String, dynamic>.from(decoded));
      return work.id.isEmpty ? null : work;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveDetail(JavWork work) {
    return JavMetaStore.write(
      JavMetaStore.localDetailKey(work.id),
      jsonEncode(work.toJson()),
    );
  }

  static Future<JavWork?> _fetchDetail(
    JavWork work, {
    required String cookie,
    required String userAgent,
  }) async {
    switch (work.source) {
      case 'javdb':
        try {
          return await JavApiService.fetchJavDbDetail(
            work,
            cookie: cookie,
            userAgent: userAgent,
          );
        } catch (_) {}
        try {
          return await JavDbReadOnlySource.fetchDetail(work);
        } catch (_) {}
        return null;
      case 'javlib':
        final url = work.pageUrl.trim();
        if (url.isEmpty) return null;
        try {
          final fetched = await JavLibBridge.instance.tryFetch(url);
          if (fetched == null) return null;
          return JavApiService.parseJavLibDetailWithFallback(
            fetched.html,
            fetched.url,
            work,
          );
        } catch (_) {
          return null;
        }
      case 'missav':
        try {
          final detail = await JavApiService.fetchMissavDetail(work);
          return detail.work;
        } catch (_) {
          return null;
        }
      default:
        return work;
    }
  }

  /// 把单个作品详情本地化；已有本地详情时默认直接复用。
  static Future<JavWork> localizeForSave(
    JavWork work, {
    String cookie = '',
    String userAgent = '',
    bool force = false,
  }) async {
    if (!force) {
      final cached = await readDetail(work.id);
      if (cached != null) return cached;
    }
    final fetched = await _fetchDetail(
      work,
      cookie: cookie,
      userAgent: userAgent,
    );
    if (fetched != null) {
      await saveDetail(fetched);
      return fetched;
    }
    final cached = await readDetail(work.id);
    if (cached != null) return cached;
    // 详情页抓取失败时也把列表里已有的番号/标题/封面写入本地，
    // 保证离线打开清单作品时不是空白页。
    if (work.id.trim().isNotEmpty) {
      await saveDetail(work);
    }
    return work;
  }

  static Future<List<JavWork>> _localizeList(
    List<JavWork> works, {
    required String cookie,
    required String userAgent,
    required String label,
    void Function(String text)? onProgress,
  }) async {
    if (works.isEmpty) return const [];
    final results = List<JavWork?>.filled(works.length, null);
    var cursor = 0;
    var done = 0;
    final total = works.length;
    onProgress?.call('正在本地化「$label」0/$total');
    Future<void> worker() async {
      while (true) {
        final index = cursor++;
        if (index >= total) return;
        final item = works[index];
        var localized = item;
        try {
          localized = await localizeForSave(
            item,
            cookie: cookie,
            userAgent: userAgent,
            force: true,
          );
        } catch (_) {}
        results[index] = localized;
        done++;
        onProgress?.call('正在本地化「$label」$done/$total');
      }
    }

    final workerCount = total < 4 ? total : 4;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results.whereType<JavWork>().toList(growable: false);
  }

  static Future<List<JavWork>> _fetchAllWantWatch({
    required String cookie,
    required String userAgent,
  }) async {
    final all = <JavWork>[];
    final seen = <String>{};
    var page = 1;
    String nextPageUrl = '';
    while (page <= 100) {
      final result = page == 1
          ? await JavApiService.fetchJavDbWantWatch(
              page: 1,
              cookie: cookie,
              userAgent: userAgent,
            )
          : await JavApiService.fetchJavDbPage(
              nextPageUrl,
              cookie: cookie,
              userAgent: userAgent,
            );
      for (final work in result.works) {
        if (seen.add(work.id)) all.add(work);
      }
      if (result.nextPageUrl.trim().isEmpty) break;
      nextPageUrl = result.nextPageUrl;
      page++;
    }
    return all;
  }

  static Future<List<JavWork>> _fetchAllListWorks(
    JavListItem list, {
    required String cookie,
    required String userAgent,
  }) async {
    final all = <JavWork>[];
    final seen = <String>{};
    var page = 1;
    String nextPageUrl = '';
    while (page <= 100) {
      final result = page == 1
          ? await JavApiService.fetchJavDbListWorks(
              list,
              cookie: cookie,
              userAgent: userAgent,
              page: 1,
            )
          : await JavApiService.fetchJavDbPage(
              nextPageUrl,
              cookie: cookie,
              userAgent: userAgent,
            );
      for (final work in result.works) {
        if (seen.add(work.id)) all.add(work);
      }
      if (result.nextPageUrl.trim().isEmpty) break;
      nextPageUrl = result.nextPageUrl;
      page++;
    }
    return all;
  }

  /// 同步 JavDB 账号的「我想看的」和「我的清单」，逐项抓取详情并本地化。
  static Future<JavDbSyncResult> syncJavDbAccount({
    required String cookie,
    required String userAgent,
    void Function(String text)? onProgress,
  }) async {
    if (cookie.trim().isEmpty) throw const JavAuthRequiredException();
    onProgress?.call('正在读取「我想看的」…');
    final wantRaw = await _fetchAllWantWatch(
      cookie: cookie,
      userAgent: userAgent,
    );
    final wantLocalized = await _localizeList(
      wantRaw,
      cookie: cookie,
      userAgent: userAgent,
      label: '我想看的',
      onProgress: onProgress,
    );
    final wantSaved = wantLocalized
        .map((e) => e.copyWith(wantWatched: true))
        .toList(growable: false);
    await _saveWantWatch(wantSaved);

    onProgress?.call('正在读取账号清单…');
    List<JavListItem> lists;
    try {
      lists = await JavApiService.fetchJavDbLists(
        cookie: cookie,
        userAgent: userAgent,
      );
    } on JavAuthRequiredException {
      rethrow;
    } catch (e) {
      throw JavApiException(
        '「我想看的」已保存，但「我的清单」读取失败：'
        '${javErrorMessage(e, fallback: '请稍后重试')}',
      );
    }
    final savedLists = <JavListItem>[];
    var listWorkCount = 0;
    for (var i = 0; i < lists.length; i++) {
      final list = lists[i];
      onProgress?.call(
        '正在读取清单 ${i + 1}/${lists.length}：${list.title}',
      );
      List<JavWork> rawWorks;
      try {
        rawWorks = await _fetchAllListWorks(
          list,
          cookie: cookie,
          userAgent: userAgent,
        );
      } on JavAuthRequiredException {
        rethrow;
      } catch (e) {
        throw JavApiException(
          '读取清单「${list.title}」失败：'
          '${javErrorMessage(e, fallback: '请稍后重试')}',
        );
      }
      final expectedCount = int.tryParse(list.count.trim());
      if (rawWorks.isEmpty && (expectedCount ?? 0) > 0) {
        throw JavApiException(
          '读取清单「${list.title}」失败：页面未返回作品，'
          '请重新登录或完成 Cloudflare 验证后重试',
        );
      }
      final localized = await _localizeList(
        rawWorks,
        cookie: cookie,
        userAgent: userAgent,
        label: list.title,
        onProgress: onProgress,
      );
      await _saveListWorks(list, localized);
      listWorkCount += localized.length;
      savedLists.add(
        JavListItem(
          title: list.title,
          url: list.url,
          count: '${localized.length}',
        ),
      );
    }
    await _saveAccountLists(savedLists);
    return JavDbSyncResult(
      wantCount: wantSaved.length,
      listCount: savedLists.length,
      listWorkCount: listWorkCount,
    );
  }
}
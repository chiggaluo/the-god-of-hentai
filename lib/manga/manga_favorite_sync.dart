import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'eh_client.dart';
import 'manga_models.dart';
import 'manga_store.dart';

/// 收藏夹同步服务：
/// - 只写回原有 `0-...` ~ `9-...` 编号卡池，不生成 `fav-N` 子池；
/// - 按 gid 去重、只增不删；全量识别完整翻页后才对齐取消收藏；
/// - 通过 `favoritePoolSyncState` 记录“上次同步的站点收藏 gid”，
///   全量对齐时只移除上次由站点同步进来的条目，TXT 导入的本地条目不动；
/// - 每页新增后立即保存，中断也会保留已新增条目，未完成分类不做删除。
class MangaFavoriteSyncService extends ChangeNotifier {
  MangaFavoriteSyncService._();

  static final MangaFavoriteSyncService instance = MangaFavoriteSyncService._();

  bool running = false;
  bool stopping = false;
  String progressText = '';
  String? lastResult;

  final List<Map<String, dynamic>> recentAdded = [];

  void requestStop() {
    if (running) {
      stopping = true;
      notifyListeners();
    }
  }

  static int? numberedCategoryOfPool(String name) {
    final m = RegExp(r'^\s*(\d)\s*[-_]').firstMatch(name);
    if (m == null) return null;
    final i = int.tryParse(m.group(1)!);
    if (i == null || i < 0 || i > 9) return null;
    return i;
  }

  int? _gidOfUrl(String url) {
    final m = RegExp(r'/g/(\d+)/').firstMatch(url);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  Future<Map<String, dynamic>> _loadState() async {
    final raw = await JhentaiStore.instance.readRawConfig(
      'favoritePoolSyncState',
    );
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _saveState(Map<String, dynamic> state) async {
    await JhentaiStore.instance.writeRawConfig(
      'favoritePoolSyncState',
      jsonEncode(state),
    );
  }

  Future<List<Map<String, dynamic>>> loadRecentAdded() async {
    final state = await _loadState();
    final list = state['lastAdded'];
    if (list is List) {
      final out = list
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      recentAdded
        ..clear()
        ..addAll(out);
      return out;
    }
    return const [];
  }

  Future<void> syncFavorites({required bool full}) async {
    if (running) {
      lastResult = '收藏同步已经在进行中，请稍候。';
      notifyListeners();
      return;
    }
    final snap = await JhentaiStore.instance.loadSnapshot(force: true);
    if (!snap.isLoggedIn) {
      lastResult = '请先在「我的 → 漫画设置 → 账户」登录后再同步收藏夹。';
      notifyListeners();
      return;
    }
    final pools = List<MangaRandomPool>.from(snap.randomPools);
    final catToPool = <int, int>{};
    for (var i = 0; i < pools.length; i++) {
      final cat = numberedCategoryOfPool(pools[i].name);
      if (cat != null) catToPool.putIfAbsent(cat, () => i);
    }
    if (catToPool.isEmpty) {
      lastResult =
          '没有找到 0-... 到 9-... 的编号卡池。请先在原版 JHenTai 导入 10 个 TXT 卡池，或手动创建以「0-」到「9-」开头的卡池。';
      notifyListeners();
      return;
    }

    running = true;
    stopping = false;
    lastResult = null;
    progressText = '准备同步收藏夹…';
    notifyListeners();

    final state = await _loadState();
    final addedLog = <Map<String, dynamic>>[];
    final prevRecent = (state['lastAdded'] is List)
        ? (state['lastAdded'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];
    var totalAdded = 0;
    var totalPages = 0;
    var totalRequests = 0;
    var interrupted = false;
    var completedCats = 0;
    final totalCats = catToPool.length;
    final startedAt = DateTime.now().millisecondsSinceEpoch;

    try {
      final ordered = catToPool.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      for (final entry in ordered) {
        if (stopping) {
          interrupted = true;
          break;
        }
        final cat = entry.key;
        final poolIdx = entry.value;
        var pool = pools[poolIdx];
        final seenOnSite = <int>{};
        final existingGids = pool.galleries
            .map(_gidOfUrl)
            .whereType<int>()
            .toSet();
        final newUrls = <String>[];
        String? next;
        var page = 0;
        var categoryComplete = false;
        var pagesWithoutNew = 0;
        final maxPages = full ? 500 : 12;

        while (page < maxPages) {
          if (stopping) {
            interrupted = true;
            break;
          }
          page++;
          totalPages++;
          totalRequests++;
          progressText =
              '同步「${pool.name}」· 第 $page 页 · 请求 $totalRequests 次 · 新增 $totalAdded 部';
          notifyListeners();
          MangaPageResult result;
          try {
            result = await EhClient.instance.fetchFavorites(
              categoryIndex: cat,
              nextGid: next,
            );
          } catch (e) {
            interrupted = true;
            progressText = '同步中断：$e';
            break;
          }
          var newOnPage = 0;
          for (final g in result.galleries) {
            if (!seenOnSite.add(g.gid)) continue;
            if (existingGids.add(g.gid)) {
              final url = g.galleryUrl.isNotEmpty
                  ? g.galleryUrl
                  : 'https://exhentai.org/g/${g.gid}/${g.token}/';
              newUrls.add(url);
              newOnPage++;
              addedLog.add({
                'gid': g.gid,
                'url': url,
                'pool': pool.name,
                'time': DateTime.now().toIso8601String(),
              });
            }
          }
          next = result.nextGid;
          if (newOnPage > 0) {
            // 每页新增立即写回，保证中断也保留。
            final addedNow = newUrls.length;
            pools[poolIdx] = MangaRandomPool(
              name: pool.name,
              galleries: [...pool.galleries, ...newUrls],
            );
            pool = pools[poolIdx];
            totalAdded += addedNow;
            newUrls.clear();
            await JhentaiStore.instance.updateRandomPoolConfig(pools: pools);
          }
          if (newOnPage == 0)
            pagesWithoutNew++;
          else
            pagesWithoutNew = 0;
          if (next == null || result.galleries.isEmpty) {
            categoryComplete = true;
            break;
          }
          if (!full && pagesWithoutNew >= 2) {
            // 快速识别：连续两页没有新增就提前结束该分类（视为已追平）。
            categoryComplete = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 320));
        }

        if (categoryComplete && !stopping) {
          final prevSynced = (state[pool.name] is List)
              ? (state[pool.name] as List)
                    .map((e) => int.tryParse('$e'))
                    .whereType<int>()
                    .toSet()
              : <int>{};
          if (full) {
            // 全量完整翻页后：只移除“上次站点同步过、这次站点已取消收藏”的条目；
            // TXT 本地条目（不在 prevSynced 中）始终保留。
            final filtered = pool.galleries.where((url) {
              final gid = _gidOfUrl(url);
              if (gid == null) return true;
              if (seenOnSite.contains(gid)) return true;
              return !prevSynced.contains(gid);
            }).toList();
            if (filtered.length != pool.galleries.length) {
              pools[poolIdx] = MangaRandomPool(
                name: pool.name,
                galleries: filtered,
              );
              pool = pools[poolIdx];
              await JhentaiStore.instance.updateRandomPoolConfig(pools: pools);
            }
            state[pool.name] = seenOnSite.toList();
          } else {
            state[pool.name] = {...prevSynced, ...seenOnSite}.toList();
          }
          await _saveState(state);
          completedCats++;
        } else {
          // 中断的当前分类：已新增的已保存，不删除、不更新 synced 集合。
          interrupted = true;
          break;
        }
      }

      final recent = [...addedLog.reversed, ...prevRecent].take(120).toList();
      recentAdded
        ..clear()
        ..addAll(recent);
      state['lastAdded'] = recent;
      state['lastSyncAt'] = DateTime.now().millisecondsSinceEpoch;
      state['lastStartupAutoSyncAt'] = startedAt;
      await _saveState(state);
      lastResult = interrupted
          ? '同步中断：已完成 $completedCats/$totalCats 个分类 · 新增 $totalAdded 部 · 扫描 $totalPages 页 / $totalRequests 次请求。已获取的新增条目已保存，未完成分类未做删除。'
          : '同步完成：已完成 $completedCats/$totalCats 个分类 · 新增 $totalAdded 部 · 扫描 $totalPages 页 / $totalRequests 次请求。';
    } finally {
      running = false;
      stopping = false;
      progressText = '';
      notifyListeners();
    }
  }

  /// 每次启动后台执行一次“收藏夹快速识别新增”。
  /// 联网失败或未登录时静默结束，不打断用户操作。
  Future<void> autoQuickSyncOnStartup() async {
    if (running) return;
    try {
      final snap = await JhentaiStore.instance.loadSnapshot();
      if (!snap.isLoggedIn) return;
      final hasNumbered = snap.randomPools.any(
        (p) => numberedCategoryOfPool(p.name) != null,
      );
      if (!hasNumbered) return;
      // 约 6 小时执行一次启动增量同步；手动同步与“全量识别”不受此限制。
      final state = await _loadState();
      final last = (state['lastStartupAutoSyncAt'] is num)
          ? (state['lastStartupAutoSyncAt'] as num).toInt()
          : (state['lastSyncAt'] is num
                ? (state['lastSyncAt'] as num).toInt()
                : 0);
      if (last > 0 &&
          DateTime.now().millisecondsSinceEpoch - last < 6 * 3600 * 1000) {
        return;
      }
      await syncFavorites(full: false);
    } catch (_) {}
  }
}

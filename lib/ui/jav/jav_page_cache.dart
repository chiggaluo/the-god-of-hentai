import 'dart:convert';

import 'jav_models.dart';
import 'jav_store.dart';

/// JavDB / JavLib 列表页的内存 + SQLite 持久缓存。
///
/// 目的是进入板块时先用上次结果秒开，再后台刷新，避免每次切换都盯着转圈。
class JavCachedPage {
  const JavCachedPage({
    required this.works,
    this.nextPageUrl = '',
    this.sourceUrl = '',
    this.hasMore = false,
    this.sourcePaged = false,
    required this.at,
  });

  final List<JavWork> works;
  final String nextPageUrl;
  final String sourceUrl;
  final bool hasMore;

  /// true 表示使用 IDJ 插件返回的分页（按页号加载），false 用 nextPageUrl。
  final bool sourcePaged;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'works': works.map((w) => w.toJson()).toList(growable: false),
    'nextPageUrl': nextPageUrl,
    'sourceUrl': sourceUrl,
    'hasMore': hasMore,
    'sourcePaged': sourcePaged,
    'at': at.millisecondsSinceEpoch,
  };

  static JavCachedPage? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final worksRaw = map['works'];
    if (worksRaw is! List) return null;
    final works = worksRaw
        .whereType<Map>()
        .map((e) => JavWork.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);
    final atMs = map['at'];
    return JavCachedPage(
      works: works,
      nextPageUrl: (map['nextPageUrl'] ?? '').toString(),
      sourceUrl: (map['sourceUrl'] ?? '').toString(),
      hasMore: map['hasMore'] == true,
      sourcePaged: map['sourcePaged'] == true,
      at: DateTime.fromMillisecondsSinceEpoch(
        atMs is num ? atMs.toInt() : 0,
      ),
    );
  }
}

class JavPageCache {
  const JavPageCache._();

  static const _keyPrefix = 'jav_page_cache_v1_';
  static final Map<String, JavCachedPage> _memory = {};

  static String _storageKey(String id) =>
      '$_keyPrefix${JavMetaStore.safeMetaPart(id)}';

  /// 同步读取内存缓存（不碰数据库，适合在界面里立刻判断能否先展示）。
  static JavCachedPage? peek(String id) {
    final hit = _memory[id];
    if (hit == null) return null;
    return hit.works.isEmpty ? null : hit;
  }

  static Future<JavCachedPage?> read(
    String id, {
    Duration maxAge = const Duration(days: 30),
  }) async {
    final now = DateTime.now();
    final mem = _memory[id];
    if (mem != null &&
        mem.works.isNotEmpty &&
        now.difference(mem.at) <= maxAge) {
      return mem;
    }
    final raw = await JavMetaStore.read(_storageKey(id));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final page = JavCachedPage.fromJson(jsonDecode(raw));
      if (page == null || page.works.isEmpty) return null;
      if (now.difference(page.at) > maxAge) return null;
      _memory[id] = page;
      return page;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String id, JavCachedPage page) async {
    if (page.works.isEmpty) return;
    _memory[id] = page;
    await JavMetaStore.write(_storageKey(id), jsonEncode(page.toJson()));
  }

  static Future<void> clearMemory() async {
    _memory.clear();
  }
}
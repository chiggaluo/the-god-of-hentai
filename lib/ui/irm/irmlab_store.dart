import 'dart:convert';

import '../../kiko/src/services/jasmr_database.dart';
import '../western/western_models.dart';

/// IRMLAB「全作品一覧」的本地快照。
///
/// 和 DickDrainers 资讯页一样，打开页面默认读取上次快照，只有手动刷新
/// 或下拉刷新才会重新抓取 releasedate.php；加载更多则把新页追加后覆盖快照。
class IrmlabSnapshot {
  const IrmlabSnapshot({
    required this.works,
    required this.nextPageUrl,
    required this.fetchedAt,
    this.currentPage = 1,
    this.totalPages = 1,
    this.totalCount = 0,
  });

  final List<WesternWork> works;
  final String nextPageUrl;
  final DateTime fetchedAt;
  final int currentPage;
  final int totalPages;
  final int totalCount;
}

class IrmlabStore {
  const IrmlabStore._();

  static const cacheKey = 'irm_released_cache_v1';

  static Future<IrmlabSnapshot?> read() async {
    try {
      final raw = await JasmrDatabase.instance.getMeta(cacheKey);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final list = decoded['works'];
      if (list is! List) return null;
      final works = list
          .whereType<Map>()
          .map((e) => WesternWork.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .toList(growable: false);
      if (works.isEmpty) return null;
      return IrmlabSnapshot(
        works: works,
        nextPageUrl: (decoded['nextPageUrl'] ?? '').toString(),
        fetchedAt:
            DateTime.tryParse((decoded['fetchedAt'] ?? '').toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0),
        currentPage: (decoded['currentPage'] as num?)?.toInt() ?? 1,
        totalPages: (decoded['totalPages'] as num?)?.toInt() ?? 1,
        totalCount: (decoded['totalCount'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(IrmlabSnapshot snapshot) {
    return JasmrDatabase.instance.setMeta(
      cacheKey,
      jsonEncode({
        'fetchedAt': snapshot.fetchedAt.toIso8601String(),
        'nextPageUrl': snapshot.nextPageUrl,
        'currentPage': snapshot.currentPage,
        'totalPages': snapshot.totalPages,
        'totalCount': snapshot.totalCount,
        'works': snapshot.works.map((e) => e.toJson()).toList(growable: false),
      }),
    );
  }
}

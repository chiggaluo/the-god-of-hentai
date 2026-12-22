import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/jasmr_work.dart';
import '../models/work.dart';
import '../services/jasmr_api_service.dart';
import '../utils/rj_code_utils.dart';
import 'auth_provider.dart';
import 'jasmr_providers.dart';

/// DLsite 详情页的跨站搜索目标。
enum DlsiteCrossSource { asmrOne, jasmr }

extension DlsiteCrossSourceLabel on DlsiteCrossSource {
  String get shortLabel =>
      this == DlsiteCrossSource.asmrOne ? 'ASMR.one' : 'Japanese ASMR';

  String get storageKey =>
      this == DlsiteCrossSource.asmrOne ? 'asmrOne' : 'jasmr';
}

class DlsiteSourceSearchQuery {
  final String rjCode;
  final DlsiteCrossSource source;

  const DlsiteSourceSearchQuery({required this.rjCode, required this.source});

  @override
  bool operator ==(Object other) {
    return other is DlsiteSourceSearchQuery &&
        other.rjCode == rjCode &&
        other.source == source;
  }

  @override
  int get hashCode => Object.hash(rjCode, source);
}

class DlsiteSourceSearchResult {
  final bool found;
  final int count;
  final List<Work> asmrWorks;
  final List<JasmrWork> jasmrWorks;
  final String? error;

  const DlsiteSourceSearchResult({
    required this.found,
    required this.count,
    this.asmrWorks = const [],
    this.jasmrWorks = const [],
    this.error,
  });

  const DlsiteSourceSearchResult.empty({this.error})
    : found = false,
      count = 0,
      asmrWorks = const [],
      jasmrWorks = const [];
}

/// 以 DLsite 的 RJ 号到 ASMR.one / Japanese ASMR 做一次站内搜索。
/// 只要该来源返回了作品，found 就为 true（详情页按钮显示绿色），否则红色。
final dlsiteSourceSearchProvider = FutureProvider.autoDispose
    .family<DlsiteSourceSearchResult, DlsiteSourceSearchQuery>((ref, query) async {
      final rj =
          RjCodeUtils.normalizeInput(query.rjCode) ??
          query.rjCode.trim().toUpperCase();
      if (rj.isEmpty) {
        return const DlsiteSourceSearchResult.empty(error: 'RJ 编号为空');
      }

      if (query.source == DlsiteCrossSource.asmrOne) {
        final auth = ref.read(authProvider);
        final host = (auth.host ?? '').trim();
        final token = (auth.token ?? '').trim();
        if (host.isEmpty || token.isEmpty) {
          return const DlsiteSourceSearchResult.empty(
            error: '尚未登录 ASMR.one，无法在该站搜索',
          );
        }
        try {
          final api = ref.read(kikoeruApiServiceProvider);
          final result = await api.searchWorks(
            keyword: rj,
            page: 1,
            pageSize: 20,
          );
          final rawWorks = (result['works'] as List?) ?? const [];
          final allWorks = rawWorks
              .whereType<Map>()
              .map((e) => Work.fromJson(Map<String, dynamic>.from(e)))
              .toList(growable: false);
          // 只保留 RJ 编号完全一致的结果，避免关键词搜索返回相似作品时误判绿色。
          final works = allWorks.where((work) {
            final candidates = <String?>[
              work.displayId,
              work.sourceId,
              work.sourceUrl,
              work.title,
            ];
            return candidates.any(
              (candidate) => RjCodeUtils.extract(candidate) == rj,
            );
          }).toList(growable: false);
          return DlsiteSourceSearchResult(
            found: works.isNotEmpty,
            count: works.length,
            asmrWorks: works,
          );
        } catch (e) {
          return DlsiteSourceSearchResult.empty(
            error: 'ASMR.one 搜索失败：$e',
          );
        }
      }

      try {
        final page = await ref
            .read(jasmrApiServiceProvider)
            .search(rj, page: 1);
        return DlsiteSourceSearchResult(
          found: page.works.isNotEmpty,
          count: page.works.length,
          jasmrWorks: page.works,
        );
      } catch (e) {
        final message = e is JasmrApiException ? e.message : e.toString();
        return DlsiteSourceSearchResult.empty(
          error: 'Japanese ASMR 搜索失败：$message',
        );
      }
    });
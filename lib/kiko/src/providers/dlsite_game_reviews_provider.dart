import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../services/jasmr_database.dart';

/// 第四板块「gal 和小说」本地游戏收藏的个人评价与编辑数据。
class DlsiteGameReview {
  const DlsiteGameReview({
    required this.workId,
    required this.workTitle,
    required this.rating,
    required this.note,
    required this.updatedAt,
  });

  final String workId;
  final String workTitle;

  /// 个人评分：0 表示未评分，1–5 星。
  final int rating;

  /// 个人评价 / 备注，可随时重新编辑。
  final String note;
  final DateTime updatedAt;

  bool get hasContent => rating > 0 || note.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
    'workId': workId,
    'workTitle': workTitle,
    'rating': rating,
    'note': note,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory DlsiteGameReview.fromJson(Map<String, dynamic> json) {
    return DlsiteGameReview(
      workId: '${json['workId'] ?? ''}',
      workTitle: '${json['workTitle'] ?? ''}',
      rating: (json['rating'] as num?)?.toInt().clamp(0, 5) ?? 0,
      note: '${json['note'] ?? ''}',
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class DlsiteGameReviewsNotifier
    extends StateNotifier<Map<String, DlsiteGameReview>> {
  DlsiteGameReviewsNotifier() : super(const {}) {
    _ready = _load();
  }

  static const String _metaKey = 'dlsite_game_reviews_v1';
  late final Future<void> _ready;
  final JasmrDatabase _db = JasmrDatabase.instance;

  /// 下拉刷新：等待首次加载后重新读取本地评价。
  Future<void> reload() async {
    await _ready;
    await _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _db.getMeta(_metaKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List;
      final map = <String, DlsiteGameReview>{};
      for (final item in list.whereType<Map>()) {
        final review = DlsiteGameReview.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (review.workId.isNotEmpty) map[review.workId] = review;
      }
      if (mounted) state = map;
    } catch (_) {
      // 忽略损坏的本地评价缓存。
    }
  }

  Future<void> _persist() async {
    try {
      await _db.setMeta(
        _metaKey,
        jsonEncode(state.values.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// 保存评分与评价；若都为空则视为删除该作品的评价。
  Future<void> save(
    DlsiteWork work, {
    required int rating,
    required String note,
  }) async {
    await _ready;
    final clamped = rating.clamp(0, 5);
    final trimmed = note.trim();
    if (clamped == 0 && trimmed.isEmpty) {
      await remove(work.id);
      return;
    }
    final next = {...state};
    next[work.id] = DlsiteGameReview(
      workId: work.id,
      workTitle: work.title,
      rating: clamped,
      note: trimmed,
      updatedAt: DateTime.now(),
    );
    state = next;
    await _persist();
  }

  Future<void> remove(String workId) async {
    await _ready;
    if (!state.containsKey(workId)) return;
    final next = {...state}..remove(workId);
    state = next;
    await _persist();
  }
}

final dlsiteGameReviewsProvider =
    StateNotifierProvider<
      DlsiteGameReviewsNotifier,
      Map<String, DlsiteGameReview>
    >((ref) => DlsiteGameReviewsNotifier());

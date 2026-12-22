import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../services/jasmr_database.dart';

/// 「我的喜欢」里 DLsite 作品的喜欢标记（与原来的本地收藏/标记分开保存）。
class DlsiteLikedWorksNotifier extends StateNotifier<List<DlsiteWork>> {
  DlsiteLikedWorksNotifier() : super(const []) {
    _ready = _load();
  }

  static const _metaKey = 'dlsite_liked_works_v1';

  late final Future<void> _ready;
  final JasmrDatabase _db = JasmrDatabase.instance;

  Future<void> _load() async {
    try {
      final raw = await _db.getMeta(_metaKey);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List;
        final works = list
            .whereType<Map>()
            .map((e) => DlsiteWork.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.id.isNotEmpty)
            .toList(growable: false);
        if (mounted) state = works;
      }
    } catch (_) {
      // 忽略损坏的本地缓存。
    }
  }

  Future<void> _persist() async {
    try {
      await _db.setMeta(
        _metaKey,
        jsonEncode(state.map((w) => w.toJson()).toList()),
      );
    } catch (_) {}
  }

  bool isLiked(String id) => state.any((w) => w.id == id);

  Future<bool> toggle(DlsiteWork work) async {
    await _ready;
    final exists = state.any((w) => w.id == work.id);
    if (exists) {
      state = state.where((w) => w.id != work.id).toList(growable: false);
      await _persist();
      return false;
    }
    state = [work, ...state];
    await _persist();
    return true;
  }

  Future<void> remove(String id) async {
    await _ready;
    if (!state.any((w) => w.id == id)) return;
    state = state.where((w) => w.id != id).toList(growable: false);
    await _persist();
  }
}

final dlsiteLikedWorksProvider =
    StateNotifierProvider<DlsiteLikedWorksNotifier, List<DlsiteWork>>((ref) {
      return DlsiteLikedWorksNotifier();
    });
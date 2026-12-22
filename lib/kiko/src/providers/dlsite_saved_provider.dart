import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../services/jasmr_database.dart';

/// DLsite 本地收藏列表：保存还没有出现在 ASMR.one / Japanese ASMR 的作品，
/// 方便之后回来查看它们是否已经同步到另外两个在线音源站。
class DlsiteSavedWorksNotifier extends StateNotifier<List<DlsiteWork>> {
  DlsiteSavedWorksNotifier() : super(const []) {
    _ready = _load();
  }

  static const _metaKey = 'dlsite_saved_works_v1';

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
        return;
      }
    } catch (_) {
      // 收藏数据损坏时忽略，保持空列表。
    }
  }

  Future<void> _persist() async {
    try {
      await _db.setMeta(
        _metaKey,
        jsonEncode(state.map((w) => w.toJson()).toList()),
      );
    } catch (_) {
      // 写入失败不阻塞当前界面。
    }
  }

  bool isSaved(String id) {
    return state.any((w) => w.id == id);
  }

  /// 切换本地收藏状态，返回切换后是否已收藏。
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

final dlsiteSavedWorksProvider =
    StateNotifierProvider<DlsiteSavedWorksNotifier, List<DlsiteWork>>((ref) {
      return DlsiteSavedWorksNotifier();
    });
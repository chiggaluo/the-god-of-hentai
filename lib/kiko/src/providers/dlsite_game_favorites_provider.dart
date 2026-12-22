import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../services/jasmr_database.dart';

/// 第四板块「gal 和小说」专用的游戏收藏。
///
/// 与音声板块使用的 dlsiteLikedWorksProvider / dlsiteSavedWorksProvider
/// 使用不同的本地存储键，互不混入；游戏收藏只保存游戏详情页里的喜欢/标记。
abstract class _GameWorkCollectionNotifier
    extends StateNotifier<List<DlsiteWork>> {
  _GameWorkCollectionNotifier(this._metaKey) : super(const []) {
    _ready = _load();
  }

  final String _metaKey;
  late final Future<void> _ready;
  final JasmrDatabase _db = JasmrDatabase.instance;

  /// 下拉刷新：等待首次加载后重新读取本地收藏。
  Future<void> reload() async {
    await _ready;
    await _load();
  }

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

  bool contains(String id) => state.any((w) => w.id == id);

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

class DlsiteGameLikedWorksNotifier extends _GameWorkCollectionNotifier {
  DlsiteGameLikedWorksNotifier() : super('dlsite_game_liked_works_v1');
}

class DlsiteGameSavedWorksNotifier extends _GameWorkCollectionNotifier {
  DlsiteGameSavedWorksNotifier() : super('dlsite_game_saved_works_v1');
}

/// 游戏详情页爱心「喜欢」的独立收藏。
final dlsiteGameLikedWorksProvider =
    StateNotifierProvider<DlsiteGameLikedWorksNotifier, List<DlsiteWork>>(
      (ref) => DlsiteGameLikedWorksNotifier(),
    );

/// 游戏详情页书签「标记」的独立本地收藏。
final dlsiteGameSavedWorksProvider =
    StateNotifierProvider<DlsiteGameSavedWorksNotifier, List<DlsiteWork>>(
      (ref) => DlsiteGameSavedWorksNotifier(),
    );

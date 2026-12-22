import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../kiko/src/services/jasmr_database.dart';
import 'jav_models.dart';

/// 第五板块 JAV 的本地持久化。
///
/// 全部复用现有 SQLite 的 meta 表（与 DLsite 喜欢/标记同一套机制），
/// Windows 桌面和 iOS 手机都可以离线保留收藏、历史与设置。
class JavMetaStore {
  const JavMetaStore._();

  static const cookieKey = 'javdb_cookie_v1';
  static const cookieUaKey = 'javdb_cookie_ua_v1';
  static const javlibCookieKey = 'javlib_cookie_v1';
  static const javlibCookieUaKey = 'javlib_cookie_ua_v1';
  static const missavCookieKey = 'missav_cookie_v1';
  static const missavCookieUaKey = 'missav_cookie_ua_v1';
  static const favoritesKey = 'jav_liked_works_v1';
  static const marksKey = 'jav_marked_works_v1';
  static const historyKey = 'jav_history_v1';
  static const blurKey = 'jav_cover_blur_v1';
  static const qualityKey = 'jav_default_quality_v1';
  static const sourceKey = 'jav_missav_source_v1';
  static const customSourcesKey = 'jav_custom_sources_v1';
  static const javdbWantSnapshotKey = 'javdb_want_snapshot_v1';
  static const javdbWantSyncedAtKey = 'javdb_want_synced_at_v1';
  static const javLocalWantKey = 'javdb_local_want_v1';
  static const javLocalWantHiddenKey = 'javdb_local_want_hidden_v1';
  static const javdbListsSnapshotKey = 'javdb_lists_snapshot_v1';
  static const javdbListsSyncedAtKey = 'javdb_lists_synced_at_v1';
  static const javdbListWorksPrefix = 'javdb_list_works_v1_';
  static const localDetailPrefix = 'jav_work_detail_v1_';

  static String safeMetaPart(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return 'empty';
    return base64Url.encode(utf8.encode(value)).replaceAll('=', '');
  }

  static String listWorksKey(String listKey) =>
      '$javdbListWorksPrefix${safeMetaPart(listKey)}';

  static String localDetailKey(String workId) =>
      '$localDetailPrefix${safeMetaPart(workId)}';

  static Future<String?> read(String key) {
    return JasmrDatabase.instance.getMeta(key);
  }

  static Future<void> write(String key, String value) {
    return JasmrDatabase.instance.setMeta(key, value);
  }

  static Future<bool> readBool(String key, {bool fallback = false}) async {
    final raw = await read(key);
    if (raw == null || raw.isEmpty) return fallback;
    return raw == '1' || raw.toLowerCase() == 'true';
  }

  static Future<void> writeBool(String key, bool value) {
    return write(key, value ? '1' : '0');
  }

  static Future<List<JavWork>> readWorks(String key) async {
    try {
      final raw = await read(key);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => JavWork.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> writeWorks(String key, List<JavWork> works) {
    return write(
      key,
      jsonEncode(works.map((w) => w.toJson()).toList(growable: false)),
    );
  }
}

class JavLibraryNotifier extends StateNotifier<List<JavWork>> {
  JavLibraryNotifier({
    required this.metaKey,
    this.maxItems = 0,
  }) : super(const []) {
    _ready = _load();
  }

  final String metaKey;

  /// `0` 表示不限制数量；历史记录会限制在最近 120 条。
  final int maxItems;
  late final Future<void> _ready;

  Future<void> _load() async {
    final loaded = await JavMetaStore.readWorks(metaKey);
    if (mounted) state = loaded;
  }

  Future<void> _persist() => JavMetaStore.writeWorks(metaKey, state);

  bool contains(String id) => state.any((w) => w.id == id);

  JavWork? find(String id) {
    for (final w in state) {
      if (w.id == id) return w;
    }
    return null;
  }

  Future<bool> toggle(JavWork work) async {
    await _ready;
    final exists = state.any((w) => w.id == work.id);
    if (exists) {
      state = state.where((w) => w.id != work.id).toList(growable: false);
      await _persist();
      return false;
    }
    final next = [work, ...state];
    state = next.length > maxItems && maxItems > 0
        ? next.sublist(0, maxItems)
        : next;
    await _persist();
    return true;
  }

  Future<void> add(JavWork work) async {
    await _ready;
    final exists = state.any((w) => w.id == work.id);
    if (exists) {
      // 已存在时把最新元数据更新到最前（历史记录按最近播放排序）。
      final next = [work, ...state.where((w) => w.id != work.id)];
      state = next.length > maxItems && maxItems > 0
          ? next.sublist(0, maxItems)
          : next;
    } else {
      final next = [work, ...state];
      state = next.length > maxItems && maxItems > 0
          ? next.sublist(0, maxItems)
          : next;
    }
    await _persist();
  }

  Future<void> remove(String id) async {
    await _ready;
    if (!state.any((w) => w.id == id)) return;
    state = state.where((w) => w.id != id).toList(growable: false);
    await _persist();
  }

  Future<void> clear() async {
    await _ready;
    state = const [];
    await _persist();
  }
}

final javFavoritesProvider =
    StateNotifierProvider<JavLibraryNotifier, List<JavWork>>((ref) {
      return JavLibraryNotifier(metaKey: JavMetaStore.favoritesKey);
    });

final javMarksProvider =
    StateNotifierProvider<JavLibraryNotifier, List<JavWork>>((ref) {
      return JavLibraryNotifier(metaKey: JavMetaStore.marksKey);
    });

final javHistoryProvider =
    StateNotifierProvider<JavLibraryNotifier, List<JavWork>>((ref) {
      return JavLibraryNotifier(
        metaKey: JavMetaStore.historyKey,
        maxItems: 120,
      );
    });

class JavSettingsState {
  const JavSettingsState({
    this.coverBlur = false,
    this.defaultQuality = 'auto',
    this.missavSource = 'missav',
  });

  final bool coverBlur;

  /// `auto` / `1080p` / `720p` / `480p` / `360p`
  final String defaultQuality;

  /// `missav` 或自定义源 id（见 [JavCustomSourcesNotifier]）
  final String missavSource;

  JavSettingsState copyWith({
    bool? coverBlur,
    String? defaultQuality,
    String? missavSource,
  }) {
    return JavSettingsState(
      coverBlur: coverBlur ?? this.coverBlur,
      defaultQuality: defaultQuality ?? this.defaultQuality,
      missavSource: missavSource ?? this.missavSource,
    );
  }
}

class JavSettingsNotifier extends StateNotifier<JavSettingsState> {
  JavSettingsNotifier() : super(const JavSettingsState()) {
    _ready = _load();
  }

  late final Future<void> _ready;

  Future<void> _load() async {
    final blur = await JavMetaStore.readBool(JavMetaStore.blurKey);
    final qualityRaw = await JavMetaStore.read(JavMetaStore.qualityKey);
    final sourceRaw = await JavMetaStore.read(JavMetaStore.sourceKey);
    if (!mounted) return;
    final quality = (qualityRaw ?? '').trim();
    final source = (sourceRaw ?? '').trim();
    state = state.copyWith(
      coverBlur: blur,
      defaultQuality: quality.isEmpty ? 'auto' : quality,
      missavSource: source.isEmpty ? 'missav' : source,
    );
  }

  Future<void> setCoverBlur(bool value) async {
    await _ready;
    state = state.copyWith(coverBlur: value);
    await JavMetaStore.writeBool(JavMetaStore.blurKey, value);
  }

  Future<void> setDefaultQuality(String value) async {
    await _ready;
    state = state.copyWith(defaultQuality: value);
    await JavMetaStore.write(JavMetaStore.qualityKey, value);
  }

  Future<void> setMissavSource(String value) async {
    await _ready;
    state = state.copyWith(missavSource: value);
    await JavMetaStore.write(JavMetaStore.sourceKey, value);
  }
}

/// 本地「我想看的」清单：把 JavDB 登录同步快照与用户离线加入的条目合并。
///
/// - `javdb_local_want_v1`：离线加入/移除的想看作品；
/// - `javdb_local_want_hidden_v1`：从账号快照里本地移除的作品 id（只隐藏本地，
///   不调用 JavDB 在线接口）。
class JavLocalWantNotifier extends StateNotifier<List<JavWork>> {
  JavLocalWantNotifier() : super(const []) {
    _ready = _load();
  }

  late final Future<void> _ready;

  Future<void> get ready => _ready;

  Future<Set<String>> _readHidden() async {
    final raw = await JavMetaStore.read(JavMetaStore.javLocalWantHiddenKey);
    if (raw == null || raw.trim().isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet();
      }
    } catch (_) {}
    return <String>{};
  }

  Future<void> _writeHidden(Set<String> ids) {
    return JavMetaStore.write(
      JavMetaStore.javLocalWantHiddenKey,
      jsonEncode(ids.toList(growable: false)),
    );
  }

  Future<void> _load() async {
    final local = await JavMetaStore.readWorks(JavMetaStore.javLocalWantKey);
    final snapshot = await JavMetaStore.readWorks(
      JavMetaStore.javdbWantSnapshotKey,
    );
    final hidden = await _readHidden();
    final merged = <String, JavWork>{};
    for (final w in local) {
      merged[w.id] = w.copyWith(wantWatched: true);
    }
    for (final w in snapshot) {
      if (hidden.contains(w.id)) continue;
      merged.putIfAbsent(w.id, () => w.copyWith(wantWatched: true));
    }
    if (mounted) state = merged.values.toList(growable: false);
  }

  Future<void> reload() async {
    await _ready;
    await _load();
  }

  bool contains(String id) => state.any((w) => w.id == id);

  /// 返回切换后的状态：`true` 表示现在已在本地想看列表中。
  Future<bool> toggle(JavWork work) async {
    await _ready;
    final exists = state.any((w) => w.id == work.id);
    if (exists) {
      state = state.where((w) => w.id != work.id).toList(growable: false);
      final local = await JavMetaStore.readWorks(JavMetaStore.javLocalWantKey);
      await JavMetaStore.writeWorks(
        JavMetaStore.javLocalWantKey,
        local.where((w) => w.id != work.id).toList(growable: false),
      );
      final snapshot = await JavMetaStore.readWorks(
        JavMetaStore.javdbWantSnapshotKey,
      );
      if (snapshot.any((w) => w.id == work.id)) {
        final hidden = await _readHidden();
        hidden.add(work.id);
        await _writeHidden(hidden);
      }
      return false;
    }
    final entry = work.copyWith(wantWatched: true);
    state = [entry, ...state.where((w) => w.id != entry.id)];
    final local = await JavMetaStore.readWorks(JavMetaStore.javLocalWantKey);
    await JavMetaStore.writeWorks(JavMetaStore.javLocalWantKey, [
      entry,
      ...local.where((w) => w.id != entry.id),
    ]);
    final hidden = await _readHidden();
    if (hidden.remove(entry.id)) {
      await _writeHidden(hidden);
    }
    return true;
  }
}

final javLocalWantProvider =
    StateNotifierProvider<JavLocalWantNotifier, List<JavWork>>((ref) {
      return JavLocalWantNotifier();
    });

final javSettingsProvider =
    StateNotifierProvider<JavSettingsNotifier, JavSettingsState>((ref) {
      return JavSettingsNotifier();
    });

class JavDbAuthState {
  const JavDbAuthState({
    this.cookie = '',
    this.userAgent = '',
  });

  final String cookie;
  final String userAgent;

  bool get isLoggedIn {
    final c = cookie.toLowerCase();
    return c.contains('_session') || c.contains('remember');
  }

  String get cookieHeader => cookie.trim();
  String get effectiveUserAgent {
    final ua = userAgent.trim();
    return ua.isEmpty ? javBrowserUserAgent : ua;
  }
}

class JavDbAuthNotifier extends StateNotifier<JavDbAuthState> {
  JavDbAuthNotifier() : super(const JavDbAuthState()) {
    _ready = _load();
  }

  late final Future<void> _ready;

  Future<void> get ready => _ready;

  Future<void> _load() async {
    final cookieRaw = await JavMetaStore.read(JavMetaStore.cookieKey);
    final uaRaw = await JavMetaStore.read(JavMetaStore.cookieUaKey);
    if (!mounted) return;
    state = JavDbAuthState(
      cookie: (cookieRaw ?? '').trim(),
      userAgent: (uaRaw ?? '').trim(),
    );
  }

  Future<void> save({
    required String cookie,
    String userAgent = '',
  }) async {
    await _ready;
    state = JavDbAuthState(
      cookie: cookie.trim(),
      userAgent: userAgent.trim(),
    );
    await JavMetaStore.write(JavMetaStore.cookieKey, cookie.trim());
    await JavMetaStore.write(
      JavMetaStore.cookieUaKey,
      userAgent.trim(),
    );
  }

  Future<void> clear() async {
    await _ready;
    state = const JavDbAuthState();
    await JavMetaStore.write(JavMetaStore.cookieKey, '');
    await JavMetaStore.write(JavMetaStore.cookieUaKey, '');
  }
}

final javDbAuthProvider =
    StateNotifierProvider<JavDbAuthNotifier, JavDbAuthState>((ref) {
      return JavDbAuthNotifier();
    });

class JavCustomSourcesNotifier extends StateNotifier<List<JavCustomSource>> {
  JavCustomSourcesNotifier() : super(const []) {
    _ready = _load();
  }

  late final Future<void> _ready;

  Future<void> _load() async {
    try {
      final raw = await JavMetaStore.read(JavMetaStore.customSourcesKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final loaded = decoded
          .whereType<Map>()
          .map((e) => JavCustomSource.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.url.isNotEmpty)
          .toList(growable: false);
      if (mounted) state = loaded;
    } catch (_) {
      // 损坏的源文件直接忽略，界面仍可使用默认 MissAV。
    }
  }

  Future<void> _persist() async {
    await JavMetaStore.write(
      JavMetaStore.customSourcesKey,
      const JsonEncoder.withIndent('  ').convert(
        state.map((e) => e.toJson()).toList(growable: false),
      ),
    );
  }

  Future<JavCustomSource?> add({
    required String name,
    required String url,
    String searchTemplate = '',
  }) async {
    await _ready;
    final normalized = _normalizeUrl(url);
    if (normalized.isEmpty) return null;
    final cleanName = name.trim().isEmpty
        ? Uri.tryParse(normalized)?.host ?? '自定义源'
        : name.trim();
    final id = 'custom_${DateTime.now().millisecondsSinceEpoch}';
    final source = JavCustomSource(
      id: id,
      name: cleanName,
      url: normalized,
      searchTemplate: searchTemplate.trim(),
    );
    state = [...state, source];
    await _persist();
    return source;
  }

  Future<void> remove(String id) async {
    await _ready;
    state = state.where((e) => e.id != id).toList(growable: false);
    await _persist();
  }

  JavCustomSource? find(String id) {
    for (final s in state) {
      if (s.id == id) return s;
    }
    return null;
  }

  static String _normalizeUrl(String raw) {
    var v = raw.trim();
    if (v.isEmpty) return '';
    if (!v.startsWith('http://') && !v.startsWith('https://')) {
      v = 'https://$v';
    }
    final uri = Uri.tryParse(v);
    if (uri == null || uri.host.isEmpty) return '';
    return uri.toString();
  }
}

final javCustomSourcesProvider =
    StateNotifierProvider<JavCustomSourcesNotifier, List<JavCustomSource>>((ref) {
      return JavCustomSourcesNotifier();
    });

const String javBrowserUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/131.0.0.0 Safari/537.36';
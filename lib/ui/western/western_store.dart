import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../kiko/src/services/jasmr_database.dart';
import 'western_models.dart';
import 'western_sites.dart';

/// 第六板块欧美的本地持久化，复用现有 SQLite 的 meta 表。
class WesternMetaStore {
  const WesternMetaStore._();

  static const phCookieKey = 'western_ph_cookie_v1';
  static const phCookieUaKey = 'western_ph_cookie_ua_v1';
  static const favoritesKey = 'western_liked_works_v1';
  static const marksKey = 'western_marked_works_v1';
  static const historyKey = 'western_history_v1';
  static const blurKey = 'western_cover_blur_v1';
  static const qualityKey = 'western_default_quality_v1';
  static const aggregatorsKey = 'western_aggregators_v1';
  static const ddCookieKey = 'western_dd_cookie_v1';
  static const ddCookieUaKey = 'western_dd_cookie_ua_v1';
  static const ddCacheKey = 'western_dd_cache_v1';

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

  /// 读取 DickDrainers 上一次成功加载的列表快照。
  static Future<List<WesternWork>> readDickDrainersCache() async {
    try {
      final raw = await read(ddCacheKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final list = decoded['works'];
      if (list is! List) return const [];
      return list
          .whereType<Map>()
          .map((e) => WesternWork.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> writeDickDrainersCache(List<WesternWork> works) {
    return write(
      ddCacheKey,
      jsonEncode({
        'fetchedAt': DateTime.now().toIso8601String(),
        'works': works.map((e) => e.toJson()).toList(growable: false),
      }),
    );
  }

  static Future<List<WesternWork>> readWorks(String key) async {
    try {
      final raw = await read(key);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => WesternWork.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> writeWorks(String key, List<WesternWork> works) {
    return write(
      key,
      jsonEncode(works.map((w) => w.toJson()).toList(growable: false)),
    );
  }

  static Future<List<WesternAggregator>> readAggregators() async {
    try {
      final raw = await read(aggregatorsKey);
      if (raw == null || raw.trim().isEmpty) return defaultAggregators;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return defaultAggregators;
      final list = decoded
          .whereType<Map>()
          .map((e) => WesternAggregator.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.url.trim().isNotEmpty)
          .toList(growable: false);
      return list;
    } catch (_) {
      return defaultAggregators;
    }
  }

  static Future<void> writeAggregators(List<WesternAggregator> items) {
    return write(
      aggregatorsKey,
      jsonEncode(items.map((e) => e.toJson()).toList(growable: false)),
    );
  }

  /// 默认自带的三个聚合入口。
  static List<WesternAggregator> get defaultAggregators => [
    WesternAggregator(
      id: 'default_aps',
      name: 'AllPornStream · DickDrainers',
      url: WesternSites.apsDefaultUrl,
      builtin: true,
    ),
    WesternAggregator(
      id: 'default_xvideos',
      name: 'XVideos',
      url: WesternSites.xvBase,
      builtin: true,
    ),
    WesternAggregator(
      id: 'default_spankbang',
      name: 'SpankBang',
      url: WesternSites.sbBase,
      builtin: true,
    ),
  ];
}

class WesternLibraryNotifier extends StateNotifier<List<WesternWork>> {
  WesternLibraryNotifier({
    required this.metaKey,
    this.maxItems = 0,
  }) : super(const []) {
    _ready = _load();
  }

  final String metaKey;
  final int maxItems;
  late final Future<void> _ready;

  Future<void> _load() async {
    final loaded = await WesternMetaStore.readWorks(metaKey);
    if (mounted) state = loaded;
  }

  Future<void> _persist() => WesternMetaStore.writeWorks(metaKey, state);

  bool contains(String id) => state.any((w) => w.id == id);

  Future<bool> toggle(WesternWork work) async {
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

  Future<void> add(WesternWork work) async {
    await _ready;
    final next = [work, ...state.where((w) => w.id != work.id)];
    state = next.length > maxItems && maxItems > 0
        ? next.sublist(0, maxItems)
        : next;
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

final westernFavoritesProvider =
    StateNotifierProvider<WesternLibraryNotifier, List<WesternWork>>((ref) {
      return WesternLibraryNotifier(metaKey: WesternMetaStore.favoritesKey);
    });

final westernMarksProvider =
    StateNotifierProvider<WesternLibraryNotifier, List<WesternWork>>((ref) {
      return WesternLibraryNotifier(metaKey: WesternMetaStore.marksKey);
    });

final westernHistoryProvider =
    StateNotifierProvider<WesternLibraryNotifier, List<WesternWork>>((ref) {
      return WesternLibraryNotifier(
        metaKey: WesternMetaStore.historyKey,
        maxItems: 120,
      );
    });

class WesternAuthState {
  const WesternAuthState({this.cookie = '', this.userAgent = ''});

  final String cookie;
  final String userAgent;

  bool get hasSession => cookie.trim().isNotEmpty;

  String get cookieHeader => cookie.trim();

  String get effectiveUserAgent {
    final ua = userAgent.trim();
    return ua.isEmpty ? westernBrowserUserAgent : ua;
  }
}

class WesternAuthNotifier extends StateNotifier<WesternAuthState> {
  WesternAuthNotifier() : super(const WesternAuthState()) {
    _ready = _load();
  }

  late final Future<void> _ready;

  Future<void> _load() async {
    final cookieRaw = await WesternMetaStore.read(WesternMetaStore.phCookieKey);
    final uaRaw = await WesternMetaStore.read(
      WesternMetaStore.phCookieUaKey,
    );
    if (!mounted) return;
    state = WesternAuthState(
      cookie: (cookieRaw ?? '').trim(),
      userAgent: (uaRaw ?? '').trim(),
    );
  }

  Future<void> save({required String cookie, String userAgent = ''}) async {
    await _ready;
    state = WesternAuthState(
      cookie: cookie.trim(),
      userAgent: userAgent.trim(),
    );
    await WesternMetaStore.write(WesternMetaStore.phCookieKey, cookie.trim());
    await WesternMetaStore.write(
      WesternMetaStore.phCookieUaKey,
      userAgent.trim(),
    );
  }

  Future<void> clear() async {
    await _ready;
    state = const WesternAuthState();
    await WesternMetaStore.write(WesternMetaStore.phCookieKey, '');
    await WesternMetaStore.write(WesternMetaStore.phCookieUaKey, '');
  }
}

final westernAuthProvider =
    StateNotifierProvider<WesternAuthNotifier, WesternAuthState>((ref) {
      return WesternAuthNotifier();
    });

class WesternSettingsState {
  const WesternSettingsState({
    this.coverBlur = false,
    this.defaultQuality = 'auto',
    this.aggregators = const [],
    this.ready = false,
  });

  final bool coverBlur;

  /// `auto` / `1080p` / `720p` / `480p` / `360p`
  final String defaultQuality;
  final List<WesternAggregator> aggregators;
  final bool ready;

  WesternSettingsState copyWith({
    bool? coverBlur,
    String? defaultQuality,
    List<WesternAggregator>? aggregators,
    bool? ready,
  }) {
    return WesternSettingsState(
      coverBlur: coverBlur ?? this.coverBlur,
      defaultQuality: defaultQuality ?? this.defaultQuality,
      aggregators: aggregators ?? this.aggregators,
      ready: ready ?? this.ready,
    );
  }
}

class WesternSettingsNotifier extends StateNotifier<WesternSettingsState> {
  WesternSettingsNotifier()
    : super(
        WesternSettingsState(
          aggregators: WesternMetaStore.defaultAggregators,
        ),
      ) {
    _ready = _load();
  }

  late final Future<void> _ready;

  Future<void> _load() async {
    final blur = await WesternMetaStore.readBool(WesternMetaStore.blurKey);
    final qualityRaw = await WesternMetaStore.read(
      WesternMetaStore.qualityKey,
    );
    final aggregators = await WesternMetaStore.readAggregators();
    if (!mounted) return;
    final quality = (qualityRaw ?? '').trim();
    state = state.copyWith(
      coverBlur: blur,
      defaultQuality: quality.isEmpty ? 'auto' : quality,
      aggregators: aggregators,
      ready: true,
    );
  }

  Future<void> setCoverBlur(bool value) async {
    await _ready;
    state = state.copyWith(coverBlur: value);
    await WesternMetaStore.writeBool(WesternMetaStore.blurKey, value);
  }

  Future<void> setDefaultQuality(String value) async {
    await _ready;
    state = state.copyWith(defaultQuality: value);
    await WesternMetaStore.write(WesternMetaStore.qualityKey, value);
  }

  Future<String?> addAggregator({required String name, required String url}) async {
    await _ready;
    var normalized = url.trim();
    if (normalized.isEmpty) return '网址不能为空';
    if (!normalized.startsWith('http://') && !normalized.startsWith('https://')) {
      normalized = 'https://$normalized';
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      return '网址格式不正确';
    }
    if (state.aggregators.any((e) => _normalizeUrl(e.url) == _normalizeUrl(normalized))) {
      return '这个网址已经在聚合列表里了';
    }
    final label = name.trim().isEmpty
        ? WesternSites.brandForUrl(normalized)
        : name.trim();
    final next = [
      ...state.aggregators,
      WesternAggregator(
        id: 'custom_${DateTime.now().microsecondsSinceEpoch}',
        name: label,
        url: normalized,
      ),
    ];
    state = state.copyWith(aggregators: next);
    await WesternMetaStore.writeAggregators(next);
    return null;
  }

  Future<void> removeAggregator(String id) async {
    await _ready;
    final next = state.aggregators.where((e) => e.id != id).toList(growable: false);
    state = state.copyWith(aggregators: next);
    await WesternMetaStore.writeAggregators(next);
  }

  Future<void> restoreDefaults() async {
    await _ready;
    final defaults = WesternMetaStore.defaultAggregators;
    final existing = state.aggregators.map((e) => _normalizeUrl(e.url)).toSet();
    final merged = [
      ...state.aggregators,
      ...defaults.where((e) => existing.add(_normalizeUrl(e.url))),
    ];
    state = state.copyWith(aggregators: merged);
    await WesternMetaStore.writeAggregators(merged);
  }

  Future<void> resetAggregatorsToDefaults() async {
    await _ready;
    final defaults = WesternMetaStore.defaultAggregators;
    state = state.copyWith(aggregators: defaults);
    await WesternMetaStore.writeAggregators(defaults);
  }

  String _normalizeUrl(String url) {
    var value = url.trim().toLowerCase();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }
}

final westernSettingsProvider =
    StateNotifierProvider<WesternSettingsNotifier, WesternSettingsState>((ref) {
      return WesternSettingsNotifier();
    });

const String westernBrowserUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/131.0.0.0 Safari/537.36';
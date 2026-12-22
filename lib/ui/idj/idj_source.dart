import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../kiko/src/services/jasmr_database.dart';

/// 一个已导入的 IDJ / i短剧视频片源插件。
class IdjSource {
  const IdjSource({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.packagePath,
    required this.adult,
    this.domains = const [],
    this.capabilities = const [],
    this.module = '',
    this.adapter = '',
    this.readOnly = false,
  });

  final String id;
  final String name;
  final String version;
  final String description;

  /// 相对 `assets/idj_plugins/` 的包路径，例如 `packages/missav.idjplugin`。
  final String packagePath;
  final bool adult;
  final List<String> domains;

  /// 插件 manifest 声明的能力列表；旧包未声明时视为可播放。
  final List<String> capabilities;

  /// 若声明了模块名（如 `jav`），只在对应板块中出现。
  final String module;

  /// 特殊适配器标记（如 `javdb` 只读资讯源）。
  final String adapter;

  /// 是否为只读资讯源（不提供播放）。
  final bool readOnly;

  bool get canPlay =>
      !readOnly && (capabilities.isEmpty || capabilities.contains('play'));

  bool supportsModule(String target) => module.isEmpty || module == target;

  String get hostLabel {
    if (domains.isEmpty) return '';
    return domains.first.replaceFirst(RegExp(r'^\*\.'), '');
  }

  String get assetPath => 'assets/idj_plugins/$packagePath';

  factory IdjSource.fromSubscriptionEntry(Map<String, dynamic> entry) {
    final manifest = (entry['manifest'] ?? '').toString();
    return IdjSource(
      id: (entry['id'] ?? '').toString(),
      name: (entry['name'] ?? '').toString().trim().isEmpty
          ? (entry['id'] ?? '未命名片源').toString()
          : (entry['name'] ?? '').toString().trim(),
      version: (entry['version'] ?? '').toString(),
      description: (entry['description'] ?? '').toString(),
      packagePath: manifest,
      adult: entry['adult'] == true,
      domains: const [],
    );
  }
}

class IdjCatalog {
  const IdjCatalog._();

  static List<IdjSource>? _cache;

  static Future<List<IdjSource>> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final raw = await rootBundle.loadString(
      'assets/idj_plugins/subscription.json',
    );
    final decoded = jsonDecode(raw);
    final plugins = decoded is Map ? decoded['plugins'] : null;
    if (plugins is! List) return const [];
    final out = <IdjSource>[];
    for (final item in plugins) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      if ((map['type'] ?? '').toString() != 'video') continue;
      final base = IdjSource.fromSubscriptionEntry(map);
      if (base.id.isEmpty || base.packagePath.isEmpty) continue;
      // 读取每个包内 manifest 的 permissions.http 作为站点域名说明；
      // 同时读取 capabilities / module / adapter / readOnly 区分只读资讯源。
      // 失败时不影响源本身加载。
      List<String> domains = const [];
      List<String> capabilities = const [];
      String module = '';
      String adapter = '';
      bool readOnly = false;
      try {
        final pRaw = await rootBundle.loadString(base.assetPath);
        final p = jsonDecode(pRaw);
        if (p is Map) {
          final manifest = p['manifest'];
          if (manifest is Map) {
            final permissions = manifest['permissions'];
            if (permissions is Map) {
              final http = permissions['http'];
              if (http is List) {
                domains = http
                    .map((e) => e.toString().trim())
                    .where((e) => e.isNotEmpty)
                    .toList(growable: false);
              }
            }
            final caps = manifest['capabilities'];
            if (caps is List) {
              capabilities = caps
                  .map((e) => e.toString().trim())
                  .where((e) => e.isNotEmpty)
                  .toList(growable: false);
            }
            module = (manifest['module'] ?? '').toString().trim();
            adapter = (manifest['adapter'] ?? '').toString().trim();
            readOnly = manifest['readOnly'] == true;
          }
        }
      } catch (_) {}
      out.add(
        IdjSource(
          id: base.id,
          name: base.name,
          version: base.version,
          description: base.description,
          packagePath: base.packagePath,
          adult: base.adult,
          domains: domains,
          capabilities: capabilities,
          module: module,
          adapter: adapter,
          readOnly: readOnly,
        ),
      );
    }
    _cache = out;
    return out;
  }
}

class IdjSourcesState {
  const IdjSourcesState({
    this.sources = const [],
    this.javEnabled = const {},
    this.westernEnabled = const {},
    this.ready = false,
  });

  final List<IdjSource> sources;
  final Set<String> javEnabled;
  final Set<String> westernEnabled;
  final bool ready;

  List<IdjSource> enabledFor(String module) {
    final ids = module == 'western' ? westernEnabled : javEnabled;
    if (ids.isEmpty) return const [];
    return sources
        .where((s) => s.supportsModule(module) && ids.contains(s.id))
        .toList(growable: false);
  }

  IdjSourcesState copyWith({
    List<IdjSource>? sources,
    Set<String>? javEnabled,
    Set<String>? westernEnabled,
    bool? ready,
  }) {
    return IdjSourcesState(
      sources: sources ?? this.sources,
      javEnabled: javEnabled ?? this.javEnabled,
      westernEnabled: westernEnabled ?? this.westernEnabled,
      ready: ready ?? this.ready,
    );
  }
}

class IdjSourcesNotifier extends StateNotifier<IdjSourcesState> {
  IdjSourcesNotifier() : super(const IdjSourcesState()) {
    _ready = _load();
  }

  static const prefsKey = 'idj_source_prefs_v1';
  static const javdbSourceId = 'com.idj.bundled.javdb';
  static const _javdbMigratedKey = 'idj_javdb_readonly_enabled_v1';
  late final Future<void> _ready;

  Future<void> _load() async {
    final sources = await IdjCatalog.load();
    Set<String> jav = {};
    Set<String> western = {};
    var changed = false;
    try {
      final raw = await JasmrDatabase.instance.getMeta(prefsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final j = decoded['jav'];
          final w = decoded['western'];
          if (j is List) jav = j.map((e) => e.toString()).toSet();
          if (w is List) western = w.map((e) => e.toString()).toSet();
        }
      }
      // 清理已删除的内置视频插件残留 id，并自动启用内置 JavDB 只读源一次。
      final known = {for (final source in sources) source.id};
      final beforeJav = jav.length;
      final beforeWestern = western.length;
      jav = jav.where(known.contains).toSet();
      western = western.where(known.contains).toSet();
      if (jav.length != beforeJav || western.length != beforeWestern) {
        changed = true;
      }
      if (sources.any((s) => s.id == javdbSourceId)) {
        final migrated = await JasmrDatabase.instance.getMeta(
          _javdbMigratedKey,
        );
        if (migrated != '1') {
          changed = jav.add(javdbSourceId) || changed;
          await JasmrDatabase.instance.setMeta(_javdbMigratedKey, '1');
        }
      }
      if (changed) {
        await JasmrDatabase.instance.setMeta(
          prefsKey,
          jsonEncode({
            'jav': jav.toList(growable: false),
            'western': western.toList(growable: false),
          }),
        );
      }
    } catch (_) {}
    if (!mounted) return;
    state = IdjSourcesState(
      sources: sources,
      javEnabled: jav,
      westernEnabled: western,
      ready: true,
    );
  }

  Future<void> _persist() async {
    await JasmrDatabase.instance.setMeta(
      prefsKey,
      jsonEncode({
        'jav': state.javEnabled.toList(growable: false),
        'western': state.westernEnabled.toList(growable: false),
      }),
    );
  }

  Future<void> toggle(String module, String id) async {
    await _ready;
    final isWestern = module == 'western';
    final current = isWestern
        ? {...state.westernEnabled}
        : {...state.javEnabled};
    if (!current.remove(id)) current.add(id);
    if (!mounted) return;
    state = isWestern
        ? state.copyWith(westernEnabled: current)
        : state.copyWith(javEnabled: current);
    await _persist();
  }

  Future<void> setAll(String module, bool enabled) async {
    await _ready;
    final ids = enabled
        ? state.sources
              .where((e) => e.supportsModule(module))
              .map((e) => e.id)
              .toSet()
        : <String>{};
    if (!mounted) return;
    state = module == 'western'
        ? state.copyWith(westernEnabled: ids)
        : state.copyWith(javEnabled: ids);
    await _persist();
  }
}

final idjSourcesProvider =
    StateNotifierProvider<IdjSourcesNotifier, IdjSourcesState>((ref) {
      return IdjSourcesNotifier();
    });

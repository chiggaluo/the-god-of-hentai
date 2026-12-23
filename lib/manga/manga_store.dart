import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as mobile_sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'manga_block_rules.dart';
import 'manga_models.dart';

/// 快速搜索条目或分类发生变化时递增，抽屉和快速搜索页面据此刷新。
final ValueNotifier<int> mangaQuickSearchDataRevision = ValueNotifier<int>(0);

/// 未分类旧数据迁移、以及分类列表为空时使用的默认分类。
const String kDefaultMangaQuickSearchCategory = '未分类';

/// 漫画模块自有数据库。
///
/// 首次启动时会把本机旧 JHenTai 的 `db.sqlite` 一次性复制到本软件自己的
/// 应用数据目录作为初始数据（仅迁移一次）；之后所有读写只发生在自有数据库中，
/// 不再依赖、也不再写回设备上安装的 JHenTai。iOS 等没有 JHenTai 的设备会直接
/// 创建全新的空库，用户在「设置 → 高级 → 导入数据」导入 JHenTai 导出的
/// `JHenTaiConfig-*.json` 即可完成迁移。
class JhentaiStore {
  JhentaiStore._();

  static final JhentaiStore instance = JhentaiStore._();

  Database? _db;
  String _dbPath = '';
  bool _initialized = false;
  bool _migratedFromLegacy = false;
  MangaSettingsSnapshot? _snapshot;

  MangaSettingsSnapshot? get cachedSnapshot => _snapshot;

  String get dbPath => _dbPath;

  bool get migratedFromLegacy => _migratedFromLegacy;

  Future<String> _resolveOwnDbPath() async {
    final env = Platform.environment['MANGA_DB_PATH'];
    if (env != null && env.isNotEmpty) return env;
    try {
      final base = await getApplicationSupportDirectory();
      return '${base.path}${Platform.pathSeparator}manga${Platform.pathSeparator}manga_data.sqlite';
    } catch (_) {}
    final appData = Platform.environment['APPDATA'] ?? '';
    if (appData.isNotEmpty) {
      return '$appData${Platform.pathSeparator}com.guoapp.app${Platform.pathSeparator}manga${Platform.pathSeparator}manga_data.sqlite';
    }
    return '${Directory.systemTemp.path}${Platform.pathSeparator}manga_data.sqlite';
  }

  List<String> _legacyJhentaiCandidates() {
    final out = <String>[];
    final env = Platform.environment['JHENTAI_DB_PATH'];
    if (env != null && env.isNotEmpty) out.add(env);
    final appData = Platform.environment['APPDATA'] ?? '';
    if (appData.isNotEmpty) {
      out.add(
        '$appData${Platform.pathSeparator}top.jtmonster${Platform.pathSeparator}jhentai${Platform.pathSeparator}db.sqlite',
      );
      out.add(
        '$appData${Platform.pathSeparator}jhentai${Platform.pathSeparator}db.sqlite',
      );
    }
    return out;
  }

  Future<void> _copyLegacyIfNeeded(String ownPath) async {
    if (File(ownPath).existsSync()) return;
    for (final legacy in _legacyJhentaiCandidates()) {
      final f = File(legacy);
      if (!f.existsSync()) continue;
      try {
        final own = File(ownPath);
        own.parent.createSync(recursive: true);
        // 复制时跳过 WAL 附属文件，主库本身已由 SQLite 保证可读一致性。
        await f.copy(ownPath);
        // 若旧库带 WAL，尽量把尚未 checkpoint 的数据也合并进副本。
        final wal = File('$legacy-wal');
        if (wal.existsSync()) {
          try {
            final tmp = await databaseFactoryFfi.openDatabase(
              ownPath,
              options: OpenDatabaseOptions(singleInstance: false),
            );
            await tmp.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
            await tmp.close();
          } catch (_) {}
        }
        _migratedFromLegacy = true;
        return;
      } catch (_) {
        try {
          if (File(ownPath).existsSync()) File(ownPath).deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<void> _ensureDb() async {
    if (_initialized) return;
    _initialized = true;
    _dbPath = await _resolveOwnDbPath();
    try {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        sqfliteFfiInit();
      } else {
        // Android / iOS 使用 sqflite 默认实现。
      }
      await _copyLegacyIfNeeded(_dbPath);
      final factory =
          (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
          ? databaseFactoryFfi
          : mobile_sqflite.databaseFactory;
      final own = File(_dbPath);
      own.parent.createSync(recursive: true);
      _db = await factory.openDatabase(
        _dbPath,
        options: OpenDatabaseOptions(readOnly: false, singleInstance: false),
      );
      await _db!.rawQuery('PRAGMA busy_timeout = 3000');
      await _ensureSchema();
    } catch (_) {
      _db = null;
    }
  }

  Future<void> _ensureSchema() async {
    final db = _db;
    if (db == null) return;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_config (
        config_key TEXT NOT NULL,
        sub_config_key TEXT NOT NULL,
        value TEXT NOT NULL,
        utime TEXT NOT NULL,
        PRIMARY KEY (config_key, sub_config_key)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS gallery_history_v2 (
        gid INTEGER NOT NULL,
        jsonBody TEXT NOT NULL,
        lastReadTime TEXT NOT NULL,
        PRIMARY KEY (gid)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS block_rule (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        group_id TEXT,
        target TEXT,
        attribute TEXT,
        pattern TEXT,
        expression TEXT
      )
    ''');
    final now = DateTime.now().toString();
    Future<void> putIfAbsent(String key, Map<String, dynamic> value) async {
      final rows = await db.query(
        'local_config',
        columns: ['value'],
        where: "config_key = ? AND sub_config_key = ''",
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isNotEmpty) return;
      await db.insert('local_config', {
        'config_key': key,
        'sub_config_key': '',
        'value': jsonEncode(value),
        'utime': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await putIfAbsent('EHSetting', {'site': 'EX', 'redirect2Eh': false});
    await putIfAbsent('userSetting', {'userName': '', 'ipbMemberId': ''});
    await putIfAbsent('favoriteSetting', {
      'favoriteTagNames': jsonEncode([
        '单行本杂志',
        '散图',
        '3d',
        'artcg',
        '游戏与设定',
        'cos',
        '最喜欢的画师',
        'ai',
        '9',
        '10',
      ]),
      'favoriteCounts': List<int>.filled(10, 0),
    });
    await putIfAbsent('networkSetting', {
      'pageCacheMaxAge': 3600000,
      'cacheImageExpireDuration': 604800000,
      'enableDomainFronting': false,
      'proxyType': 0,
      'proxyAddress': '',
      'perHostProxyRouting': false,
      'connectTimeout': 20000,
      'receiveTimeout': 30000,
      'imageConcurrency': 8,
    });
    await putIfAbsent('preferenceSetting', {
      'showComments': false,
      'showAllComments': false,
      'enableDefaultFavorite': false,
      'useBuiltInBlockedUsers': true,
      'resumeBrowsingPosition': true,
      'enableQuickSearchDrawerGesture': true,
      'preloadGalleryCover': true,
      'defaultTab': 0,
      'showGalleryTagVoteStatus': true,
      'showAllGalleryTitles': true,
      'simpleDashboardMode': false,
      'confirmDestructiveActions': true,
      'showBlockedPlaceholder': false,
    });
    await putIfAbsent('advancedSetting', {
      'enableLogging': false,
      'enableVerboseLogging': false,
      'enableCheckUpdate': true,
      'enableCheckClipboard': false,
      'inNoImageMode': false,
    });
    await putIfAbsent('securitySetting', {
      'enableBlur': false,
      'enablePasswordAuth': false,
      'enableBiometricAuth': false,
      'enableAuthOnResume': false,
      'hideImagesInAlbum': false,
    });
    await putIfAbsent('styleSetting', {
      'themeMode': 0,
      'listMode': 0,
      'crossAxisCountInWaterFallFlow': 2,
      'crossAxisCountInGridDownloadPageForGroup': 2,
      'crossAxisCountInGridDownloadPageForGallery': 5,
      'crossAxisCountInDetailPage': 3,
      'thumbnailSingleColumn': false,
      'pageListMode': 0,
      'moveCover2RightSide': false,
      'layout': 1,
      'layoutFollowOrientation': true,
      'portraitLayout': 0,
      'landscapeLayout': 1,
    });
    await putIfAbsent('siteSetting', {
      'preferJapaneseTitle': false,
      'isLargeThumbnail': false,
      'frontPageDisplayType': 0,
      'thumbnailRows': 4,
      'thumbnailsCountPerPage': 20,
    });
    await putIfAbsent('mouseSetting', {'wheelScrollSpeed': 1.0});
    await putIfAbsent('readSetting', {
      'imageSpace': 10,
      'showThumbnails': true,
      'showScrollBar': true,
      'showStatusInfo': true,
      'readDirection': 0,
      'readMode': 0,
      'deviceDirection': 0,
      'turnPageMode': 0,
      'preloadDistance': 3,
      'preloadDistanceLocal': 3,
      'preloadPageCount': 5,
      'preloadPageCountLocal': 5,
      'enableImmersiveMode': false,
      'keepScreenAwakeWhenReading': true,
      'enableCustomReadBrightness': false,
      'customBrightness': 0.5,
      'enablePageTurnByVolumeKeys': false,
      'enablePageTurnAnime': true,
      'enableDoubleTapToScaleUp': true,
      'enableTapDragToScaleUp': true,
      'enableBottomMenu': true,
      'enableAutoSwitchGallery': false,
      'autoModeInterval': 5,
      'autoModeStyle': 0,
      'notchOptimization': false,
      'enableMaxImageKilobyte': false,
      'maxImageKilobyte': 4096,
      'autoDetectWebtoon': true,
      'enableOrientationSpecificReadDirection': false,
    });
    await putIfAbsent('randomPoolSetting', {
      'pools': [],
      'currentPoolIndex': 0,
      'shuffleWithoutRepetition': false,
      'splitByFile': true,
      'autoAddFavorite': true,
    });
    await putIfAbsent('quickSearch', {});
  }

  Future<MangaSettingsSnapshot> loadSnapshot({bool force = false}) async {
    await _ensureDb();
    if (!force && _snapshot != null) return _snapshot!;

    final configs = <String, Map<String, dynamic>>{};
    var cookiesHeader = '';
    var userName = '';
    var memberId = '';
    var isLoggedIn = false;
    var site = 'EX';
    var redirect2Eh = false;
    var randomPools = <MangaRandomPool>[];
    var currentPoolIndex = 0;
    var shuffle = false;
    var splitByFile = true;
    var autoAddFavorite = true;
    final favoriteCategories = <MangaFavoriteCategory>[];
    var searchHistoryList = <String>[];
    var builtInBlockedUsers = <Map<String, dynamic>>[];
    var blockRules = <Map<String, dynamic>>[];

    if (_db != null) {
      try {
        final rows = await _db!.query(
          'local_config',
          columns: ['config_key', 'sub_config_key', 'value'],
          where: "sub_config_key = ''",
        );
        for (final row in rows) {
          final key = (row['config_key'] ?? '').toString();
          final raw = (row['value'] ?? '').toString();
          if (key == 'eh_cookies') {
            cookiesHeader = _parseCookies(raw);
            continue;
          }
          if (key == 'searchHistory') {
            try {
              final decoded = jsonDecode(raw);
              if (decoded is List) {
                searchHistoryList = decoded
                    .map((e) => e.toString())
                    .where((e) => e.isNotEmpty)
                    .toList();
              }
            } catch (_) {}
            continue;
          }
          if (key == 'builtInBlockedUser') {
            try {
              final decoded = jsonDecode(raw);
              if (decoded is List) {
                builtInBlockedUsers = decoded
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList();
              }
            } catch (_) {}
            continue;
          }
          if (key == 'randomPoolSetting') {
            try {
              final map = jsonDecode(raw);
              if (map is Map) {
                currentPoolIndex =
                    (map['currentPoolIndex'] as num?)?.toInt() ?? 0;
                shuffle = map['shuffleWithoutRepetition'] == true;
                splitByFile = map['splitByFile'] != false;
                autoAddFavorite = map['autoAddFavorite'] != false;
                final pools = map['pools'];
                if (pools is List) {
                  randomPools = pools
                      .whereType<Map>()
                      .map(
                        (p) => MangaRandomPool(
                          name: (p['name'] ?? '随机池').toString(),
                          galleries: ((p['galleries'] as List?) ?? const [])
                              .map((e) => e.toString())
                              .where((e) => e.isNotEmpty)
                              .toList(),
                        ),
                      )
                      .toList();
                }
              }
            } catch (_) {}
            continue;
          }
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              configs[key] = Map<String, dynamic>.from(decoded);
            }
          } catch (_) {}
        }

        final eh = configs['EHSetting'];
        if (eh != null) {
          // 本软件漫画模块只访问 ExHentai（里站），忽略旧配置里残留的 EH 站点选择。
          site = 'EX';
          redirect2Eh = false;
        }
        final user = configs['userSetting'];
        if (user != null) {
          userName = (user['userName'] ?? '').toString();
          memberId = (user['ipbMemberId'] ?? '').toString();
        }

        final fav = configs['favoriteSetting'];
        if (fav != null) {
          List<String> names = const [];
          List<int> counts = const [];
          try {
            final n = fav['favoriteTagNames'];
            final decodedN = n is String ? jsonDecode(n) : n;
            if (decodedN is List)
              names = decodedN.map((e) => e.toString()).toList();
          } catch (_) {}
          try {
            final c = fav['favoriteCounts'];
            final decodedC = c is String ? jsonDecode(c) : c;
            if (decodedC is List) {
              counts = decodedC.map((e) => int.tryParse('$e') ?? 0).toList();
            }
          } catch (_) {}
          for (var i = 0; i < 10; i++) {
            favoriteCategories.add(
              MangaFavoriteCategory(
                index: i,
                name: i < names.length && names[i].isNotEmpty
                    ? names[i]
                    : '收藏夹 ${i + 1}',
                count: i < counts.length ? counts[i] : 0,
              ),
            );
          }
        }
        try {
          final ruleRows = await _db!.query('block_rule', orderBy: 'id ASC');
          blockRules = ruleRows
              .map((r) => Map<String, dynamic>.from(r))
              .toList();
        } catch (_) {}
      } catch (_) {}
    }

    final cookieNames = cookiesHeader
        .split(';')
        .map((e) => e.trim().split('=').first)
        .toSet();
    isLoggedIn =
        cookieNames.contains('ipb_member_id') &&
        cookieNames.contains('ipb_pass_hash');

    _snapshot = MangaSettingsSnapshot(
      cookiesHeader: cookiesHeader,
      isLoggedIn: isLoggedIn,
      userName: userName.isEmpty
          ? (isLoggedIn ? 'ExHentai 账户' : '未登录')
          : userName,
      memberId: memberId,
      site: site,
      redirect2Eh: redirect2Eh,
      configs: configs,
      favoriteCategories: favoriteCategories,
      randomPools: randomPools,
      currentPoolIndex: currentPoolIndex,
      shuffleWithoutRepetition: shuffle,
      splitByFile: splitByFile,
      autoAddFavorite: autoAddFavorite,
      searchHistoryList: searchHistoryList,
      builtInBlockedUsers: builtInBlockedUsers,
      blockRules: blockRules,
      dbPath: _dbPath,
      dbAvailable: _db != null,
      migratedFromLegacy: _migratedFromLegacy,
    );
    return _snapshot!;
  }

  String _parseCookies(String raw) {
    try {
      final decoded = jsonDecode(raw);
      final list = decoded is List ? decoded : const [];
      final parts = <String>[];
      for (final item in list) {
        String s;
        if (item is Map) {
          s = '${item['name'] ?? ''}=${item['value'] ?? ''}';
        } else {
          s = item.toString().split(';').first.trim();
        }
        final eq = s.indexOf('=');
        if (eq > 0) {
          parts.add(
            '${s.substring(0, eq).trim()}=${s.substring(eq + 1).trim()}',
          );
        }
      }
      return parts.join('; ');
    } catch (_) {
      return '';
    }
  }

  Future<String?> readRawConfig(String key, {String subKey = ''}) async {
    await _ensureDb();
    if (_db == null) return null;
    try {
      final rows = await _db!.query(
        'local_config',
        columns: ['value'],
        where: 'config_key = ? AND sub_config_key = ?',
        whereArgs: [key, subKey],
        limit: 1,
      );
      return rows.isEmpty ? null : (rows.first['value'] ?? '').toString();
    } catch (_) {
      return null;
    }
  }

  Future<void> writeRawConfig(
    String key,
    String value, {
    String subKey = '',
  }) async {
    await _ensureDb();
    if (_db == null) return;
    try {
      await _db!.insert('local_config', {
        'config_key': key,
        'sub_config_key': subKey,
        'value': value,
        'utime': DateTime.now().toString(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  Future<void> writeConfigJson(String key, Object? value) async {
    await writeRawConfig(key, jsonEncode(value));
    await loadSnapshot(force: true);
  }

  Future<void> deleteRawConfig(String key, {String? subKey}) async {
    await _ensureDb();
    if (_db == null) return;
    try {
      if (subKey == null) {
        await _db!.delete(
          'local_config',
          where: 'config_key = ?',
          whereArgs: [key],
        );
      } else {
        await _db!.delete(
          'local_config',
          where: 'config_key = ? AND sub_config_key = ?',
          whereArgs: [key, subKey],
        );
      }
    } catch (_) {}
  }

  Future<List<MangaHistoryEntry>> loadHistory({int limit = 300}) async {
    await _ensureDb();
    if (_db == null) return const [];
    for (final table in ['gallery_history_v2', 'gallery_history']) {
      try {
        final rows = await _db!.rawQuery(
          'SELECT gid, jsonBody, lastReadTime FROM $table '
          'ORDER BY lastReadTime DESC LIMIT ?',
          [limit],
        );
        final out = <MangaHistoryEntry>[];
        for (final row in rows) {
          try {
            final gid = (row['gid'] as num?)?.toInt();
            final map = jsonDecode((row['jsonBody'] ?? '{}').toString());
            if (map is! Map) continue;
            final gallery = MangaGallery.fromJhenTaiHistory(
              Map<String, dynamic>.from(map),
              fallbackGid: gid,
            );
            if (gallery.gid <= 0) continue;
            final t = DateTime.tryParse(
              (row['lastReadTime'] ?? '').toString().replaceFirst(' ', 'T'),
            );
            out.add(
              MangaHistoryEntry(
                gallery: gallery,
                lastReadTime: t ?? DateTime.fromMillisecondsSinceEpoch(0),
              ),
            );
          } catch (_) {}
        }
        return out;
      } catch (_) {
        continue;
      }
    }
    return const [];
  }

  Future<void> saveHistory(MangaGallery gallery) async {
    await _ensureDb();
    if (_db == null || gallery.gid <= 0) return;
    try {
      await _db!.insert('gallery_history_v2', {
        'gid': gallery.gid,
        'jsonBody': jsonEncode(gallery.toJhenTaiHistoryJson()),
        'lastReadTime': DateTime.now().toString(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  Future<int?> loadReadIndex(int gid) async {
    await _ensureDb();
    if (_db == null) return null;
    try {
      final rows = await _db!.query(
        'local_config',
        columns: ['value'],
        where: "config_key = 'readIndexRecord' AND sub_config_key = ?",
        whereArgs: ['$gid'],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final raw = (rows.first['value'] ?? '').toString();
      try {
        final parsed = jsonDecode(raw);
        if (parsed is num) return parsed.toInt();
        if (parsed is String) return int.tryParse(parsed);
      } catch (_) {}
      return int.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveReadIndex(int gid, int index) async {
    await _ensureDb();
    if (_db == null || gid <= 0) return;
    try {
      await _db!.insert('local_config', {
        'config_key': 'readIndexRecord',
        'sub_config_key': '$gid',
        'value': '$index',
        'utime': DateTime.now().toString(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> loadQuickSearchMap() async {
    await _ensureDb();
    final raw = await readRawConfig('quickSearch');
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> saveQuickSearchMap(Map<String, dynamic> map) async {
    await writeRawConfig('quickSearch', jsonEncode(map));
    mangaQuickSearchDataRevision.value++;
    await loadSnapshot(force: true);
  }

  Future<List<String>> loadQuickSearchCategories() async {
    await _ensureDb();
    final out = <String>[];
    void add(String raw) {
      final name = raw.trim();
      if (name.isNotEmpty && !out.contains(name)) out.add(name);
    }

    final raw = await readRawConfig('quickSearchCategories');
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              add((item['name'] ?? item['title'] ?? '').toString());
            } else {
              add(item.toString());
            }
          }
        }
      } catch (_) {}
    }
    // 兼容旧数据：如果条目里带有 category 但分类列表里还没有，也补进去。
    final map = await loadQuickSearchMap();
    for (final config in map.values) {
      if (config is Map) {
        add((config['category'] ?? config['categoryName'] ?? '').toString());
      }
    }
    if (out.isEmpty) out.add(kDefaultMangaQuickSearchCategory);
    return out;
  }

  Future<void> saveQuickSearchCategories(List<String> categories) async {
    final cleaned = <String>[];
    for (final raw in categories) {
      final name = raw.trim();
      if (name.isNotEmpty && !cleaned.contains(name)) cleaned.add(name);
    }
    if (cleaned.isEmpty) cleaned.add(kDefaultMangaQuickSearchCategory);
    await writeRawConfig('quickSearchCategories', jsonEncode(cleaned));
    mangaQuickSearchDataRevision.value++;
  }

  Future<List<String>> loadSearchHistory() async {
    await _ensureDb();
    final raw = await readRawConfig('searchHistory');
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }
    return (await loadSnapshot()).searchHistoryList;
  }

  Future<void> saveSearchHistory(List<String> list) async {
    await writeRawConfig('searchHistory', jsonEncode(list));
    await loadSnapshot(force: true);
  }

  Future<void> updateConfigField(
    String configKey,
    String field,
    Object? value,
  ) async {
    await updateConfigFields(configKey, {field: value});
  }

  Future<void> updateConfigFields(
    String configKey,
    Map<String, Object?> patch,
  ) async {
    await _ensureDb();
    if (_db == null) return;
    final current = Map<String, dynamic>.from(
      (await loadSnapshot(force: true)).config(configKey),
    );
    current.addAll(patch);
    try {
      await _db!.insert('local_config', {
        'config_key': configKey,
        'sub_config_key': '',
        'value': jsonEncode(current),
        'utime': DateTime.now().toString(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await loadSnapshot(force: true);
    } catch (_) {}
  }

  Future<void> updateSite(String site) async {
    await updateConfigFields('EHSetting', {'site': 'EX', 'redirect2Eh': false});
  }

  Future<void> updateRandomPoolConfig({
    List<MangaRandomPool>? pools,
    int? currentPoolIndex,
    bool? shuffleWithoutRepetition,
    bool? splitByFile,
    bool? autoAddFavorite,
  }) async {
    final snap = await loadSnapshot(force: true);
    final old = snap.config('randomPoolSetting');
    final next = Map<String, dynamic>.from(old);
    if (pools != null) {
      next['pools'] = pools
          .map((p) => {'name': p.name, 'galleries': p.galleries})
          .toList();
    }
    if (currentPoolIndex != null) next['currentPoolIndex'] = currentPoolIndex;
    if (shuffleWithoutRepetition != null)
      next['shuffleWithoutRepetition'] = shuffleWithoutRepetition;
    if (splitByFile != null) next['splitByFile'] = splitByFile;
    if (autoAddFavorite != null) next['autoAddFavorite'] = autoAddFavorite;
    await writeConfigJson('randomPoolSetting', next);
  }

  Map<String, String> _cookieMapFromHeader(String raw) {
    final map = <String, String>{};
    for (final part in raw.split(';')) {
      final s = part.trim();
      final eq = s.indexOf('=');
      if (eq <= 0) continue;
      final name = s.substring(0, eq).trim();
      final value = s.substring(eq + 1).trim();
      final lowerName = name.toLowerCase();
      if (lowerName == 'expires' ||
          lowerName == 'path' ||
          lowerName == 'domain' ||
          lowerName == 'max-age' ||
          name == '__utmp') {
        continue;
      }
      if (name == 'igneous') {
        final lower = value.toLowerCase();
        if (lower.isEmpty ||
            lower == 'mystery' ||
            lower == 'deleted' ||
            lower == 'null') {
          continue;
        }
      }
      if (name.isNotEmpty && value.isNotEmpty) map[name] = value;
    }
    return map;
  }

  String _cookieHeaderFromMap(Map<String, String> map) =>
      map.entries.map((e) => '${e.key}=${e.value}').join('; ');

  /// 保存登录后的完整 Cookie（a=b; c=d）。只保留有效字段，不把
  /// igneous=mystery 之类失败凭证落库；同时把站点固定为 ExHentai。
  Future<void> saveAccountCookies(
    String cookieHeader, {
    String? userName,
    String? memberId,
  }) async {
    final map = _cookieMapFromHeader(cookieHeader);
    final list = map.entries.map((e) => '${e.key}=${e.value}').toList();
    await writeRawConfig('eh_cookies', jsonEncode(list));
    final user = Map<String, dynamic>.from(
      (await loadSnapshot(force: true)).config('userSetting'),
    );
    if (userName != null) user['userName'] = userName;
    if (memberId != null) user['ipbMemberId'] = memberId;
    await writeConfigJson('userSetting', user);
    final eh =
        Map<String, dynamic>.from(
            (await loadSnapshot(force: true)).config('EHSetting'),
          )
          ..['site'] = 'EX'
          ..['redirect2Eh'] = false;
    await writeConfigJson('EHSetting', eh);
  }

  /// 把 ExHentai 响应头里的 Set-Cookie 合并进已有登录 Cookie。
  /// 返回合并后的完整 Cookie 请求头。
  Future<String> mergeAccountCookies(Map<String, String> updates) async {
    final snap = await loadSnapshot(force: true);
    final map = _cookieMapFromHeader(snap.cookiesHeader);
    final patch = _cookieMapFromHeader(
      updates.entries.map((e) => '${e.key}=${e.value}').join('; '),
    );
    map.addAll(patch);
    final list = map.entries.map((e) => '${e.key}=${e.value}').toList();
    await writeRawConfig('eh_cookies', jsonEncode(list));
    return _cookieHeaderFromMap(map);
  }

  Future<void> logout() async {
    await deleteRawConfig('eh_cookies');
    final user = Map<String, dynamic>.from(
      (await loadSnapshot(force: true)).config('userSetting'),
    );
    user['userName'] = '';
    user['ipbMemberId'] = '';
    await writeConfigJson('userSetting', user);
  }

  Future<void> saveDefaultFavoriteIndex(int? index) async {
    final user = Map<String, dynamic>.from(
      (await loadSnapshot(force: true)).config('userSetting'),
    );
    if (index == null || index < 0 || index > 9) {
      user.remove('defaultFavoriteIndex');
    } else {
      user['defaultFavoriteIndex'] = index;
    }
    await writeConfigJson('userSetting', user);
    await loadSnapshot(force: true);
  }

  /// 把详情页里选中的标题片段加入本地屏蔽规则（对应原版 blockTitle：
  /// gallery / title / contain）。返回 false 表示规则已存在。
  Future<bool> addTitleBlockRule(String text) async {
    final expr = text.trim();
    if (expr.isEmpty) return false;
    final snap = await loadSnapshot();
    final exists = snap.blockRules.any(
      (r) =>
          (r['target'] is num ? (r['target'] as num).toInt() : 0) == 0 &&
          (r['attribute'] is num ? (r['attribute'] as num).toInt() : 0) == 0 &&
          (r['pattern'] is num ? (r['pattern'] as num).toInt() : 50) == 50 &&
          (r['expression'] ?? '').toString() == expr,
    );
    if (exists) return false;
    final groupId = 'local-${DateTime.now().microsecondsSinceEpoch}';
    await upsertBlockRule({
      'group_id': groupId,
      'target': 0,
      'attribute': 0,
      'pattern': 50,
      'expression': expr,
    });
    await bumpBlockRuleVersion();
    return true;
  }

  /// 把详情页里的标签加入本地屏蔽规则（gallery / tag / equal）。
  ///
  /// 标签规则必须使用 attribute=10；此前误用标题规则导致屏蔽 tag 不生效。
  /// 返回 false 表示同样的标签规则已经存在。
  Future<bool> addTagBlockRule(MangaTag tag) async {
    final ns = tag.namespace.trim();
    final key = tag.key.trim();
    if (key.isEmpty) return false;
    final expr = ns.isEmpty || ns == 'temp' ? key : '$ns:$key';
    final normalized = expr.toLowerCase();
    final snap = await loadSnapshot();
    final exists = snap.blockRules.any((r) {
      final target = r['target'] is num ? (r['target'] as num).toInt() : 0;
      final attribute = r['attribute'] is num
          ? (r['attribute'] as num).toInt()
          : 0;
      final pattern = r['pattern'] is num ? (r['pattern'] as num).toInt() : 50;
      final existing = (r['expression'] ?? '').toString().trim().toLowerCase();
      return target == 0 &&
          attribute == 10 &&
          (pattern == 0 || pattern == 50) &&
          existing == normalized;
    });
    if (exists) return false;
    // 兼容修复：旧版在 tag 菜单点“本地屏蔽”时存成了标题包含规则
    // （attribute=0）。用户重新对该 tag 执行屏蔽时直接把旧规则升级为
    // 正确的标签规则，避免留下一条不生效的旧规则。
    for (final r in snap.blockRules) {
      final target = r['target'] is num ? (r['target'] as num).toInt() : 0;
      final attribute = r['attribute'] is num
          ? (r['attribute'] as num).toInt()
          : 0;
      final pattern = r['pattern'] is num ? (r['pattern'] as num).toInt() : 50;
      final existing = (r['expression'] ?? '').toString().trim().toLowerCase();
      final isLegacyTagRule =
          target == 0 &&
          attribute == 0 &&
          pattern == 50 &&
          (existing == key.toLowerCase() || existing == normalized);
      if (!isLegacyTagRule) continue;
      final upgraded = Map<String, dynamic>.from(r)
        ..['attribute'] = 10
        ..['pattern'] = 0
        ..['expression'] = expr;
      await upsertBlockRule(upgraded);
      await bumpBlockRuleVersion();
      return true;
    }
    final groupId = 'local-${DateTime.now().microsecondsSinceEpoch}';
    await upsertBlockRule({
      'group_id': groupId,
      'target': 0,
      'attribute': 10,
      'pattern': 0,
      'expression': expr,
    });
    await bumpBlockRuleVersion();
    return true;
  }

  /// 把上传者加入本地屏蔽规则。上传者在标签体系里是 `uploader:名称`，
  /// 因此按 tag / equal（attribute=10）保存；同时兼容旧的 attribute=20 规则。
  Future<bool> addUploaderBlockRule(String uploader) async {
    final name = MangaBlockRules.normalizeUploader(uploader);
    if (name.isEmpty) return false;
    final tagExpr = 'uploader:$name';
    final normalizedTag = tagExpr.toLowerCase();
    final normalizedName = name.toLowerCase();
    final snap = await loadSnapshot();
    final exists = snap.blockRules.any((r) {
      final target = r['target'] is num ? (r['target'] as num).toInt() : 0;
      final attribute = r['attribute'] is num
          ? (r['attribute'] as num).toInt()
          : 0;
      final pattern = r['pattern'] is num ? (r['pattern'] as num).toInt() : 50;
      final existing = (r['expression'] ?? '').toString().trim().toLowerCase();
      if (target != 0 || (pattern != 0 && pattern != 50)) return false;
      if (attribute == 20) {
        final existingName = MangaBlockRules.normalizeUploader(
          existing,
        ).toLowerCase();
        return existingName == normalizedName;
      }
      return attribute == 10 &&
          (existing == normalizedTag || existing == normalizedName);
    });
    if (exists) return false;
    final groupId = 'local-${DateTime.now().microsecondsSinceEpoch}';
    await upsertBlockRule({
      'group_id': groupId,
      'target': 0,
      'attribute': 10,
      'pattern': 0,
      'expression': tagExpr,
    });
    await bumpBlockRuleVersion();
    return true;
  }

  Future<List<Map<String, dynamic>>> loadBlockRules() async {
    await _ensureDb();
    if (_db == null) return const [];
    try {
      final rows = await _db!.query('block_rule', orderBy: 'id ASC');
      return rows.map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> replaceBlockRules(
    List<Map<String, dynamic>> rules, {
    bool clearExisting = true,
  }) async {
    await _ensureDb();
    if (_db == null) return;
    try {
      if (clearExisting) await _db!.delete('block_rule');
      for (final r in rules) {
        final row = Map<String, dynamic>.from(r)..remove('id');
        await _db!.insert('block_rule', row);
      }
      await loadSnapshot(force: true);
    } catch (_) {}
  }

  Future<void> upsertBlockRule(Map<String, dynamic> rule) async {
    await _ensureDb();
    if (_db == null) return;
    try {
      final id = rule['id'];
      if (id is num) {
        final row = Map<String, dynamic>.from(rule);
        await _db!.update(
          'block_rule',
          row,
          where: 'id = ?',
          whereArgs: [id.toInt()],
        );
      } else {
        final row = Map<String, dynamic>.from(rule)..remove('id');
        await _db!.insert('block_rule', row);
      }
      await loadSnapshot(force: true);
    } catch (_) {}
  }

  Future<void> deleteBlockRule(int id) async {
    await _ensureDb();
    if (_db == null) return;
    try {
      await _db!.delete('block_rule', where: 'id = ?', whereArgs: [id]);
      await loadSnapshot(force: true);
    } catch (_) {}
  }

  Future<void> bumpBlockRuleVersion() async {
    await writeRawConfig(
      'displayBlockingRulesGroup',
      DateTime.now().millisecondsSinceEpoch.toString(),
    );
    MangaBlockRules.notifyChanged();
  }

  // ---------- 浏览位置恢复 ----------

  Future<void> saveBrowsingSession(Map<String, dynamic> session) async {
    await writeConfigJson('browsingSession', session);
  }

  Future<Map<String, dynamic>> loadBrowsingSession() async {
    final raw = await readRawConfig('browsingSession');
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return const {};
  }

  Future<void> clearBrowsingSession() async {
    await writeRawConfig('browsingSession', '{}');
  }

  // ---------- 导入 / 导出底层数据（与 JHenTai 的 CloudConfig 格式对齐） ----------

  Future<List<Map<String, dynamic>>> loadAllReadIndexRecords() async {
    await _ensureDb();
    if (_db == null) return const [];
    try {
      final rows = await _db!.query(
        'local_config',
        where: "config_key = 'readIndexRecord' AND sub_config_key != ''",
      );
      return rows
          .map(
            (r) => {
              'configKey': 'readIndexRecord',
              'subConfigKey': (r['sub_config_key'] ?? '').toString(),
              'value': (r['value'] ?? '').toString(),
              'utime': (r['utime'] ?? '').toString(),
            },
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<int> importReadIndexRecords(List list) async {
    await _ensureDb();
    if (_db == null) return 0;
    var n = 0;
    for (final item in list) {
      if (item is! Map) continue;
      final sub = (item['subConfigKey'] ?? '').toString();
      if (sub.isEmpty) continue;
      final rawValue = item['value'];
      final value = rawValue is String ? rawValue : jsonEncode(rawValue);
      await _db!.insert('local_config', {
        'config_key': 'readIndexRecord',
        'sub_config_key': sub,
        'value': value,
        'utime': (item['utime'] ?? DateTime.now().toString()).toString(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      n++;
    }
    await loadSnapshot(force: true);
    return n;
  }

  Future<List<Map<String, dynamic>>> loadHistoryRaw({int limit = 10000}) async {
    await _ensureDb();
    if (_db == null) return const [];
    try {
      final rows = await _db!.rawQuery(
        'SELECT gid, jsonBody, lastReadTime FROM gallery_history_v2 ORDER BY lastReadTime DESC LIMIT ?',
        [limit],
      );
      return rows
          .map(
            (r) => {
              'gid': r['gid'],
              'jsonBody': (r['jsonBody'] ?? '{}').toString(),
              'lastReadTime': (r['lastReadTime'] ?? '').toString(),
            },
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<int> importHistoryRaw(List list) async {
    await _ensureDb();
    if (_db == null) return 0;
    var n = 0;
    for (final item in list) {
      if (item is! Map) continue;
      final gid = (item['gid'] as num?)?.toInt();
      final bodyRaw = item['jsonBody'];
      if (gid == null || gid <= 0 || bodyRaw == null) continue;
      final body = bodyRaw is String ? bodyRaw : jsonEncode(bodyRaw);
      await _db!.insert('gallery_history_v2', {
        'gid': gid,
        'jsonBody': body,
        'lastReadTime': (item['lastReadTime'] ?? DateTime.now().toString())
            .toString(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      n++;
    }
    return n;
  }

  Future<void> clearHistory() async {
    await _ensureDb();
    if (_db == null) return;
    try {
      await _db!.delete('gallery_history_v2');
      await _db!.delete('gallery_history');
    } catch (_) {}
  }

  // ---------- 统一数据导入导出扩展 ----------

  /// 导出 local_config 中的根配置（不含登录 Cookie 与单独处理的数据）。
  Future<Map<String, String>> exportConfigsForTransfer({
    Set<String> excludeKeys = const {},
  }) async {
    await _ensureDb();
    if (_db == null) return {};
    try {
      final rows = await _db!.query(
        'local_config',
        columns: ['config_key', 'value'],
        where: "sub_config_key = ''",
      );
      final out = <String, String>{};
      for (final row in rows) {
        final key = (row['config_key'] ?? '').toString();
        final value = (row['value'] ?? '').toString();
        if (key.isEmpty || key == 'eh_cookies') continue;
        if (excludeKeys.contains(key)) continue;
        out[key] = value;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  /// 合并写入根配置；同 key 以导入值为准，不删除本机独有配置。
  Future<int> importConfigsForTransfer(Map<String, String> configs) async {
    await _ensureDb();
    if (_db == null) return 0;
    var n = 0;
    try {
      final now = DateTime.now().toString();
      for (final entry in configs.entries) {
        final key = entry.key.trim();
        if (key.isEmpty || key == 'eh_cookies' || key == 'readIndexRecord') {
          continue;
        }
        await _db!.insert('local_config', {
          'config_key': key,
          'sub_config_key': '',
          'value': entry.value,
          'utime': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        n++;
      }
      if (n > 0) await loadSnapshot(force: true);
    } catch (_) {}
    return n;
  }

  /// 合并本地屏蔽规则：按目标/属性/匹配方式/表达式去重，不删除本机已有规则。
  Future<int> mergeBlockRulesForTransfer(
    List<Map<String, dynamic>> incoming,
  ) async {
    await _ensureDb();
    if (_db == null) return 0;
    try {
      final existing = await loadBlockRules();
      String signature(Map<String, dynamic> row) {
        int asInt(Object? value, int fallback) {
          if (value is num) return value.toInt();
          return int.tryParse('$value') ?? fallback;
        }

        return '${asInt(row['target'], 0)}|'
            '${asInt(row['attribute'], 0)}|'
            '${asInt(row['pattern'], 50)}|'
            '${(row['expression'] ?? '').toString().trim()}';
      }

      final seen = existing.map(signature).toSet();
      var added = 0;
      final nowMicros = DateTime.now().microsecondsSinceEpoch;
      for (var i = 0; i < incoming.length; i++) {
        final raw = Map<String, dynamic>.from(incoming[i])..remove('id');
        final expression = (raw['expression'] ?? '').toString().trim();
        if (expression.isEmpty) continue;
        raw['expression'] = expression;
        final sig = signature(raw);
        if (!seen.add(sig)) continue;
        raw['target'] ??= 0;
        raw['attribute'] ??= 0;
        raw['pattern'] ??= 50;
        if ((raw['group_id'] ?? '').toString().trim().isEmpty) {
          raw['group_id'] = 'local-${nowMicros + i}';
        }
        await _db!.insert('block_rule', raw);
        added++;
      }
      if (added > 0) await bumpBlockRuleVersion();
      await loadSnapshot(force: true);
      return added;
    } catch (_) {
      return 0;
    }
  }
}

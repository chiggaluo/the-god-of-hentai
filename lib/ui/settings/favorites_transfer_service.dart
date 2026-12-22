import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:duanju_app/hanime/hanime_runtime.dart';
import 'package:duanju_app/kiko/src/services/jasmr_database.dart';
import 'package:duanju_app/kiko/src/utils/file_picker_compat.dart';
import 'package:duanju_app/manga/manga_models.dart';
import 'package:duanju_app/manga/manga_store.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/gal_novel/novel_store.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// 统一收藏导出结果。
class FavoritesTransferExportResult {
  const FavoritesTransferExportResult({
    required this.file,
    required this.shared,
    required this.stats,
  });

  final File file;
  final bool shared;
  final Map<String, int> stats;
}

/// 统一收藏导入结果。
class FavoritesTransferImportResult {
  const FavoritesTransferImportResult({
    this.cancelled = false,
    this.stats = const {},
    this.warnings = const [],
  });

  final bool cancelled;
  final Map<String, int> stats;
  final List<String> warnings;
}

class FavoritesTransferException implements Exception {
  const FavoritesTransferException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 统一数据导入导出：
///
/// 把音频（标记/在线播放列表/本地播放列表）、漫画（随机池/阅读进度/快速搜索/
/// 本地屏蔽规则/设置）、视频（我的喜爱/2D/3D 列表/本地收藏与设置）、
/// Gal（游戏收藏/评价/本地标签喜爱 + 小说 EPUB/批注）以及软件整体设置、
/// 按钮开关、全局背景图和自定义名称打包到**同一个 zip 文件**，方便电脑与
/// 手机之间互相迁移。
/// 导入采用“合并追加”策略：收藏/进度/规则按 id 或内容去重合并，不删除本机
/// 已有数据；设置类项目以导入文件为准，重启应用后全部生效。
///
/// zip 内部结构：
/// - manifest.json   应用标识、版本、导出时间、数量统计
/// - data.json       各板块与整体设置的结构化数据
/// - settings/       全局背景图、自定义名称等文件型设置
/// - novels/books/   需要携带的小说 EPUB 原文件
/// - novels/covers/  小说封面（可选）
class FavoritesTransferService {
  FavoritesTransferService._();

  static const String _manifestName = 'manifest.json';
  static const String _dataName = 'data.json';
  static const String _settingsDir = 'settings/';
  static const String _backgroundEntry =
      '${_settingsDir}custom_app_background.jpg';
  static const String _appIdentityEntry = '${_settingsDir}app_identity.json';
  static const String _appId = 'HengtaiZhishen';
  static const Set<String> _legacyAppIds = {'GuoAppUnified'};
  static const String _kind = 'favorites-transfer';
  static const int _version = 2;

  static const String _novelBooksKey = 'gal_novels_books_v1';
  static const String _novelAnnotationsKey = 'gal_novels_annotations_v1';
  static const String _novelReviewsKey = 'gal_novels_reviews_v1';

  static const String _javdbListWorksPrefix = 'javdb_list_works_v1_';

  static const List<String> _audioMetaKeys = [
    'asmr_online_collection_v1',
    'asmr_online_collection_last_sync',
    'asmr_marks_last_sync',
    'content_favorites_v1',
    'dlsite_liked_works_v1',
    'dlsite_saved_works_v1',
  ];

  static const List<String> _videoMetaKeys = [
    'jav_liked_works_v1',
    'jav_marked_works_v1',
    'jav_history_v1',
    'jav_cover_blur_v1',
    'jav_default_quality_v1',
    'jav_missav_source_v1',
    'jav_custom_sources_v1',
    'javdb_local_want_v1',
    'javdb_local_want_hidden_v1',
    'javdb_want_snapshot_v1',
    'javdb_want_synced_at_v1',
    'javdb_lists_snapshot_v1',
    'javdb_lists_synced_at_v1',
    'western_liked_works_v1',
    'western_marked_works_v1',
    'western_history_v1',
    'western_cover_blur_v1',
    'western_default_quality_v1',
    'western_aggregators_v1',
    'idj_source_prefs_v1',
  ];

  static const List<String> _galMetaKeys = [
    'dlsite_game_liked_works_v1',
    'dlsite_game_saved_works_v1',
    'dlsite_game_reviews_v1',
  ];

  /// 漫画中已由独立字段处理、不再重复放进 configs 的键。
  static const Set<String> _mangaSeparateConfigKeys = {
    'randomPoolSetting',
    'quickSearch',
    'searchHistory',
    'displayBlockingRulesGroup',
  };

  /// SharedPreferences 中不随“整体设置”迁移的键：认证凭据、旧本地快照、
  /// 下载任务、窗口几何与缓存。
  static const Set<String> _excludedPreferenceKeys = {
    _novelBooksKey,
    _novelAnnotationsKey,
    _novelReviewsKey,
    'auth_token',
    'server_cookie',
    'server_host',
    'current_user',
    'jasmr_cf_cookie',
    'jasmr_cf_user_agent',
    'jasmr_cf_saved_at',
    'localSnapshot.v1',
    'profiles',
    'activeProfile',
    'displayMode',
    'themeMode',
    'autoExport',
    'exportPosters',
    'sourceSwitches',
    'forceLogin',
    'mainWindow',
    'custom_download_path',
    'download_tasks',
    'webdav.config',
    'webdav.lastSyncAt',
    'webdav.validator',
    'playback_session_v1',
    'playback_session_position_v1',
    'lyric_hint_has_shown',
    'hanimeDefaultSourceApplied',
    'dlsite_genre_zh_cache_v1',
  };

  static const List<String> _excludedPreferencePrefixes = [
    'profile.',
    'followChecks.',
    'seriesCandidates.',
    'webdav.',
    'translation_cache_v3_',
    'jav_page_cache_v1_',
    'audio_cache_meta_',
    'file_cache_meta_',
    'text_cache_meta_',
    'work_tracks_',
  ];

  /// local_meta 中不迁移的缓存/凭据键（其余统一进 settings.local_meta）。
  static const Set<String> _excludedLocalMetaKeys = {
    'dlsite_card_meta_cache_v1',
    'asmr_work_family_cache_v1',
    'western_dd_cache_v1',
    'irm_released_cache_v1',
  };

  static const List<String> _jasmrWorkColumns = [
    'id',
    'post_id',
    'title',
    'circle',
    'cv',
    'cover_url',
    'page_url',
    'audio_url',
    'is_video',
    'release_date',
    'age_rating',
    'tags',
    'categories',
    'synopsis',
    'updated_at',
  ];

  static const List<String> _jasmrChapterColumns = [
    'work_id',
    'chapter_index',
    'title',
    'start_ms',
  ];

  static const List<String> _jasmrStateColumns = [
    'work_id',
    'progress',
    'rating',
    'category',
    'position_ms',
    'duration_ms',
    'play_count',
    'last_played_at',
    'updated_at',
  ];

  static const List<String> _asmrMarkColumns = [
    'work_id',
    'state',
    'rating',
    'title',
    'circle',
    'cv',
    'cover_url',
    'payload',
    'updated_at',
  ];

  static const List<String> _playlistItemColumns = [
    'playlist_id',
    'source',
    'ref_id',
    'title',
    'cover_url',
    'payload',
    'added_at',
  ];

  static bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static String _timestamp() {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }

  static String _safeFileId(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.isEmpty ? 'book' : cleaned;
  }

  static Map<String, dynamic> _asMap(Object? value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  static List<Map<String, dynamic>> _listOfMaps(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  static Map<String, Object?> _pickColumns(
    Map<String, dynamic> row,
    List<String> columns,
  ) {
    final out = <String, Object?>{};
    for (final column in columns) {
      if (row.containsKey(column)) out[column] = row[column];
    }
    return out;
  }

  static double _timeValue(Object? raw) {
    if (raw is num) return raw.toDouble();
    if (raw is DateTime) return raw.millisecondsSinceEpoch.toDouble();
    if (raw is String) {
      final direct = int.tryParse(raw);
      if (direct != null) return direct.toDouble();
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed.millisecondsSinceEpoch.toDouble();
    }
    return 0;
  }

  static Object? _decodeJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _localMetaRows(List<dynamic> rows) {
    return rows
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  static Future<String?> _readMeta(DatabaseExecutor db, String key) async {
    final rows = await db.query(
      'local_meta',
      columns: ['v'],
      where: 'k = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['v'] as String?;
  }

  // -------------------------------------------------------------------------
  // 导出
  // -------------------------------------------------------------------------

  /// 导出全部本地收藏到一个 zip 文件。
  ///
  /// 桌面端写入「下载」目录；手机端写入应用文档目录并调起系统分享面板。
  static Future<FavoritesTransferExportResult> exportAll() async {
    final db = await JasmrDatabase.instance.database;
    final archive = Archive();
    final stats = <String, int>{};
    final data = <String, dynamic>{};

    // ---- 音频 ----
    final asmrMarks = _localMetaRows(await db.query('asmr_marks'));
    final stateRows = await db.query(
      'jasmr_user_state',
      where:
          "(progress IS NOT NULL OR rating IS NOT NULL OR "
          "(category IS NOT NULL AND TRIM(category) != '') OR "
          "position_ms > 0 OR play_count > 0)",
    );
    final stateIds = stateRows
        .map((row) => row['work_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    List<Map<String, dynamic>> works = const [];
    List<Map<String, dynamic>> chapters = const [];
    if (stateIds.isNotEmpty) {
      final placeholders = List.filled(stateIds.length, '?').join(',');
      works = _localMetaRows(
        await db.query(
          'jasmr_works',
          where: 'id IN ($placeholders)',
          whereArgs: stateIds,
        ),
      );
      chapters = _localMetaRows(
        await db.query(
          'jasmr_chapters',
          where: 'work_id IN ($placeholders)',
          whereArgs: stateIds,
        ),
      );
    }
    final playlistItems = _localMetaRows(await db.query('playlist_items'));

    final audioMeta = <String, String>{};
    for (final key in _audioMetaKeys) {
      final value = await _readMeta(db, key);
      if (value != null && value.isNotEmpty) audioMeta[key] = value;
    }
    data['audio'] = {
      'asmr_marks': asmrMarks
          .map((row) => _pickColumns(row, _asmrMarkColumns))
          .toList(),
      'jasmr_user_state': stateRows
          .map((row) => _pickColumns(row, _jasmrStateColumns))
          .toList(),
      'jasmr_works': works
          .map((row) => _pickColumns(row, _jasmrWorkColumns))
          .toList(),
      'jasmr_chapters': chapters
          .map((row) => _pickColumns(row, _jasmrChapterColumns))
          .toList(),
      'playlist_items': playlistItems
          .map((row) => _pickColumns(row, _playlistItemColumns))
          .toList(),
      'meta': audioMeta,
    };
    stats['audioMarks'] = asmrMarks.length;
    stats['audioLibraryWorks'] = stateRows.length;
    final localPlaylistIds = playlistItems
        .map((row) => row['playlist_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    stats['audioPlaylists'] = localPlaylistIds.length;
    stats['audioPlaylistItems'] = playlistItems.length;
    stats['audioMeta'] = audioMeta.length;
    final onlineStats = _onlineCollectionStats(
      audioMeta['asmr_online_collection_v1'],
    );
    stats['audioOnlineEntries'] = onlineStats.$1;
    stats['audioOnlinePlaylists'] = onlineStats.$2;
    stats['contentFavorites'] = _contentFavoritesCount(
      audioMeta['content_favorites_v1'],
    );

    // ---- 漫画：随机抽卡池、阅读进度、快速搜索、屏蔽规则、历史与设置 ----
    final store = JhentaiStore.instance;
    final mangaSnapshot = await store.loadSnapshot(force: true);
    final poolMaps = mangaSnapshot.randomPools
        .map((pool) => {'name': pool.name, 'galleries': pool.galleries})
        .toList();
    final galleryCount = mangaSnapshot.randomPools.fold<int>(
      0,
      (sum, pool) => sum + pool.galleries.length,
    );
    final mangaQuickSearch = await store.loadQuickSearchMap();
    final mangaSearchHistory = await store.loadSearchHistory();
    final mangaReadIndex = await store.loadAllReadIndexRecords();
    final mangaHistory = await store.loadHistoryRaw();
    final mangaBlockRules = await store.loadBlockRules();
    final mangaConfigs = await store.exportConfigsForTransfer(
      excludeKeys: _mangaSeparateConfigKeys,
    );
    data['manga'] = {
      'random_pool_setting': {
        'pools': poolMaps,
        'currentPoolIndex': mangaSnapshot.currentPoolIndex,
        'shuffleWithoutRepetition': mangaSnapshot.shuffleWithoutRepetition,
        'splitByFile': mangaSnapshot.splitByFile,
        'autoAddFavorite': mangaSnapshot.autoAddFavorite,
      },
      'quick_search': mangaQuickSearch,
      'search_history': mangaSearchHistory,
      'read_index_records': mangaReadIndex,
      'history': mangaHistory,
      'block_rules': mangaBlockRules,
      'configs': mangaConfigs,
    };
    stats['mangaPools'] = poolMaps.length;
    stats['mangaGalleries'] = galleryCount;
    stats['mangaQuickSearch'] = mangaQuickSearch.length;
    stats['mangaSearchHistory'] = mangaSearchHistory.length;
    stats['mangaReadProgress'] = mangaReadIndex.length;
    stats['mangaHistory'] = mangaHistory.length;
    stats['mangaBlockRules'] = mangaBlockRules.length;
    stats['mangaConfigs'] = mangaConfigs.length;

    // ---- 视频：里番 + JAVDB/JAVLib + 欧美 ----
    final videoMeta = <String, String>{};
    for (final key in _videoMetaKeys) {
      final value = await _readMeta(db, key);
      if (value != null && value.isNotEmpty) videoMeta[key] = value;
    }
    final dynamicRows = await db.query(
      'local_meta',
      columns: ['k', 'v'],
      where: 'k LIKE ?',
      whereArgs: ['$_javdbListWorksPrefix%'],
    );
    for (final row in dynamicRows) {
      final key = row['k']?.toString() ?? '';
      final value = row['v']?.toString() ?? '';
      if (key.isNotEmpty && value.isNotEmpty) videoMeta[key] = value;
    }

    List<Map<String, dynamic>> hanimeFavorites = const [];
    List<Map<String, dynamic>> hanimePlaylists = const [];
    try {
      final hanime = await HanimeRuntime.instance.load();
      hanimeFavorites = [
        for (final drama in hanime.store.allFavoritesForTransfer)
          drama.toJson(),
      ];
      hanimePlaylists = hanime.library.exportPlaylistsForTransfer();
    } catch (_) {
      // 里番模块初始化失败时不阻塞其他板块导出。
    }
    data['video'] = {
      'hanime_favorites': hanimeFavorites,
      'hanime_playlists': hanimePlaylists,
      'meta': videoMeta,
    };
    stats['hanimeFavorites'] = hanimeFavorites.length;
    stats['hanimePlaylists'] = hanimePlaylists.length;
    stats['videoMeta'] = videoMeta.length;
    stats['javFavorites'] = _jsonListLength(videoMeta['jav_liked_works_v1']);
    stats['westernFavorites'] = _jsonListLength(
      videoMeta['western_liked_works_v1'],
    );
    stats['videoHistory'] =
        _jsonListLength(videoMeta['jav_history_v1']) +
        _jsonListLength(videoMeta['western_history_v1']);

    // ---- Gal：DLsite 游戏收藏/评价 + 小说 ----
    final galMeta = <String, String>{};
    for (final key in _galMetaKeys) {
      final value = await _readMeta(db, key);
      if (value != null && value.isNotEmpty) galMeta[key] = value;
    }

    final prefs = await SharedPreferences.getInstance();
    final allBooks = _listOfMaps(_decodeJson(prefs.getString(_novelBooksKey)));
    final annotations = _listOfMaps(
      _decodeJson(prefs.getString(_novelAnnotationsKey)),
    );
    final reviews = _listOfMaps(_decodeJson(prefs.getString(_novelReviewsKey)));
    final annotationBookIds = annotations
        .map((row) => row['bookId']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final reviewBookIds = reviews
        .map((row) => row['bookId']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final relevantBooks = allBooks.where((book) {
      final id = book['id']?.toString() ?? '';
      if (id.isEmpty) return false;
      final progress = book['progress'];
      final currentPage = book['currentPage'];
      return book['favorite'] == true ||
          annotationBookIds.contains(id) ||
          reviewBookIds.contains(id) ||
          (progress is num && progress > 0) ||
          (currentPage is num && currentPage > 0) ||
          (book['lastReadAt']?.toString().trim().isNotEmpty ?? false);
    }).toList();

    final booksDir = await novelBooksDir();
    final coversDir = await novelCoversDir();
    final exportedBooks = <Map<String, dynamic>>[];
    var exportedEpubs = 0;
    var exportedCovers = 0;
    for (final rawBook in relevantBooks) {
      final book = Map<String, dynamic>.from(rawBook);
      final id = book['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final safeId = _safeFileId(id);

      File? epubFile;
      final storedPath = book['filePath']?.toString() ?? '';
      if (storedPath.isNotEmpty) {
        final candidate = File(storedPath);
        if (await candidate.exists()) epubFile = candidate;
      }
      if (epubFile == null) {
        final candidate = File(p.join(booksDir.path, '$id.epub'));
        if (await candidate.exists()) epubFile = candidate;
      }
      if (epubFile != null) {
        final bytes = await epubFile.readAsBytes();
        if (bytes.isNotEmpty) {
          final entryName = 'novels/books/$safeId.epub';
          archive.addFile(
            ArchiveFile(entryName, bytes.length, Uint8List.fromList(bytes)),
          );
          book['_epubEntry'] = entryName;
          exportedEpubs++;
        }
      }

      File? coverFile;
      final coverPath = book['coverPath']?.toString() ?? '';
      if (coverPath.isNotEmpty) {
        final candidate = File(coverPath);
        if (await candidate.exists()) coverFile = candidate;
      }
      if (coverFile == null) {
        try {
          await for (final entity in coversDir.list()) {
            if (entity is! File) continue;
            final base = p.basenameWithoutExtension(entity.path);
            if (base == id || base == safeId) {
              coverFile = entity;
              break;
            }
          }
        } catch (_) {}
      }
      if (coverFile != null) {
        final bytes = await coverFile.readAsBytes();
        if (bytes.isNotEmpty) {
          var ext = p.extension(coverFile.path);
          if (ext.isEmpty) ext = '.jpg';
          final entryName = 'novels/covers/$safeId$ext';
          archive.addFile(
            ArchiveFile(entryName, bytes.length, Uint8List.fromList(bytes)),
          );
          book['_coverEntry'] = entryName;
          exportedCovers++;
        }
      }
      exportedBooks.add(book);
    }

    data['gal'] = {
      'meta': galMeta,
      'novels': {
        'books': exportedBooks,
        'annotations': annotations,
        'reviews': reviews,
      },
    };
    stats['galGameLiked'] = _jsonListLength(
      galMeta['dlsite_game_liked_works_v1'],
    );
    stats['galGameSaved'] = _jsonListLength(
      galMeta['dlsite_game_saved_works_v1'],
    );
    stats['galReviews'] = _jsonListLength(galMeta['dlsite_game_reviews_v1']);
    stats['novelBooks'] = exportedBooks.length;
    stats['novelEpubs'] = exportedEpubs;
    stats['novelCovers'] = exportedCovers;
    stats['novelAnnotations'] = annotations.length;
    stats['novelBookReviews'] = reviews.length;

    // ---- 软件整体设置：偏好/按钮开关、文件型设置、其余 local_meta ----
    final exportedPreferences = <String, dynamic>{};
    final prefKeys = prefs.getKeys().toList()..sort();
    for (final key in prefKeys) {
      if (!_shouldTransferPreference(key)) continue;
      final encoded = _encodePreferenceValue(prefs.get(key));
      if (encoded != null) exportedPreferences[key] = encoded;
    }

    final settingsDir = await getApplicationSupportDirectory();
    var hasCustomBackground = false;
    final backgroundFile = File(
      p.join(settingsDir.path, 'custom_app_background.jpg'),
    );
    try {
      if (await backgroundFile.exists()) {
        final bytes = await backgroundFile.readAsBytes();
        if (bytes.isNotEmpty) {
          archive.addFile(
            ArchiveFile(
              _backgroundEntry,
              bytes.length,
              Uint8List.fromList(bytes),
            ),
          );
          hasCustomBackground = true;
        }
      }
    } catch (_) {}

    var hasAppIdentity = false;
    final identityFile = File(p.join(settingsDir.path, 'app_identity.json'));
    try {
      if (await identityFile.exists()) {
        final bytes = await identityFile.readAsBytes();
        if (bytes.isNotEmpty) {
          archive.addFile(
            ArchiveFile(
              _appIdentityEntry,
              bytes.length,
              Uint8List.fromList(bytes),
            ),
          );
          hasAppIdentity = true;
        }
      }
    } catch (_) {}

    final coveredMetaKeys = <String>{
      ...audioMeta.keys,
      ...videoMeta.keys,
      ...galMeta.keys,
    };
    final extraLocalMeta = <String, String>{};
    try {
      final metaRows = await db.query('local_meta', columns: ['k', 'v']);
      for (final row in metaRows) {
        final key = row['k']?.toString() ?? '';
        final value = row['v']?.toString() ?? '';
        if (key.isEmpty || value.isEmpty) continue;
        if (coveredMetaKeys.contains(key)) continue;
        if (!_isTransferableLocalMetaKey(key)) continue;
        extraLocalMeta[key] = value;
      }
    } catch (_) {}

    final storeDir = Directory(p.join(settingsDir.path, 'store'));
    final activeUserId = await _readActiveStoreUserId(storeDir);
    final userStoreDir = Directory(
      p.join(storeDir.path, 'users', activeUserId),
    );
    final storeGlobalSettings = _asMap(
      await _readJsonFile(File(p.join(storeDir.path, 'settings.json'))),
    );
    final storeUserSettings = _asMap(
      await _readJsonFile(File(p.join(userStoreDir.path, 'settings.json'))),
    );
    final storeHistory = _listOfMaps(
      await _readJsonFile(File(p.join(userStoreDir.path, 'history.json'))),
    );
    final storeFollowChecks = _asMap(
      await _readJsonFile(File(p.join(userStoreDir.path, 'followChecks.json'))),
    );

    data['settings'] = {
      'preferences': exportedPreferences,
      'local_meta': extraLocalMeta,
      'has_custom_background': hasCustomBackground,
      'has_app_identity': hasAppIdentity,
      'store_global_settings': storeGlobalSettings,
      'store_user_settings': storeUserSettings,
      'store_history': storeHistory,
      'store_follow_checks': storeFollowChecks,
    };
    stats['settingsPreferences'] = exportedPreferences.length;
    stats['settingsLocalMeta'] = extraLocalMeta.length;
    stats['settingsCustomBackground'] = hasCustomBackground ? 1 : 0;
    stats['settingsAppIdentity'] = hasAppIdentity ? 1 : 0;
    stats['settingsStoreGlobal'] = storeGlobalSettings.length;
    stats['settingsStoreUser'] = storeUserSettings.length;
    stats['storeHistory'] = storeHistory.length;
    stats['storeFollowChecks'] = storeFollowChecks.length;

    // ---- 打包 ----
    final manifest = jsonEncode({
      'app': _appId,
      'kind': _kind,
      'version': _version,
      'exportedAt': DateTime.now().toIso8601String(),
      'platform': Platform.operatingSystem,
      'stats': stats,
    });
    final manifestBytes = Uint8List.fromList(utf8.encode(manifest));
    archive.addFile(
      ArchiveFile(_manifestName, manifestBytes.length, manifestBytes),
    );
    final dataBytes = Uint8List.fromList(utf8.encode(jsonEncode(data)));
    archive.addFile(ArchiveFile(_dataName, dataBytes.length, dataBytes));

    final zipBytes = ZipEncoder().encode(archive);
    if (zipBytes == null) {
      throw const FavoritesTransferException('压缩收藏文件失败');
    }

    final fileName = '亨泰之神-数据迁移-${_timestamp()}.zip';
    Directory targetDir;
    if (_isDesktop) {
      targetDir =
          await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
    } else {
      targetDir = await getApplicationDocumentsDirectory();
    }
    final file = File(p.join(targetDir.path, fileName));
    await file.writeAsBytes(zipBytes, flush: true);

    var shared = false;
    if (!_isDesktop) {
      try {
        await Share.shareXFiles([
          XFile(file.path, mimeType: 'application/zip'),
        ], subject: '亨泰之神 · 收藏导入导出');
        shared = true;
      } catch (_) {
        shared = false;
      }
    }
    return FavoritesTransferExportResult(
      file: file,
      shared: shared,
      stats: stats,
    );
  }

  /// 选择 zip 文件并导入。
  static Future<FavoritesTransferImportResult> pickAndImport() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (picked == null || picked.files.isEmpty) {
      return const FavoritesTransferImportResult(cancelled: true);
    }
    final pickedFile = picked.files.first;
    Uint8List zipBytes;
    try {
      if (pickedFile.path != null) {
        zipBytes = await File(pickedFile.path!).readAsBytes();
      } else {
        zipBytes = await pickedFile.readAsBytes();
      }
    } catch (_) {
      throw const FavoritesTransferException('无法读取所选文件');
    }
    return importFromZipBytes(zipBytes);
  }

  static String _readEntryText(Map<String, List<int>> entries, String name) {
    final bytes = entries[name];
    if (bytes == null) {
      throw const FavoritesTransferException('导入文件缺少必要数据');
    }
    return utf8.decode(bytes);
  }

  /// 从 zip 字节导入，合并进本机现有收藏。
  static Future<FavoritesTransferImportResult> importFromZipBytes(
    Uint8List zipBytes,
  ) async {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw const FavoritesTransferException('导入文件无效或已损坏');
    }
    final entries = <String, List<int>>{};
    for (final entry in archive) {
      if (entry.name.endsWith('/')) continue;
      final content = entry.content;
      if (content is List<int>) entries[entry.name] = content;
    }

    final Map<String, dynamic> manifest;
    final Map<String, dynamic> data;
    try {
      manifest = _asMap(jsonDecode(_readEntryText(entries, _manifestName)));
      data = _asMap(jsonDecode(_readEntryText(entries, _dataName)));
    } on FavoritesTransferException {
      rethrow;
    } catch (_) {
      throw const FavoritesTransferException('导入文件内容无效');
    }
    final manifestApp = manifest['app'];
    if ((manifestApp != _appId && !_legacyAppIds.contains(manifestApp)) ||
        manifest['kind'] != _kind) {
      throw const FavoritesTransferException('不是「亨泰之神」的收藏导入文件');
    }
    final version = (manifest['version'] as num?)?.toInt() ?? 0;
    if (version < 1 || version > _version) {
      throw const FavoritesTransferException('导入文件版本不受支持，请升级应用后再试');
    }

    final warnings = <String>[];
    final audio = _asMap(data['audio']);
    final manga = _asMap(data['manga']);
    final video = _asMap(data['video']);
    final gal = _asMap(data['gal']);
    final novels = _asMap(gal['novels']);
    final settings = _asMap(data['settings']);

    // ---- 1. 先把 SQLite 内的数据原子合并 ----
    final db = await JasmrDatabase.instance.database;
    await db.transaction((txn) async {
      // 音频：作品、章节、用户状态
      for (final row in _listOfMaps(audio['jasmr_works'])) {
        final clean = _pickColumns(row, _jasmrWorkColumns);
        if ((clean['id'] ?? '').toString().isEmpty) continue;
        clean.putIfAbsent('updated_at', () => DateTime.now().toIso8601String());
        await txn.insert(
          'jasmr_works',
          clean,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final row in _listOfMaps(audio['jasmr_chapters'])) {
        final clean = _pickColumns(row, _jasmrChapterColumns);
        if ((clean['work_id'] ?? '').toString().isEmpty) continue;
        clean.putIfAbsent('chapter_index', () => 0);
        clean.putIfAbsent('title', () => '');
        clean.putIfAbsent('start_ms', () => 0);
        await txn.insert(
          'jasmr_chapters',
          clean,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final row in _listOfMaps(audio['jasmr_user_state'])) {
        final clean = _pickColumns(row, _jasmrStateColumns);
        final workId = (clean['work_id'] ?? '').toString();
        if (workId.isEmpty) continue;
        final existing = await txn.query(
          'jasmr_user_state',
          columns: ['updated_at'],
          where: 'work_id = ?',
          whereArgs: [workId],
          limit: 1,
        );
        if (existing.isNotEmpty &&
            _timeValue(existing.first['updated_at']) >
                _timeValue(clean['updated_at'])) {
          continue;
        }
        clean.putIfAbsent('updated_at', () => DateTime.now().toIso8601String());
        await txn.insert(
          'jasmr_user_state',
          clean,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      // 音频：ASMR.one 本地标记
      for (final row in _listOfMaps(audio['asmr_marks'])) {
        final clean = _pickColumns(row, _asmrMarkColumns);
        if (clean['work_id'] == null) continue;
        final existing = await txn.query(
          'asmr_marks',
          columns: ['updated_at'],
          where: 'work_id = ?',
          whereArgs: [clean['work_id']],
          limit: 1,
        );
        if (existing.isNotEmpty &&
            _timeValue(existing.first['updated_at']) >
                _timeValue(clean['updated_at'])) {
          continue;
        }
        clean.putIfAbsent(
          'updated_at',
          () => DateTime.now().millisecondsSinceEpoch,
        );
        await txn.insert(
          'asmr_marks',
          clean,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      // 音频：本地播放列表条目
      for (final row in _listOfMaps(audio['playlist_items'])) {
        final clean = _pickColumns(row, _playlistItemColumns);
        if ((clean['playlist_id'] ?? '').toString().isEmpty ||
            (clean['source'] ?? '').toString().isEmpty ||
            (clean['ref_id'] ?? '').toString().isEmpty) {
          continue;
        }
        clean.putIfAbsent(
          'added_at',
          () => DateTime.now().millisecondsSinceEpoch,
        );
        await txn.insert(
          'playlist_items',
          clean,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      // 所有模块共享 local_meta，逐 key 合并。
      Future<void> mergeMetaMap(Object? rawMap) async {
        final map = _asMap(rawMap);
        for (final entry in map.entries) {
          final key = entry.key.toString();
          final value = entry.value;
          if (key.isEmpty || value is! String || value.isEmpty) continue;
          final local = await _readMeta(txn, key);
          final merged = _mergeMetaValue(key, local, value);
          await txn.insert('local_meta', {
            'k': key,
            'v': merged,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      await mergeMetaMap(audio['meta']);
      await mergeMetaMap(video['meta']);
      await mergeMetaMap(gal['meta']);
      await mergeMetaMap(settings['local_meta']);
    });

    // ---- 2. 漫画随机抽卡池 ----
    final randomSetting = _asMap(manga['random_pool_setting']);
    final incomingPools = _listOfMaps(randomSetting['pools']);
    if (incomingPools.isNotEmpty) {
      try {
        final snapshot = await JhentaiStore.instance.loadSnapshot(force: true);
        final hadLocalPools = snapshot.randomPools.isNotEmpty;
        final mergedPools = <MangaRandomPool>[
          for (final pool in snapshot.randomPools)
            MangaRandomPool(name: pool.name, galleries: [...pool.galleries]),
        ];
        for (final rawPool in incomingPools) {
          final name = (rawPool['name'] ?? '随机池').toString().trim();
          if (name.isEmpty) continue;
          final galleries = (rawPool['galleries'] is List)
              ? (rawPool['galleries'] as List)
                    .map((e) => e.toString())
                    .where((e) => e.isNotEmpty)
                    .toList()
              : <String>[];
          final index = mergedPools.indexWhere((pool) => pool.name == name);
          if (index >= 0) {
            final existing = mergedPools[index];
            final merged = [...existing.galleries];
            for (final gid in galleries) {
              if (!merged.contains(gid)) merged.add(gid);
            }
            mergedPools[index] = MangaRandomPool(
              name: existing.name,
              galleries: merged,
            );
          } else {
            mergedPools.add(MangaRandomPool(name: name, galleries: galleries));
          }
        }
        var currentIndex = hadLocalPools
            ? snapshot.currentPoolIndex
            : ((randomSetting['currentPoolIndex'] as num?)?.toInt() ?? 0);
        if (mergedPools.isEmpty) {
          currentIndex = 0;
        } else {
          currentIndex = currentIndex.clamp(0, mergedPools.length - 1);
        }
        await JhentaiStore.instance.updateRandomPoolConfig(
          pools: mergedPools,
          currentPoolIndex: currentIndex,
          shuffleWithoutRepetition: hadLocalPools
              ? snapshot.shuffleWithoutRepetition
              : randomSetting['shuffleWithoutRepetition'] == true,
          splitByFile: hadLocalPools
              ? snapshot.splitByFile
              : randomSetting['splitByFile'] != false,
          autoAddFavorite: hadLocalPools
              ? snapshot.autoAddFavorite
              : randomSetting['autoAddFavorite'] != false,
        );
      } catch (e) {
        warnings.add('漫画随机抽卡池导入失败：$e');
      }
    }

    // ---- 2.5 漫画：阅读进度、历史、快速搜索、屏蔽规则与设置 ----
    try {
      final store = JhentaiStore.instance;
      final incomingConfigsRaw = _asMap(manga['configs']);
      final incomingConfigs = <String, String>{};
      for (final entry in incomingConfigsRaw.entries) {
        final key = entry.key.trim();
        if (key.isEmpty ||
            key == 'eh_cookies' ||
            key == 'readIndexRecord' ||
            _mangaSeparateConfigKeys.contains(key)) {
          continue;
        }
        final value = entry.value;
        incomingConfigs[key] = value is String ? value : jsonEncode(value);
      }
      if (incomingConfigs.isNotEmpty) {
        await store.importConfigsForTransfer(incomingConfigs);
      }

      final incomingQuick = _asMap(manga['quick_search']);
      if (incomingQuick.isNotEmpty) {
        final local = await store.loadQuickSearchMap();
        await store.saveQuickSearchMap({...local, ...incomingQuick});
      }

      final incomingSearchRaw = manga['search_history'];
      final incomingSearchHistory = incomingSearchRaw is List
          ? incomingSearchRaw
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
          : <String>[];
      if (incomingSearchHistory.isNotEmpty) {
        final local = await store.loadSearchHistory();
        final seen = local.toSet();
        final merged = [...local];
        for (final item in incomingSearchHistory) {
          if (seen.add(item)) merged.add(item);
        }
        await store.saveSearchHistory(merged);
      }

      final incomingRead = _listOfMaps(manga['read_index_records']);
      if (incomingRead.isNotEmpty) {
        final local = await store.loadAllReadIndexRecords();
        final merged = <String, Map<String, dynamic>>{};
        for (final row in local) {
          final sub = (row['subConfigKey'] ?? '').toString();
          if (sub.isNotEmpty) merged[sub] = row;
        }
        for (final row in incomingRead) {
          final sub = (row['subConfigKey'] ?? '').toString();
          if (sub.isEmpty) continue;
          final existing = merged[sub];
          if (existing == null ||
              _timeValue(row['utime']) >= _timeValue(existing['utime'])) {
            merged[sub] = row;
          }
        }
        await store.importReadIndexRecords(merged.values.toList());
      }

      final incomingHistory = _listOfMaps(manga['history']);
      if (incomingHistory.isNotEmpty) {
        final local = await store.loadHistoryRaw();
        final merged = <int, Map<String, dynamic>>{};
        for (final row in local) {
          final gid = (row['gid'] as num?)?.toInt();
          if (gid != null && gid > 0) merged[gid] = row;
        }
        for (final row in incomingHistory) {
          final gid = (row['gid'] as num?)?.toInt();
          if (gid == null || gid <= 0) continue;
          final existing = merged[gid];
          if (existing == null ||
              _timeValue(row['lastReadTime']) >=
                  _timeValue(existing['lastReadTime'])) {
            merged[gid] = row;
          }
        }
        await store.importHistoryRaw(merged.values.toList());
      }

      final incomingRules = _listOfMaps(manga['block_rules']);
      if (incomingRules.isNotEmpty) {
        await store.mergeBlockRulesForTransfer(incomingRules);
      }
    } catch (e) {
      warnings.add('漫画阅读进度/快速搜索/屏蔽规则导入失败：$e');
    }

    // ---- 3. 视频：里番「我的喜爱」与播放列表 ----
    final incomingHanimeFavorites = _listOfMaps(video['hanime_favorites']);
    final incomingHanimePlaylists = _listOfMaps(video['hanime_playlists']);
    if (incomingHanimeFavorites.isNotEmpty ||
        incomingHanimePlaylists.isNotEmpty) {
      try {
        final hanime = await HanimeRuntime.instance.load();
        if (incomingHanimeFavorites.isNotEmpty) {
          final dramas = <Drama>[];
          for (final row in incomingHanimeFavorites) {
            try {
              final drama = Drama.fromJson(row);
              if (drama.id.isNotEmpty) dramas.add(drama);
            } catch (_) {}
          }
          if (dramas.isNotEmpty) {
            await hanime.store.importFavorites(dramas);
          }
        }
        if (incomingHanimePlaylists.isNotEmpty) {
          await hanime.library.importPlaylistsForTransfer(
            incomingHanimePlaylists,
          );
        }
      } catch (e) {
        warnings.add('里番收藏导入失败：$e');
      }
    }

    // ---- 4. Gal 小说：EPUB 文件 + 书架/批注/书评 ----
    final incomingBooks = _listOfMaps(novels['books']);
    final incomingAnnotations = _listOfMaps(novels['annotations']);
    final incomingReviews = _listOfMaps(novels['reviews']);
    if (incomingBooks.isNotEmpty ||
        incomingAnnotations.isNotEmpty ||
        incomingReviews.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final existingBooks = _listOfMaps(
          _decodeJson(prefs.getString(_novelBooksKey)),
        );
        final bookById = <String, Map<String, dynamic>>{
          for (final book in existingBooks)
            if ((book['id']?.toString() ?? '').isNotEmpty)
              book['id'].toString(): Map<String, dynamic>.from(book),
        };
        if (incomingBooks.isNotEmpty) {
          final booksDir = await novelBooksDir();
          final coversDir = await novelCoversDir();
          for (final rawBook in incomingBooks) {
            final book = Map<String, dynamic>.from(rawBook);
            final id = book['id']?.toString() ?? '';
            if (id.isEmpty) continue;
            final safeId = _safeFileId(id);
            final epubEntryName = book.remove('_epubEntry')?.toString();
            final coverEntryName = book.remove('_coverEntry')?.toString();
            final existing = bookById[id];

            String? epubPath;
            final existingEpub = existing?['filePath']?.toString() ?? '';
            if (existingEpub.isNotEmpty && await File(existingEpub).exists()) {
              epubPath = existingEpub;
            } else if (epubEntryName != null &&
                entries.containsKey(epubEntryName)) {
              final target = File(p.join(booksDir.path, '$safeId.epub'));
              await target.writeAsBytes(
                Uint8List.fromList(entries[epubEntryName]!),
                flush: true,
              );
              epubPath = target.path;
            }
            if (epubPath == null) {
              if (existing == null) continue;
              epubPath = existingEpub;
            }
            book['filePath'] = epubPath;

            String? coverPath;
            final existingCover = existing?['coverPath']?.toString() ?? '';
            if (existingCover.isNotEmpty &&
                await File(existingCover).exists()) {
              coverPath = existingCover;
            } else if (coverEntryName != null &&
                entries.containsKey(coverEntryName)) {
              var ext = p.extension(coverEntryName);
              if (ext.isEmpty) ext = '.jpg';
              final target = File(p.join(coversDir.path, '$safeId$ext'));
              await target.writeAsBytes(
                Uint8List.fromList(entries[coverEntryName]!),
                flush: true,
              );
              coverPath = target.path;
            } else if (existingCover.isNotEmpty) {
              coverPath = existingCover;
            }
            book['coverPath'] = coverPath;

            if (existing != null) {
              if (_timeValue(existing['lastReadAt']) >
                  _timeValue(book['lastReadAt'])) {
                for (final key in const [
                  'progress',
                  'currentPage',
                  'totalPages',
                  'lastReadAt',
                ]) {
                  if (existing.containsKey(key)) book[key] = existing[key];
                }
              }
              if (existing['favorite'] == true) book['favorite'] = true;
            }
            bookById[id] = book;
          }
          await prefs.setString(
            _novelBooksKey,
            jsonEncode(bookById.values.toList()),
          );
        }

        if (incomingAnnotations.isNotEmpty) {
          final existing = _listOfMaps(
            _decodeJson(prefs.getString(_novelAnnotationsKey)),
          );
          final byId = <String, Map<String, dynamic>>{
            for (final item in existing)
              if ((item['id']?.toString() ?? '').isNotEmpty)
                item['id'].toString(): Map<String, dynamic>.from(item),
          };
          for (final item in incomingAnnotations) {
            final id = item['id']?.toString() ?? '';
            if (id.isEmpty) continue;
            byId[id] = Map<String, dynamic>.from(item);
          }
          await prefs.setString(
            _novelAnnotationsKey,
            jsonEncode(byId.values.toList()),
          );
        }

        if (incomingReviews.isNotEmpty) {
          final existing = _listOfMaps(
            _decodeJson(prefs.getString(_novelReviewsKey)),
          );
          final byBookId = <String, Map<String, dynamic>>{
            for (final item in existing)
              if ((item['bookId']?.toString() ?? '').isNotEmpty)
                item['bookId'].toString(): Map<String, dynamic>.from(item),
          };
          for (final item in incomingReviews) {
            final bookId = item['bookId']?.toString() ?? '';
            if (bookId.isEmpty) continue;
            byBookId[bookId] = Map<String, dynamic>.from(item);
          }
          await prefs.setString(
            _novelReviewsKey,
            jsonEncode(byBookId.values.toList()),
          );
        }
      } catch (e) {
        warnings.add('小说收藏导入失败：$e');
      }
    }

    // ---- 5. 软件整体设置：偏好/按钮开关、全局背景图、自定义名称 ----
    try {
      final prefsMap = _asMap(settings['preferences']);
      if (prefsMap.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        var applied = 0;
        for (final entry in prefsMap.entries) {
          final key = entry.key;
          if (!_shouldTransferPreference(key)) continue;
          final envelope = _asMap(entry.value);
          final type = envelope['type']?.toString() ?? '';
          final value = envelope['value'];
          if (type == 'string' && value is String) {
            await prefs.remove(key);
            await prefs.setString(key, value);
            applied++;
          } else if (type == 'bool' && value is bool) {
            await prefs.remove(key);
            await prefs.setBool(key, value);
            applied++;
          } else if (type == 'int' && value is num) {
            await prefs.remove(key);
            await prefs.setInt(key, value.toInt());
            applied++;
          } else if (type == 'double' && value is num) {
            await prefs.remove(key);
            await prefs.setDouble(key, value.toDouble());
            applied++;
          } else if (type == 'stringList' && value is List) {
            await prefs.remove(key);
            await prefs.setStringList(
              key,
              value.map((e) => e.toString()).toList(),
            );
            applied++;
          }
        }
        if (applied == 0 && prefsMap.isNotEmpty) {
          warnings.add('导入文件中的整体设置格式无效，已跳过');
        }
      }

      final supportDir = await getApplicationSupportDirectory();
      await supportDir.create(recursive: true);
      final bgBytes = entries[_backgroundEntry];
      if (bgBytes != null && bgBytes.isNotEmpty) {
        final file = File(p.join(supportDir.path, 'custom_app_background.jpg'));
        await file.writeAsBytes(Uint8List.fromList(bgBytes), flush: true);
      }
      final identityBytes = entries[_appIdentityEntry];
      if (identityBytes != null && identityBytes.isNotEmpty) {
        final file = File(p.join(supportDir.path, 'app_identity.json'));
        await file.writeAsBytes(Uint8List.fromList(identityBytes), flush: true);
      }

      final storeDir = Directory(p.join(supportDir.path, 'store'));
      final activeUserId = await _readActiveStoreUserId(storeDir);
      final userStoreDir = Directory(
        p.join(storeDir.path, 'users', activeUserId),
      );
      await storeDir.create(recursive: true);
      await userStoreDir.create(recursive: true);

      final incomingStoreGlobal = _asMap(settings['store_global_settings']);
      if (incomingStoreGlobal.isNotEmpty) {
        final file = File(p.join(storeDir.path, 'settings.json'));
        final local = _asMap(await _readJsonFile(file));
        await file.writeAsString(
          jsonEncode(_mergeSettingsMaps(local, incomingStoreGlobal)),
          flush: true,
        );
      }

      final incomingStoreUser = _asMap(settings['store_user_settings']);
      if (incomingStoreUser.isNotEmpty) {
        final file = File(p.join(userStoreDir.path, 'settings.json'));
        final local = _asMap(await _readJsonFile(file));
        await file.writeAsString(
          jsonEncode(_mergeSettingsMaps(local, incomingStoreUser)),
          flush: true,
        );
      }

      final incomingStoreHistory = _listOfMaps(settings['store_history']);
      if (incomingStoreHistory.isNotEmpty) {
        final file = File(p.join(userStoreDir.path, 'history.json'));
        final local = _listOfMaps(await _readJsonFile(file));
        await file.writeAsString(
          jsonEncode(_mergeStoreHistory(local, incomingStoreHistory)),
          flush: true,
        );
      }

      final incomingFollowChecks = _asMap(settings['store_follow_checks']);
      if (incomingFollowChecks.isNotEmpty) {
        final file = File(p.join(userStoreDir.path, 'followChecks.json'));
        final local = _asMap(await _readJsonFile(file));
        await file.writeAsString(
          jsonEncode({...local, ...incomingFollowChecks}),
          flush: true,
        );
      }
    } catch (e) {
      warnings.add('整体设置导入失败：$e');
    }

    final rawStats = _asMap(manifest['stats']);
    final stats = <String, int>{
      for (final entry in rawStats.entries)
        entry.key: (entry.value is num) ? (entry.value as num).toInt() : 0,
    };
    if (stats.isEmpty) stats.addAll(_computeStatsFromData(data));
    return FavoritesTransferImportResult(stats: stats, warnings: warnings);
  }

  static Map<String, int> _computeStatsFromData(Map<String, dynamic> data) {
    final audio = _asMap(data['audio']);
    final manga = _asMap(data['manga']);
    final video = _asMap(data['video']);
    final gal = _asMap(data['gal']);
    final novels = _asMap(gal['novels']);
    final galMeta = _asMap(gal['meta']);
    final audioMeta = _asMap(audio['meta']);
    final videoMeta = _asMap(video['meta']);
    final settings = _asMap(data['settings']);
    final pools = _listOfMaps(_asMap(manga['random_pool_setting'])['pools']);
    final localPlaylistIds = _listOfMaps(audio['playlist_items'])
        .map((row) => row['playlist_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final onlineStats = _onlineCollectionStats(
      audioMeta['asmr_online_collection_v1'],
    );
    return {
      'audioMarks': _listOfMaps(audio['asmr_marks']).length,
      'audioLibraryWorks': _listOfMaps(audio['jasmr_user_state']).length,
      'audioPlaylists': localPlaylistIds.length,
      'audioPlaylistItems': _listOfMaps(audio['playlist_items']).length,
      'audioMeta': audioMeta.length,
      'audioOnlineEntries': onlineStats.$1,
      'audioOnlinePlaylists': onlineStats.$2,
      'contentFavorites': _contentFavoritesCount(
        audioMeta['content_favorites_v1'],
      ),
      'mangaPools': pools.length,
      'mangaGalleries': pools.fold<int>(
        0,
        (sum, pool) =>
            sum +
            (pool['galleries'] is List
                ? (pool['galleries'] as List).length
                : 0),
      ),
      'mangaQuickSearch': _asMap(manga['quick_search']).length,
      'mangaSearchHistory': manga['search_history'] is List
          ? (manga['search_history'] as List).length
          : 0,
      'mangaReadProgress': _listOfMaps(manga['read_index_records']).length,
      'mangaHistory': _listOfMaps(manga['history']).length,
      'mangaBlockRules': _listOfMaps(manga['block_rules']).length,
      'mangaConfigs': _asMap(manga['configs']).length,
      'hanimeFavorites': _listOfMaps(video['hanime_favorites']).length,
      'hanimePlaylists': _listOfMaps(video['hanime_playlists']).length,
      'videoMeta': videoMeta.length,
      'javFavorites': _jsonListLength(videoMeta['jav_liked_works_v1']),
      'westernFavorites': _jsonListLength(videoMeta['western_liked_works_v1']),
      'videoHistory':
          _jsonListLength(videoMeta['jav_history_v1']) +
          _jsonListLength(videoMeta['western_history_v1']),
      'galGameLiked': _jsonListLength(
        galMeta['dlsite_game_liked_works_v1']?.toString(),
      ),
      'galGameSaved': _jsonListLength(
        galMeta['dlsite_game_saved_works_v1']?.toString(),
      ),
      'galReviews': _jsonListLength(
        galMeta['dlsite_game_reviews_v1']?.toString(),
      ),
      'novelBooks': _listOfMaps(novels['books']).length,
      'novelAnnotations': _listOfMaps(novels['annotations']).length,
      'novelBookReviews': _listOfMaps(novels['reviews']).length,
      'settingsPreferences': _asMap(settings['preferences']).length,
      'settingsLocalMeta': _asMap(settings['local_meta']).length,
      'settingsCustomBackground': settings['has_custom_background'] == true
          ? 1
          : 0,
      'settingsAppIdentity': settings['has_app_identity'] == true ? 1 : 0,
      'settingsStoreGlobal': _asMap(settings['store_global_settings']).length,
      'settingsStoreUser': _asMap(settings['store_user_settings']).length,
      'storeHistory': _listOfMaps(settings['store_history']).length,
      'storeFollowChecks': _asMap(settings['store_follow_checks']).length,
    };
  }

  static String describeStats(Map<String, int> stats) {
    int v(String key) => stats[key] ?? 0;
    return '音声：${v('audioMarks')} 个本地标记、${v('audioLibraryWorks')} 部作品库、'
        '${v('audioPlaylists')} 个本地播放列表（${v('audioPlaylistItems')} 首）、'
        '${v('audioOnlineEntries')} 个在线收藏条目（${v('audioOnlinePlaylists')} 个在线播放列表）；\n'
        '漫画：${v('mangaPools')} 个随机池（${v('mangaGalleries')} 个画廊）、'
        '${v('mangaReadProgress')} 条阅读进度、${v('mangaHistory')} 条历史、'
        '${v('mangaQuickSearch')} 个快速搜索、${v('mangaSearchHistory')} 条搜索历史、'
        '${v('mangaBlockRules')} 条屏蔽规则、${v('mangaConfigs')} 项设置；\n'
        '视频：里番 ${v('hanimeFavorites')} 部喜爱、${v('hanimePlaylists')} 个列表，'
        'JAVDB ${v('javFavorites')} 部喜爱、欧美 ${v('westernFavorites')} 部喜爱、'
        '观看历史 ${v('videoHistory')} 条，本地收藏数据 ${v('videoMeta')} 项；\n'
        'Gal：${v('galGameLiked')} 部游戏喜欢、${v('galGameSaved')} 部标记、'
        '${v('galReviews')} 条评价，${v('novelBooks')} 本小说（'
        '${v('novelEpubs')} 个 EPUB）、${v('novelAnnotations')} 条批注、'
        '${v('novelBookReviews')} 条书评，喜爱标签/社团/CV ${v('contentFavorites')} 项；\n'
        '整体设置：${v('settingsPreferences')} 项偏好/开关、'
        '${v('settingsLocalMeta')} 项本地记忆、全局设置 ${v('settingsStoreGlobal')} 项、'
        '用户设置 ${v('settingsStoreUser')} 项、里番观看历史 ${v('storeHistory')} 条、'
        '追更记录 ${v('storeFollowChecks')} 项、'
        '背景图${v('settingsCustomBackground') > 0 ? '已包含' : '无'}、'
        '自定义名称${v('settingsAppIdentity') > 0 ? '已包含' : '无'}。';
  }

  static (int, int) _onlineCollectionStats(Object? raw) {
    final map = _asMap(_decodeJson(raw?.toString()));
    final entries = map['entries'];
    final playlists = map['playlists'];
    return (
      entries is List ? entries.length : 0,
      playlists is List ? playlists.length : 0,
    );
  }

  static int _contentFavoritesCount(Object? raw) {
    final map = _asMap(_decodeJson(raw?.toString()));
    var count = 0;
    for (final field in const ['circles', 'cvs', 'tags']) {
      final list = map[field];
      if (list is List) count += list.length;
    }
    return count;
  }

  static int _jsonListLength(String? raw) {
    final decoded = _decodeJson(raw);
    if (decoded is List) return decoded.length;
    if (decoded is Map) return decoded.length;
    return 0;
  }

  static Map<String, dynamic>? _encodePreferenceValue(Object? value) {
    if (value is String) return {'type': 'string', 'value': value};
    if (value is bool) return {'type': 'bool', 'value': value};
    if (value is int) return {'type': 'int', 'value': value};
    if (value is double) return {'type': 'double', 'value': value};
    if (value is List) {
      return {
        'type': 'stringList',
        'value': value.map((e) => e?.toString() ?? '').toList(),
      };
    }
    return null;
  }

  static bool _shouldTransferPreference(String key) {
    if (key.isEmpty) return false;
    if (_excludedPreferenceKeys.contains(key)) return false;
    for (final prefix in _excludedPreferencePrefixes) {
      if (key.startsWith(prefix)) return false;
    }
    if (key.startsWith('work_detail_display_') ||
        key.startsWith('work_detail_time_')) {
      return true;
    }
    if (key.startsWith('work_detail_')) return false;
    if (key.startsWith('javdb_list_works_v1_')) return false;
    if (key.toLowerCase().contains('cookie') ||
        key.toLowerCase().contains('token')) {
      return false;
    }
    return true;
  }

  static bool _isTransferableLocalMetaKey(String key) {
    if (key.isEmpty) return false;
    if (_excludedLocalMetaKeys.contains(key)) return false;
    final lower = key.toLowerCase();
    if (lower.contains('cookie') || lower.contains('token')) return false;
    if (key.startsWith('jav_work_detail_v1_')) return false;
    if (key.contains('_cache_') || key.endsWith('_cache')) return false;
    return true;
  }

  static Future<Object?> _readJsonFile(File file) async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<String> _readActiveStoreUserId(Directory storeDir) async {
    final map = _asMap(
      await _readJsonFile(File(p.join(storeDir.path, 'users.json'))),
    );
    final active = (map['active']?.toString() ?? '').trim();
    return active.isEmpty ? 'default' : active;
  }

  static Map<String, dynamic> _mergeSettingsMaps(
    Map<String, dynamic> local,
    Map<String, dynamic> incoming,
  ) {
    final out = Map<String, dynamic>.from(local);
    for (final entry in incoming.entries) {
      final current = out[entry.key];
      final value = entry.value;
      if (current is Map && value is Map) {
        out[entry.key] = {
          ...Map<String, dynamic>.from(current),
          ...Map<String, dynamic>.from(value),
        };
      } else {
        out[entry.key] = value;
      }
    }
    return out;
  }

  static List<Map<String, dynamic>> _mergeStoreHistory(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> incoming,
  ) {
    final byId = <String, Map<String, dynamic>>{};
    void addRows(List<Map<String, dynamic>> rows) {
      for (final row in rows) {
        final drama = row['drama'];
        final id = drama is Map ? (drama['id']?.toString() ?? '').trim() : '';
        if (id.isEmpty) continue;
        final existing = byId[id];
        if (existing == null ||
            _timeValue(row['updatedAt']) >= _timeValue(existing['updatedAt'])) {
          byId[id] = Map<String, dynamic>.from(row);
        }
      }
    }

    addRows(local);
    addRows(incoming);
    final merged = byId.values.toList()
      ..sort(
        (a, b) =>
            _timeValue(b['updatedAt']).compareTo(_timeValue(a['updatedAt'])),
      );
    return merged.take(300).toList();
  }

  // -------------------------------------------------------------------------
  // JSON 合并策略（同 key 冲突时以导入文件为准，列表按 id 去重合并）
  // -------------------------------------------------------------------------

  static String _mergeListByIdentity(
    String? localRaw,
    String incomingRaw,
    String Function(Map<String, dynamic>) identity,
  ) {
    final localDecoded = _decodeJson(localRaw);
    final incomingDecoded = _decodeJson(incomingRaw);
    if (localDecoded is! List || incomingDecoded is! List) return incomingRaw;
    final map = <String, dynamic>{};
    var anonymous = 0;
    void addAll(List list) {
      for (final item in list) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final key = identity(row);
        final id = key.isEmpty ? '__anon_${anonymous++}' : key;
        map[id] = row;
      }
    }

    addAll(localDecoded);
    addAll(incomingDecoded);
    return jsonEncode(map.values.toList());
  }

  static String _mergeStringSet(String? localRaw, String incomingRaw) {
    final localDecoded = _decodeJson(localRaw);
    final incomingDecoded = _decodeJson(incomingRaw);
    if (localDecoded is! List || incomingDecoded is! List) return incomingRaw;
    final values = <String>{};
    for (final item in [...localDecoded, ...incomingDecoded]) {
      final text = item?.toString() ?? '';
      if (text.isNotEmpty) values.add(text);
    }
    return jsonEncode(values.toList());
  }

  static String _mergeContentFavorites(String? localRaw, String incomingRaw) {
    final local = _asMap(_decodeJson(localRaw));
    final incoming = _asMap(_decodeJson(incomingRaw));
    if (local.isEmpty) return incomingRaw;
    final out = <String, dynamic>{};
    for (final field in const ['circles', 'cvs', 'tags']) {
      final set = <String>{};
      for (final source in [local[field], incoming[field]]) {
        if (source is List) {
          for (final item in source) {
            final value = item?.toString().trim().toLowerCase() ?? '';
            if (value.isNotEmpty) set.add(value);
          }
        }
      }
      out[field] = set.toList();
    }
    return jsonEncode(out);
  }

  static String _mergeAsmrOnlineCollection(
    String? localRaw,
    String incomingRaw,
  ) {
    final local = _asMap(_decodeJson(localRaw));
    final incoming = _asMap(_decodeJson(incomingRaw));
    if (local.isEmpty) return incomingRaw;
    final entries = <String, dynamic>{};
    void addEntries(Object? raw) {
      if (raw is! List) return;
      for (final item in raw) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final work = row['work'];
        final workId = work is Map ? (work['id']?.toString() ?? '') : '';
        final key = workId.isNotEmpty ? workId : '__anon_${entries.length}';
        entries[key] = row;
      }
    }

    addEntries(local['entries']);
    addEntries(incoming['entries']);

    final playlists = <String, dynamic>{};
    void addPlaylists(Object? raw) {
      if (raw is! List) return;
      for (final item in raw) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final id = row['id']?.toString() ?? '';
        if (id.isNotEmpty) playlists[id] = row;
      }
    }

    addPlaylists(local['playlists']);
    addPlaylists(incoming['playlists']);
    return jsonEncode({
      'entries': entries.values.toList(),
      'playlists': playlists.values.toList(),
    });
  }

  static String _mergeTimestampString(String? localRaw, String incomingRaw) {
    if (localRaw == null || localRaw.trim().isEmpty) return incomingRaw;
    final localTime = _timeValue(localRaw);
    final incomingTime = _timeValue(incomingRaw);
    return incomingTime >= localTime ? incomingRaw : localRaw;
  }

  static String _mergeMetaValue(
    String key,
    String? localRaw,
    String incomingRaw,
  ) {
    if (localRaw == null || localRaw.trim().isEmpty) return incomingRaw;
    if (localRaw == incomingRaw) return incomingRaw;

    if (key == 'javdb_local_want_hidden_v1') {
      return _mergeStringSet(localRaw, incomingRaw);
    }
    if (key == 'content_favorites_v1') {
      return _mergeContentFavorites(localRaw, incomingRaw);
    }
    if (key == 'asmr_online_collection_v1') {
      return _mergeAsmrOnlineCollection(localRaw, incomingRaw);
    }
    if (key == 'asmr_online_collection_last_sync' ||
        key == 'asmr_marks_last_sync' ||
        key == 'javdb_want_synced_at_v1' ||
        key == 'javdb_lists_synced_at_v1') {
      return _mergeTimestampString(localRaw, incomingRaw);
    }
    if (key == 'javdb_lists_snapshot_v1') {
      return _mergeListByIdentity(localRaw, incomingRaw, (row) {
        final id = row['id']?.toString() ?? '';
        return id.isNotEmpty ? id : (row['url']?.toString() ?? '');
      });
    }
    if (key == 'dlsite_game_reviews_v1') {
      return _mergeListByIdentity(
        localRaw,
        incomingRaw,
        (row) => row['workId']?.toString() ?? '',
      );
    }
    // 其余作品列表（DLsite 喜欢/标记、JAV 收藏/想看/清单作品、
    // 欧美喜欢/标记等）都按 id 去重合并。
    return _mergeListByIdentity(
      localRaw,
      incomingRaw,
      (row) => row['id']?.toString() ?? '',
    );
  }
}

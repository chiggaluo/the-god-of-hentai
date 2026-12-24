import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'novel_models.dart';

const String _kBooksKey = 'gal_novels_books_v1';
const String _kLibrariesKey = 'gal_novels_libraries_v1';
const String _kAnnotationsKey = 'gal_novels_annotations_v1';
const String _kReviewsKey = 'gal_novels_reviews_v1';
const String _kExternalFoldersRescueKey = 'gal_novels_external_folders_rescue_v1';

/// 2.1.20 一次迁移：清理会导致 gal 板块卡死的原位外部文件夹绑定。
///
/// 上一版在自动扫描大型/不可达的外部 EPUB 文件夹时会阻塞界面，且用户无法进入
/// 小说页删除分组。这里在 App 启动进入 UI 前移除原位读取分组及对应书架条目，
/// 外部原始 EPUB 不会被删除；其他本地书籍、收藏、进度与笔记不受影响。
/// 迁移只执行一次，之后用户仍可重新绑定修复后的外部文件夹。
Future<void> rescueStuckNovelExternalFolders() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_kExternalFoldersRescueKey) == true) return;

    var removedLibrary = false;
    final rawLibraries = prefs.getString(_kLibrariesKey);
    if (rawLibraries != null && rawLibraries.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawLibraries);
        if (decoded is List) {
          final kept = <Map<String, dynamic>>[];
          for (final item in decoded) {
            if (item is! Map) continue;
            final map = Map<String, dynamic>.from(item);
            if (map['inPlace'] == true) {
              removedLibrary = true;
              continue;
            }
            kept.add(map);
          }
          if (removedLibrary || kept.length != decoded.length) {
            if (kept.isEmpty) {
              await prefs.remove(_kLibrariesKey);
            } else {
              await prefs.setString(_kLibrariesKey, jsonEncode(kept));
            }
          }
        }
      } catch (_) {
        await prefs.remove(_kLibrariesKey);
        removedLibrary = true;
      }
    }

    final rawBooks = prefs.getString(_kBooksKey);
    if (rawBooks != null && rawBooks.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawBooks);
        if (decoded is List) {
          final kept = <Map<String, dynamic>>[];
          for (final item in decoded) {
            if (item is! Map) continue;
            final map = Map<String, dynamic>.from(item);
            if (map['inPlace'] == true) continue;
            kept.add(map);
          }
          if (kept.length != decoded.length) {
            if (kept.isEmpty) {
              await prefs.remove(_kBooksKey);
            } else {
              await prefs.setString(_kBooksKey, jsonEncode(kept));
            }
          }
        }
      } catch (_) {
        // 损坏的书架数据保持原样，交给原有加载逻辑兜底。
      }
    }

    await prefs.setBool(_kExternalFoldersRescueKey, true);
  } catch (_) {
    // 救急迁移失败不能阻塞 App 启动。
  }
}

/// 应用本地数据根目录：.../gal_novels
Future<Directory> novelDataDir() async {
  final base = await getApplicationSupportDirectory();
  final dir = Directory(p.join(base.path, 'gal_novels'));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  return dir;
}

Future<Directory> novelBooksDir() async {
  final dir = Directory(p.join((await novelDataDir()).path, 'books'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<Directory> novelCoversDir() async {
  final dir = Directory(p.join((await novelDataDir()).path, 'covers'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<Directory> novelCacheDir(String bookId) async {
  final dir = Directory(
    p.join((await novelDataDir()).path, 'cache', _safeSegment(bookId)),
  );
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// 清理一次失败导入产生的 EPUB 副本、解包缓存和封面，避免留下半成品文件。
Future<void> cleanupNovelBookFiles(String bookId) async {
  try {
    final base = await getApplicationSupportDirectory();
    final root = p.join(base.path, 'gal_novels');
    final safeId = _safeSegment(bookId);
    final cache = Directory(p.join(root, 'cache', safeId));
    if (await cache.exists()) await cache.delete(recursive: true);
    final epub = File(p.join(root, 'books', '$bookId.epub'));
    if (await epub.exists()) await epub.delete();
    final covers = Directory(p.join(root, 'covers'));
    if (await covers.exists()) {
      await for (final item in covers.list()) {
        if (item is! File) continue;
        final name = p.basenameWithoutExtension(item.path);
        if (name == bookId || name == safeId) await item.delete();
      }
    }
  } catch (_) {
    // 清理失败不影响用户看到原本的错误提示。
  }
}

String _safeSegment(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  return cleaned.isEmpty ? 'book' : cleaned;
}

class NovelBooksNotifier extends StateNotifier<List<NovelBook>> {
  NovelBooksNotifier() : super(const []) {
    _load();
  }

  bool _loaded = false;
  bool get loaded => _loaded;

  /// 下拉刷新：重新从本地存储读取书架列表。
  Future<void> reload() => _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kBooksKey);
      if (raw != null && raw.isNotEmpty) {
        final list = (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => NovelBook.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        list.sort(
          (a, b) =>
              (b.lastReadAt ?? b.addedAt).compareTo(a.lastReadAt ?? a.addedAt),
        );
        state = list;
      }
    } catch (_) {
      state = const [];
    }
    _loaded = true;
    state = [...state];
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kBooksKey,
      jsonEncode(state.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> addBook(NovelBook book) async {
    final next = state.where((e) => e.id != book.id).toList()..insert(0, book);
    state = next;
    await _persist();
  }

  /// 文件夹批量导入时逐本刷新界面，但先不落盘；等整批扫描结束后由
  /// [addBooks] 一次性写入，避免几百本书每本都序列化整个书架导致卡顿。
  void stageBook(NovelBook book) {
    state = [...state.where((e) => e.id != book.id)]
      ..insert(0, book);
  }

  /// 批量新增（文件夹书库扫描时一次写入，避免每本书都磁盘持久化一次）。
  Future<void> addBooks(Iterable<NovelBook> books) async {
    final incoming = books.toList();
    if (incoming.isEmpty) return;
    final ids = incoming.map((e) => e.id).toSet();
    final next = [...incoming, ...state.where((e) => !ids.contains(e.id))];
    state = next;
    await _persist();
  }

  Future<void> replaceBooks(Iterable<NovelBook> updated) async {
    final changes = {for (final b in updated) b.id: b};
    if (changes.isEmpty) return;
    final next = [
      for (final book in state) changes.remove(book.id) ?? book,
      ...changes.values,
    ];
    state = next;
    await _persist();
  }

  Future<void> removeBook(String id) async {
    state = state.where((e) => e.id != id).toList();
    await _persist();
  }

  Future<void> removeBooks(Set<String> ids) async {
    if (ids.isEmpty) return;
    state = state.where((e) => !ids.contains(e.id)).toList();
    await _persist();
  }

  Future<void> updateProgress(
    String bookId, {
    required double progress,
    required int currentPage,
    required int totalPages,
  }) async {
    final idx = state.indexWhere((b) => b.id == bookId);
    if (idx < 0) return;
    final next = [...state];
    next[idx] = next[idx].copyWith(
      progress: progress.clamp(0.0, 1.0),
      currentPage: currentPage,
      totalPages: totalPages,
      lastReadAt: DateTime.now(),
    );
    state = next;
    await _persist();
  }

  Future<void> setFavorite(String bookId, bool favorite) async {
    final idx = state.indexWhere((b) => b.id == bookId);
    if (idx < 0) return;
    final next = [...state];
    next[idx] = next[idx].copyWith(favorite: favorite);
    state = next;
    await _persist();
  }

  Future<void> rename(String bookId, String title, String author) async {
    final idx = state.indexWhere((b) => b.id == bookId);
    if (idx < 0) return;
    final next = [...state];
    next[idx] = next[idx].copyWith(title: title, author: author);
    state = next;
    await _persist();
  }
}

class NovelLibrariesNotifier extends StateNotifier<List<NovelLibrary>> {
  NovelLibrariesNotifier() : super(const []) {
    _load();
  }

  bool _loaded = false;
  bool get loaded => _loaded;

  Future<void> reload() => _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kLibrariesKey);
      if (raw != null && raw.isNotEmpty) {
        final list = (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => NovelLibrary.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        list.sort((a, b) => a.addedAt.compareTo(b.addedAt));
        state = list;
      } else {
        state = const [];
      }
    } catch (_) {
      state = const [];
    }
    _loaded = true;
    state = [...state];
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kLibrariesKey,
      jsonEncode(state.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> addLibrary(NovelLibrary library) async {
    final next = state.where((e) => e.id != library.id).toList()..add(library);
    state = next;
    await _persist();
  }

  Future<void> updateLibrary(NovelLibrary library) async {
    final idx = state.indexWhere((e) => e.id == library.id);
    if (idx < 0) {
      await addLibrary(library);
      return;
    }
    final next = [...state];
    next[idx] = library;
    state = next;
    await _persist();
  }

  Future<void> hideSource(String libraryId, String sourceKey) =>
      hideSources(libraryId, [sourceKey]);

  Future<void> hideSources(
    String libraryId,
    Iterable<String> sourceKeys,
  ) async {
    final idx = state.indexWhere((e) => e.id == libraryId);
    if (idx < 0) return;
    final lib = state[idx];
    final nextHidden = {...lib.hiddenSourceKeys, ...sourceKeys};
    if (nextHidden.length == lib.hiddenSourceKeys.length) return;
    final next = [...state];
    next[idx] = lib.copyWith(hiddenSourceKeys: nextHidden);
    state = next;
    await _persist();
  }

  Future<void> removeLibrary(String id) async {
    state = state.where((e) => e.id != id).toList();
    await _persist();
  }
}

class NovelAnnotationsNotifier extends StateNotifier<List<NovelAnnotation>> {
  NovelAnnotationsNotifier() : super(const []) {
    _load();
  }

  Future<void> reload() => _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kAnnotationsKey);
      if (raw != null && raw.isNotEmpty) {
        final list = (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => NovelAnnotation.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        state = list;
      }
    } catch (_) {
      state = const [];
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kAnnotationsKey,
      jsonEncode(state.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> add(NovelAnnotation item) async {
    state = [item, ...state];
    await _persist();
  }

  Future<void> update(NovelAnnotation item) async {
    state = [
      for (final e in state)
        if (e.id == item.id) item else e,
    ];
    await _persist();
  }

  Future<void> remove(String id) async {
    state = state.where((e) => e.id != id).toList();
    await _persist();
  }
}

class NovelReviewsNotifier extends StateNotifier<Map<String, NovelReview>> {
  NovelReviewsNotifier() : super(const {}) {
    _load();
  }

  Future<void> reload() => _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kReviewsKey);
      if (raw != null && raw.isNotEmpty) {
        final list = (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => NovelReview.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        state = {for (final r in list) r.bookId: r};
      }
    } catch (_) {
      state = const {};
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kReviewsKey,
      jsonEncode(state.values.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> save(NovelReview review) async {
    final next = {...state};
    next[review.bookId] = review;
    state = next;
    await _persist();
  }

  Future<void> remove(String bookId) async {
    final next = {...state}..remove(bookId);
    state = next;
    await _persist();
  }
}

final novelBooksProvider =
    StateNotifierProvider<NovelBooksNotifier, List<NovelBook>>(
      (ref) => NovelBooksNotifier(),
    );

final novelLibrariesProvider =
    StateNotifierProvider<NovelLibrariesNotifier, List<NovelLibrary>>(
      (ref) => NovelLibrariesNotifier(),
    );

final novelAnnotationsProvider =
    StateNotifierProvider<NovelAnnotationsNotifier, List<NovelAnnotation>>(
      (ref) => NovelAnnotationsNotifier(),
    );

final novelReviewsProvider =
    StateNotifierProvider<NovelReviewsNotifier, Map<String, NovelReview>>(
      (ref) => NovelReviewsNotifier(),
    );

/// 译文可选的字体（保存 key，注入 WebView 时再映射为 CSS font-family）。
class NovelTranslationFonts {
  static const String inheritKey = 'inherit';
  static const Map<String, String> labels = {
    'inherit': '跟随正文',
    'serif': '宋体',
    'sans': '黑体',
    'kai': '楷体',
    'yuan': '圆体',
    'mono': '等宽',
  };

  static String cssFamily(String key) {
    switch (key) {
      case 'serif':
        return '"Noto Serif CJK SC", "Source Han Serif SC", "Songti SC", '
            '"STSong", "SimSun", serif';
      case 'sans':
        return '"Noto Sans CJK SC", "Microsoft YaHei", "PingFang SC", '
            '"Heiti SC", sans-serif';
      case 'kai':
        return '"Kaiti SC", "STKaiti", "KaiTi", "BiauKai", serif';
      case 'yuan':
        return '"Yuanti SC", "YouYuan", "STYuanti", "PingFang SC", sans-serif';
      case 'mono':
        return '"Cascadia Mono", "SF Mono", "Consolas", "Courier New", monospace';
      case 'inherit':
      default:
        return 'inherit';
    }
  }
}

/// 阅读器设置（背景、字号、行距、翻译开关与译文样式）。
class NovelReaderSettings {
  const NovelReaderSettings({
    this.backgroundColor = '#CCE8CF',
    this.textColor = '#203126',
    this.fontSize = 19,
    this.lineHeight = 1.85,
    this.translationEnabled = false,
    this.translationColor = '#2B6CB0',
    this.translationFont = NovelTranslationFonts.inheritKey,
  });

  final String backgroundColor;
  final String textColor;
  final double fontSize;
  final double lineHeight;
  final bool translationEnabled;
  final String translationColor;
  final String translationFont;

  NovelReaderSettings copyWith({
    String? backgroundColor,
    String? textColor,
    double? fontSize,
    double? lineHeight,
    bool? translationEnabled,
    String? translationColor,
    String? translationFont,
  }) {
    return NovelReaderSettings(
      backgroundColor: backgroundColor ?? this.backgroundColor,
      textColor: textColor ?? this.textColor,
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      translationEnabled: translationEnabled ?? this.translationEnabled,
      translationColor: translationColor ?? this.translationColor,
      translationFont: translationFont ?? this.translationFont,
    );
  }

  Map<String, dynamic> toJson() => {
    'backgroundColor': backgroundColor,
    'textColor': textColor,
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'translationEnabled': translationEnabled,
    'translationColor': translationColor,
    'translationFont': translationFont,
  };

  factory NovelReaderSettings.fromJson(Map<String, dynamic> json) {
    return NovelReaderSettings(
      backgroundColor: json['backgroundColor'] as String? ?? '#CCE8CF',
      textColor: json['textColor'] as String? ?? '#203126',
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 19,
      lineHeight: (json['lineHeight'] as num?)?.toDouble() ?? 1.85,
      translationEnabled: json['translationEnabled'] as bool? ?? false,
      translationColor: json['translationColor'] as String? ?? '#2B6CB0',
      translationFont:
          json['translationFont'] as String? ??
          NovelTranslationFonts.inheritKey,
    );
  }
}

class NovelReaderSettingsNotifier extends StateNotifier<NovelReaderSettings> {
  static const String _key = 'gal_reader_settings_v1';
  NovelReaderSettingsNotifier() : super(const NovelReaderSettings()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        state = NovelReaderSettings.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map),
        );
      }
    } catch (_) {
      // 保留默认绿色背景配置。
    }
  }

  Future<void> update(NovelReaderSettings next) async {
    state = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(next.toJson()));
  }
}

final novelReaderSettingsProvider =
    StateNotifierProvider<NovelReaderSettingsNotifier, NovelReaderSettings>(
      (ref) => NovelReaderSettingsNotifier(),
    );

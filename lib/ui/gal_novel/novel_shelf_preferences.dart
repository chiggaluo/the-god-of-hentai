import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'novel_models.dart';

enum NovelShelfLayout { grid, list }

enum NovelShelfSort {
  lastRead,
  title,
  author,
  addedAt,
  format,
  progress,
  custom,
}

extension NovelShelfSortLabel on NovelShelfSort {
  String get label {
    switch (this) {
      case NovelShelfSort.lastRead:
        return '最近阅读';
      case NovelShelfSort.title:
        return '书名';
      case NovelShelfSort.author:
        return '作者';
      case NovelShelfSort.addedAt:
        return '导入时间';
      case NovelShelfSort.format:
        return '文件格式';
      case NovelShelfSort.progress:
        return '阅读进度';
      case NovelShelfSort.custom:
        return '自定义顺序';
    }
  }

  /// 切换到某个排序字段时使用更符合直觉的默认方向。
  bool get defaultAscending {
    switch (this) {
      case NovelShelfSort.lastRead:
      case NovelShelfSort.addedAt:
      case NovelShelfSort.progress:
        return false;
      case NovelShelfSort.title:
      case NovelShelfSort.author:
      case NovelShelfSort.format:
      case NovelShelfSort.custom:
        return true;
    }
  }
}

class NovelShelfSettings {
  const NovelShelfSettings({
    this.layout = NovelShelfLayout.grid,
    this.sort = NovelShelfSort.lastRead,
    this.ascending = false,
  });

  final NovelShelfLayout layout;
  final NovelShelfSort sort;
  final bool ascending;

  NovelShelfSettings copyWith({
    NovelShelfLayout? layout,
    NovelShelfSort? sort,
    bool? ascending,
  }) {
    return NovelShelfSettings(
      layout: layout ?? this.layout,
      sort: sort ?? this.sort,
      ascending: ascending ?? this.ascending,
    );
  }

  Map<String, dynamic> toJson() => {
    'layout': layout.name,
    'sort': sort.name,
    'ascending': ascending,
  };

  factory NovelShelfSettings.fromJson(Map<String, dynamic> json) {
    final layoutName = json['layout'] as String? ?? '';
    final sortName = json['sort'] as String? ?? '';
    var layout = NovelShelfLayout.grid;
    for (final item in NovelShelfLayout.values) {
      if (item.name == layoutName) {
        layout = item;
        break;
      }
    }
    var sort = NovelShelfSort.lastRead;
    for (final item in NovelShelfSort.values) {
      if (item.name == sortName) {
        sort = item;
        break;
      }
    }
    return NovelShelfSettings(
      layout: layout,
      sort: sort,
      ascending: json['ascending'] as bool? ?? sort.defaultAscending,
    );
  }
}

const String _kShelfSettingsKey = 'gal_novels_shelf_settings_v1';

class NovelShelfSettingsNotifier extends StateNotifier<NovelShelfSettings> {
  NovelShelfSettingsNotifier() : super(const NovelShelfSettings()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kShelfSettingsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          state = NovelShelfSettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
    } catch (_) {
      // 读取失败时使用默认网格 + 最近阅读排序。
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kShelfSettingsKey, jsonEncode(state.toJson()));
    } catch (_) {}
  }

  Future<void> setLayout(NovelShelfLayout layout) async {
    if (state.layout == layout) return;
    state = state.copyWith(layout: layout);
    await _persist();
  }

  Future<void> setSort(NovelShelfSort sort) async {
    if (state.sort == sort) return;
    state = state.copyWith(sort: sort, ascending: sort.defaultAscending);
    await _persist();
  }

  Future<void> toggleAscending() async {
    state = state.copyWith(ascending: !state.ascending);
    await _persist();
  }

  Future<void> setAscending(bool ascending) async {
    if (state.ascending == ascending) return;
    state = state.copyWith(ascending: ascending);
    await _persist();
  }
}

final novelShelfSettingsProvider =
    StateNotifierProvider<NovelShelfSettingsNotifier, NovelShelfSettings>(
      (ref) => NovelShelfSettingsNotifier(),
    );

String novelBookFormatLabel(NovelBook book) {
  final ext = p.extension(book.filePath).replaceFirst('.', '').trim();
  return ext.isEmpty ? '未知格式' : ext.toUpperCase();
}

/// 按书架设置排序；值相同的书保持原顺序。
List<NovelBook> sortNovelBooks(
  List<NovelBook> books,
  NovelShelfSettings settings,
) {
  if (settings.sort == NovelShelfSort.custom) {
    var list = [...books];
    if (!settings.ascending) list = list.reversed.toList();
    return list;
  }
  final indexed = books.indexed.toList();
  int compareNullable<T>(
    T? a,
    T? b,
    int Function(T, T) cmp, {
    required bool ascending,
  }) {
    if (a == null && b == null) return 0;
    if (a == null) return 1; // 空值始终排在最后，无论升降序
    if (b == null) return -1;
    final result = cmp(a, b);
    return ascending ? result : -result;
  }

  int compareStrings(String a, String b) =>
      a.toLowerCase().compareTo(b.toLowerCase());

  indexed.sort((x, y) {
    final a = x.$2;
    final b = y.$2;
    int result = 0;
    switch (settings.sort) {
      case NovelShelfSort.custom:
        result = x.$1.compareTo(y.$1);
        break;
      case NovelShelfSort.title:
        result = compareNullable<String>(
          a.title.trim().isEmpty ? null : a.title.trim(),
          b.title.trim().isEmpty ? null : b.title.trim(),
          compareStrings,
          ascending: settings.ascending,
        );
        break;
      case NovelShelfSort.author:
        result = compareNullable<String>(
          a.author.trim().isEmpty ? null : a.author.trim(),
          b.author.trim().isEmpty ? null : b.author.trim(),
          compareStrings,
          ascending: settings.ascending,
        );
        break;
      case NovelShelfSort.lastRead:
        result = compareNullable<DateTime>(
          a.lastReadAt,
          b.lastReadAt,
          (p0, p1) => p0.compareTo(p1),
          ascending: settings.ascending,
        );
        break;
      case NovelShelfSort.addedAt:
        result = compareNullable<DateTime>(
          a.addedAt,
          b.addedAt,
          (p0, p1) => p0.compareTo(p1),
          ascending: settings.ascending,
        );
        break;
      case NovelShelfSort.format:
        result = compareNullable<String>(
          novelBookFormatLabel(a),
          novelBookFormatLabel(b),
          compareStrings,
          ascending: settings.ascending,
        );
        break;
      case NovelShelfSort.progress:
        result = compareNullable<double>(
          a.progress,
          b.progress,
          (p0, p1) => p0.compareTo(p1),
          ascending: settings.ascending,
        );
        break;
    }
    if (result != 0) return result;
    // 主排序相同，用书名做稳定兜底，避免列表跳动。
    final byTitle = compareStrings(a.title, b.title);
    if (byTitle != 0) return byTitle;
    return x.$1.compareTo(y.$1);
  });
  return [for (final item in indexed) item.$2];
}

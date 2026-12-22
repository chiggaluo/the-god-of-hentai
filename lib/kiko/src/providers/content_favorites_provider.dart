import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../models/jasmr_work.dart';
import '../models/work.dart';
import '../services/jasmr_database.dart';

/// 可本地收藏的实体类型：社团 / CV / Tag。
enum FavoriteEntityType { circle, cv, tag }

extension FavoriteEntityTypeLabel on FavoriteEntityType {
  String get label => switch (this) {
    FavoriteEntityType.circle => '社团',
    FavoriteEntityType.cv => 'CV',
    FavoriteEntityType.tag => 'Tag',
  };
}

/// 本地收藏的社团、CV、Tag 集合，持久化在 jasmr_local.db 的 local_meta 表，
/// 因此会跟随 App 的本地数据导出/导入一起迁移。
class ContentFavoritesState {
  final Set<String> circles;
  final Set<String> cvs;
  final Set<String> tags;
  final bool loaded;

  const ContentFavoritesState({
    this.circles = const {},
    this.cvs = const {},
    this.tags = const {},
    this.loaded = false,
  });

  int get totalCount => circles.length + cvs.length + tags.length;

  bool isFavorite(FavoriteEntityType type, String value) {
    final normalized = ContentFavoritesNotifier.normalizeValue(value);
    if (normalized.isEmpty) return false;
    return setFor(type).contains(normalized);
  }

  Set<String> setFor(FavoriteEntityType type) => switch (type) {
    FavoriteEntityType.circle => circles,
    FavoriteEntityType.cv => cvs,
    FavoriteEntityType.tag => tags,
  };

  bool matchesCircle(String? circle) {
    final v = ContentFavoritesNotifier.normalizeValue(circle ?? '');
    return v.isNotEmpty && circles.contains(v);
  }

  bool matchesCv(String? cv) {
    if (cvs.isEmpty) return false;
    for (final token in ContentFavoritesNotifier.splitCvTokens(cv)) {
      if (cvs.contains(ContentFavoritesNotifier.normalizeValue(token))) {
        return true;
      }
    }
    return false;
  }

  bool matchesAnyCv(Iterable<String> values) {
    if (cvs.isEmpty) return false;
    for (final value in values) {
      if (matchesCv(value)) return true;
    }
    return false;
  }

  bool matchesTag(String? tag) {
    final v = ContentFavoritesNotifier.normalizeValue(tag ?? '');
    return v.isNotEmpty && tags.contains(v);
  }

  bool matchesAnyTag(Iterable<String> values) {
    if (tags.isEmpty) return false;
    for (final value in values) {
      if (matchesTag(value)) return true;
    }
    return false;
  }

  /// ASMR.one 作品是否命中任意本地收藏。
  bool matchesWork(Work work) {
    if (totalCount == 0) return false;
    if (matchesCircle(work.name)) return true;
    if (matchesAnyCv(
      (work.vas ?? const <Va>[]).map((va) => va.name),
    )) {
      return true;
    }
    return matchesAnyTag((work.tags ?? const <Tag>[]).map((tag) => tag.name));
  }

  /// Japanese ASMR 作品是否命中任意本地收藏。
  bool matchesJasmr(JasmrWork work) {
    if (totalCount == 0) return false;
    if (matchesCircle(work.circle)) return true;
    if (matchesCv(work.cv)) return true;
    if (matchesAnyTag(ContentFavoritesNotifier.jasmrTagNames(work))) {
      return true;
    }
    return false;
  }

  /// DLsite 列表卡片只有社团与 CV（列表页的 author 字段即声优）。
  bool matchesDlsite(DlsiteWork work) {
    if (totalCount == 0) return false;
    if (matchesCircle(work.circle)) return true;
    if (matchesCv(work.author)) return true;
    return false;
  }

  /// DLsite 详情页有完整社团、声优与类型标签。
  bool matchesDlsiteDetail(DlsiteWorkDetail detail) {
    if (totalCount == 0) return false;
    if (matchesCircle(detail.circle)) return true;
    if (matchesAnyCv(detail.voiceActors)) return true;
    return matchesAnyTag(detail.genres);
  }
}

class ContentFavoritesNotifier extends StateNotifier<ContentFavoritesState> {
  ContentFavoritesNotifier() : super(const ContentFavoritesState()) {
    _ready = _load();
  }

  static const _metaKey = 'content_favorites_v1';

  late final Future<void> _ready;

  final JasmrDatabase _db = JasmrDatabase.instance;

  static String normalizeValue(String raw) {
    return raw
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
  }

  static List<String> splitCvTokens(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    var text = raw.trim();
    text = text.replaceFirst(
      RegExp(r'^(?:CV|声優|声优)\s*[:：]\s*', caseSensitive: false),
      '',
    );
    return text
        .split(RegExp(r'[/、,，;；&＆\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
  }

  static List<String> jasmrTagNames(JasmrWork work) {
    if (work.tags.isNotEmpty) return work.tags;
    return work.categories
        .where((c) {
          final lower = c.toLowerCase();
          return lower != 'nsfw' && lower != 'requested';
        })
        .toList(growable: false);
  }

  Future<void> _load() async {
    try {
      final raw = await _db.getMeta(_metaKey);
      if (raw != null && raw.isNotEmpty) {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        Set<String> readList(String key) {
          return (json[key] as List? ?? const [])
              .map((e) => normalizeValue('$e'))
              .where((e) => e.isNotEmpty)
              .toSet();
        }

        if (!mounted) return;
        state = ContentFavoritesState(
          circles: readList('circles'),
          cvs: readList('cvs'),
          tags: readList('tags'),
          loaded: true,
        );
        return;
      }
    } catch (_) {
      // 本地偏好损坏时回退为空集合，不影响其他功能。
    }
    if (!mounted) return;
    state = ContentFavoritesState(
      circles: state.circles,
      cvs: state.cvs,
      tags: state.tags,
      loaded: true,
    );
  }

  Future<void> _persist() async {
    try {
      await _db.setMeta(
        _metaKey,
        jsonEncode({
          'circles': state.circles.toList(),
          'cvs': state.cvs.toList(),
          'tags': state.tags.toList(),
        }),
      );
    } catch (_) {
      // 持久化失败不阻塞当前界面操作。
    }
  }

  Future<void> _ensureLoaded() async {
    await _ready;
  }

  /// 切换某条实体的收藏状态，返回切换后是否为已收藏。
  Future<bool> toggle(FavoriteEntityType type, String rawValue) async {
    await _ensureLoaded();
    final value = normalizeValue(rawValue);
    if (value.isEmpty) return false;
    final next = {...state.setFor(type)};
    final nowFavorite = !next.contains(value);
    if (nowFavorite) {
      next.add(value);
    } else {
      next.remove(value);
    }
    state = ContentFavoritesState(
      circles: type == FavoriteEntityType.circle ? next : state.circles,
      cvs: type == FavoriteEntityType.cv ? next : state.cvs,
      tags: type == FavoriteEntityType.tag ? next : state.tags,
      loaded: true,
    );
    await _persist();
    return nowFavorite;
  }
}

final contentFavoritesProvider =
    StateNotifierProvider<ContentFavoritesNotifier, ContentFavoritesState>((
      ref,
    ) {
      return ContentFavoritesNotifier();
    });
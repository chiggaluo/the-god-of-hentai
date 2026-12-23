import 'package:flutter/foundation.dart';

import 'manga_models.dart';

/// 屏蔽规则（与 JHenTai 的 block_rule 表同一套语义）：
/// target 0 = gallery；attribute 0=title, 10=tag, 20=uploader, 30=gid；
/// pattern 0=equal, 50=contain, 60=notContain, 70=regex。
class MangaBlockRules {
  MangaBlockRules._();

  /// 规则或偏好变化时递增；已打开的列表监听它并重新过滤当前已加载的画廊。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static void notifyChanged() {
    revision.value = revision.value + 1;
  }

  /// 上传者在 E-Hentai/JHenTai 的标签体系里写作 `uploader:名称`。
  static String normalizeUploader(String raw) {
    var value = raw.trim();
    if (value.toLowerCase().startsWith('uploader:')) {
      value = value.substring('uploader:'.length).trim();
    }
    return value;
  }

  static bool isBlocked(
    MangaGallery gallery,
    List<Map<String, dynamic>> rules, {
    List<Map<String, dynamic>> builtInBlockedUsers = const [],
    bool useBuiltInBlockedUsers = true,
    bool showBlockedPlaceholder = false,
  }) {
    if (rules.isEmpty && builtInBlockedUsers.isEmpty) return false;
    final title = gallery.title;
    var uploader = (gallery.uploader ?? '').trim();
    if (uploader.isEmpty) {
      for (final t in gallery.tags) {
        if (t.namespace.trim().toLowerCase() == 'uploader') {
          final key = t.key.trim();
          if (key.isNotEmpty) {
            uploader = key;
            break;
          }
        }
      }
    }
    final tagValues = <String>[];
    for (final t in gallery.tags) {
      final ns = t.namespace.trim();
      final key = t.key.trim();
      if (ns.isNotEmpty) tagValues.add(ns);
      if (key.isNotEmpty) tagValues.add(key);
      if (ns.isNotEmpty && key.isNotEmpty) tagValues.add('$ns:$key');
    }
    if (uploader.isNotEmpty) {
      // 上传者同时以 tag 形式暴露，兼容 `attribute=10, uploader:xxx` 规则。
      tagValues.add('uploader:$uploader');
    }

    if (useBuiltInBlockedUsers && builtInBlockedUsers.isNotEmpty) {
      for (final u in builtInBlockedUsers) {
        final name = (u['name'] ?? '').toString().trim();
        final uid = (u['userId'] ?? u['id'] ?? '').toString().trim();
        if (name.isNotEmpty && uploader.toLowerCase() == name.toLowerCase())
          return true;
        if (uid.isNotEmpty && gallery.gid.toString() == uid) return true;
      }
    }

    for (final raw in rules) {
      final target = _int(raw['target'], 0);
      if (target != 0) continue; // 评论区规则不作用于画廊列表
      final attribute = _int(raw['attribute'], 0);
      final pattern = _int(raw['pattern'], 50);
      final expr = (raw['expression'] ?? '').toString().trim();
      if (expr.isEmpty) continue;

      final candidates = switch (attribute) {
        0 => [title],
        10 => tagValues,
        20 => uploader.isEmpty ? const <String>[] : [uploader],
        30 => [gallery.gid.toString()],
        _ => const <String>[],
      };
      if (candidates.isEmpty) continue;

      var lowerExpr = expr.toLowerCase();
      // 兼容把上传者写成标签格式的规则：`uploader:名称`。
      if (attribute == 20 && lowerExpr.startsWith('uploader:')) {
        lowerExpr = lowerExpr.substring('uploader:'.length).trim();
      }
      if (lowerExpr.isEmpty) continue;
      final matched = switch (pattern) {
        0 => candidates.any((v) => v.toLowerCase() == lowerExpr),
        // 标题 / 标签的包含与排除统一忽略大小写，避免用户手动填 Translated
        // 时无法命中站点返回的 translated。
        50 => candidates.any((v) => v.toLowerCase().contains(lowerExpr)),
        60 => candidates.every((v) => !v.toLowerCase().contains(lowerExpr)),
        70 => _regexMatch(candidates, expr),
        _ => false,
      };
      if (matched) return true;
    }
    return false;
  }

  static bool _regexMatch(List<String> candidates, String expr) {
    try {
      final re = RegExp(expr);
      return candidates.any((v) => re.hasMatch(v));
    } catch (_) {
      return false;
    }
  }

  static int _int(Object? raw, int fallback) {
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}') ?? fallback;
  }
}

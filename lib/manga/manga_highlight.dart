import 'package:flutter/material.dart';

import 'manga_models.dart';
import 'manga_tag_namespace.dart';

/// 快速搜索配置变化时递增，画廊卡片据此重建高亮/红框/绿框。
final ValueNotifier<int> mangaQuickSearchRevision = ValueNotifier<int>(0);

List<String> mangaQuickSearchKeywords = const [];
List<MangaQuickSearchTagMatcher> mangaQuickSearchTagMatchers = const [];

class MangaQuickSearchTagMatcher {
  const MangaQuickSearchTagMatcher({
    required this.namespace,
    required this.normalizedKey,
    required this.label,
  });

  /// 规范化后的 13 个 namespace 之一；空字符串表示未指定 namespace。
  final String namespace;
  final String normalizedKey;
  final String label;
}

void notifyMangaQuickSearchChanged() {
  mangaQuickSearchRevision.value++;
}

String quickSearchQueryFromConfig(dynamic config) {
  if (config is! Map) return '';
  final parts = <String>[];
  final keyword = (config['keyword'] ?? '').toString().trim();
  if (keyword.isNotEmpty) parts.add(keyword);
  final tags = config['tags'];
  if (tags is List) {
    for (final t in tags) {
      String s;
      if (t is Map) {
        // JHenTai 的旧版 tags 结构是 {namespace, _key, ...}。
        s = (t['_key'] ?? t['key'] ?? '').toString().trim();
      } else {
        s = t.toString().trim();
      }
      if (s.isEmpty) continue;
      if (s.contains(RegExp(r'\s')) && !s.startsWith('"') && !s.contains('[')) {
        parts.add('"$s"');
      } else {
        parts.add(s);
      }
    }
  }
  final lang = config['language'];
  if (lang is String &&
      lang.trim().isNotEmpty &&
      !keyword.contains('language:')) {
    parts.add('language:${lang.trim()}');
  }
  return parts.join(' ').trim();
}

void updateMangaQuickSearchKeywords(Map<String, dynamic> quickMap) {
  final names = <String>[];
  final queries = <String>[];
  final tagMatchers = <MangaQuickSearchTagMatcher>[];
  final seenTags = <String>{};
  void addTagMatcher(String namespaceRaw, String keyRaw) {
    final key = keyRaw.trim();
    final normalizedKey = normalizeMangaTagKey(key);
    if (normalizedKey.isEmpty) return;
    final namespace = namespaceRaw.trim().isEmpty
        ? ''
        : canonicalMangaTagNamespace(namespaceRaw);
    final identity = '$namespace|$normalizedKey';
    if (!seenTags.add(identity)) return;
    tagMatchers.add(
      MangaQuickSearchTagMatcher(
        namespace: namespace,
        normalizedKey: normalizedKey,
        label: namespace.isEmpty ? key : '$namespace:$key',
      ),
    );
  }

  quickMap.forEach((name, config) {
    names.add(name);
    if (config is Map) {
      // keyword 单独参与标题高亮提取，避免和同一项里的 tags 拼成一条长查询后
      // 导致原本能命中的标题关键词失效。
      final keyword = (config['keyword'] ?? '').toString().trim();
      if (keyword.isNotEmpty) names.add(keyword);
    }
    final q = quickSearchQueryFromConfig(config);
    if (q.isNotEmpty) queries.add(q);
    if (config is! Map) return;
    final tags = config['tags'];
    if (tags is! List) return;
    for (final tag in tags) {
      if (tag is Map) {
        final key = (tag['_key'] ?? tag['key'] ?? tag['name'] ?? '')
            .toString()
            .trim();
        if (key.isEmpty) continue;
        addTagMatcher((tag['namespace'] ?? tag['ns'] ?? '').toString(), key);
      } else {
        final raw = tag.toString().trim();
        if (raw.isEmpty) continue;
        final colon = raw.indexOf(':');
        if (colon > 0) {
          addTagMatcher(raw.substring(0, colon), raw.substring(colon + 1));
        } else {
          addTagMatcher('', raw);
        }
      }
    }
  });
  mangaQuickSearchKeywords = extractQuickSearchHighlightKeywords(
    names,
    queries,
  );
  mangaQuickSearchTagMatchers = List.unmodifiable(tagMatchers);
  notifyMangaQuickSearchChanged();
}

/// 去掉标题/关键词中的空格、括号、连字符、下划线、分号等非字母数字符号。
String normalizeQuickSearchHighlightText(String text) {
  return text
      .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '')
      .toLowerCase();
}

final RegExp _bracketGroupPattern = RegExp(r'\[([^\]]+)\]');

bool _isQuickSearchSeparator(String name) {
  final t = name.trim();
  if (t.isEmpty) return true;
  // 快速搜索里用来分组的装饰行（————————大类：———、==== 等）不参与关键词高亮。
  return RegExp(r'^[—–\-=_*·•~～#]{2,}').hasMatch(t) ||
      RegExp(r'^[—\-=_*·•~～]{3,}$').hasMatch(t);
}

/// 从快速搜索名称（如 `[Hisato]`）和 E-Hentai 原始查询语法中提取用于高亮的名称。
///
/// 用户的关键词约定：
/// - 主要格式是方括号包起来的名称（如 `[xxxx]`、`[x xxx]`、`[x_xxx]`）；
/// - 每个方括号里的内容是一个完整关键词，不能拆成 THE / AI 这类单词；
/// - 标题里的 `[XxXx]` 或没有括号的 `xxxx` 都要能命中，匹配时忽略大小写和符号。
List<String> extractQuickSearchHighlightKeywords(
  Iterable<String> names,
  Iterable<String> queries,
) {
  final out = <String>[];
  final seen = <String>{};
  void add(String raw) {
    var s = raw.trim();
    while (s.endsWith(r'$')) {
      s = s.substring(0, s.length - 1).trim();
    }
    s = s.replaceAll(RegExp(r'''^["']|["']$'''), '').trim();
    final normalized = normalizeQuickSearchHighlightText(s);
    if (normalized.length < 2) return;
    if (seen.add(normalized)) out.add(s);
  }

  for (final name in names) {
    if (_isQuickSearchSeparator(name)) continue;
    final brackets = _bracketGroupPattern.allMatches(name).toList();
    if (brackets.isNotEmpty) {
      for (final m in brackets) {
        add(m.group(1)!);
      }
    } else if (!name.contains(':')) {
      add(name);
    }
  }
  final named = RegExp(r'''(?:^|\s)[~-]?(?!language:)[A-Za-z_]+:"([^"]+)"''');
  final simpleNamed = RegExp(
    r'''(?:^|\s)[~-]?(?!language:)[A-Za-z_]+:([^\s:"]+)''',
  );
  for (final q in queries) {
    var foundNamed = false;
    for (final m in named.allMatches(q)) {
      foundNamed = true;
      add(m.group(1)!);
    }
    for (final m in simpleNamed.allMatches(q)) {
      foundNamed = true;
      add(m.group(1)!);
    }
    final brackets = _bracketGroupPattern.allMatches(q).toList();
    for (final m in brackets) {
      add(m.group(1)!);
    }
    if (!foundNamed && !q.contains(':') && brackets.isEmpty) {
      // 自由文本查询整体作为短语匹配；不拆词，避免把常见单词误当成名称。
      add(q);
    }
  }
  return out;
}

class _MatchRange {
  final int start;
  final int end;
  const _MatchRange(this.start, this.end);
}

List<_MatchRange> _findQuickSearchTitleMatches(
  String title,
  List<String> keywords,
) {
  if (title.isEmpty || keywords.isEmpty) return const [];
  final normalized = StringBuffer();
  final originalStarts = <int>[];
  final originalEnds = <int>[];
  var originalOffset = 0;
  for (final rune in title.runes) {
    final char = String.fromCharCode(rune);
    if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(char)) {
      final lower = char.toLowerCase();
      for (var i = 0; i < lower.length; i++) {
        normalized.write(lower[i]);
        originalStarts.add(originalOffset);
        originalEnds.add(originalOffset + char.length);
      }
    }
    originalOffset += char.length;
  }
  final normalizedTitle = normalized.toString();

  final matches = <_MatchRange>[];
  for (final raw in keywords) {
    final keyword = normalizeQuickSearchHighlightText(raw);
    if (keyword.isEmpty) continue;
    var start = 0;
    while (start < normalizedTitle.length) {
      final index = normalizedTitle.indexOf(keyword, start);
      if (index < 0) break;
      final normalizedEnd = index + keyword.length;
      final originalStart = originalStarts[index];
      final originalEnd = originalEnds[normalizedEnd - 1];
      // 用户要求：只要标题中“连起来的内容”符合括号里的关键词即可，
      // 不要求单词边界（如关键词 [x_xxx] 命中 [XxXx]、[MR buttom] 命中 MRbuttom）。
      matches.add(_MatchRange(originalStart, originalEnd));
      start = normalizedEnd;
    }
  }
  return matches;
}

bool hasQuickSearchTitleMatch(String title, List<String> keywords) {
  return _findQuickSearchTitleMatches(title, keywords).isNotEmpty;
}

/// 画廊 tag 是否命中快速搜索里收藏的标签类 tag（匹配 namespace + tag key）。
bool hasQuickSearchTagMatch(
  MangaGallery gallery,
  List<MangaQuickSearchTagMatcher> matchers,
) {
  if (gallery.tags.isEmpty || matchers.isEmpty) return false;
  for (final tag in gallery.tags) {
    final namespace = canonicalMangaTagNamespace(tag.namespace);
    final key = normalizeMangaTagKey(tag.key);
    if (key.isEmpty) continue;
    for (final matcher in matchers) {
      if (matcher.normalizedKey != key) continue;
      if (matcher.namespace.isEmpty || matcher.namespace == namespace) {
        return true;
      }
    }
  }
  return false;
}

/// 命中快速搜索关键词的标题片段：红色、加粗、粗红下划线。
List<TextSpan> buildQuickSearchHighlightedSpans({
  required String title,
  required List<String> keywords,
}) {
  if (title.isEmpty || keywords.isEmpty) return [TextSpan(text: title)];
  final matches = _findQuickSearchTitleMatches(title, keywords);
  if (matches.isEmpty) return [TextSpan(text: title)];
  matches.sort((a, b) {
    final c = a.start.compareTo(b.start);
    return c != 0 ? c : a.end.compareTo(b.end);
  });
  final merged = <_MatchRange>[];
  for (final m in matches) {
    if (merged.isEmpty || m.start > merged.last.end) {
      merged.add(m);
    } else if (m.end > merged.last.end) {
      merged[merged.length - 1] = _MatchRange(merged.last.start, m.end);
    }
  }
  const highlightStyle = TextStyle(
    color: Color(0xFFFF4D5E),
    fontWeight: FontWeight.w900,
    decoration: TextDecoration.underline,
    decorationColor: Color(0xFFFF4D5E),
    decorationStyle: TextDecorationStyle.solid,
    decorationThickness: 2.8,
  );
  final spans = <TextSpan>[];
  var cursor = 0;
  for (final m in merged) {
    if (m.start > cursor)
      spans.add(TextSpan(text: title.substring(cursor, m.start)));
    spans.add(
      TextSpan(text: title.substring(m.start, m.end), style: highlightStyle),
    );
    cursor = m.end;
  }
  if (cursor < title.length) spans.add(TextSpan(text: title.substring(cursor)));
  return spans;
}

/// 卡片被快速搜索高亮/收藏标记的样式辅助。
class MangaCardDecorationFlags {
  const MangaCardDecorationFlags({
    required this.matched,
    required this.matchedTag,
    required this.favorite,
  });
  final bool matched;
  final bool matchedTag;
  final bool favorite;
}

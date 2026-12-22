import 'manga_models.dart';
import 'manga_tag_namespace.dart';

/// 搜索字段。默认（auto）按 EHWiki 规则同时匹配标题与标签。
enum MangaSearchField { auto, title, tag, uploader, gid, favnote, comment }

class MangaSearchTerm {
  const MangaSearchTerm({
    required this.text,
    required this.field,
    this.namespace,
    this.exclude = false,
    this.isOr = false,
    this.exactTag = false,
    this.wildcard = false,
  });

  final String text;
  final MangaSearchField field;
  final String? namespace;
  final bool exclude;
  final bool isOr;
  final bool exactTag;
  final bool wildcard;
}

/// ExHentai / E-Hentai 画廊搜索语句解析与本地匹配。
///
/// 规则对齐 EHWiki（Gallery Searching）：
/// - 空格分隔多个词，逗号忽略；无前缀的普通词同时匹配标题（英文/日文标题）
///   与标签，多个词默认 AND。
/// - `"..."` 精确短语；`_` 连接词；末尾 `*` / `%` 通配。
/// - `-term` 排除；`~term` 与上一组 OR；`term$` 精确标签。
/// - `title:` 只搜标题；`tag:` / `weak:` 只搜标签；`uploader:` / `gid:` /
///   `favnote:` / `comment:` 为对应限定符。
/// - 命名空间：`f:` / `female:`、`l:` / `language:`、`a:` / `artist:`、
///   `g:` / `group:`、`p:` / `parody:` 等以及全部 13 个官方命名空间。
/// - 标签普通匹配从标签或标签内单词开头开始；标题匹配为子串匹配。
class MangaSearchQuery {
  const MangaSearchQuery._(this.includeGroups, this.excludes);

  final List<List<MangaSearchTerm>> includeGroups;
  final List<MangaSearchTerm> excludes;

  static const empty = MangaSearchQuery._(
    <List<MangaSearchTerm>>[],
    <MangaSearchTerm>[],
  );

  bool get isEmpty => includeGroups.isEmpty && excludes.isEmpty;

  static const _qualifierFields = <String, MangaSearchField>{
    'title': MangaSearchField.title,
    'tag': MangaSearchField.tag,
    'weak': MangaSearchField.tag,
    'uploader': MangaSearchField.uploader,
    'gid': MangaSearchField.gid,
    'favnote': MangaSearchField.favnote,
    'comment': MangaSearchField.comment,
  };

  factory MangaSearchQuery.parse(String raw) {
    final tokens = _tokenize(raw);
    if (tokens.isEmpty) return empty;
    final includeGroups = <List<MangaSearchTerm>>[];
    final excludes = <MangaSearchTerm>[];
    for (final token in tokens) {
      final term = _parseToken(token);
      if (term == null) continue;
      if (term.exclude) {
        excludes.add(term);
        continue;
      }
      if (term.isOr && includeGroups.isNotEmpty) {
        includeGroups.last.add(term);
      } else {
        includeGroups.add(<MangaSearchTerm>[term]);
      }
    }
    return MangaSearchQuery._(includeGroups, excludes);
  }

  bool matches(MangaGallery gallery) {
    if (isEmpty) return true;
    for (final term in excludes) {
      if (_matchesTerm(gallery, term)) return false;
    }
    for (final group in includeGroups) {
      var hit = false;
      for (final term in group) {
        if (_matchesTerm(gallery, term)) {
          hit = true;
          break;
        }
      }
      if (!hit) return false;
    }
    return true;
  }

  static bool _matchesTerm(MangaGallery gallery, MangaSearchTerm term) {
    switch (term.field) {
      case MangaSearchField.title:
        return _matchesTitle(gallery.title, term);
      case MangaSearchField.tag:
        return _matchesTag(gallery.tags, term);
      case MangaSearchField.uploader:
        final uploader = gallery.uploader ?? '';
        return uploader.toLowerCase().contains(term.text);
      case MangaSearchField.gid:
        final gid = int.tryParse(term.text);
        return gid != null && gid == gallery.gid;
      case MangaSearchField.favnote:
        final note = gallery.favoriteTagName ?? '';
        return note.toLowerCase().contains(term.text);
      case MangaSearchField.comment:
        // 收藏列表不含评论正文，无法在本地匹配。
        return false;
      case MangaSearchField.auto:
        return _matchesTitle(gallery.title, term) ||
            _matchesTag(gallery.tags, term);
    }
  }

  static bool _matchesTitle(String title, MangaSearchTerm term) {
    final haystack = _normalizeSpaces(title.toLowerCase());
    if (haystack.isEmpty) return false;
    if (term.wildcard) {
      return _wordStartMatch(haystack, term.text);
    }
    return haystack.contains(term.text);
  }

  static bool _matchesTag(List<MangaTag> tags, MangaSearchTerm term) {
    for (final tag in tags) {
      final ns = canonicalMangaTagNamespace(tag.namespace);
      if (term.namespace != null && ns != term.namespace) continue;
      final key = _normalizeSpaces(tag.key.toLowerCase());
      if (key.isEmpty) continue;
      if (term.exactTag) {
        if (key == term.text) return true;
        continue;
      }
      if (_wordStartMatch(key, term.text)) return true;
    }
    return false;
  }

  static String _normalizeSpaces(String value) {
    return value.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// 从字符串开头或任意单词开头匹配：`big` 可命中 `big breasts` 与
  /// `very big breasts`，`berry` 不会命中 `strawberry`。
  static bool _wordStartMatch(String haystack, String needle) {
    if (needle.isEmpty) return false;
    var start = 0;
    while (start <= haystack.length - needle.length) {
      final idx = haystack.indexOf(needle, start);
      if (idx < 0) return false;
      if (idx == 0 || !_wordChar.hasMatch(haystack[idx - 1])) {
        return true;
      }
      start = idx + 1;
    }
    return false;
  }

  static List<String> _tokenize(String input) {
    final normalized = input.replaceAll(',', ' ').replaceAll('，', ' ');
    final tokens = <String>[];
    final buffer = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
        buffer.write(ch);
        continue;
      }
      if (!inQuotes && ch.trim().isEmpty) {
        if (buffer.isNotEmpty) {
          tokens.add(buffer.toString());
          buffer.clear();
        }
        continue;
      }
      buffer.write(ch);
    }
    if (buffer.isNotEmpty) tokens.add(buffer.toString());
    return tokens;
  }

  static MangaSearchTerm? _parseToken(String rawToken) {
    var token = rawToken.trim();
    if (token.isEmpty) return null;
    var exclude = false;
    var isOr = false;
    while (token.isNotEmpty &&
        (token.startsWith('-') || token.startsWith('~'))) {
      if (token.startsWith('-')) {
        exclude = true;
      } else {
        isOr = true;
      }
      token = token.substring(1).trim();
    }
    if (token.isEmpty) return null;

    var field = MangaSearchField.auto;
    String? namespace;
    if (!token.startsWith('"')) {
      final colon = token.indexOf(':');
      if (colon > 0) {
        final prefix = token.substring(0, colon).trim().toLowerCase();
        final rest = token.substring(colon + 1).trim();
        if (rest.isNotEmpty) {
          final qualifier = _qualifierFields[prefix];
          if (qualifier != null) {
            field = qualifier;
            token = rest;
          } else {
            final ns = tryCanonicalMangaTagNamespace(prefix);
            if (ns != null) {
              field = MangaSearchField.tag;
              namespace = ns;
              token = rest;
            }
          }
        }
      }
    }

    if (token.length >= 2 && token.startsWith('"') && token.endsWith('"')) {
      token = token.substring(1, token.length - 1);
    }
    token = _normalizeSpaces(token);
    if (token.isEmpty) return null;

    var exactTag = false;
    var wildcard = false;
    if (token.endsWith(r'$')) {
      exactTag = true;
      token = _normalizeSpaces(token.substring(0, token.length - 1));
    }
    if (token.isNotEmpty && (token.endsWith('*') || token.endsWith('%'))) {
      wildcard = true;
      token = _normalizeSpaces(token.substring(0, token.length - 1));
    }
    if (token.isEmpty) return null;

    if (exactTag && field == MangaSearchField.auto) {
      field = MangaSearchField.tag;
    }
    if (field == MangaSearchField.gid) {
      token = token.replaceAll(RegExp(r'^0+'), '');
      if (token.isEmpty) token = '0';
    }
    return MangaSearchTerm(
      text: token.toLowerCase(),
      field: field,
      namespace: namespace,
      exclude: exclude,
      isOr: isOr,
      exactTag: exactTag,
      wildcard: wildcard,
    );
  }
}

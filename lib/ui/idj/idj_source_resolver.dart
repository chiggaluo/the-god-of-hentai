import 'dart:async';

import 'idj_runtime.dart';
import 'idj_source.dart';

/// 一个启用的片源中匹配到的具体作品条目。
class IdjSourceMatch {
  const IdjSourceMatch({
    required this.source,
    required this.itemId,
    required this.title,
    this.cover = '',
    this.remarks = '',
    this.keyword = '',
  });

  final IdjSource source;
  final String itemId;
  final String title;
  final String cover;
  final String remarks;
  final String keyword;

  String get sourceName => source.name;
}

class IdjPlayStream {
  const IdjPlayStream({
    required this.name,
    required this.url,
    this.format = 'mp4',
    this.headers = const {},
  });

  final String name;
  final String url;
  final String format;
  final Map<String, String> headers;
}

class IdjPlaybackInfo {
  const IdjPlaybackInfo({
    required this.match,
    required this.title,
    required this.cover,
    required this.description,
    required this.episodeId,
    required this.episodeName,
    required this.streams,
  });

  final IdjSourceMatch match;
  final String title;
  final String cover;
  final String description;
  final String episodeId;
  final String episodeName;
  final List<IdjPlayStream> streams;
}

/// 在「当前启用的全部片源」中做聚合识别：
/// JAV 优先按番号搜索（找不到再按标题），欧美按标题相似度匹配；
/// 开启 1 个片源就只搜这 1 个，开启 N 个就并行搜 N 个。
class IdjSourceResolver {
  IdjSourceResolver._();

  static final IdjSourceResolver instance = IdjSourceResolver._();

  static const _probeTtl = Duration(minutes: 5);
  static const _searchTtl = Duration(minutes: 10);
  static const _sourceTimeout = Duration(seconds: 22);

  final Map<String, ({DateTime at, List<IdjSourceMatch> matches})> _probeCache =
      {};
  final Map<String, ({DateTime at, List<Map<String, dynamic>> items})>
  _searchCache = {};

  final Set<String> _titleStopWords = const {
    'the',
    'and',
    'for',
    'with',
    'from',
    'this',
    'that',
    'com',
    'www',
    'http',
    'https',
    'html',
    'mp4',
    'hd',
    'full',
    'official',
    'porn',
    'pornhub',
    'xvideos',
    'spankbang',
    'xhamster',
    'eporner',
    'hqporner',
    'redtube',
    'xnxx',
    'youporn',
    'jable',
    'missav',
    'hanime1',
  };

  String _probeKey(
    String module,
    List<IdjSource> sources,
    String code,
    String title,
  ) {
    final ids = sources.map((e) => e.id).toList()..sort();
    return '$module|${ids.join(',')}|${_normalizeCode(code)}|${_normalizeText(title)}';
  }

  /// 查询内存缓存（用于详情页刚打开时立即显示上次结果）。
  List<IdjSourceMatch>? cachedMatches({
    required String module,
    required List<IdjSource> sources,
    required String code,
    required String title,
  }) {
    final playable = sources.where((s) => s.canPlay).toList(growable: false);
    if (playable.isEmpty) return const [];
    final key = _probeKey(module, playable, code, title);
    final cached = _probeCache[key];
    if (cached == null) return null;
    if (DateTime.now().difference(cached.at) >= _probeTtl) {
      _probeCache.remove(key);
      return null;
    }
    return cached.matches;
  }

  /// 并行探测所有启用的片源；每匹配到一个就通过 [onMatch] 立即回调，
  /// 最后返回按启用顺序排列的全部匹配结果。
  Future<List<IdjSourceMatch>> probe({
    required String module,
    required String code,
    required String title,
    required List<IdjSource> sources,
    bool force = false,
    void Function(IdjSourceMatch match)? onMatch,
  }) async {
    final playable = sources.where((s) => s.canPlay).toList(growable: false);
    if (playable.isEmpty) return const [];
    final cleanCode = code.trim();
    final cleanTitle = title.trim();
    if (cleanCode.isEmpty && cleanTitle.isEmpty) return const [];
    final key = _probeKey(module, playable, cleanCode, cleanTitle);
    if (!force) {
      final cached = _probeCache[key];
      if (cached != null && DateTime.now().difference(cached.at) < _probeTtl) {
        for (final m in cached.matches) {
          onMatch?.call(m);
        }
        return cached.matches;
      }
    }
    final indexed = <int, IdjSourceMatch>{};
    final futures = <Future<void>>[];
    for (var i = 0; i < playable.length; i++) {
      final source = playable[i];
      final index = i;
      futures.add(() async {
        try {
          final match = await _probeOne(
            module: module,
            source: source,
            code: cleanCode,
            title: cleanTitle,
          ).timeout(_sourceTimeout);
          if (match != null) {
            indexed[index] = match;
            onMatch?.call(match);
          }
        } catch (_) {
          // 单个片源失败/超时不影响其他片源。
        }
      }());
    }
    await Future.wait(futures);
    final matches = <IdjSourceMatch>[
      for (var i = 0; i < playable.length; i++)
        if (indexed[i] != null) indexed[i]!,
    ];
    _probeCache[key] = (at: DateTime.now(), matches: matches);
    if (_probeCache.length > 120) {
      _probeCache.remove(_probeCache.keys.first);
    }
    return matches;
  }

  Future<IdjSourceMatch?> _probeOne({
    required String module,
    required IdjSource source,
    required String code,
    required String title,
  }) async {
    final isJav = module == 'jav';
    final triedQueries = <String>{};

    Future<List<Map<String, dynamic>>> search(String query) async {
      final q = query.trim();
      final key = q.toLowerCase();
      if (q.isEmpty || !triedQueries.add(key)) return const [];
      return _search(source, q);
    }

    if (isJav && code.isNotEmpty) {
      final items = await search(code);
      final byCode = _bestByCode(items, code);
      if (byCode != null) return _toMatch(source, byCode, code);
      final byTitle = _bestByTitle(items, title, threshold: 0.55);
      if (byTitle != null) return _toMatch(source, byTitle, code);
      if (title.isNotEmpty) {
        final titleItems = await search(title);
        final titleMatch = _bestByTitle(titleItems, title, threshold: 0.55);
        if (titleMatch != null) return _toMatch(source, titleMatch, title);
      }
      return null;
    }

    if (title.isNotEmpty) {
      final items = await search(title);
      final byTitle = _bestByTitle(
        items,
        title,
        threshold: isJav ? 0.55 : 0.55,
      );
      if (byTitle != null) return _toMatch(source, byTitle, title);
    }
    if (isJav && code.isNotEmpty) {
      final items = await search(code);
      final byCode = _bestByCode(items, code);
      if (byCode != null) return _toMatch(source, byCode, code);
    }
    if (!isJav && title.isNotEmpty) {
      final simplified = _simplifyQuery(title);
      if (simplified.toLowerCase() != title.toLowerCase()) {
        final items = await search(simplified);
        final byTitle = _bestByTitle(items, title, threshold: 0.55);
        if (byTitle != null) return _toMatch(source, byTitle, simplified);
      }
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> _search(
    IdjSource source,
    String keyword,
  ) async {
    final key = '${source.id}|${keyword.trim().toLowerCase()}';
    final cached = _searchCache[key];
    if (cached != null && DateTime.now().difference(cached.at) < _searchTtl) {
      return cached.items;
    }
    final raw = await IdjRuntime.instance.call(
      source,
      'search',
      args: {'keyword': keyword, 'page': 1},
    );
    final items = <Map<String, dynamic>>[];
    if (raw is Map && raw['items'] is List) {
      for (final e in raw['items'] as List) {
        if (e is! Map) continue;
        final m = Map<String, dynamic>.from(e);
        if ((m['id'] ?? '').toString().trim().isEmpty) continue;
        items.add(m);
      }
    }
    _searchCache[key] = (at: DateTime.now(), items: items);
    if (_searchCache.length > 300) {
      _searchCache.remove(_searchCache.keys.first);
    }
    return items;
  }

  IdjSourceMatch _toMatch(
    IdjSource source,
    Map<String, dynamic> item,
    String keyword,
  ) {
    return IdjSourceMatch(
      source: source,
      itemId: (item['id'] ?? '').toString().trim(),
      title: (item['title'] ?? '').toString().trim(),
      cover: (item['cover'] ?? '').toString().trim(),
      remarks: (item['remarks'] ?? item['remark'] ?? '').toString().trim(),
      keyword: keyword,
    );
  }

  Map<String, dynamic>? _bestByCode(
    List<Map<String, dynamic>> items,
    String code,
  ) {
    final target = _normalizeCode(code);
    if (target.length < 3) return null;
    for (final item in items) {
      final title = (item['title'] ?? '').toString();
      final id = (item['id'] ?? '').toString();
      if (_containsCode(title, target) || _containsCode(id, target)) {
        return item;
      }
    }
    return null;
  }

  Map<String, dynamic>? _bestByTitle(
    List<Map<String, dynamic>> items,
    String query, {
    double threshold = 0.55,
  }) {
    final q = query.trim();
    if (q.isEmpty) return null;
    final qCompact = _normalizeText(q);
    final qTokens = _tokens(q);
    if (qTokens.isEmpty) return null;
    Map<String, dynamic>? best;
    var bestScore = 0.0;
    for (final item in items) {
      final title = (item['title'] ?? '').toString().trim();
      if (title.isEmpty) continue;
      final tCompact = _normalizeText(title);
      double score;
      if (qCompact.length >= 10 &&
          tCompact.length >= 10 &&
          (qCompact.contains(tCompact) || tCompact.contains(qCompact))) {
        score = 0.96;
      } else {
        final tTokens = _tokens(title);
        if (tTokens.isEmpty) continue;
        var inter = 0;
        for (final token in qTokens) {
          if (tTokens.contains(token)) inter++;
        }
        score = 2 * inter / (qTokens.length + tTokens.length);
      }
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    return bestScore >= threshold ? best : null;
  }

  bool _containsCode(String raw, String codeNorm) {
    if (codeNorm.isEmpty) return false;
    // 按非字母数字边界切词后做相邻 token 组合比较，兼容 SSIS-001 / SSIS001 / FC2-PPV-123456。
    final tokens = raw
        .toUpperCase()
        .split(RegExp(r'[^A-Z0-9]+'))
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    for (var i = 0; i < tokens.length; i++) {
      var joined = '';
      for (var j = i; j < tokens.length && j < i + 4; j++) {
        joined += tokens[j];
        if (joined == codeNorm) return true;
        if (joined.length >= codeNorm.length) break;
      }
    }
    final text = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (text.isEmpty) return false;
    var from = 0;
    while (true) {
      final idx = text.indexOf(codeNorm, from);
      if (idx < 0) return false;
      final before = idx > 0 ? text[idx - 1] : '';
      final after = idx + codeNorm.length < text.length
          ? text[idx + codeNorm.length]
          : '';
      final beforeOk = before.isEmpty || !_isAsciiLetter(before);
      final afterOk = after.isEmpty || !_isAsciiDigit(after);
      if (beforeOk && afterOk) return true;
      from = idx + 1;
    }
  }

  bool _isAsciiLetter(String ch) {
    final code = ch.codeUnitAt(0);
    return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
  }

  bool _isAsciiDigit(String ch) {
    final code = ch.codeUnitAt(0);
    return code >= 48 && code <= 57;
  }

  String _normalizeCode(String raw) =>
      raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  String _normalizeText(String raw) => raw.toLowerCase().replaceAll(
    RegExp(r'[^a-z0-9\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]'),
    '',
  );

  Set<String> _tokens(String raw) {
    final text = raw.toLowerCase();
    final out = <String>{};
    for (final m in RegExp(r'[a-z0-9]+').allMatches(text)) {
      final word = m.group(0)!;
      if (word.length < 2) continue;
      if (_titleStopWords.contains(word)) continue;
      out.add(word);
    }
    for (final m in RegExp(
      r'[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]+',
    ).allMatches(text)) {
      final run = m.group(0)!;
      if (run.length == 1) {
        out.add(run);
      } else {
        for (var i = 0; i < run.length - 1; i++) {
          out.add(run.substring(i, i + 2));
        }
      }
    }
    return out;
  }

  String _simplifyQuery(String title) {
    final cleaned = title
        .replaceAll(RegExp(r'[\[\]()（）【】|_]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final words = cleaned.split(' ');
    if (words.length <= 10) return cleaned;
    return words.take(10).join(' ');
  }

  /// 通过匹配到的片源解析详情与播放线路。
  Future<IdjPlaybackInfo> resolvePlayback(IdjSourceMatch match) async {
    final source = match.source;
    if (!source.canPlay) {
      throw IdjPluginException('${source.name} 是只读资讯源，不提供播放');
    }
    final itemId = match.itemId;
    var title = match.title;
    var cover = match.cover;
    var desc = '';
    var episodeId = itemId;
    var episodeName = match.title;
    try {
      final rawDetail = await IdjRuntime.instance.call(
        source,
        'detail',
        args: {'id': itemId},
      );
      if (rawDetail is Map) {
        final detail = Map<String, dynamic>.from(rawDetail);
        final t = (detail['title'] ?? '').toString().trim();
        if (t.isNotEmpty) {
          title = t;
          episodeName = t;
        }
        final c = (detail['cover'] ?? '').toString().trim();
        if (c.isNotEmpty) cover = c;
        final d = (detail['desc'] ?? detail['description'] ?? '')
            .toString()
            .trim();
        if (d.isNotEmpty) desc = d;
        final lines = detail['lines'];
        var found = false;
        if (lines is List) {
          for (final line in lines) {
            if (line is! Map) continue;
            final episodes = line['episodes'];
            if (episodes is! List) continue;
            for (final ep in episodes) {
              if (ep is! Map) continue;
              final id = (ep['id'] ?? '').toString().trim();
              if (id.isEmpty) continue;
              episodeId = id;
              final name = (ep['name'] ?? '').toString().trim();
              if (name.isNotEmpty) episodeName = name;
              found = true;
              break;
            }
            if (found) break;
          }
        }
      }
    } catch (_) {
      // 详情失败时仍尝试用列表条目 id 直接播放。
    }
    final rawPlay = await IdjRuntime.instance.call(
      source,
      'play',
      args: {'id': itemId, 'episodeId': episodeId},
    );
    final streams = <IdjPlayStream>[];
    if (rawPlay is Map && rawPlay['streams'] is List) {
      for (final rawStream in rawPlay['streams'] as List) {
        if (rawStream is! Map) continue;
        final url = (rawStream['url'] ?? '').toString().trim();
        if (url.isEmpty) continue;
        final headers = <String, String>{};
        final rawHeaders = rawStream['headers'];
        if (rawHeaders is Map) {
          rawHeaders.forEach((k, v) {
            if (v != null && v.toString().isNotEmpty) {
              headers[k.toString()] = v.toString();
            }
          });
        }
        streams.add(
          IdjPlayStream(
            name: (rawStream['name'] ?? '线路').toString(),
            url: url,
            format: (rawStream['format'] ?? 'mp4').toString(),
            headers: headers,
          ),
        );
      }
    }
    if (streams.isEmpty) {
      throw IdjPluginException('${source.name} 没有返回可播放地址');
    }
    return IdjPlaybackInfo(
      match: match,
      title: title.trim().isEmpty ? episodeName : title,
      cover: cover,
      description: desc,
      episodeId: episodeId,
      episodeName: episodeName,
      streams: streams,
    );
  }
}

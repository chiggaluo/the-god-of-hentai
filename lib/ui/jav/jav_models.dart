/// 第五板块「JAV」的统一数据模型。
///
/// JavDB / JavLib / MissAV 三个来源在界面层共用同一张卡片、详情页与播放链路，
/// 通过 [source] 区分来源与持久化键。
class JavWork {
  const JavWork({
    required this.id,
    required this.source,
    required this.code,
    required this.title,
    this.cover = '',
    this.pageUrl = '',
    this.date = '',
    this.duration = '',
    this.score = '',
    this.ratingCount = '',
    this.maker = '',
    this.series = '',
    this.director = '',
    this.description = '',
    this.tags = const [],
    this.actresses = const [],
    this.stills = const [],
    this.trailerUrl = '',
    this.magnets = const [],
    this.reviews = const [],
    this.wantCount = '',
    this.watchedCount = '',
    this.wantWatched = false,
    this.csrfToken = '',
  });

  /// 全局唯一键，例如 `javdb:GZ63KD` / `javlib:jav...` / `missav:SSIS-001`。
  final String id;

  /// `javdb` / `javlib` / `missav`
  final String source;
  final String code;
  final String title;
  final String cover;
  final String pageUrl;
  final String date;
  final String duration;
  final String score;
  final String ratingCount;
  final String maker;
  final String series;
  final String director;
  final String description;
  final List<String> tags;
  final List<String> actresses;
  final List<String> stills;
  final String trailerUrl;
  final List<JavMagnet> magnets;
  final List<JavReview> reviews;
  final String wantCount;
  final String watchedCount;
  final bool wantWatched;
  final String csrfToken;

  String get normalizedCode => normalizeJavCode(code);

  /// 是否有磁力链接：详情页解析到的 magnets，或 JavDB 列表卡片上的
  /// 「含磁鏈 / 含磁链」绿色标签都算。
  bool get hasMagnet =>
      magnets.isNotEmpty ||
      tags.any((t) {
        final text = t.trim().toLowerCase();
        return text.contains('磁链') ||
            text.contains('磁鏈') ||
            text.contains('磁力') ||
            text.contains('magnet');
      });

  String get displayCode {
    final c = code.trim();
    if (c.isNotEmpty) return c;
    final fromTitle = RegExp(
      r'([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)',
    ).firstMatch(title)?.group(1);
    return (fromTitle ?? '').toUpperCase();
  }

  /// 番号前缀（横杠之前的部分 + 横杠），例如 `SSIS-001` → `SSIS-`。
  String get codePrefix {
    final c = displayCode.trim();
    final idx = c.indexOf('-');
    if (idx <= 0) return c;
    return c.substring(0, idx + 1);
  }

  /// JavDB 视频 ID（`javdb:GZ63KD` → `GZ63KD`）。
  String get javdbVideoId {
    if (source == 'javdb' && id.startsWith('javdb:')) {
      return id.substring('javdb:'.length);
    }
    final m = RegExp(r'/v/([^/?#]+)').firstMatch(pageUrl);
    return m?.group(1) ?? '';
  }

  JavWork copyWith({
    String? id,
    String? source,
    String? code,
    String? title,
    String? cover,
    String? pageUrl,
    String? date,
    String? duration,
    String? score,
    String? ratingCount,
    String? maker,
    String? series,
    String? director,
    String? description,
    List<String>? tags,
    List<String>? actresses,
    List<String>? stills,
    String? trailerUrl,
    List<JavMagnet>? magnets,
    List<JavReview>? reviews,
    String? wantCount,
    String? watchedCount,
    bool? wantWatched,
    String? csrfToken,
  }) {
    return JavWork(
      id: id ?? this.id,
      source: source ?? this.source,
      code: code ?? this.code,
      title: title ?? this.title,
      cover: cover ?? this.cover,
      pageUrl: pageUrl ?? this.pageUrl,
      date: date ?? this.date,
      duration: duration ?? this.duration,
      score: score ?? this.score,
      ratingCount: ratingCount ?? this.ratingCount,
      maker: maker ?? this.maker,
      series: series ?? this.series,
      director: director ?? this.director,
      description: description ?? this.description,
      tags: tags ?? this.tags,
      actresses: actresses ?? this.actresses,
      stills: stills ?? this.stills,
      trailerUrl: trailerUrl ?? this.trailerUrl,
      magnets: magnets ?? this.magnets,
      reviews: reviews ?? this.reviews,
      wantCount: wantCount ?? this.wantCount,
      watchedCount: watchedCount ?? this.watchedCount,
      wantWatched: wantWatched ?? this.wantWatched,
      csrfToken: csrfToken ?? this.csrfToken,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'source': source,
    'code': code,
    'title': title,
    'cover': cover,
    'pageUrl': pageUrl,
    'date': date,
    'duration': duration,
    'score': score,
    'ratingCount': ratingCount,
    'maker': maker,
    'series': series,
    'director': director,
    'description': description,
    'tags': tags,
    'actresses': actresses,
    'stills': stills,
    'trailerUrl': trailerUrl,
    'magnets': magnets.map((e) => e.toJson()).toList(growable: false),
    'reviews': reviews.map((e) => e.toJson()).toList(growable: false),
    'wantCount': wantCount,
    'watchedCount': watchedCount,
    'wantWatched': wantWatched,
    // csrfToken 属于会话数据，不落盘。
  };

  factory JavWork.fromJson(Map<String, dynamic> json) {
    List<String> readList(dynamic value) {
      if (value is List) {
        return value
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
      return const [];
    }

    List<JavMagnet> readMagnets(dynamic value) {
      if (value is List) {
        return value
            .whereType<Map>()
            .map((e) => JavMagnet.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.url.isNotEmpty)
            .toList(growable: false);
      }
      return const [];
    }

    List<JavReview> readReviews(dynamic value) {
      if (value is List) {
        return value
            .whereType<Map>()
            .map((e) => JavReview.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.content.isNotEmpty || e.author.isNotEmpty)
            .toList(growable: false);
      }
      return const [];
    }

    return JavWork(
      id: (json['id'] ?? '').toString(),
      source: (json['source'] ?? '').toString(),
      code: (json['code'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      cover: (json['cover'] ?? '').toString(),
      pageUrl: (json['pageUrl'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      duration: (json['duration'] ?? '').toString(),
      score: (json['score'] ?? '').toString(),
      ratingCount: (json['ratingCount'] ?? '').toString(),
      maker: (json['maker'] ?? '').toString(),
      series: (json['series'] ?? '').toString(),
      director: (json['director'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      tags: readList(json['tags']),
      actresses: readList(json['actresses']),
      stills: readList(json['stills']),
      trailerUrl: (json['trailerUrl'] ?? '').toString(),
      magnets: readMagnets(json['magnets']),
      reviews: readReviews(json['reviews']),
      wantCount: (json['wantCount'] ?? '').toString(),
      watchedCount: (json['watchedCount'] ?? '').toString(),
      wantWatched: json['wantWatched'] == true,
    );
  }

  static const empty = JavWork(
    id: '',
    source: '',
    code: '',
    title: '',
  );
}

class JavMagnet {
  const JavMagnet({
    required this.name,
    required this.url,
    this.size = '',
    this.date = '',
  });

  final String name;
  final String url;
  final String size;
  final String date;

  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    'size': size,
    'date': date,
  };

  factory JavMagnet.fromJson(Map<String, dynamic> json) => JavMagnet(
    name: (json['name'] ?? '').toString(),
    url: (json['url'] ?? '').toString(),
    size: (json['size'] ?? '').toString(),
    date: (json['date'] ?? '').toString(),
  );
}

class JavReview {
  const JavReview({
    required this.author,
    required this.content,
    this.score = '',
    this.date = '',
  });

  final String author;
  final String content;
  final String score;
  final String date;

  Map<String, dynamic> toJson() => {
    'author': author,
    'content': content,
    'score': score,
    'date': date,
  };

  factory JavReview.fromJson(Map<String, dynamic> json) => JavReview(
    author: (json['author'] ?? '').toString(),
    content: (json['content'] ?? '').toString(),
    score: (json['score'] ?? '').toString(),
    date: (json['date'] ?? '').toString(),
  );
}

/// 用户自定义聚合 / 浏览站源。输入网址后在本地转成 JSON 源文件保存。
class JavCustomSource {
  const JavCustomSource({
    required this.id,
    required this.name,
    required this.url,
    this.searchTemplate = '',
  });

  final String id;
  final String name;
  final String url;

  /// 可选搜索模板，使用 `{query}` 占位，例如 `https://example.com/search/{query}`。
  final String searchTemplate;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'searchTemplate': searchTemplate,
  };

  factory JavCustomSource.fromJson(Map<String, dynamic> json) => JavCustomSource(
    id: (json['id'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    url: (json['url'] ?? '').toString(),
    searchTemplate: (json['searchTemplate'] ?? '').toString(),
  );
}

class JavListItem {
  const JavListItem({
    required this.title,
    required this.url,
    this.count = '',
  });

  final String title;
  final String url;
  final String count;

  Map<String, dynamic> toJson() => {
    'title': title,
    'url': url,
    'count': count,
  };

  factory JavListItem.fromJson(Map<String, dynamic> json) => JavListItem(
    title: (json['title'] ?? '').toString(),
    url: (json['url'] ?? '').toString(),
    count: (json['count'] ?? '').toString(),
  );

  /// JavDB 清单 ID（兼容 ?id=xxx、/users/list_detail?id=xxx、/users/lists/{id} 与 /list/{id}）。
  String get id {
    final raw = url.replaceAll('&amp;', '&');
    final uri = Uri.tryParse(raw);
    final queryId = uri?.queryParameters['id']?.trim() ?? '';
    final path = uri?.path ?? '';
    final looksLikeListQuery = raw.contains('list_detail') ||
        raw.startsWith('?') ||
        (path.isEmpty && queryId.isNotEmpty) ||
        RegExp(r'^/?users/lists/?$').hasMatch(path) ||
        RegExp(r'^/?lists/?$').hasMatch(path);
    if (looksLikeListQuery && queryId.isNotEmpty) return queryId;
    if (raw.contains('list_detail')) {
      final m = RegExp(r'[?&]id=([^&#]+)').firstMatch(raw)?.group(1) ?? '';
      if (m.isNotEmpty) return Uri.decodeComponent(m);
    }
    final m1 = RegExp(r'/(?:users/)?lists/([^/?#]+)').firstMatch(path.isEmpty ? raw : path);
    if (m1 != null) return m1.group(1)!;
    final m2 = RegExp(r'/list/([^/?#]+)').firstMatch(path.isEmpty ? raw : path);
    return m2?.group(1) ?? '';
  }
}

class JavListCollection extends JavListItem {
  const JavListCollection({
    required super.title,
    required super.url,
    super.count,
  });
}

class JavPlaylistInfo {
  const JavPlaylistInfo({
    required this.playlistUrl,
    this.sourceMap = const {},
    this.referer = '',
    this.title = '',
  });

  /// Master playlist（通常包含多档清晰度）。
  final String playlistUrl;

  /// 页面打包脚本里给出的清晰度分支地址（例如 source1280）。
  final Map<String, String> sourceMap;
  final String referer;
  final String title;
}

class JavStreamVariant {
  const JavStreamVariant({
    required this.url,
    required this.height,
    required this.label,
  });

  final String url;
  final int height;
  final String label;
}

class JavStreamSelection {
  const JavStreamSelection({
    required this.url,
    required this.label,
    this.playlistUrl = '',
    this.variants = const [],
    this.referer = '',
  });

  final String url;
  final String label;
  final String playlistUrl;
  final List<JavStreamVariant> variants;
  final String referer;
}

class JavDetailData {
  const JavDetailData({
    required this.work,
    this.playlist,
  });

  final JavWork work;
  final JavPlaylistInfo? playlist;
}

class JavPageResult {
  const JavPageResult({
    required this.works,
    this.nextPageUrl = '',
    this.sourceUrl = '',
  });

  final List<JavWork> works;
  final String nextPageUrl;
  final String sourceUrl;
}

String normalizeJavCode(String raw) {
  var value = raw.trim().toUpperCase();
  value = value.replaceAll('　', ' ');
  // 去掉常见前缀和尾注，保留番号本体。
  final match = RegExp(
    r'([A-Z0-9]+(?:-[A-Z0-9]+)+)',
  ).firstMatch(value);
  if (match != null) return match.group(1)!;
  return value.replaceAll(RegExp(r'\s+'), '');
}
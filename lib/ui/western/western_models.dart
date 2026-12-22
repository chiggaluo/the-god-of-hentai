/// 第六板块「欧美」的统一数据模型。
///
/// Pornhub 推荐/订阅、DickDrainers 导览、以及自定义聚合站（XVideos /
/// SpankBang / AllPornStream 等）共用同一套卡片、详情页与播放器入口。
class WesternWork {
  const WesternWork({
    required this.id,
    required this.source,
    required this.site,
    required this.siteName,
    required this.title,
    this.cover = '',
    this.previewImages = const [],
    this.pageUrl = '',
    this.duration = '',
    this.date = '',
    this.description = '',
    this.maker = '',
    this.score = '',
    this.tags = const [],
    this.actresses = const [],
    this.previewOnly = false,
  });

  /// 全局唯一键，例如 `pornhub:6a21bdeb05d8b` / `xvideos:olhahim9f43`。
  final String id;

  /// `pornhub` / `dickdrainers` / `aggregator`
  final String source;

  /// 子站点标识：`pornhub` / `dickdrainers` / `xvideos` / `spankbang` /
  /// `allpornstream` / 自定义 host。
  final String site;
  final String siteName;
  final String title;
  final String cover;

  /// 导览/列表页抓取到的全部预览图（包含主封面）；用于竖版卡片的副预览图展示。
  final List<String> previewImages;
  final String pageUrl;
  final String duration;
  final String date;
  final String description;
  final String maker;
  final String score;
  final List<String> tags;
  final List<String> actresses;
  final bool previewOnly;

  WesternWork copyWith({
    String? id,
    String? source,
    String? site,
    String? siteName,
    String? title,
    String? cover,
    List<String>? previewImages,
    String? pageUrl,
    String? duration,
    String? date,
    String? description,
    String? maker,
    String? score,
    List<String>? tags,
    List<String>? actresses,
    bool? previewOnly,
  }) {
    return WesternWork(
      id: id ?? this.id,
      source: source ?? this.source,
      site: site ?? this.site,
      siteName: siteName ?? this.siteName,
      title: title ?? this.title,
      cover: cover ?? this.cover,
      previewImages: previewImages ?? this.previewImages,
      pageUrl: pageUrl ?? this.pageUrl,
      duration: duration ?? this.duration,
      date: date ?? this.date,
      description: description ?? this.description,
      maker: maker ?? this.maker,
      score: score ?? this.score,
      tags: tags ?? this.tags,
      actresses: actresses ?? this.actresses,
      previewOnly: previewOnly ?? this.previewOnly,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'source': source,
    'site': site,
    'siteName': siteName,
    'title': title,
    'cover': cover,
    'previewImages': previewImages,
    'pageUrl': pageUrl,
    'duration': duration,
    'date': date,
    'description': description,
    'maker': maker,
    'score': score,
    'tags': tags,
    'actresses': actresses,
    'previewOnly': previewOnly,
  };

  factory WesternWork.fromJson(Map<String, dynamic> json) {
    List<String> readList(dynamic value) {
      if (value is List) {
        return value
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
      return const [];
    }

    return WesternWork(
      id: (json['id'] ?? '').toString(),
      source: (json['source'] ?? '').toString(),
      site: (json['site'] ?? '').toString(),
      siteName: (json['siteName'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      cover: (json['cover'] ?? '').toString(),
      previewImages: readList(
        json['previewImages'] ?? json['images'] ?? json['previews'],
      ),
      pageUrl: (json['pageUrl'] ?? '').toString(),
      duration: (json['duration'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      maker: (json['maker'] ?? '').toString(),
      score: (json['score'] ?? '').toString(),
      tags: readList(json['tags']),
      actresses: readList(json['actresses']),
      previewOnly: json['previewOnly'] == true,
    );
  }
}

class WesternPageResult {
  const WesternPageResult({
    required this.works,
    this.nextPageUrl = '',
    this.sourceUrl = '',
  });

  final List<WesternWork> works;
  final String nextPageUrl;
  final String sourceUrl;
}

class WesternStreamVariant {
  const WesternStreamVariant({
    required this.url,
    required this.label,
    required this.height,
    this.format = 'mp4',
  });

  final String url;
  final String label;

  /// 用于清晰度排序；未知时给 0，HLS 自适应给 1080。
  final int height;

  /// `hls` / `mp4`
  final String format;
}

class WesternMediaInfo {
  const WesternMediaInfo({
    required this.variants,
    this.referer = '',
    this.headers = const {},
  });

  final List<WesternStreamVariant> variants;
  final String referer;
  final Map<String, String> headers;
}

class WesternStreamSelection {
  const WesternStreamSelection({required this.variant, required this.headers});

  final WesternStreamVariant variant;
  final Map<String, String> headers;
}

class WesternDetailData {
  const WesternDetailData({required this.work, this.media});

  final WesternWork work;
  final WesternMediaInfo? media;
}

class WesternAggregator {
  const WesternAggregator({
    required this.id,
    required this.name,
    required this.url,
    this.enabled = true,
    this.builtin = false,
  });

  final String id;
  final String name;
  final String url;
  final bool enabled;
  final bool builtin;

  WesternAggregator copyWith({
    String? id,
    String? name,
    String? url,
    bool? enabled,
    bool? builtin,
  }) {
    return WesternAggregator(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      enabled: enabled ?? this.enabled,
      builtin: builtin ?? this.builtin,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'enabled': enabled,
    'builtin': builtin,
  };

  factory WesternAggregator.fromJson(Map<String, dynamic> json) {
    return WesternAggregator(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      url: (json['url'] ?? '').toString(),
      enabled: json['enabled'] != false,
      builtin: json['builtin'] == true,
    );
  }
}

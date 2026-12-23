import 'dart:convert';

String normalizeExhentaiUrl(String raw) {
  final url = raw.trim();
  if (url.isEmpty) return url;
  return url.replaceFirst(
    RegExp(r'^https?://(?:www\.)?e-hentai\.org', caseSensitive: false),
    'https://exhentai.org',
  );
}

/// JHenTai 的 EHCookieManager 会固定附带 nw=1 和 datatags=1。
/// 这两个 Cookie 不落库，只在每次请求时补到请求头里。
String cookieHeaderWithDefaults(String raw) {
  final base = raw.trim();
  final lower = base.toLowerCase();
  bool has(String name) {
    if (lower.isEmpty) return false;
    return lower.split(';').any((p) {
      final s = p.trim();
      final eq = s.indexOf('=');
      return eq > 0 && s.substring(0, eq).trim() == name;
    });
  }

  final parts = <String>[
    if (base.isNotEmpty) base,
    if (!has('nw')) 'nw=1',
    if (!has('datatags')) 'datatags=1',
  ];
  return parts.join('; ');
}

class MangaTag {
  const MangaTag({required this.namespace, required this.key});

  final String namespace;
  final String key;

  factory MangaTag.fromPair(String raw) {
    final idx = raw.indexOf(':');
    if (idx <= 0) return MangaTag(namespace: 'temp', key: raw);
    return MangaTag(
      namespace: raw.substring(0, idx),
      key: raw.substring(idx + 1),
    );
  }

  String get display => namespace == 'temp' ? key : '$namespace:$key';
}

class MangaGallery {
  const MangaGallery({
    required this.gid,
    required this.token,
    required this.title,
    this.category = '',
    this.coverUrl = '',
    this.coverWidth,
    this.coverHeight,
    this.pageCount,
    this.rating = 0,
    this.favoriteTagIndex,
    this.favoriteTagName,
    this.uploader,
    this.publishTime = '',
    this.isExpunged = false,
    this.tags = const [],
    this.galleryUrl = '',
  });

  final int gid;
  final String token;
  final String title;
  final String category;
  final String coverUrl;

  /// 封面在列表页样式中的原始显示宽高（对齐 JHenTai 的 GalleryImage.width/height）。
  /// 瀑布流卡片在图片下载前用它们先算出固定占位尺寸，避免封面加载完成后
  /// 撑高卡片导致整个 Masonry 列表重排闪烁。
  final double? coverWidth;
  final double? coverHeight;
  final int? pageCount;
  final double rating;
  final int? favoriteTagIndex;
  final String? favoriteTagName;
  final String? uploader;
  final String publishTime;
  final bool isExpunged;
  final List<MangaTag> tags;
  final String galleryUrl;

  bool get isFavorite => favoriteTagIndex != null || favoriteTagName != null;

  String get url {
    final raw = galleryUrl.isNotEmpty
        ? galleryUrl
        : 'https://exhentai.org/g/$gid/$token/';
    return normalizeExhentaiUrl(raw);
  }

  String get language {
    for (final t in tags) {
      if (t.namespace == 'language' && t.key != 'translated') return t.key;
    }
    return '';
  }

  /// 兼容 JHenTai `gallery_history_v2.jsonBody` 的轻量 JSON 结构。
  factory MangaGallery.fromJhenTaiHistory(
    Map<String, dynamic> map, {
    int? fallbackGid,
  }) {
    final url = (map['galleryUrl'] ?? '').toString();
    final match = RegExp(r'/g/(\d+)/([0-9A-Za-z]+)').firstMatch(url);
    final gid = int.tryParse(match?.group(1) ?? '') ?? fallbackGid ?? 0;
    final token = match?.group(2) ?? (map['token'] ?? '').toString();
    final rawCover = map['coverUrl'] ?? map['cover'] ?? '';
    String coverUrl = rawCover.toString();
    double? coverWidth;
    double? coverHeight;
    if (rawCover is Map) {
      coverUrl = (rawCover['url'] ?? '').toString();
      coverWidth = (rawCover['width'] as num?)?.toDouble();
      coverHeight = (rawCover['height'] as num?)?.toDouble();
    }
    coverWidth ??= (map['coverWidth'] as num?)?.toDouble();
    coverHeight ??= (map['coverHeight'] as num?)?.toDouble();
    final rawTags = map['tags'];
    final tags = <MangaTag>[];
    if (rawTags is List) {
      for (final t in rawTags) {
        if (t is String) {
          tags.add(MangaTag.fromPair(t));
        } else if (t is Map) {
          final ns = (t['tagData']?['namespace'] ?? 'temp').toString();
          final key = (t['tagData']?['key'] ?? '').toString();
          if (key.isNotEmpty) tags.add(MangaTag(namespace: ns, key: key));
        }
      }
    } else if (rawTags is Map) {
      rawTags.forEach((ns, list) {
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              final key = (item['tagData']?['key'] ?? item['key'] ?? '')
                  .toString();
              if (key.isNotEmpty) {
                tags.add(MangaTag(namespace: ns.toString(), key: key));
              }
            }
          }
        }
      });
    }
    return MangaGallery(
      gid: gid,
      token: token,
      title: (map['title'] ?? '').toString(),
      category: (map['category'] ?? '').toString(),
      coverUrl: coverUrl,
      coverWidth: coverWidth,
      coverHeight: coverHeight,
      pageCount: (map['pageCount'] as num?)?.toInt(),
      rating: (map['rating'] as num?)?.toDouble() ?? 0,
      favoriteTagIndex: (map['favoriteTagIndex'] as num?)?.toInt(),
      favoriteTagName: map['favoriteTagName']?.toString(),
      uploader: map['uploader']?.toString(),
      publishTime: (map['publishTime'] ?? '').toString(),
      isExpunged: map['isExpunged'] == true,
      tags: tags,
      galleryUrl: url,
    );
  }

  Map<String, dynamic> toJhenTaiHistoryJson() {
    return {
      'galleryUrl': url,
      'title': title,
      'category': category,
      'coverUrl': coverUrl,
      'coverWidth': coverWidth,
      'coverHeight': coverHeight,
      'pageCount': pageCount,
      'rating': rating,
      'language': language.isEmpty ? null : language,
      'uploader': uploader,
      'publishTime': publishTime,
      'isExpunged': isExpunged,
      'tags': tags.map((t) => t.display).toList(),
    };
  }

  MangaGallery copyWithFavorite({int? categoryIndex, String? categoryName}) {
    return MangaGallery(
      gid: gid,
      token: token,
      title: title,
      category: category,
      coverUrl: coverUrl,
      coverWidth: coverWidth,
      coverHeight: coverHeight,
      pageCount: pageCount,
      rating: rating,
      favoriteTagIndex: categoryIndex,
      favoriteTagName: categoryName,
      uploader: uploader,
      publishTime: publishTime,
      isExpunged: isExpunged,
      tags: tags,
      galleryUrl: galleryUrl,
    );
  }

  MangaGallery copyWith({
    String? title,
    String? category,
    String? coverUrl,
    double? coverWidth,
    double? coverHeight,
    int? pageCount,
    double? rating,
    int? favoriteTagIndex,
    String? favoriteTagName,
    String? uploader,
    String? publishTime,
    List<MangaTag>? tags,
  }) {
    return MangaGallery(
      gid: gid,
      token: token,
      title: title ?? this.title,
      category: category ?? this.category,
      coverUrl: coverUrl ?? this.coverUrl,
      coverWidth: coverWidth ?? this.coverWidth,
      coverHeight: coverHeight ?? this.coverHeight,
      pageCount: pageCount ?? this.pageCount,
      rating: rating ?? this.rating,
      favoriteTagIndex: favoriteTagIndex ?? this.favoriteTagIndex,
      favoriteTagName: favoriteTagName ?? this.favoriteTagName,
      uploader: uploader ?? this.uploader,
      publishTime: publishTime ?? this.publishTime,
      isExpunged: isExpunged,
      tags: tags ?? this.tags,
      galleryUrl: galleryUrl,
    );
  }

  String get favoriteLabel =>
      favoriteTagName ??
      (favoriteTagIndex != null ? '收藏夹 ${favoriteTagIndex! + 1}' : '');
}

class MangaPageResult {
  const MangaPageResult({
    required this.galleries,
    this.nextGid,
    this.prevGid,
    this.totalText,
    this.empty = false,
  });

  final List<MangaGallery> galleries;
  final String? nextGid;
  final String? prevGid;
  final String? totalText;
  final bool empty;
}

class MangaThumb {
  const MangaThumb({
    required this.href,
    required this.thumbUrl,
    required this.index,
    this.thumbWidth = 0,
    this.thumbHeight = 0,
    this.offsetX = 0,
    this.offsetY = 0,
  });

  final String href;
  final String thumbUrl;
  final int index;

  /// E-Hentai 新缩略图把多张缩略图拼成一张雪碧图（sprite），
  /// 这里记录单格尺寸和在雪碧图中的像素偏移；旧版单图时宽高为 0。
  final double thumbWidth;
  final double thumbHeight;
  final double offsetX;
  final double offsetY;

  bool get isSprite => thumbWidth > 0 && thumbHeight > 0;

  /// 原图缩略格的长宽比（来自 E-Hentai 详情页里缩略图 CSS 的宽高）。
  /// 非雪碧图的旧式缩略图为 0，界面需按图片自身固有比例展示。
  double get aspectRatio =>
      thumbWidth > 0 && thumbHeight > 0 ? thumbWidth / thumbHeight : 0;

  /// 裁切时高度减 1px，避免把雪碧图下一行的边缘像素带进来。
  double get cropHeight => thumbHeight > 1 ? thumbHeight - 1 : thumbHeight;
}

class MangaDetail {
  const MangaDetail({
    required this.gallery,
    this.japaneseTitle,
    this.thumbnails = const [],
    this.thumbsPageCount = 1,
    this.favoriteTagIndex,
    this.favoriteTagName,
    this.realRating,
    this.favoriteCount = 0,
    this.size = '',
    this.ratingCount = 0,
    this.hasRated = false,
    this.apiKey = '',
    this.comments = const [],
  });

  final MangaGallery gallery;
  final String? japaneseTitle;
  final List<MangaThumb> thumbnails;
  final int thumbsPageCount;
  final int? favoriteTagIndex;
  final String? favoriteTagName;

  /// 全站平均评分（`#rating_label` 的 Average）。当前用户自己的评分在
  /// `gallery.rating` 中，未评分时是页面默认的 0.5。
  final double? realRating;
  final int favoriteCount;
  final String size;

  /// 评分人数（`#rating_count`）。
  final int ratingCount;

  /// 当前用户是否已经给这部作品评过分（`#rating_image` 是否带 irr 类）。
  final bool hasRated;

  /// 详情页脚本里的 API key，用于向 E-Hentai API 提交评分。
  final String apiKey;

  /// 详情页默认加载的全部评论（`hc=1`）。
  final List<MangaComment> comments;

  MangaDetail copyWithRating({
    required double userRating,
    required double? averageRating,
    required int ratingCount,
    bool hasRated = true,
  }) {
    return MangaDetail(
      gallery: gallery.copyWith(rating: userRating),
      japaneseTitle: japaneseTitle,
      thumbnails: thumbnails,
      thumbsPageCount: thumbsPageCount,
      favoriteTagIndex: favoriteTagIndex,
      favoriteTagName: favoriteTagName,
      realRating: averageRating ?? realRating,
      favoriteCount: favoriteCount,
      size: size,
      ratingCount: ratingCount,
      hasRated: hasRated,
      apiKey: apiKey,
      comments: comments,
    );
  }

  /// 收藏/移出收藏夹成功后立即更新本地详情，不依赖重新抓取整页详情。
  MangaDetail copyWithFavorite({int? categoryIndex, String? categoryName}) {
    final wasFavorite =
        favoriteTagIndex != null ||
        favoriteTagName != null ||
        gallery.isFavorite;
    final nowFavorite = categoryIndex != null || categoryName != null;
    final nextCount = !wasFavorite && nowFavorite
        ? favoriteCount + 1
        : wasFavorite && !nowFavorite && favoriteCount > 0
        ? favoriteCount - 1
        : favoriteCount;
    return MangaDetail(
      gallery: gallery.copyWithFavorite(
        categoryIndex: categoryIndex,
        categoryName: categoryName,
      ),
      japaneseTitle: japaneseTitle,
      thumbnails: thumbnails,
      thumbsPageCount: thumbsPageCount,
      favoriteTagIndex: categoryIndex,
      favoriteTagName: categoryName,
      realRating: realRating,
      favoriteCount: nextCount,
      size: size,
      ratingCount: ratingCount,
      hasRated: hasRated,
      apiKey: apiKey,
      comments: comments,
    );
  }
}

class MangaComment {
  const MangaComment({
    required this.id,
    required this.author,
    required this.timeText,
    required this.content,
    this.score,
    this.isUploader = false,
  });

  final String id;
  final String author;
  final String timeText;
  final String content;

  /// 评分数字文本（例如 `10`），没有打分时为 null。
  final String? score;
  final bool isUploader;
}

class MangaImageInfo {
  const MangaImageInfo({required this.url, this.width = 0, this.height = 0});

  final String url;
  final double width;
  final double height;
}

class MangaHistoryEntry {
  const MangaHistoryEntry({required this.gallery, required this.lastReadTime});

  final MangaGallery gallery;
  final DateTime lastReadTime;
}

class MangaFavoriteCategory {
  const MangaFavoriteCategory({
    required this.index,
    required this.name,
    required this.count,
  });

  final int index;
  final String name;
  final int count;
}

class MangaRandomPool {
  const MangaRandomPool({required this.name, required this.galleries});

  final String name;
  final List<String> galleries;
}

class MangaSettingsSnapshot {
  MangaSettingsSnapshot({
    required this.cookiesHeader,
    required this.isLoggedIn,
    required this.userName,
    required this.memberId,
    required this.site,
    required this.redirect2Eh,
    required this.configs,
    required this.favoriteCategories,
    required this.randomPools,
    required this.currentPoolIndex,
    required this.shuffleWithoutRepetition,
    this.splitByFile = true,
    this.autoAddFavorite = true,
    this.searchHistoryList = const [],
    this.builtInBlockedUsers = const [],
    this.blockRules = const [],
    required this.dbPath,
    required this.dbAvailable,
    this.migratedFromLegacy = false,
  });

  final String cookiesHeader;
  final bool isLoggedIn;
  final String userName;
  final String memberId;
  final String site;
  final bool redirect2Eh;
  final Map<String, Map<String, dynamic>> configs;
  final List<MangaFavoriteCategory> favoriteCategories;
  final List<MangaRandomPool> randomPools;
  final int currentPoolIndex;
  final bool shuffleWithoutRepetition;
  final bool splitByFile;
  final bool autoAddFavorite;
  final List<String> searchHistoryList;
  final List<Map<String, dynamic>> builtInBlockedUsers;
  final List<Map<String, dynamic>> blockRules;
  final String dbPath;
  final bool dbAvailable;
  final bool migratedFromLegacy;

  Map<String, dynamic> config(String key) => configs[key] ?? const {};

  bool boolOf(String key, String field, {bool fallback = false}) {
    final v = config(key)[field];
    return v is bool ? v : fallback;
  }

  int intOf(String key, String field, {int fallback = 0}) {
    final v = config(key)[field];
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}') ?? fallback;
  }

  double doubleOf(String key, String field, {double fallback = 0}) {
    final v = config(key)[field];
    if (v is num) return v.toDouble();
    return double.tryParse('${v ?? ''}') ?? fallback;
  }

  String stringOf(String key, String field, {String fallback = ''}) {
    final v = config(key)[field];
    return v?.toString() ?? fallback;
  }

  String get baseUrl => 'https://exhentai.org';

  /// Cookie 中是否存在可用的 ExHentai 访问凭证 igneous。
  bool get hasValidIgneousCookie {
    for (final part in cookiesHeader.split(';')) {
      final s = part.trim();
      final eq = s.indexOf('=');
      if (eq <= 0) continue;
      if (s.substring(0, eq).trim() != 'igneous') continue;
      final value = s.substring(eq + 1).trim().toLowerCase();
      return value.isNotEmpty &&
          value != 'mystery' &&
          value != 'deleted' &&
          value != 'null';
    }
    return false;
  }

  String get requestCookieHeader => cookieHeaderWithDefaults(cookiesHeader);

  Map<String, String> get imageHeaders => imageHeadersForUrl(baseUrl);

  Map<String, String> imageHeadersForUrl(String url) {
    final map = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      'Referer': '$baseUrl/',
    };
    final hostIsEh =
        url.contains('exhentai.org') ||
        url.contains('e-hentai.org') ||
        url.contains('ehgt.org') ||
        url.contains('hath.network');
    if (hostIsEh && cookiesHeader.isNotEmpty) {
      map['Cookie'] = requestCookieHeader;
    }
    return map;
  }

  List<String> get searchHistory => searchHistoryList;

  int get pageCacheMaxAgeMs {
    final v = intOf('networkSetting', 'pageCacheMaxAge', fallback: 3600000);
    return v > 0 ? v : 3600000;
  }

  int get imageCacheExpireMs {
    final v = intOf(
      'networkSetting',
      'cacheImageExpireDuration',
      fallback: 604800000,
    );
    return v > 0 ? v : 604800000;
  }

  String get proxyAddress => stringOf('networkSetting', 'proxyAddress').trim();
  bool get perHostProxyRouting =>
      boolOf('networkSetting', 'perHostProxyRouting');
  int get connectTimeoutMs =>
      intOf('networkSetting', 'connectTimeout', fallback: 20000);
  int get receiveTimeoutMs =>
      intOf('networkSetting', 'receiveTimeout', fallback: 30000);
  int get imageConcurrency {
    final v = intOf('networkSetting', 'imageConcurrency', fallback: 8);
    return v < 1 ? 1 : (v > 32 ? 32 : v);
  }

  bool get resumeBrowsingPosition =>
      boolOf('preferenceSetting', 'resumeBrowsingPosition', fallback: true);
  bool get showComments => boolOf('preferenceSetting', 'showComments');
  bool get showAllComments => boolOf('preferenceSetting', 'showAllComments');
  bool get enableDefaultFavorite =>
      boolOf('preferenceSetting', 'enableDefaultFavorite');

  /// 默认收藏夹编号（0-9）；未设置时为 null，点击收藏按钮会弹出选择框。
  int? get defaultFavoriteIndex {
    final raw = config('userSetting')['defaultFavoriteIndex'];
    if (raw is num) {
      final v = raw.toInt();
      if (v >= 0 && v <= 9) return v;
    }
    return null;
  }

  bool get useBuiltInBlockedUsers =>
      boolOf('preferenceSetting', 'useBuiltInBlockedUsers', fallback: true);
  bool get enableQuickSearchDrawerGesture => boolOf(
    'preferenceSetting',
    'enableQuickSearchDrawerGesture',
    fallback: true,
  );

  /// 对齐 JHenTai 的 `preloadGalleryCover`：列表返回后立刻预载所有封面，
  /// 滚动到卡片时可以直接从内存/磁盘缓存出图。
  bool get preloadGalleryCover =>
      boolOf('preferenceSetting', 'preloadGalleryCover', fallback: true);

  bool get preferJapaneseTitle => boolOf('siteSetting', 'preferJapaneseTitle');
  bool get isLargeThumbnail => boolOf('siteSetting', 'isLargeThumbnail');

  /// 详情页缩略图列数：支持 1 列（单列大图）。旧值 2~6 直接沿用。
  int get detailThumbnailColumns {
    if (boolOf('styleSetting', 'thumbnailSingleColumn')) return 1;
    final v = intOf('styleSetting', 'crossAxisCountInDetailPage', fallback: 3);
    if (v <= 1) return 1;
    if (v > 6) return 6;
    return v;
  }

  double get imageSpace {
    final v = doubleOf('readSetting', 'imageSpace', fallback: 10);
    return v < 0 ? 0 : v;
  }

  int get preloadDistance {
    final v = intOf('readSetting', 'preloadDistance', fallback: 3);
    return v < 0 ? 0 : (v > 20 ? 20 : v);
  }

  int get preloadPageCount {
    final v = intOf('readSetting', 'preloadPageCount', fallback: 5);
    return v < 1 ? 1 : (v > 20 ? 20 : v);
  }

  bool get inNoImageMode => boolOf('advancedSetting', 'inNoImageMode');
}

String prettyJson(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);

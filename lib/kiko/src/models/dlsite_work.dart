/// DLsite 列表中的一条音声作品信息。
class DlsiteWork {
  final String id;
  final String title;
  final String url;
  final String imageUrl;
  final String circle;
  final String author;
  final String priceText;
  final String salesText;

  /// 解析出的销量；页面没有显示销量时为 null。
  final int? sales;

  /// 评分，范围 0~5。
  final double? rating;

  /// 评分人数。
  final int? reviewCount;

  const DlsiteWork({
    required this.id,
    required this.title,
    required this.url,
    required this.imageUrl,
    required this.circle,
    required this.author,
    required this.priceText,
    required this.salesText,
    required this.sales,
    required this.rating,
    required this.reviewCount,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'imageUrl': imageUrl,
    'circle': circle,
    'author': author,
    'priceText': priceText,
    'salesText': salesText,
    'sales': sales,
    'rating': rating,
    'reviewCount': reviewCount,
  };

  factory DlsiteWork.fromJson(Map<String, dynamic> json) {
    return DlsiteWork(
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? ''}',
      url: '${json['url'] ?? ''}',
      imageUrl: '${json['imageUrl'] ?? ''}',
      circle: '${json['circle'] ?? ''}',
      author: '${json['author'] ?? ''}',
      priceText: '${json['priceText'] ?? ''}',
      salesText: '${json['salesText'] ?? ''}',
      sales: json['sales'] is num ? (json['sales'] as num).toInt() : null,
      rating: json['rating'] is num ? (json['rating'] as num).toDouble() : null,
      reviewCount: json['reviewCount'] is num
          ? (json['reviewCount'] as num).toInt()
          : null,
    );
  }

  factory DlsiteWork.fromDetail(
    DlsiteWorkDetail detail, {
    DlsiteWork? fallback,
  }) {
    return DlsiteWork(
      id: detail.id.isNotEmpty ? detail.id : (fallback?.id ?? ''),
      title: detail.title.isNotEmpty ? detail.title : (fallback?.title ?? ''),
      url: detail.url.isNotEmpty ? detail.url : (fallback?.url ?? ''),
      imageUrl: detail.images.isNotEmpty
          ? detail.images.first
          : (fallback?.imageUrl ?? ''),
      circle: detail.circle.isNotEmpty
          ? detail.circle
          : (fallback?.circle ?? ''),
      author: detail.voiceActors.isNotEmpty
          ? detail.voiceActors.join(' / ')
          : (fallback?.author ?? ''),
      priceText: detail.priceText.isNotEmpty
          ? detail.priceText
          : (fallback?.priceText ?? ''),
      salesText: (detail.sales != null)
          ? '${detail.sales}'
          : (fallback?.salesText ?? ''),
      sales: detail.sales ?? fallback?.sales,
      rating: fallback?.rating,
      reviewCount: fallback?.reviewCount,
    );
  }
}

/// 主页列表卡片只需要这几个字段；封面始终保留 Japanese ASMR 原站图片。
class DlsiteCardMeta {
  final String id;
  final String title;
  final String circle;
  final List<String> voiceActors;
  final List<String> genres;

  const DlsiteCardMeta({
    required this.id,
    required this.title,
    required this.circle,
    required this.voiceActors,
    required this.genres,
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'circle': circle,
    'voiceActors': voiceActors,
    'genres': genres,
  };

  factory DlsiteCardMeta.fromJson(Map<String, dynamic> json) {
    List<String> readList(Object? raw) {
      if (raw is! List) return const [];
      return raw.map((e) => '$e').where((e) => e.isNotEmpty).toList();
    }

    return DlsiteCardMeta(
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? ''}',
      circle: '${json['circle'] ?? ''}',
      voiceActors: readList(json['voiceActors']),
      genres: readList(json['genres']),
    );
  }
}

/// 从 DLsite 作品详情页抓取到的完整信息。
class DlsiteWorkDetail {
  final String id;
  final String title;
  final String url;
  final String circle;
  final String description;
  final List<String> images;
  final List<String> voiceActors;
  final List<String> genres;

  /// 详情页「作品情报」中的其他字段，保留原顺序，例如发售日、作品形式、
  /// 文件格式、文件容量等。
  final Map<String, String> info;

  final String priceText;
  final String? originalPriceText;
  final int? sales;
  final int? favorites;

  /// 网络抓取失败时用本地卡片信息生成的兜底详情；下拉刷新会重新抓取完整页面。
  final bool isPartial;

  const DlsiteWorkDetail({
    required this.id,
    required this.title,
    required this.url,
    required this.circle,
    required this.description,
    required this.images,
    required this.voiceActors,
    required this.genres,
    required this.info,
    required this.priceText,
    required this.originalPriceText,
    required this.sales,
    required this.favorites,
    this.isPartial = false,
  });

  /// 用列表/收藏卡片里已有的基础信息拼出一个可打开的详情页兜底数据，
  /// 避免 DLsite 详情页偶发抓取失败时整个详情页打不开。
  factory DlsiteWorkDetail.fromWork(
    DlsiteWork work, {
    String? url,
    bool isPartial = false,
  }) {
    return DlsiteWorkDetail(
      id: work.id,
      title: work.title.isNotEmpty ? work.title : work.id,
      url: url?.isNotEmpty == true ? url! : work.url,
      circle: work.circle,
      description: '',
      images: work.imageUrl.isNotEmpty ? [work.imageUrl] : const [],
      voiceActors: work.author.isNotEmpty ? [work.author] : const [],
      genres: const [],
      info: const {},
      priceText: work.priceText,
      originalPriceText: null,
      sales: work.sales,
      favorites: null,
      isPartial: isPartial,
    );
  }

  DlsiteWorkDetail copyWith({
    String? id,
    String? title,
    String? url,
    String? circle,
    String? description,
    List<String>? images,
    List<String>? voiceActors,
    List<String>? genres,
    Map<String, String>? info,
    String? priceText,
    Object? originalPriceText = _unset,
    int? sales,
    int? favorites,
    bool? isPartial,
  }) {
    return DlsiteWorkDetail(
      id: id ?? this.id,
      title: title ?? this.title,
      url: url ?? this.url,
      circle: circle ?? this.circle,
      description: description ?? this.description,
      images: images ?? this.images,
      voiceActors: voiceActors ?? this.voiceActors,
      genres: genres ?? this.genres,
      info: info ?? this.info,
      priceText: priceText ?? this.priceText,
      originalPriceText: originalPriceText == _unset
          ? this.originalPriceText
          : originalPriceText as String?,
      sales: sales ?? this.sales,
      favorites: favorites ?? this.favorites,
      isPartial: isPartial ?? this.isPartial,
    );
  }
}

const Object _unset = Object();

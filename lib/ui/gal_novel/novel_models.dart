import 'dart:convert';

const Object _novelUnset = Object();

/// EPUB 书架里的一本书。
class NovelBook {
  const NovelBook({
    required this.id,
    required this.title,
    required this.author,
    required this.filePath,
    required this.addedAt,
    this.coverPath,
    this.lastReadAt,
    this.progress = 0,
    this.currentPage = 1,
    this.totalPages = 1,
    this.favorite = false,
    this.groupId,
    this.sourcePath,
    this.relativePath = '',
    this.inPlace = false,
  });

  final String id;
  final String title;
  final String author;

  /// 实际读取的 EPUB 路径。原位读取的外部书库里指向外部文件；
  /// 普通导入 / 复制到书库后指向应用自己的 books 目录。
  final String filePath;
  final String? coverPath;
  final DateTime addedAt;
  final DateTime? lastReadAt;
  final double progress;
  final int currentPage;
  final int totalPages;

  /// 是否被收藏到「我的喜欢」。
  final bool favorite;

  /// 所属的文件夹书库分组；null 表示未分组的普通书籍。
  final String? groupId;

  /// 来源文件夹里的原始文件路径（仅文件夹书库导入的书有值）。
  /// 即使之后取消原位读取并复制回书库，也保留它用于去重。
  final String? sourcePath;

  /// 相对书库根目录的 EPUB 路径（统一使用 `/` 分隔）。
  /// iOS 的外部文件夹 URL 在重启/切后台后可能换成另一条绝对路径，
  /// 用相对路径文件名才能稳定找回同一本书。
  final String relativePath;

  /// 是否正在原位读取外部文件（不从应用书库目录读取）。
  final bool inPlace;

  NovelBook copyWith({
    String? title,
    String? author,
    String? coverPath,
    String? filePath,
    String? sourcePath,
    String? relativePath,
    DateTime? lastReadAt,
    double? progress,
    int? currentPage,
    int? totalPages,
    bool? favorite,
    bool? inPlace,
    Object? groupId = _novelUnset,
  }) {
    return NovelBook(
      id: id,
      title: title ?? this.title,
      author: author ?? this.author,
      filePath: filePath ?? this.filePath,
      coverPath: coverPath ?? this.coverPath,
      addedAt: addedAt,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      progress: progress ?? this.progress,
      currentPage: currentPage ?? this.currentPage,
      totalPages: totalPages ?? this.totalPages,
      favorite: favorite ?? this.favorite,
      groupId: identical(groupId, _novelUnset)
          ? this.groupId
          : groupId as String?,
      sourcePath: sourcePath ?? this.sourcePath,
      relativePath: relativePath ?? this.relativePath,
      inPlace: inPlace ?? this.inPlace,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'filePath': filePath,
    'coverPath': coverPath,
    'addedAt': addedAt.toIso8601String(),
    'lastReadAt': lastReadAt?.toIso8601String(),
    'progress': progress,
    'currentPage': currentPage,
    'totalPages': totalPages,
    'favorite': favorite,
    'groupId': groupId,
    'sourcePath': sourcePath,
    'relativePath': relativePath,
    'inPlace': inPlace,
  };

  factory NovelBook.fromJson(Map<String, dynamic> json) {
    return NovelBook(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '未命名书籍',
      author: json['author'] as String? ?? '',
      filePath: json['filePath'] as String? ?? '',
      coverPath: json['coverPath'] as String?,
      addedAt:
          DateTime.tryParse(json['addedAt'] as String? ?? '') ?? DateTime.now(),
      lastReadAt: DateTime.tryParse(json['lastReadAt'] as String? ?? ''),
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      currentPage: (json['currentPage'] as num?)?.toInt() ?? 1,
      totalPages: (json['totalPages'] as num?)?.toInt() ?? 1,
      favorite: json['favorite'] as bool? ?? false,
      groupId: json['groupId'] as String?,
      sourcePath: json['sourcePath'] as String?,
      relativePath: json['relativePath'] as String? ?? '',
      inPlace: json['inPlace'] as bool? ?? false,
    );
  }
}

/// 外部文件夹书库分组。
class NovelLibrary {
  const NovelLibrary({
    required this.id,
    required this.name,
    required this.path,
    required this.addedAt,
    this.inPlace = true,
    this.bookmark,
    this.hiddenSourceKeys = const <String>{},
  });

  final String id;
  final String name;

  /// 外部文件夹的绝对路径。
  final String path;
  final DateTime addedAt;

  /// 是否原位读取：true 时直接读外部文件并自动识别新增 EPUB；
  /// false 时不再自动扫描，后续从该文件夹导入的书籍会复制到应用书库。
  final bool inPlace;

  /// iOS 安全作用域书签（base64），用于重启后继续访问外部文件夹。
  final String? bookmark;

  /// 用户主动从该分组移除的原始文件路径键；后续自动扫描不再把它加回来。
  final Set<String> hiddenSourceKeys;

  NovelLibrary copyWith({
    String? name,
    String? path,
    bool? inPlace,
    String? bookmark,
    Set<String>? hiddenSourceKeys,
  }) {
    return NovelLibrary(
      id: id,
      name: name ?? this.name,
      path: path ?? this.path,
      addedAt: addedAt,
      inPlace: inPlace ?? this.inPlace,
      bookmark: bookmark ?? this.bookmark,
      hiddenSourceKeys: hiddenSourceKeys ?? this.hiddenSourceKeys,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'addedAt': addedAt.toIso8601String(),
    'inPlace': inPlace,
    'bookmark': bookmark,
    'hiddenSourceKeys': hiddenSourceKeys.toList(),
  };

  factory NovelLibrary.fromJson(Map<String, dynamic> json) {
    return NovelLibrary(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '未命名文件夹',
      path: json['path'] as String? ?? '',
      addedAt:
          DateTime.tryParse(json['addedAt'] as String? ?? '') ?? DateTime.now(),
      inPlace: json['inPlace'] as bool? ?? true,
      bookmark: json['bookmark'] as String?,
      hiddenSourceKeys:
          (json['hiddenSourceKeys'] as List?)
              ?.whereType<Object>()
              .map((e) => e.toString())
              .toSet() ??
          const <String>{},
    );
  }
}

/// 批注类型：高亮、划线、笔记、摘要（被标为值得记录的句子）。
enum NovelAnnotationType {
  highlight('highlight', '高亮'),
  underline('underline', '划线'),
  note('note', '笔记'),
  summary('summary', '摘要');

  const NovelAnnotationType(this.value, this.label);
  final String value;
  final String label;

  static NovelAnnotationType fromValue(String? value) {
    return NovelAnnotationType.values.firstWhere(
      (e) => e.value == value,
      orElse: () => NovelAnnotationType.highlight,
    );
  }
}

class NovelAnnotation {
  const NovelAnnotation({
    required this.id,
    required this.bookId,
    required this.bookTitle,
    required this.pid,
    required this.start,
    required this.end,
    required this.quote,
    required this.type,
    required this.createdAt,
    this.note = '',
  });

  final String id;
  final String bookId;
  final String bookTitle;

  /// 选中文本所在段落的 DOM 序号（由阅读页脚本写入 data-epub-pid）。
  final int pid;
  final int start;
  final int end;
  final String quote;
  final String note;
  final NovelAnnotationType type;
  final DateTime createdAt;

  NovelAnnotation copyWith({String? note, NovelAnnotationType? type}) {
    return NovelAnnotation(
      id: id,
      bookId: bookId,
      bookTitle: bookTitle,
      pid: pid,
      start: start,
      end: end,
      quote: quote,
      note: note ?? this.note,
      type: type ?? this.type,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'bookId': bookId,
    'bookTitle': bookTitle,
    'pid': pid,
    'start': start,
    'end': end,
    'quote': quote,
    'note': note,
    'type': type.value,
    'createdAt': createdAt.toIso8601String(),
  };

  factory NovelAnnotation.fromJson(Map<String, dynamic> json) {
    return NovelAnnotation(
      id: json['id'] as String? ?? '',
      bookId: json['bookId'] as String? ?? '',
      bookTitle: json['bookTitle'] as String? ?? '',
      pid: (json['pid'] as num?)?.toInt() ?? -1,
      start: (json['start'] as num?)?.toInt() ?? 0,
      end: (json['end'] as num?)?.toInt() ?? 0,
      quote: json['quote'] as String? ?? '',
      note: json['note'] as String? ?? '',
      type: NovelAnnotationType.fromValue(json['type'] as String?),
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// 整本书的评价，同步到「我的喜欢」。
class NovelReview {
  const NovelReview({
    required this.bookId,
    required this.bookTitle,
    required this.rating,
    required this.text,
    required this.updatedAt,
    this.plotSummary = '',
  });

  final String bookId;
  final String bookTitle;
  final int rating;
  final String text;
  final DateTime updatedAt;

  /// 整本书的剧情总结（与“我的点评”分开记录）。
  final String plotSummary;

  NovelReview copyWith({
    String? bookTitle,
    int? rating,
    String? text,
    String? plotSummary,
    DateTime? updatedAt,
  }) {
    return NovelReview(
      bookId: bookId,
      bookTitle: bookTitle ?? this.bookTitle,
      rating: rating ?? this.rating,
      text: text ?? this.text,
      plotSummary: plotSummary ?? this.plotSummary,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'bookId': bookId,
    'bookTitle': bookTitle,
    'rating': rating,
    'text': text,
    'plotSummary': plotSummary,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory NovelReview.fromJson(Map<String, dynamic> json) {
    return NovelReview(
      bookId: json['bookId'] as String? ?? '',
      bookTitle: json['bookTitle'] as String? ?? '',
      rating: (json['rating'] as num?)?.toInt() ?? 0,
      text: json['text'] as String? ?? '',
      plotSummary: json['plotSummary'] as String? ?? '',
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

String encodeNovelList(List<Map<String, dynamic>> list) => jsonEncode(list);

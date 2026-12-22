import '../idj/idj_runtime.dart';
import '../idj/idj_source.dart';
import 'jav_models.dart';

/// JavDB 公开列表 / 搜索只读源调用结果。
class JavDbSourcePage {
  const JavDbSourcePage({required this.works, required this.hasMore});

  final List<JavWork> works;
  final bool hasMore;
}

/// 内置 JavDB 只读源（IDJ 插件 `com.idj.bundled.javdb`）的 Dart 侧适配。
///
/// 只负责公开列表、搜索与公开详情；「我想看的」「我的清单」、想看/存入清单
/// 等账号写操作仍由 JavDB Cookie 链路处理。
class JavDbReadOnlySource {
  const JavDbReadOnlySource._();

  static const sourceId = 'com.idj.bundled.javdb';
  static IdjSource? _source;

  static Future<IdjSource?> _ensureSource() async {
    final cached = _source;
    if (cached != null) return cached;
    final sources = await IdjCatalog.load();
    for (final s in sources) {
      if (s.id == sourceId) {
        _source = s;
        return s;
      }
    }
    return null;
  }

  static Future<JavDbSourcePage> latest({int page = 1}) {
    return _call('category', {'id': 'latest', 'page': page});
  }

  static Future<JavDbSourcePage> search(String keyword, {int page = 1}) {
    return _call('search', {'keyword': keyword, 'page': page});
  }

  static Future<JavDbSourcePage> _call(
    String method,
    Map<String, dynamic> args,
  ) async {
    final source = await _ensureSource();
    if (source == null) {
      throw StateError('JavDB 只读源不可用');
    }
    final raw = await IdjRuntime.instance.call(source, method, args: args);
    if (raw is! Map) {
      return const JavDbSourcePage(works: [], hasMore: false);
    }
    final works = <JavWork>[];
    final seen = <String>{};
    final items = raw['items'];
    if (items is List) {
      for (final e in items) {
        if (e is! Map) continue;
        final work = workFromItem(Map<String, dynamic>.from(e));
        if (work == null) continue;
        if (!seen.add(work.id)) continue;
        works.add(work);
      }
    }
    return JavDbSourcePage(works: works, hasMore: raw['hasMore'] == true);
  }

  /// 公开详情兜底：当 Cookie 详情接口失败时，用只读源补全基础信息。
  static Future<JavWork?> fetchDetail(JavWork base) async {
    final vid = base.javdbVideoId.trim();
    if (vid.isEmpty) return null;
    final source = await _ensureSource();
    if (source == null) return null;
    final raw = await IdjRuntime.instance.call(
      source,
      'detail',
      args: {'id': vid},
    );
    if (raw is! Map) return null;
    final d = Map<String, dynamic>.from(raw);
    List<String> listOf(dynamic value) {
      if (value is! List) return const [];
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }

    String pick(String key, String fallback) {
      final v = (d[key] ?? '').toString().trim();
      return v.isEmpty ? fallback : v;
    }

    final code = pick('code', base.code).toUpperCase();
    final title = pick('title', base.title);
    return base.copyWith(
      code: code,
      title: title,
      cover: pick('cover', base.cover),
      pageUrl: base.pageUrl.trim().isNotEmpty
          ? base.pageUrl
          : 'https://javdb.com/v/$vid',
      date: pick('date', base.date),
      duration: pick('duration', base.duration),
      score: pick('score', base.score),
      ratingCount: pick('ratingCount', base.ratingCount),
      maker: pick('maker', base.maker),
      series: pick('series', base.series),
      director: pick('director', base.director),
      description: pick('desc', base.description),
      tags: listOf(d['tags']).isNotEmpty ? listOf(d['tags']) : base.tags,
      actresses: listOf(d['actresses']).isNotEmpty
          ? listOf(d['actresses'])
          : base.actresses,
      stills: listOf(d['stills']).isNotEmpty
          ? listOf(d['stills'])
          : base.stills,
      wantCount: pick('wantCount', base.wantCount),
      watchedCount: pick('watchedCount', base.watchedCount),
    );
  }

  static JavWork? workFromItem(Map<String, dynamic> item) {
    final rawId = (item['id'] ?? '').toString().trim();
    var pageUrl = (item['pageUrl'] ?? item['url'] ?? '').toString().trim();
    final urlMatch = RegExp(r'/v/([^/?#]+)').firstMatch(pageUrl);
    var videoId =
        urlMatch?.group(1) ?? rawId.replaceFirst(RegExp(r'^javdb:'), '');
    videoId = videoId.trim();
    if (pageUrl.isEmpty && videoId.isNotEmpty) {
      pageUrl = 'https://javdb.com/v/$videoId';
    }
    var code = (item['code'] ?? '').toString().trim().toUpperCase();
    var title = (item['title'] ?? '').toString().trim();
    if (code.isNotEmpty && title.toUpperCase().startsWith(code)) {
      title = title.substring(code.length).trim();
    }
    if (code.isEmpty && title.isNotEmpty) {
      final m = RegExp(r'([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)').firstMatch(title);
      if (m != null) code = m.group(1)!.toUpperCase();
    }
    final cover = (item['cover'] ?? '').toString().trim();
    final date = (item['date'] ?? '').toString().trim();
    final score = (item['score'] ?? '').toString().trim();
    final remarks = (item['remarks'] ?? '').toString().trim();
    if (videoId.isEmpty && code.isEmpty && title.isEmpty) return null;
    final tags = <String>[];
    final rawTags = item['tags'];
    if (rawTags is List) {
      for (final t in rawTags) {
        final text = t.toString().trim();
        if (text.isNotEmpty && !tags.contains(text)) tags.add(text);
      }
    }
    return JavWork(
      id: 'javdb:${videoId.isNotEmpty ? videoId : code}',
      source: 'javdb',
      code: code,
      title: title.isEmpty ? remarks : title,
      cover: cover,
      pageUrl: pageUrl,
      date: date,
      score: score,
      tags: tags,
    );
  }
}

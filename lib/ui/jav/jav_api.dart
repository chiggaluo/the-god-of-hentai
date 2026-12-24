import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'jav_cloudflare.dart';
import 'jav_models.dart';
import 'jav_store.dart';
import 'missav_web_bridge.dart';

class JavApiException implements Exception {
  const JavApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

class JavAuthRequiredException extends JavApiException {
  const JavAuthRequiredException([super.message = '需要登录 JavDB']);
}

class JavLibChallengeException extends JavApiException {
  const JavLibChallengeException([super.message = 'JavLib 需要通过内置浏览器完成人机验证']);
}

/// 将网络/解析异常转换成面向用户的中文提示，避免界面出现英文异常文本。
String javErrorMessage(Object error, {String fallback = '加载失败，请检查网络后重试'}) {
  if (error is JavApiException) return error.message;
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return '请求超时，请稍后重试';
      case DioExceptionType.connectionError:
        return '网络连接失败，请检查网络或代理';
      default:
        final code = error.response?.statusCode;
        if (code != null) return '服务器返回 HTTP $code';
        return fallback;
    }
  }
  return fallback;
}

class JavLibDirectPage {
  const JavLibDirectPage({
    required this.status,
    required this.url,
    required this.body,
  });

  final int status;
  final String url;
  final String body;
}

class _HttpPage {
  const _HttpPage({
    required this.status,
    required this.url,
    required this.body,
  });

  final int status;
  final String url;
  final String body;

  bool get ok => status >= 200 && status < 300;
  bool get isCloudflare =>
      status == 403 ||
      status == 503 ||
      body.contains('Just a moment') ||
      body.contains('cf-challenge-running') ||
      body.contains('cf-browser-verification') ||
      body.contains('challenges.cloudflare.com');
}

class JavApiService {
  const JavApiService._();

  static const javdbBase = 'https://javdb.com';
  static const javlibBase = 'https://www.javlibrary.com/cn/';
  static const missavBase = 'https://missav123.com';
  static const missavSearchRoot = '$missavBase/dm247/cn/search';

  static const _acceptLanguage = 'zh-CN,zh;q=0.9,ja;q=0.8,en;q=0.7';

  static final Map<String, _CachedMissavDetail> _missavDetailCache = {};

  static JavDetailData? cachedMissavDetail(String code) {
    final key = normalizeJavCode(code);
    final hit = _missavDetailCache[key];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.at) > const Duration(minutes: 8)) {
      _missavDetailCache.remove(key);
      return null;
    }
    return hit.data;
  }

  static void cacheMissavDetail(JavDetailData data) {
    final code = normalizeJavCode(data.work.displayCode);
    if (code.isEmpty) return;
    _missavDetailCache[code] = _CachedMissavDetail(data, DateTime.now());
    if (_missavDetailCache.length > 60) {
      final oldest = _missavDetailCache.entries.reduce(
        (a, b) => a.value.at.isBefore(b.value.at) ? a : b,
      );
      _missavDetailCache.remove(oldest.key);
    }
  }

  static Dio _client({
    String? referer,
    String? cookie,
    String? userAgent,
    int timeoutSeconds = 28,
  }) {
    final headers = <String, String>{
      'User-Agent': (userAgent ?? '').trim().isEmpty
          ? javBrowserUserAgent
          : userAgent!.trim(),
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
      'Accept-Language': _acceptLanguage,
    };
    if (referer != null && referer.isNotEmpty) {
      headers['Referer'] = referer;
    }
    if (cookie != null && cookie.trim().isNotEmpty) {
      headers['Cookie'] = cookie.trim();
    }
    return Dio(
      BaseOptions(
        headers: headers,
        followRedirects: true,
        maxRedirects: 6,
        connectTimeout: Duration(seconds: timeoutSeconds),
        receiveTimeout: Duration(seconds: timeoutSeconds),
        sendTimeout: Duration(seconds: timeoutSeconds),
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
      ),
    );
  }

  static Future<_HttpPage> _get(
    String url, {
    String? referer,
    String? cookie,
    String? userAgent,
    int timeoutSeconds = 28,
  }) async {
    try {
      final response = await _client(
        referer: referer,
        cookie: cookie,
        userAgent: userAgent,
        timeoutSeconds: timeoutSeconds,
      ).get<String>(url);
      return _HttpPage(
        status: response.statusCode ?? 0,
        url: response.realUri.toString(),
        body: response.data ?? '',
      );
    } on DioException catch (e) {
      throw JavApiException(javErrorMessage(e, fallback: '网络请求失败，请稍后重试'));
    }
  }

  /// JavLib 直连尝试：带着已保存的 Cloudflare Cookie 走普通 HTTP，
  /// 成功时无需启动隐藏 WebView，可显著降低搜索与详情耗时。
  static Future<JavLibDirectPage?> fetchJavLibDirect(
    String url, {
    String cookie = '',
    String userAgent = '',
  }) async {
    try {
      final response = await _client(
        referer: '$javlibBase?',
        cookie: cookie,
        userAgent: userAgent,
        timeoutSeconds: 8,
      ).get<String>(url);
      final status = response.statusCode ?? 0;
      final body = response.data ?? '';
      if (status < 200 || status >= 300) return null;
      if (body.contains('Just a moment') ||
          body.contains('cf-challenge-running') ||
          body.contains('cf-browser-verification') ||
          body.contains('challenges.cloudflare.com')) {
        return null;
      }
      return JavLibDirectPage(
        status: status,
        url: response.realUri.toString(),
        body: body,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<_HttpPage> _postForm(
    String url,
    Map<String, String> form, {
    String? referer,
    String? cookie,
    String? userAgent,
    String? csrfToken,
    bool jsonResponse = false,
  }) async {
    try {
      final headers = <String, String>{
        if (csrfToken != null && csrfToken.isNotEmpty)
          'X-CSRF-Token': csrfToken,
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': jsonResponse
            ? 'application/json, text/plain, */*'
            : 'text/javascript, application/javascript, application/json, text/html, */*',
        'Origin': javdbBase,
      };
      final response =
          await _client(
            referer: referer,
            cookie: cookie,
            userAgent: userAgent,
            timeoutSeconds: 18,
          ).post<String>(
            url,
            data: form,
            options: Options(
              contentType: Headers.formUrlEncodedContentType,
              headers: headers,
            ),
          );
      return _HttpPage(
        status: response.statusCode ?? 0,
        url: response.realUri.toString(),
        body: response.data ?? '',
      );
    } on DioException catch (e) {
      throw JavApiException(javErrorMessage(e, fallback: '网络请求失败，请稍后重试'));
    }
  }

  static String extractJavDbCsrf(String html) {
    final meta = RegExp(
      r'''<meta[^>]+name=["']csrf-token["'][^>]+content=["']([^"']+)["']''',
    ).firstMatch(html);
    if (meta != null) return meta.group(1)!;
    final metaReversed = RegExp(
      r'''<meta[^>]+content=["']([^"']+)["'][^>]+name=["']csrf-token["']''',
    ).firstMatch(html);
    if (metaReversed != null) return metaReversed.group(1)!;
    final hidden = RegExp(
      r'''name=["']authenticity_token["'][^>]+value=["']([^"']+)["']''',
    ).firstMatch(html);
    return hidden?.group(1) ?? '';
  }

  // ---------------------------------------------------------------------------
  // JavDB
  // ---------------------------------------------------------------------------

  static Future<JavPageResult> fetchJavDbLatest({
    int page = 1,
    String cookie = '',
    String userAgent = '',
  }) async {
    final url = '$javdbBase/?vft=0${page > 1 ? '&page=$page' : ''}';
    return fetchJavDbPage(url, cookie: cookie, userAgent: userAgent);
  }

  static Future<JavPageResult> fetchJavDbWantWatch({
    int page = 1,
    String cookie = '',
    String userAgent = '',
  }) async {
    if (cookie.trim().isEmpty) throw const JavAuthRequiredException();
    final url =
        '$javdbBase/users/want_watch_videos${page > 1 ? '?page=$page' : ''}';
    return fetchJavDbPage(url, cookie: cookie, userAgent: userAgent);
  }

  static Future<JavPageResult> searchJavDb(
    String query, {
    String cookie = '',
    String userAgent = '',
    int page = 1,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const JavPageResult(works: []);
    final url =
        '$javdbBase/search?q=${Uri.encodeQueryComponent(q)}&f=all${page > 1 ? '&page=$page' : ''}';
    final pageResult = await fetchJavDbPage(
      url,
      cookie: cookie,
      userAgent: userAgent,
    );
    if (pageResult.works.isNotEmpty) return pageResult;
    // 搜索只命中一部时 JavDB 会直接跳转到详情页。
    final directUrl = pageResult.sourceUrl;
    if (directUrl.contains('/v/')) {
      try {
        final work = await fetchJavDbDetail(
          JavWork(
            id: 'javdb:${_javdbVideoIdFromUrl(directUrl)}',
            source: 'javdb',
            code: '',
            title: '',
            pageUrl: directUrl,
          ),
          cookie: cookie,
          userAgent: userAgent,
        );
        if (work.title.isNotEmpty || work.code.isNotEmpty) {
          return JavPageResult(works: [work], sourceUrl: directUrl);
        }
      } catch (_) {}
    }
    return pageResult;
  }

  static Future<JavPageResult> fetchJavDbPage(
    String url, {
    String cookie = '',
    String userAgent = '',
  }) async {
    final page = await _get(
      url,
      cookie: cookie,
      userAgent: userAgent,
      referer: '$javdbBase/',
    );
    if (_looksLikeJavDbAuthWall(page)) {
      throw const JavAuthRequiredException();
    }
    if (!page.ok) {
      throw JavApiException('JavDB 请求失败（HTTP ${page.status}）');
    }
    return parseJavDbList(page.body, page.url);
  }

  static bool _looksLikeJavDbAuthWall(_HttpPage page) {
    final uri = Uri.tryParse(page.url);
    final path = (uri?.path ?? '').toLowerCase();
    if (path == '/login' ||
        path.startsWith('/login/') ||
        path.contains('sign_in') ||
        path.contains('user_sessions')) {
      return true;
    }
    final body = page.body;
    if (body.length < 300) return body.contains('openAuthModal');
    final lower = body.toLowerCase();
    if (body.contains("window.openAuthModal('signin')")) return true;
    // 登录失效时 Dio 会跟随 302 到 /login，但最终仍返回 200 的完整登录页，
    // 不能只用状态码或短页面判断。
    final titleMatch = RegExp(
      r'<title[^>]*>([\s\S]*?)</title>',
      caseSensitive: false,
    ).firstMatch(body);
    final title = (titleMatch?.group(1) ?? '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
    final looksLikeLoginTitle =
        title.contains('登入') ||
        title.contains('登录') ||
        title.contains('login') ||
        title.contains('sign in');
    if (looksLikeLoginTitle &&
        (lower.contains('/user_sessions') ||
            lower.contains('name="email"') ||
            lower.contains("name='email'"))) {
      return true;
    }
    if (lower.contains('action="/user_sessions"') ||
        lower.contains("action='/user_sessions'")) {
      return true;
    }
    return false;
  }

  static JavPageResult parseJavDbList(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final works = <JavWork>[];
    final seen = <String>{};
    final items = doc.querySelectorAll('.movie-list .item');
    for (final item in items) {
      final anchor =
          item.querySelector('a[href*="/v/"]') ?? item.querySelector('a[href]');
      if (anchor == null) continue;
      final href = anchor.attributes['href'] ?? '';
      if (!href.contains('/v/')) continue;
      final pageUrl = Uri.parse(javdbBase).resolve(href).toString();
      final videoTitleEl = item.querySelector('.video-title');
      final codeEl = item.querySelector('.video-title strong');
      var code = (codeEl?.text ?? '').trim();
      var title = (videoTitleEl?.text ?? '').trim();
      if (codeEl != null && title.startsWith(code)) {
        title = title.substring(code.length).trim();
      }
      if (title.isEmpty) {
        title = (anchor.attributes['title'] ?? '').trim();
      }
      if (code.isEmpty) {
        final m = RegExp(r'([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)').firstMatch(title);
        code = m?.group(1) ?? '';
      }
      code = code.toUpperCase();
      final img = item.querySelector('img');
      final cover =
          (img?.attributes['src'] ??
                  img?.attributes['data-src'] ??
                  img?.attributes['data-original'] ??
                  '')
              .trim();
      final date = (item.querySelector('.meta')?.text ?? '').trim();
      final scoreRaw = (item.querySelector('.score')?.text ?? '').trim();
      final scoreMatch = RegExp(r'(\d+(?:\.\d+)?)\s*分').firstMatch(scoreRaw);
      final score = scoreMatch?.group(1) ?? '';
      final tags = item
          .querySelectorAll('.tags .tag')
          .map((e) => e.text.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      final vid = _javdbVideoIdFromUrl(pageUrl);
      final id = 'javdb:${vid.isEmpty ? code : vid}';
      if (!seen.add(id)) continue;
      works.add(
        JavWork(
          id: id,
          source: 'javdb',
          code: code,
          title: title,
          cover: cover,
          pageUrl: pageUrl,
          date: date,
          score: score,
          tags: tags,
        ),
      );
    }
    return JavPageResult(
      works: works,
      nextPageUrl: _javdbNextPageUrl(doc, sourceUrl),
      sourceUrl: sourceUrl,
    );
  }

  static String _javdbVideoIdFromUrl(String url) {
    final m = RegExp(r'/v/([^/?#]+)').firstMatch(url);
    return m?.group(1) ?? '';
  }

  static String _javdbNextPageUrl(dom.Document doc, String sourceUrl) {
    final next =
        doc.querySelector('a.pagination-next[href]') ??
        doc.querySelector('.pagination-next a[href]') ??
        doc.querySelector('a[rel="next"][href]');
    final href = (next?.attributes['href'] ?? '')
        .replaceAll('&amp;', '&')
        .trim();
    if (href.isEmpty) return '';
    final base = Uri.tryParse(sourceUrl);
    if (base == null) return Uri.parse(javdbBase).resolve(href).toString();
    // 清单详情页地址形如 /users/list_detail?id=xxx，而分页链接经常是纯查询串
    // `?page=2`（会覆盖掉原来的 id），这里合并查询参数以保留清单 id。
    if (href.startsWith('?')) {
      final extra = Uri.splitQueryString(href.substring(1));
      final merged = <String, String>{...base.queryParameters, ...extra};
      return base
          .replace(queryParameters: merged.isEmpty ? null : merged)
          .toString();
    }
    final resolved = base.resolve(href);
    if (resolved.path == base.path) {
      final missing = <String, String>{};
      for (final entry in base.queryParameters.entries) {
        if (!resolved.queryParameters.containsKey(entry.key)) {
          missing[entry.key] = entry.value;
        }
      }
      if (missing.isNotEmpty) {
        return resolved
            .replace(queryParameters: {...resolved.queryParameters, ...missing})
            .toString();
      }
    }
    return resolved.toString();
  }

  static Future<JavWork> fetchJavDbDetail(
    JavWork work, {
    String cookie = '',
    String userAgent = '',
  }) async {
    if (work.pageUrl.isEmpty) return work;
    final page = await _get(
      work.pageUrl,
      cookie: cookie,
      userAgent: userAgent,
      referer: '$javdbBase/',
    );
    if (!page.ok) {
      throw JavApiException('JavDB 详情获取失败（HTTP ${page.status}）');
    }
    final body = page.body;
    final doc = html_parser.parse(body);
    var code = work.code;
    String title = work.title;
    String cover = work.cover;
    var date = work.date;
    var duration = work.duration;
    var score = work.score;
    var ratingCount = work.ratingCount;
    var maker = work.maker;
    var series = work.series;
    var director = work.director;
    var description = work.description;
    final tags = <String>[];
    final actresses = <String>[];
    var wantCount = '';
    var watchedCount = '';
    var wantWatched = false;

    final firstValue = doc.querySelector(
      '.movie-panel-info .panel-block.first-block .value',
    );
    final codeValue =
        firstValue?.text.trim() ??
        doc
            .querySelector('.movie-panel-info .panel-block .value')
            ?.text
            .trim() ??
        '';
    if (codeValue.isNotEmpty && codeValue.toUpperCase() != 'N/A') {
      code = codeValue.replaceAll(RegExp(r'\s+'), '');
    }
    final h2Title = doc.querySelector('h2.title');
    final currentTitle = doc.querySelector('.current-title')?.text.trim() ?? '';
    if (currentTitle.isNotEmpty) {
      title = currentTitle;
    } else if (h2Title != null) {
      var full = h2Title.text.trim();
      if (code.isNotEmpty &&
          full.toUpperCase().startsWith(code.toUpperCase())) {
        full = full.substring(code.length).trim();
      }
      if (full.isNotEmpty) title = full;
    }
    final coverImg = doc.querySelector('.video-cover img');
    final ogImage = _metaContent(doc, 'og:image');
    cover =
        (coverImg?.attributes['src'] ??
                coverImg?.attributes['data-src'] ??
                ogImage ??
                cover)
            .trim();

    for (final block in doc.querySelectorAll(
      '.movie-panel-info .panel-block',
    )) {
      final label = (block.querySelector('strong')?.text ?? '')
          .replaceAll(':', '')
          .replaceAll('：', '')
          .trim();
      final valueEl = block.querySelector('.value');
      if (valueEl == null) continue;
      final valueText = valueEl.text.trim();
      if (label.contains('日期') || label.toLowerCase() == 'date') {
        if (valueText.isNotEmpty) date = valueText;
      } else if (label.contains('時長') || label.contains('时长')) {
        if (valueText.isNotEmpty) duration = valueText;
      } else if (label.contains('片商') || label.toLowerCase() == 'maker') {
        if (valueText.isNotEmpty) maker = valueText;
      } else if (label.contains('系列')) {
        if (valueText.isNotEmpty) series = valueText;
      } else if (label.contains('導演') ||
          label.contains('导演') ||
          label.toLowerCase() == 'director') {
        if (valueText.isNotEmpty) director = valueText;
      } else if (label.contains('類別') || label.contains('类别')) {
        tags.addAll(
          valueEl
              .querySelectorAll('a')
              .map((a) => a.text.trim())
              .where((e) => e.isNotEmpty),
        );
      } else if (label.contains('演員') || label.contains('演员')) {
        final list = valueEl
            .querySelectorAll('a')
            .map((a) => a.text.trim())
            .where((e) => e.isNotEmpty && e.toUpperCase() != 'N/A')
            .toList();
        if (list.isEmpty && valueText.toUpperCase() != 'N/A') {
          actresses.addAll(
            valueText
                .split(RegExp(r'[,，/]'))
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty),
          );
        } else {
          actresses.addAll(list);
        }
      } else if (label.contains('評分') || label.contains('评分')) {
        final m = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(valueText);
        if (m != null) score = m.group(1)!;
        final cnt = RegExp(r'(\d+)\s*人(?:評價|评价)').firstMatch(valueText);
        if (cnt != null) ratingCount = cnt.group(1)!;
      } else if (label.contains('簡介') ||
          label.contains('简介') ||
          label.contains('描述')) {
        if (valueText.isNotEmpty) description = valueText;
      }
    }
    // 想看 / 看过人数在面板底部的灰色小字里。
    final panelText = doc.querySelector('.movie-panel-info')?.text ?? '';
    final wantMatch = RegExp(r'(\d+)\s*人想看').firstMatch(panelText);
    final watchedMatch = RegExp(r'(\d+)\s*人(?:看過|看过)').firstMatch(panelText);
    wantCount = wantMatch?.group(1) ?? work.wantCount;
    watchedCount = watchedMatch?.group(1) ?? work.watchedCount;
    // 已想看时按钮文字/图标可能变化，尽量从页面判断。
    final reviewButtons = doc.querySelector('.review-buttons');
    final reviewText = reviewButtons?.text ?? '';
    wantWatched =
        reviewText.contains('取消想看') ||
        reviewText.contains('已想看') ||
        work.wantWatched;

    final descEl = doc.querySelector(
      '.movie-detail, .video-description, .description',
    );
    if (description.isEmpty && descEl != null) {
      description = descEl.text.trim();
    }

    // 剧照
    final stills = <String>[];
    for (final a in doc.querySelectorAll('.preview-images a.tile-item[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (href.startsWith('http')) stills.add(href);
    }
    // 预告片地址（登录后可能出现 video/data-url，或单独的预览接口）
    var trailerUrl = work.trailerUrl;
    final previewEl = doc.querySelector(
      '[data-movie-detail-target="previewVideo"], video#preview-video, video.preview-video',
    );
    if (previewEl != null) {
      final candidate =
          (previewEl.attributes['data-url'] ??
                  previewEl.attributes['data-preview-url'] ??
                  previewEl.attributes['src'] ??
                  '')
              .trim();
      if (candidate.startsWith('http') &&
          (candidate.contains('.m3u8') || candidate.contains('.mp4'))) {
        trailerUrl = candidate;
      } else if (candidate.isNotEmpty && cookie.trim().isNotEmpty) {
        try {
          final abs = Uri.parse(javdbBase).resolve(candidate).toString();
          final res = await _get(
            abs,
            cookie: cookie,
            userAgent: userAgent,
            referer: work.pageUrl,
          );
          if (res.ok && res.body.trim().startsWith('{')) {
            final data = jsonDecode(res.body);
            if (data is Map) {
              final url =
                  (data['url'] ?? data['video_url'] ?? data['src'] ?? '')
                      .toString()
                      .trim();
              if (url.isNotEmpty) trailerUrl = url;
            }
          }
        } catch (_) {}
      }
    }

    // 磁力链接
    final magnets = _parseJavDbMagnets(doc);
    // 评论（登录后可见；失败不影响详情其他内容）
    var reviews = work.reviews;
    final videoId = _javdbVideoIdFromUrl(work.pageUrl);
    if (videoId.isNotEmpty && cookie.trim().isNotEmpty) {
      try {
        final rev = await _get(
          '$javdbBase/v/$videoId/reviews/lastest',
          cookie: cookie,
          userAgent: userAgent,
          referer: work.pageUrl,
        );
        if (rev.ok) {
          final parsed = _parseJavDbReviews(rev.body);
          if (parsed.isNotEmpty) reviews = parsed;
        }
      } catch (_) {}
    }
    final csrf = extractJavDbCsrf(body);

    return work.copyWith(
      code: code,
      title: title,
      cover: cover,
      date: date,
      duration: duration,
      score: score,
      ratingCount: ratingCount,
      maker: maker,
      series: series,
      director: director,
      description: description,
      tags: tags.isEmpty ? work.tags : tags,
      actresses: actresses.isEmpty ? work.actresses : actresses,
      stills: stills.isEmpty ? work.stills : stills,
      trailerUrl: trailerUrl,
      magnets: magnets.isEmpty ? work.magnets : magnets,
      reviews: reviews,
      wantCount: wantCount,
      watchedCount: watchedCount,
      wantWatched: wantWatched,
      csrfToken: csrf,
    );
  }

  static List<JavMagnet> _parseJavDbMagnets(dom.Document doc) {
    final out = <JavMagnet>[];
    final seen = <String>{};
    final items = doc.querySelectorAll(
      '#magnets-content .item, .magnet-links .item',
    );
    for (final item in items) {
      final anchor = item.querySelector('a[href^="magnet:"]');
      if (anchor == null) continue;
      final href = (anchor.attributes['href'] ?? '').trim();
      if (href.isEmpty || !seen.add(href)) continue;
      final name = (item.querySelector('.name')?.text ?? anchor.text).trim();
      final meta = (item.querySelector('.meta')?.text ?? item.text).trim();
      final sizeMatch = RegExp(
        r'([\d.]+\s*(?:GB|MB|TB|KB))',
        caseSensitive: false,
      ).firstMatch(meta);
      final date = (item.querySelector('.date .time, .date')?.text ?? '')
          .trim();
      out.add(
        JavMagnet(
          name: name.isEmpty ? '磁力链接' : name,
          url: href,
          size: sizeMatch?.group(1)?.trim() ?? '',
          date: date,
        ),
      );
      if (out.length >= 40) break;
    }
    return out;
  }

  static List<JavReview> _parseJavDbReviews(String html) {
    final doc = html_parser.parse(html);
    final out = <JavReview>[];
    final nodes = doc.querySelectorAll(
      '.review-item, .review-item-container, .reviews .review, .review',
    );
    for (final node in nodes) {
      final contentEl = node.querySelector(
        '.review-item-content, .content, .review-content, p',
      );
      var content = (contentEl?.text ?? node.text).trim();
      content = content.replaceAll(RegExp(r'\s+'), ' ');
      if (content.isEmpty) continue;
      final author =
          (node
                      .querySelector(
                        '.review-item-author, .author, .username, .user, strong',
                      )
                      ?.text ??
                  '')
              .trim();
      final score =
          (node
                      .querySelector(
                        '.review-item-score, .score, .rating, .stars',
                      )
                      ?.text ??
                  '')
              .trim();
      final date =
          (node.querySelector('.review-item-date, .date, .time, time')?.text ??
                  '')
              .trim();
      out.add(
        JavReview(
          author: author,
          content: content.length > 400 ? content.substring(0, 400) : content,
          score: score.isEmpty
              ? ''
              : RegExp(r'\d+(?:\.\d+)?').firstMatch(score)?.group(0) ?? score,
          date: date,
        ),
      );
      if (out.length >= 20) break;
    }
    return out;
  }

  /// 解析任意作品为 JavDB 的视频 ID；非 JavDB 来源会先用番号搜索。
  static Future<String> resolveJavDbVideoId(
    JavWork work, {
    required String cookie,
    String userAgent = '',
  }) async {
    if (work.source == 'javdb' && work.javdbVideoId.isNotEmpty) {
      return work.javdbVideoId;
    }
    final code = work.displayCode;
    if (code.isEmpty) return '';
    final result = await searchJavDb(
      code,
      cookie: cookie,
      userAgent: userAgent,
    );
    for (final w in result.works) {
      if (normalizeJavCode(w.code) == normalizeJavCode(code) ||
          w.title.contains(code)) {
        return w.javdbVideoId;
      }
    }
    return result.works.isEmpty ? '' : result.works.first.javdbVideoId;
  }

  static Future<String> _javdbCsrfForVideo(
    String videoId, {
    required String cookie,
    String userAgent = '',
  }) async {
    final page = await _get(
      '$javdbBase/v/$videoId',
      cookie: cookie,
      userAgent: userAgent,
      referer: '$javdbBase/',
    );
    if (_looksLikeJavDbAuthWall(page)) throw const JavAuthRequiredException();
    if (!page.ok) {
      throw JavApiException('JavDB 页面获取失败（HTTP ${page.status}）');
    }
    return extractJavDbCsrf(page.body);
  }

  /// 同步 JavDB 账号的「想看」状态（服务端为切换式接口）。
  static Future<bool> toggleJavDbWantWatch(
    JavWork work, {
    required String cookie,
    String userAgent = '',
  }) async {
    if (cookie.trim().isEmpty) throw const JavAuthRequiredException();
    final videoId = await resolveJavDbVideoId(
      work,
      cookie: cookie,
      userAgent: userAgent,
    );
    if (videoId.isEmpty) {
      throw const JavApiException('在 JavDB 没有找到对应作品，无法同步想看状态');
    }
    final csrf = await _javdbCsrfForVideo(
      videoId,
      cookie: cookie,
      userAgent: userAgent,
    );
    final res = await _postForm(
      '$javdbBase/v/$videoId/reviews/want_to_watch',
      {'authenticity_token': csrf},
      cookie: cookie,
      userAgent: userAgent,
      csrfToken: csrf,
      referer: '$javdbBase/v/$videoId',
    );
    if (res.status == 401 ||
        res.status == 403 ||
        _looksLikeJavDbAuthWall(res)) {
      throw const JavAuthRequiredException();
    }
    if (res.status < 200 || res.status >= 400) {
      throw JavApiException('同步想看失败（HTTP ${res.status}）');
    }
    return !work.wantWatched;
  }

  /// 把作品加入 / 移出 JavDB 账号清单。
  static Future<void> saveJavDbVideoToList(
    JavWork work,
    JavListItem list, {
    bool checked = true,
    required String cookie,
    String userAgent = '',
  }) async {
    if (cookie.trim().isEmpty) throw const JavAuthRequiredException();
    if (list.id.isEmpty) {
      throw const JavApiException('这个清单缺少 ID，无法同步到 JavDB');
    }
    final videoId = await resolveJavDbVideoId(
      work,
      cookie: cookie,
      userAgent: userAgent,
    );
    if (videoId.isEmpty) {
      throw const JavApiException('在 JavDB 没有找到对应作品，无法存入清单');
    }
    final csrf = await _javdbCsrfForVideo(
      videoId,
      cookie: cookie,
      userAgent: userAgent,
    );
    final res = await _postForm(
      '$javdbBase/users/save_video_to_list',
      {
        'video_id': videoId,
        'list_id': list.id,
        'checked': checked ? 'true' : 'false',
        'authenticity_token': csrf,
      },
      cookie: cookie,
      userAgent: userAgent,
      csrfToken: csrf,
      referer: '$javdbBase/v/$videoId',
      jsonResponse: true,
    );
    if (res.status == 401 ||
        res.status == 403 ||
        _looksLikeJavDbAuthWall(res)) {
      throw const JavAuthRequiredException();
    }
    if (res.status < 200 || res.status >= 300) {
      throw JavApiException('存入清单失败（HTTP ${res.status}）');
    }
    try {
      final data = jsonDecode(res.body);
      if (data is Map && data['success'] == false) {
        throw JavApiException((data['message'] ?? '存入清单失败').toString());
      }
    } catch (e) {
      if (e is JavApiException) rethrow;
    }
  }

  /// 在 JavDB 账号里新建清单，并把当前作品直接放进去。
  static Future<void> createJavDbListWithWork(
    JavWork work,
    String name, {
    required String cookie,
    String userAgent = '',
  }) async {
    if (cookie.trim().isEmpty) throw const JavAuthRequiredException();
    final listName = name.trim();
    if (listName.isEmpty) throw const JavApiException('请输入清单名称');
    final videoId = await resolveJavDbVideoId(
      work,
      cookie: cookie,
      userAgent: userAgent,
    );
    if (videoId.isEmpty) {
      throw const JavApiException('在 JavDB 没有找到对应作品，无法创建清单');
    }
    final csrf = await _javdbCsrfForVideo(
      videoId,
      cookie: cookie,
      userAgent: userAgent,
    );
    final res = await _postForm(
      '$javdbBase/lists/remote_create',
      {'list[name]': listName, 'video_id': videoId, 'authenticity_token': csrf},
      cookie: cookie,
      userAgent: userAgent,
      csrfToken: csrf,
      referer: '$javdbBase/v/$videoId',
    );
    if (res.status == 401 ||
        res.status == 403 ||
        _looksLikeJavDbAuthWall(res)) {
      throw const JavAuthRequiredException();
    }
    if (res.status < 200 || res.status >= 300) {
      throw JavApiException('创建清单失败（HTTP ${res.status}）');
    }
  }

  static String _javdbListIdFromUrl(String url) {
    final raw = url.trim().replaceAll('&amp;', '&');
    if (raw.isEmpty) return '';
    if (raw.contains('/remove_list') || raw.contains('favorite_lists')) {
      return '';
    }
    final uri = Uri.tryParse(raw);
    final queryId = uri?.queryParameters['id']?.trim() ?? '';
    final path = uri?.path ?? '';
    // JavDB `/users/lists` 原始 HTML 里清单标题的 href 可能只是 `?id=xxx`
    // （相对于 /users/lists 的查询串），也可能带完整 list_detail 路径。
    final looksLikeListQuery =
        raw.contains('list_detail') ||
        raw.startsWith('?') ||
        (path.isEmpty && queryId.isNotEmpty) ||
        RegExp(r'^/?users/lists/?$').hasMatch(path) ||
        RegExp(r'^/?lists/?$').hasMatch(path);
    if (looksLikeListQuery) {
      if (queryId.isNotEmpty) return queryId;
      final m = RegExp(r'[?&](?:amp;)?id=([^&#]+)').firstMatch(raw);
      if (m != null) {
        final decoded = Uri.decodeComponent(m.group(1)!);
        if (decoded.isNotEmpty) return decoded;
      }
      if (raw.contains('list_detail')) return '';
    }
    final pathForId = uri?.path ?? raw;
    final m1 = RegExp(r'/(?:users/)?lists/([^/?#]+)').firstMatch(pathForId);
    if (m1 != null) {
      final id = m1.group(1)!;
      return id == 'new' ? '' : id;
    }
    final m2 = RegExp(r'/list/([^/?#]+)').firstMatch(pathForId);
    return m2?.group(1) ?? '';
  }

  static List<JavListItem> parseJavDbListsHtml(
    String body, {
    String sourceUrl = '$javdbBase/users/lists',
  }) {
    final doc = html_parser.parse(body);
    final lists = <JavListItem>[];
    final seen = <String>{};

    void addAnchor(dom.Element anchor, dom.Element? container) {
      final href = (anchor.attributes['href'] ?? '').trim();
      if (href.isEmpty) return;
      final resolvedHref = href.replaceAll('&amp;', '&');
      final id = _javdbListIdFromUrl(resolvedHref);
      if (id.isEmpty) return;
      if (!seen.add(id)) return;
      final canonical =
          '$javdbBase/users/list_detail?id=${Uri.encodeQueryComponent(id)}';

      final nameEl =
          container?.querySelector('strong.list-name') ??
          container?.querySelector('.list-name') ??
          anchor.querySelector('strong.list-name') ??
          anchor.querySelector('.list-name');
      var title = (nameEl?.text ?? anchor.text)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (title.isEmpty) title = (anchor.attributes['title'] ?? '').trim();
      final titleCount = RegExp(r'(\d+)\s*部').firstMatch(title);
      if (titleCount != null) {
        title = title.replaceAll(titleCount.group(0)!, '').trim();
      }
      title = title.replaceAll(RegExp(r'\s*[\(（]\d+[\)）]\s*$'), '').trim();
      if (title.isEmpty) title = '清单 $id';
      if (title.length > 80) title = title.substring(0, 80);

      final metaText =
          container?.querySelector('span.meta')?.text ??
          container?.querySelector('.meta')?.text ??
          anchor.parent?.text ??
          '';
      final count =
          RegExp(r'(\d+)\s*部(?:影片)?').firstMatch(metaText)?.group(1) ??
          titleCount?.group(1) ??
          '';
      lists.add(JavListItem(title: title, url: canonical, count: count));
    }

    final containers = <dom.Element>[];
    for (final selector in [
      '#lists .list-item',
      '#lists > ul > li',
      '#lists li',
      '.list-item',
    ]) {
      for (final item in doc.querySelectorAll(selector)) {
        if (!containers.contains(item)) containers.add(item);
      }
    }
    for (final item in containers) {
      dom.Element? matched;
      for (final a in item.querySelectorAll('a[href]')) {
        if (_javdbListIdFromUrl(a.attributes['href'] ?? '').isNotEmpty) {
          matched = a;
          break;
        }
      }
      if (matched != null) addAnchor(matched, item);
    }

    // 兼容站点改版后不再使用 .list-item 或其他容器类名的情况。
    for (final a in doc.querySelectorAll('a[href]')) {
      final id = _javdbListIdFromUrl(a.attributes['href'] ?? '');
      if (id.isEmpty || seen.contains(id)) continue;
      addAnchor(a, a.parent);
    }
    return lists;
  }

  static int _javdbListsMaxPage(
    String body, {
    String sourceUrl = '$javdbBase/users/lists',
  }) {
    final doc = html_parser.parse(body);
    final base = Uri.tryParse(sourceUrl);
    var maxPage = 1;
    void inspect(String href) {
      final raw = href.replaceAll('&amp;', '&').trim();
      if (raw.isEmpty) return;
      final uri = base?.resolve(raw) ?? Uri.tryParse(raw);
      if (uri == null) return;
      final path = uri.path;
      if (path != '/users/lists' &&
          path != '/users/lists/' &&
          path != '/lists' &&
          path != '/lists/') {
        return;
      }
      final page = int.tryParse(uri.queryParameters['page'] ?? '');
      if (page != null && page > maxPage) maxPage = page;
    }

    for (final a in doc.querySelectorAll('a[href]')) {
      inspect(a.attributes['href'] ?? '');
    }
    final next = doc.querySelector('a.pagination-next[href]');
    if (next != null) inspect(next.attributes['href'] ?? '');
    return maxPage;
  }

  static Future<List<JavListItem>> fetchJavDbLists({
    required String cookie,
    String userAgent = '',
  }) async {
    if (cookie.trim().isEmpty) throw const JavAuthRequiredException();
    final page = await _get(
      '$javdbBase/users/lists',
      cookie: cookie,
      userAgent: userAgent,
      referer: '$javdbBase/',
    );
    if (_looksLikeJavDbAuthWall(page)) {
      throw const JavAuthRequiredException();
    }
    if (!page.ok) {
      throw JavApiException('JavDB 我的清单获取失败（HTTP ${page.status}）');
    }
    final firstLists = parseJavDbListsHtml(
      page.body,
      sourceUrl: '$javdbBase/users/lists',
    );
    final looksLikeIndexPage =
        page.body.contains('id="lists"') ||
        page.body.contains("id='lists'") ||
        page.body.contains('list-name') ||
        firstLists.isNotEmpty;
    if (firstLists.isEmpty && !looksLikeIndexPage) {
      // 不能把“登录重定向/验证页/改版页”直接当成空清单覆盖本地快照。
      throw const JavApiException(
        'JavDB 我的清单页面未返回清单列表，请重新登录或完成 Cloudflare 验证后重试',
      );
    }
    final maxPage = _javdbListsMaxPage(
      page.body,
      sourceUrl: '$javdbBase/users/lists',
    );
    if (maxPage <= 1 || firstLists.isEmpty) return firstLists;

    // 账号清单可能分多页：并发拉取剩余页，单页失败时保留已拿到的清单。
    final lastPage = maxPage > 9 ? 9 : maxPage;
    final futures = <Future<List<JavListItem>>>[];
    for (var p = 2; p <= lastPage; p++) {
      final pageNo = p;
      futures.add(() async {
        try {
          final extra = await _get(
            '$javdbBase/users/lists?page=$pageNo',
            cookie: cookie,
            userAgent: userAgent,
            referer: '$javdbBase/users/lists',
          );
          if (!extra.ok || _looksLikeJavDbAuthWall(extra)) {
            return const <JavListItem>[];
          }
          return parseJavDbListsHtml(
            extra.body,
            sourceUrl: '$javdbBase/users/lists?page=$pageNo',
          );
        } catch (_) {
          return const <JavListItem>[];
        }
      }());
    }
    if (futures.isEmpty) return firstLists;
    final extraPages = await Future.wait(futures);
    final merged = <JavListItem>[];
    final seenUrls = <String>{};
    for (final item in [...firstLists, ...extraPages.expand((e) => e)]) {
      if (seenUrls.add(item.url)) merged.add(item);
    }
    return merged;
  }

  static Future<JavPageResult> fetchJavDbListWorks(
    JavListItem list, {
    required String cookie,
    String userAgent = '',
    int page = 1,
  }) async {
    final uri = Uri.parse(list.url);
    final params = Map<String, String>.from(uri.queryParameters);
    if (page > 1) params['page'] = '$page';
    final url = uri
        .replace(queryParameters: params.isEmpty ? null : params)
        .toString();
    return fetchJavDbPage(url, cookie: cookie, userAgent: userAgent);
  }

  // ---------------------------------------------------------------------------
  // JavLib
  // ---------------------------------------------------------------------------

  static JavPageResult parseJavLibList(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final works = <JavWork>[];
    final seen = <String>{};
    final baseUri = Uri.parse(sourceUrl);
    for (final el in doc.querySelectorAll('.video')) {
      final anchor =
          el.querySelector('a[href*="?v="]') ??
          el.querySelector('a[href*="v="]') ??
          el.querySelector('a[href]');
      if (anchor == null) continue;
      final href = anchor.attributes['href'] ?? '';
      if (href.isEmpty) continue;
      final pageUrl = baseUri.resolve(href.replaceAll('&amp;', '&')).toString();
      final img = el.querySelector('img');
      var cover =
          (img?.attributes['src'] ??
                  img?.attributes['data-src'] ??
                  img?.attributes['data-original'] ??
                  '')
              .trim();
      if (cover.startsWith('//')) {
        cover = 'https:$cover';
      } else if (cover.isNotEmpty && !cover.startsWith('http')) {
        cover = baseUri.resolve(cover).toString();
      }
      var code = (el.querySelector('.id')?.text ?? '').trim();
      var title = (el.querySelector('.title')?.text ?? '').trim();
      if (title.isEmpty) title = (anchor.attributes['title'] ?? '').trim();
      if (code.isEmpty) {
        final m = RegExp(r'([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)').firstMatch(title);
        code = m?.group(1) ?? '';
      }
      code = code.toUpperCase();
      final vid = _javlibIdFromUrl(pageUrl);
      final id = 'javlib:${vid.isEmpty ? code : vid}';
      if (!seen.add(id)) continue;
      final score = (el.querySelector('.score, .review')?.text ?? '').trim();
      works.add(
        JavWork(
          id: id,
          source: 'javlib',
          code: code,
          title: title,
          cover: cover,
          pageUrl: pageUrl,
          score: score,
        ),
      );
    }
    if (works.isEmpty && _hasJavLibDetail(doc)) {
      final single = parseJavLibDetail(
        body,
        sourceUrl,
        fallback: JavWork.empty,
      );
      if (single.id.isNotEmpty && single.title.isNotEmpty) {
        works.add(single);
      }
    }
    final next = _javlibNextPageUrl(doc, sourceUrl);
    return JavPageResult(works: works, nextPageUrl: next, sourceUrl: sourceUrl);
  }

  static bool _hasJavLibDetail(dom.Document doc) {
    return doc.querySelector('#video_title') != null ||
        doc.querySelector('#video_jacket') != null ||
        doc.querySelector('#video_id') != null;
  }

  static String _javlibIdFromUrl(String url) {
    try {
      final uri = Uri.parse(url);
      final v = uri.queryParameters['v'];
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {}
    return '';
  }

  static String _javlibNextPageUrl(dom.Document doc, String sourceUrl) {
    final anchors = doc.querySelectorAll('a[href*="page="]');
    if (anchors.isEmpty) return '';
    final base = Uri.parse(sourceUrl);
    final currentPage = int.tryParse(base.queryParameters['page'] ?? '') ?? 1;
    int best = currentPage;
    String bestHref = '';
    for (final a in anchors) {
      final href = a.attributes['href'] ?? '';
      if (href.isEmpty) continue;
      final m = RegExp(r'[?&]page=(\d+)').firstMatch(href);
      if (m == null) continue;
      final n = int.tryParse(m.group(1)!) ?? 0;
      if (n > currentPage && (bestHref.isEmpty || n < best)) {
        best = n;
        bestHref = href;
      }
    }
    if (bestHref.isEmpty) return '';
    return base.resolve(bestHref).toString();
  }

  static JavWork parseJavLibDetail(
    String body,
    String sourceUrl, {
    required JavWork fallback,
  }) {
    final doc = html_parser.parse(body);
    final vid = _javlibIdFromUrl(sourceUrl);
    var code = (doc.querySelector('#video_id .text')?.text ?? '').trim();
    if (code.isEmpty) {
      code = fallback.code;
    }
    if (code.isEmpty) {
      final titleText = (doc.querySelector('#video_title')?.text ?? '').trim();
      final m = RegExp(
        r'([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)',
      ).firstMatch(titleText);
      code = m?.group(1) ?? '';
    }
    code = code.toUpperCase();

    var title =
        (doc.querySelector('#video_title h3')?.text ??
                doc.querySelector('#video_title a')?.text ??
                doc.querySelector('#video_title')?.text ??
                '')
            .trim();
    if (title.isEmpty) title = fallback.title;
    title = title.replaceAll(RegExp(r'\s+'), ' ');
    final img =
        doc.querySelector('#video_jacket_img') ??
        doc.querySelector('#video_jacket img');
    var cover =
        (img?.attributes['src'] ??
                img?.attributes['data-src'] ??
                fallback.cover)
            .trim();
    if (cover.startsWith('//')) cover = 'https:$cover';

    String textOf(String id) =>
        (doc.querySelector('#$id .text') ?? doc.querySelector('#$id'))?.text
            .trim() ??
        '';

    final date = textOf('video_date');
    final duration = textOf('video_length');
    final maker = textOf('video_maker');
    final director = textOf('video_director');
    final series =
        doc
            .querySelector('#video_series .text a, #video_series .text')
            ?.text
            .trim() ??
        '';
    final actresses = doc
        .querySelectorAll(
          '#video_actor .text a, #video_cast .text a, #video_actor .text',
        )
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty && e != '----')
        .toSet()
        .toList(growable: false);
    final tags = doc
        .querySelectorAll('#video_genres .text a, #video_genres a')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final scoreText =
        (doc.querySelector('#video_review .score') ??
                doc.querySelector('#video_review'))
            ?.text
            .trim() ??
        '';
    final score =
        RegExp(r'(\d+(?:\.\d+)?)').firstMatch(scoreText)?.group(1) ?? '';
    final desc =
        (doc.querySelector('#video_desc')?.text ??
                doc.querySelector('#video_description')?.text ??
                '')
            .trim();

    // JavLib 评论（页面上的短评 / 讨论区，能抓到就展示）。
    final reviews = <JavReview>[];
    for (final node in doc.querySelectorAll(
      '#video_comments .comment, #video_comments .item, .comment-list .comment, #video_comment .comment',
    )) {
      final content =
          (node.querySelector('.comment-content, .content, p')?.text ??
                  node.text)
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
      if (content.isEmpty) continue;
      final author =
          (node.querySelector('.comment-author, .author, .name')?.text ?? '')
              .trim();
      final dateText =
          (node.querySelector('.comment-date, .date, .time')?.text ?? '')
              .trim();
      reviews.add(
        JavReview(
          author: author,
          content: content.length > 400 ? content.substring(0, 400) : content,
          date: dateText,
        ),
      );
      if (reviews.length >= 20) break;
    }

    final id = 'javlib:${vid.isEmpty ? code : vid}';
    return JavWork(
      id: id.isEmpty || id == 'javlib:' ? fallback.id : id,
      source: 'javlib',
      code: code,
      title: title,
      cover: cover,
      pageUrl: sourceUrl,
      date: date,
      duration: duration,
      score: score,
      maker: maker,
      series: series,
      director: director,
      description: desc.isEmpty ? fallback.description : desc,
      tags: tags.isEmpty ? fallback.tags : tags,
      actresses: actresses.isEmpty ? fallback.actresses : actresses,
      stills: fallback.stills,
      trailerUrl: fallback.trailerUrl,
      magnets: fallback.magnets,
      reviews: reviews.isEmpty ? fallback.reviews : reviews,
      wantCount: fallback.wantCount,
      watchedCount: fallback.watchedCount,
      wantWatched: fallback.wantWatched,
      csrfToken: fallback.csrfToken,
    );
  }

  static JavWork parseJavLibDetailWithFallback(
    String body,
    String sourceUrl,
    JavWork fallback,
  ) => parseJavLibDetail(body, sourceUrl, fallback: fallback);

  // ---------------------------------------------------------------------------
  // MissAV
  // ---------------------------------------------------------------------------

  /// MissAV 的 HTML 请求：先走 Dart HTTP，遇到 Cloudflare 挑战时自动切换到
  /// 隐藏 WebView 桥（浏览器内核 + HTTP/2），解决搜索、详情、翻页被 403 的问题。
  static Future<_HttpPage> _getMissAv(String url) async {
    final session = await JavCloudflareSession.read(
      JavCloudflareSession.siteMissav,
    );
    try {
      final direct = await _get(
        url,
        referer: '$missavBase/',
        cookie: session.cookie.isEmpty ? null : session.cookie,
        userAgent: session.userAgent.isEmpty ? null : session.userAgent,
        timeoutSeconds: 6,
      );
      if (direct.ok && !direct.isCloudflare) return direct;
    } catch (_) {
      // 继续尝试 WebView 桥。
    }
    final bridged = await MissAvBridge.instance.tryFetch(url);
    if (bridged != null && bridged.body.trim().isNotEmpty) {
      return _HttpPage(
        status: bridged.status == 0 ? 200 : bridged.status,
        url: bridged.url,
        body: bridged.body,
      );
    }
    throw const JavApiException('MissAV 被 Cloudflare 拦截，请先打开一次 MissAV 验证页或重试');
  }

  static Future<JavPageResult> fetchMissavHome({int page = 1}) async {
    final url = page <= 1
        ? '$missavBase/dm247/cn/new'
        : '$missavBase/dm540/cn/new?page=$page';
    final http = await _getMissAv(url);
    if (!http.ok) {
      throw JavApiException('MissAV 请求失败（HTTP ${http.status}）');
    }
    return parseMissavList(http.body, http.url);
  }

  static Future<JavPageResult> fetchMissavUrl(String url) async {
    final http = await _getMissAv(url);
    if (!http.ok) {
      throw JavApiException('MissAV 请求失败（HTTP ${http.status}）');
    }
    return parseMissavList(http.body, http.url);
  }

  static Future<JavPageResult> searchMissav(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const JavPageResult(works: []);
    final url = '$missavSearchRoot/${Uri.encodeComponent(q)}';
    final http = await _getMissAv(url);
    if (!http.ok) {
      throw JavApiException('MissAV 搜索失败（HTTP ${http.status}）');
    }
    return parseMissavList(http.body, http.url);
  }

  static JavPageResult parseMissavList(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final works = <JavWork>[];
    final seen = <String>{};
    final baseUri = Uri.parse(sourceUrl);
    var nodes = doc.querySelectorAll('div.thumbnail');
    if (nodes.isEmpty) nodes = doc.querySelectorAll('.thumbnail');
    for (final el in nodes) {
      final anchor = el.querySelector('a[href]');
      if (anchor == null) continue;
      final href = anchor.attributes['href'] ?? '';
      if (href.isEmpty) continue;
      final pageUrl = baseUri.resolve(href).toString();
      final img = el.querySelector('img');
      var cover = (img?.attributes['data-src'] ?? img?.attributes['src'] ?? '')
          .trim();
      if (cover.startsWith('data:image')) {
        cover = (img?.attributes['data-src'] ?? '').trim();
      }
      if (cover.startsWith('//')) cover = 'https:$cover';
      final titleAnchor =
          el.querySelector('div.my-2 a') ??
          el.querySelector('a[alt]') ??
          anchor;
      var title = (titleAnchor.text.trim().isNotEmpty
          ? titleAnchor.text.trim()
          : (img?.attributes['alt'] ?? '').trim());
      title = title.replaceAll(RegExp(r'\s+'), ' ');
      var code = _missavCodeFromUrl(pageUrl);
      if (code.isEmpty) {
        final m = RegExp(r'([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)').firstMatch(title);
        code = m?.group(1) ?? '';
      }
      code = code.toUpperCase();
      if (code.isEmpty) continue;
      final id = 'missav:$code';
      if (!seen.add(id)) continue;
      // 去掉标题开头的番号，卡片上单独展示番号。
      var cleanTitle = title;
      if (cleanTitle.toUpperCase().startsWith(code)) {
        cleanTitle = cleanTitle.substring(code.length).trim();
      }
      if (cleanTitle.isEmpty) cleanTitle = title;
      String duration = '';
      final durSpan = el.querySelector('span');
      if (durSpan != null) {
        final m = RegExp(r'\d{1,2}:\d{2}(?::\d{2})?').firstMatch(durSpan.text);
        if (m != null) duration = m.group(0)!;
      }
      works.add(
        JavWork(
          id: id,
          source: 'missav',
          code: code,
          title: cleanTitle,
          cover: cover,
          pageUrl: pageUrl,
          duration: duration,
        ),
      );
    }
    String next = '';
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = a.attributes['href'] ?? '';
      if (!href.contains('page=')) continue;
      final rel = (a.attributes['rel'] ?? '').toLowerCase();
      final text = a.text.trim().toLowerCase();
      final cls = (a.attributes['class'] ?? '').toLowerCase();
      if (rel == 'next' ||
          text == '下一页' ||
          text == 'next' ||
          text.contains('»') ||
          cls.contains('next')) {
        next = baseUri.resolve(href).toString();
        break;
      }
    }
    return JavPageResult(works: works, nextPageUrl: next, sourceUrl: sourceUrl);
  }

  static String _missavCodeFromUrl(String url) {
    try {
      final uri = Uri.parse(url);
      if (uri.pathSegments.isEmpty) return '';
      final seg = uri.pathSegments.last.trim();
      if (seg.isEmpty) return '';
      final upper = seg.toUpperCase();
      if (RegExp(r'^[A-Z0-9]+-[A-Z0-9]+$').hasMatch(upper)) return upper;
      if (RegExp(r'^[A-Z]{2,}\d{3,}$').hasMatch(upper)) return upper;
      return '';
    } catch (_) {
      return '';
    }
  }

  /// 抓取 MissAV 详情并解析可播放的 HLS 地址。
  static Future<JavDetailData> fetchMissavDetail(JavWork work) async {
    var url = work.pageUrl.trim();
    if (url.isEmpty) {
      final code = normalizeJavCode(work.code).toLowerCase();
      url = '$missavBase/dm247/cn/${Uri.encodeComponent(code)}';
    }
    final http = await _getMissAv(url);
    if (!http.ok) {
      throw JavApiException('MissAV 详情获取失败（HTTP ${http.status}）');
    }
    final data = parseMissavDetailHtml(http.body, http.url, work);
    if (data.playlist != null) cacheMissavDetail(data);
    return data;
  }

  static JavDetailData parseMissavDetailHtml(
    String body,
    String sourceUrl,
    JavWork fallback,
  ) {
    final doc = html_parser.parse(body);
    final ogTitle = _metaContent(doc, 'og:title') ?? '';
    var code = _missavCodeFromUrl(sourceUrl);
    if (code.isEmpty) code = fallback.code;
    var title = ogTitle.trim();
    if (title.isEmpty) {
      title = doc.querySelector('title')?.text.trim() ?? fallback.title;
    }
    if (title.toUpperCase().startsWith(code) && title.length > code.length) {
      title = title.substring(code.length).trim();
    }
    final cover = (_metaContent(doc, 'og:image') ?? fallback.cover).trim();
    final description =
        (_metaContent(doc, 'description') ??
                _metaContent(doc, 'og:description') ??
                fallback.description)
            .trim();
    final keywordsRaw = _metaContent(doc, 'keywords') ?? '';
    final keywords = keywordsRaw
        .split(RegExp(r'[,，]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    final actresses = doc
        .querySelectorAll('meta[property="og:video:actor"]')
        .map((e) => (e.attributes['content'] ?? '').trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final date = _metaContent(doc, 'og:video:release_date') ?? fallback.date;
    var duration = fallback.duration;
    final durationSeconds = int.tryParse(
      _metaContent(doc, 'og:video:duration') ?? '',
    );
    if (duration.isEmpty && durationSeconds != null && durationSeconds > 0) {
      final h = durationSeconds ~/ 3600;
      final m = (durationSeconds % 3600) ~/ 60;
      final s = durationSeconds % 60;
      duration = h > 0
          ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
          : '$m:${s.toString().padLeft(2, '0')}';
    }
    final playlist = extractMissavPlaylist(body, sourceUrl, title: title);
    final enriched = JavWork(
      id: 'missav:${code.toUpperCase()}',
      source: 'missav',
      code: code.toUpperCase(),
      title: title.isEmpty ? fallback.title : title,
      cover: cover.isEmpty ? fallback.cover : cover,
      pageUrl: sourceUrl,
      date: date,
      duration: duration,
      score: fallback.score,
      ratingCount: fallback.ratingCount,
      maker: keywords.isNotEmpty ? keywords.last : fallback.maker,
      series: fallback.series,
      director: fallback.director,
      description: description,
      tags: keywords.isEmpty ? fallback.tags : keywords,
      actresses: actresses.isEmpty ? fallback.actresses : actresses,
      stills: fallback.stills,
      trailerUrl: fallback.trailerUrl,
      magnets: fallback.magnets,
      reviews: fallback.reviews,
      wantCount: fallback.wantCount,
      watchedCount: fallback.watchedCount,
      wantWatched: fallback.wantWatched,
      csrfToken: fallback.csrfToken,
    );
    return JavDetailData(work: enriched, playlist: playlist);
  }

  static String? _metaContent(dom.Document doc, String key) {
    final el =
        doc.querySelector('meta[property="$key"]') ??
        doc.querySelector('meta[name="$key"]');
    final value = el?.attributes['content']?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// 解码 MissAV 详情页的 Dean Edwards packer，取出 playlist.m3u8。
  static JavPlaylistInfo? extractMissavPlaylist(
    String body,
    String pageUrl, {
    String title = '',
  }) {
    final decoded = unpackMissavScript(body);
    final sourceMap = <String, String>{};
    String playlistUrl = '';

    if (decoded.isNotEmpty) {
      final assign = RegExp(r'''([A-Za-z_$][\w$]*)\s*=\s*['"]([^'"]+)['"]''');
      for (final m in assign.allMatches(decoded)) {
        final variable = m.group(1)!;
        var value = m.group(2)!.replaceAll(r'\/', '/').trim();
        if (value.startsWith('//')) value = 'https:$value';
        if (!value.startsWith('http')) continue;
        if (value.contains('.m3u8')) {
          sourceMap[variable] = value;
          if (value.contains('playlist.m3u8')) {
            playlistUrl = value;
          }
        }
      }
      if (playlistUrl.isEmpty && sourceMap.isNotEmpty) {
        playlistUrl = sourceMap.values.first;
      }
    }
    if (playlistUrl.isEmpty) {
      // 有些页面不做 packer，直接把地址放在 video source / script 里。
      final plain = body.replaceAll(r'\/', '/');
      final m3u = RegExp(
        r'''https?://[^"'\s<>\\]+\.m3u8[^"'\s<>\\]*''',
      ).firstMatch(plain);
      if (m3u != null) playlistUrl = m3u.group(0)!;
    }
    if (playlistUrl.isEmpty) return null;
    return JavPlaylistInfo(
      playlistUrl: playlistUrl,
      sourceMap: sourceMap,
      referer: pageUrl,
      title: title,
    );
  }

  static String unpackMissavScript(String body) {
    // eval(function(p,a,c,k,e,d){...}('...',17,17,'...'.split('|'),0,{}))
    final pattern = RegExp(
      r"""eval\(function\(p,a,c,k,e,[a-z]\)\{.*?\}\('((?:\\.|[^'])*)',(\d+),(\d+),'((?:\\.|[^'])*)'\.split\('\|'\)""",
      dotAll: true,
    );
    final match = pattern.firstMatch(body);
    if (match == null) return '';
    var payload = _unescapeJsString(match.group(1)!);
    final radix = int.tryParse(match.group(2)!) ?? 36;
    final count = int.tryParse(match.group(3)!) ?? 0;
    final rawWords = _unescapeJsString(match.group(4)!);
    var words = rawWords.split('|');
    if (words.length < count) {
      words = [...words];
    }
    return payload.replaceAllMapped(RegExp(r'\b[a-zA-Z0-9]+\b'), (m) {
      final token = m.group(0)!;
      final index = int.tryParse(token, radix: radix);
      if (index == null) return token;
      if (index >= 0 && index < words.length) {
        final word = words[index];
        if (word.isNotEmpty) return word;
      }
      return token;
    });
  }

  static String _unescapeJsString(String input) {
    return input
        .replaceAll(r"\'", "'")
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', '\\')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', '\r')
        .replaceAll(r'\t', '\t');
  }

  /// 解析 master playlist 的清晰度分支，并按设备/用户选择挑出一条流。
  static Future<JavStreamSelection> pickMissavStream(
    JavPlaylistInfo playlist, {
    String quality = 'auto',
    String pageUrl = '',
  }) async {
    final referer = playlist.referer.isNotEmpty
        ? playlist.referer
        : pageUrl.isNotEmpty
        ? pageUrl
        : '$missavBase/';
    List<JavStreamVariant> variants = const [];
    try {
      final http = await _get(playlist.playlistUrl, referer: referer);
      if (http.ok) {
        variants = parseHlsVariants(http.body, playlist.playlistUrl);
      }
    } catch (_) {
      // 获取 master 失败时直接交给播放器播放原 playlist。
    }
    if (variants.isEmpty) {
      return JavStreamSelection(
        url: playlist.playlistUrl,
        label: quality == 'auto' ? '自动' : quality.toUpperCase(),
        playlistUrl: playlist.playlistUrl,
        referer: referer,
      );
    }
    final sorted = [...variants]..sort((a, b) => b.height.compareTo(a.height));
    final isDesktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final requested = quality.toLowerCase().trim();
    int targetHeight;
    if (requested == 'auto' || requested.isEmpty) {
      targetHeight = isDesktop ? sorted.first.height : 720;
    } else {
      targetHeight =
          int.tryParse(requested.replaceAll(RegExp(r'[^0-9]'), '')) ??
          (isDesktop ? sorted.first.height : 720);
    }
    final exact = sorted.where((v) => v.height == targetHeight).toList();
    if (exact.isNotEmpty) {
      return JavStreamSelection(
        url: exact.first.url,
        label: exact.first.label,
        playlistUrl: playlist.playlistUrl,
        variants: sorted,
        referer: referer,
      );
    }
    // 无精确清晰度：优先选不高于目标的最大档；没有则选最接近的一档。
    final below = sorted
        .where((v) => v.height > 0 && v.height <= targetHeight)
        .toList();
    final chosen = below.isNotEmpty
        ? below.first
        : sorted.reduce(
            (a, b) =>
                (a.height - targetHeight).abs() <=
                    (b.height - targetHeight).abs()
                ? a
                : b,
          );
    return JavStreamSelection(
      url: chosen.url,
      label: chosen.label,
      playlistUrl: playlist.playlistUrl,
      variants: sorted,
      referer: referer,
    );
  }

  static List<JavStreamVariant> parseHlsVariants(
    String body,
    String playlistUrl,
  ) {
    final lines = body
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final base = Uri.parse(playlistUrl);
    final variants = <JavStreamVariant>[];
    final seen = <String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final res = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
      final height = int.tryParse(res?.group(2) ?? '') ?? 0;
      String? uri;
      for (var j = i + 1; j < lines.length; j++) {
        if (lines[j].startsWith('#')) continue;
        uri = lines[j];
        break;
      }
      if (uri == null || uri.isEmpty) continue;
      final full = base.resolve(uri).toString();
      if (!seen.add(full)) continue;
      final label = height > 0 ? '${height}P' : '自动';
      variants.add(JavStreamVariant(url: full, height: height, label: label));
    }
    return variants;
  }

  /// 供随机播放等场景直接拿可播流；优先按番号直达 MissAV 详情页，
  /// 未命中时再退回搜索，整体只需 1~2 个请求并带 8 分钟缓存。
  static Future<JavDetailData> resolveMissavForCode(String code) async {
    final target = normalizeJavCode(code);
    if (target.isEmpty) {
      throw const JavApiException('缺少番号，无法在 MissAV 识别');
    }
    final cached = cachedMissavDetail(target);
    if (cached != null) return cached;
    try {
      final direct = await fetchMissavDetail(
        JavWork(
          id: 'missav:$target',
          source: 'missav',
          code: target,
          title: '',
        ),
      );
      if (direct.playlist != null) return direct;
    } catch (_) {
      // 直达链接不可用时再搜索。
    }
    final result = await searchMissav(target);
    if (result.works.isEmpty) {
      throw JavApiException('MissAV 未找到番号 $target');
    }
    JavWork? match;
    for (final w in result.works) {
      if (normalizeJavCode(w.code) == target ||
          normalizeJavCode(w.title).contains(target)) {
        match = w;
        break;
      }
    }
    match ??= result.works.first;
    return fetchMissavDetail(match);
  }

  /// 按标题在 MissAV 中寻找最匹配的作品（供 IRMLAB 等没有标准番号的详情页使用）。
  static Future<JavWork?> findMissavForTitle(String title) async {
    final query = _simplifyMissavTitleQuery(title);
    if (query.isEmpty) return null;
    var result = await searchMissav(query);
    if (result.works.isEmpty && query != title.trim()) {
      result = await searchMissav(title.trim());
    }
    if (result.works.isEmpty) return null;
    final qTokens = _missavTitleTokens(title);
    JavWork? best;
    var bestScore = 0;
    for (final w in result.works) {
      final candidate = w.title.toLowerCase();
      var score = 0;
      for (final token in qTokens) {
        if (candidate.contains(token)) score += token.length;
      }
      if (score > bestScore) {
        bestScore = score;
        best = w;
      }
    }
    return best ?? result.works.first;
  }

  static Future<JavDetailData> resolveMissavForTitle(String title) async {
    final match = await findMissavForTitle(title);
    if (match == null) {
      throw JavApiException('MissAV 未找到：${title.trim()}');
    }
    return fetchMissavDetail(match);
  }

  static String _simplifyMissavTitleQuery(String title) {
    var text = title
        .replaceAll(RegExp(r'[\[\]()（）【】|_]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.length > 80) text = text.substring(0, 80).trim();
    return text;
  }

  static Set<String> _missavTitleTokens(String raw) {
    final text = raw.toLowerCase();
    final out = <String>{};
    for (final m in RegExp(r'[a-z0-9]{2,}').allMatches(text)) {
      out.add(m.group(0)!);
    }
    for (final m in RegExp(
      r'[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]{2,}',
    ).allMatches(text)) {
      final run = m.group(0)!;
      for (var i = 0; i < run.length - 1; i++) {
        out.add(run.substring(i, i + 2));
      }
    }
    return out;
  }

  /// 详情页片源指示灯用：绿色代表能找到片源，红色代表找不到。
  static Future<JavDetailData?> checkMissavAvailable(String code) async {
    try {
      final data = await resolveMissavForCode(code);
      return data.playlist == null ? null : data;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // 自定义站源（输入网址 → 本地 JSON 源文件 → 通用列表解析）
  // ---------------------------------------------------------------------------

  static String customSearchUrl(JavCustomSource source, String query) {
    final q = query.trim();
    final template = source.searchTemplate.trim();
    if (template.isNotEmpty) {
      return template.replaceAll('{query}', Uri.encodeComponent(q));
    }
    if (source.url.contains('{query}')) {
      return source.url.replaceAll('{query}', Uri.encodeComponent(q));
    }
    if (q.isEmpty) return source.url;
    final uri = Uri.parse(source.url);
    final params = Map<String, String>.from(uri.queryParameters)..['s'] = q;
    return uri.replace(queryParameters: params).toString();
  }

  static Future<JavPageResult> fetchCustomSource(
    JavCustomSource source, {
    String query = '',
    String pageUrl = '',
  }) async {
    final url = pageUrl.trim().isNotEmpty
        ? pageUrl
        : customSearchUrl(source, query);
    final page = await _get(url, referer: source.url);
    if (!page.ok) {
      throw JavApiException('${source.name} 请求失败（HTTP ${page.status}）');
    }
    return parseCustomList(
      page.body,
      page.url,
      sourceId: source.id,
      sourceName: source.name,
      baseUrl: source.url,
    );
  }

  static JavPageResult parseCustomList(
    String body,
    String sourceUrl, {
    String sourceId = 'custom',
    String sourceName = '自定义源',
    String baseUrl = '',
  }) {
    final doc = html_parser.parse(body);
    final base = Uri.tryParse(sourceUrl) ?? Uri.tryParse(baseUrl);
    final works = <JavWork>[];
    final seen = <String>{};
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (href.isEmpty ||
          href.startsWith('#') ||
          href.startsWith('javascript:') ||
          href.startsWith('mailto:')) {
        continue;
      }
      final img = a.querySelector('img');
      final hasMedia = img != null || a.querySelector('video') != null;
      if (!hasMedia) continue;
      final full = base == null ? href : base.resolve(href).toString();
      if (!full.startsWith('http')) continue;
      if (!seen.add(full)) continue;
      var title = (img?.attributes['alt'] ?? a.attributes['title'] ?? a.text)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (title.isEmpty) {
        final segs = Uri.tryParse(full)?.pathSegments ?? const <String>[];
        title = segs.isEmpty ? '未命名' : segs.last;
      }
      var cover =
          (img?.attributes['data-src'] ??
                  img?.attributes['data-original'] ??
                  img?.attributes['src'] ??
                  '')
              .trim();
      if (cover.startsWith('data:')) {
        cover = (img?.attributes['data-src'] ?? '').trim();
      }
      if (cover.startsWith('//')) cover = 'https:$cover';
      if (cover.isNotEmpty && !cover.startsWith('http') && base != null) {
        cover = base.resolve(cover).toString();
      }
      final codeMatch =
          RegExp(r'([A-Za-z0-9]{2,}(?:-[A-Za-z0-9]+)+)').firstMatch(title) ??
          RegExp(
            r'([A-Za-z0-9]{2,}(?:-[A-Za-z0-9]+)+)',
          ).firstMatch(Uri.tryParse(full)?.path ?? '');
      final code = (codeMatch?.group(1) ?? '').toUpperCase();
      final segs = Uri.tryParse(full)?.pathSegments ?? const <String>[];
      final slug = segs.isEmpty ? '' : segs.last;
      final id = '$sourceId:${slug.isEmpty ? full.hashCode : slug}';
      works.add(
        JavWork(
          id: id,
          source: sourceId,
          code: code,
          title: title,
          cover: cover,
          pageUrl: full,
        ),
      );
      if (works.length >= 120) break;
    }
    // 下一页
    String next = '';
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = a.attributes['href'] ?? '';
      final rel = (a.attributes['rel'] ?? '').toLowerCase();
      final text = a.text.trim().toLowerCase();
      final cls = (a.attributes['class'] ?? '').toLowerCase();
      if (rel == 'next' ||
          text == 'next' ||
          text == '下一页' ||
          text == '下一頁' ||
          text.contains('»') ||
          cls.contains('next')) {
        if (base != null) next = base.resolve(href).toString();
        if (next.isNotEmpty) break;
      }
    }
    return JavPageResult(works: works, nextPageUrl: next, sourceUrl: sourceUrl);
  }
}

class _CachedMissavDetail {
  const _CachedMissavDetail(this.data, this.at);

  final JavDetailData data;
  final DateTime at;
}

/// 把 JSON 字符串安全转成 Map（WebView JS 返回值有时会双层编码）。
Map<String, dynamic>? decodeJsMap(dynamic raw) {
  dynamic value = raw;
  for (var i = 0; i < 3 && value is String; i++) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      return null;
    }
  }
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/jasmr_work.dart';
import '../utils/video_url_utils.dart';
import 'audio_http_cache.dart';
import 'jasmr_session.dart';
import 'jasmr_web_bridge.dart';

class JasmrApiException implements Exception {
  final String message;
  final int? statusCode;

  const JasmrApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class JasmrPage {
  final List<JasmrWork> works;
  final String? nextPageUrl;

  const JasmrPage({required this.works, this.nextPageUrl});
}

/// Japanese ASMR（japaneseasmr.com）网页数据源。
///
/// 站点没有公开 JSON API，这里解析其 WordPress 列表页、搜索页和作品页，
/// 并把页面中的音频地址、时间戳章节和作品信息整理成 App 内部模型。
class JasmrApiService {
  static const String baseUrl = 'https://japaneseasmr.com';
  static const String siteReferer = 'https://japaneseasmr.com/';
  static const String browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

  /// 站点的音频与封面 CDN 会校验 Referer，播放和图片请求都要带上。
  ///
  /// `Accept-Encoding: identity` 必须保留：just_audio 在带 headers 时会走本地
  /// HTTP 代理，而该代理会把 Dart 已自动解压的响应连同 `Content-Encoding: gzip`
  /// 一起转发给播放器，导致 m3u8 被播放器当成损坏的 gzip 数据而报格式错误。
  static const Map<String, String> mediaHeaders = {
    'Referer': siteReferer,
    'User-Agent': browserUserAgent,
    'Accept': '*/*',
    'Accept-Encoding': 'identity',
  };

  static const List<String> mediaHostSuffixes = ['weeab0o.xyz', 'weeabo0.xyz'];

  final Dio _dio;

  /// 列表/详情抓取优先用普通 HTTP（带已保存会话 Cookie），超时更短，避免每次
  /// 都启动隐藏 WebView 付出 8~12 秒的启动成本。
  ///
  /// 实测 japaneseasmr.com 的 TLS 握手首连约 5~6 秒，但同一连接复用后
  /// 二次请求仅约 0.4~0.8 秒；因此这里必须长期保留同一个 HttpClient 连接池，
  /// 并设置较长的 idleTimeout，不能让每条请求重新握手。
  late final Dio _quickDio = _createQuickDio();

  static Dio _createQuickDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 9),
        receiveTimeout: const Duration(seconds: 14),
        sendTimeout: const Duration(seconds: 8),
        responseType: ResponseType.plain,
        followRedirects: true,
        validateStatus: (status) => status != null && status < 500,
        headers: {
          'User-Agent': browserUserAgent,
          'Referer': siteReferer,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.9,ja;q=0.8,zh-CN;q=0.7',
        },
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        return HttpClient()
          ..connectionTimeout = const Duration(seconds: 9)
          // 默认 idleTimeout 只有 15 秒，阅读详情间隔稍久就断连并重新 TLS 握手。
          ..idleTimeout = const Duration(minutes: 8)
          ..maxConnectionsPerHost = 6
          ..autoUncompress = true;
      },
    );
    return dio;
  }

  final Map<String, Future<String>> _inFlightHtml = {};
  bool _warmUpRunning = false;
  DateTime? _lastWarmUpAt;

  JasmrApiService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
              sendTimeout: const Duration(seconds: 20),
              responseType: ResponseType.plain,
              followRedirects: true,
              validateStatus: (status) => status != null && status < 500,
              headers: {
                'User-Agent': browserUserAgent,
                'Referer': siteReferer,
                'Accept':
                    'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
                'Accept-Language': 'en-US,en;q=0.9,ja;q=0.8,zh-CN;q=0.7',
              },
            ),
          );

  static bool needsMediaHeaders(String? url) {
    if (url == null || url.isEmpty) return false;
    final host = Uri.tryParse(url)?.host ?? '';
    return mediaHostSuffixes.any((suffix) => host.endsWith(suffix));
  }

  /// 首页 / 最新更新列表。
  Future<JasmrPage> fetchHome({int page = 1}) {
    final url = page <= 1 ? '$baseUrl/' : '$baseUrl/page/$page/';
    return fetchPageUrl(url);
  }

  /// 关键词搜索。站点搜索路由为 `/search/{keyword}/`；若被拦截则回退到 `?s=`。
  /// 清理各页面带过来的搜索词：去掉「RJ号:」「声优:」「标签:」等条件前缀，
  /// 否则会拼出 `/search/RJ号: RJ01234567/` 这种查不到东西的地址。
  String _sanitizeSearchQuery(String raw) {
    var q = raw.trim();
    q = q.replaceAll(
      RegExp(
        r'(?:RJ\s*(?:号|番号|コード|Code)|关键词|關鍵詞|キーワード|Keyword|声优|聲優|キーワード|CV|Voice\s*Actor|社团|社團|サークル|Circle|标签|標籤|タグ|Tag)\s*[:：]\s*',
        caseSensitive: false,
      ),
      '',
    );
    q = q.replaceAll(
      RegExp(r'(?:排除|除外|Exclude)\s+', caseSensitive: false),
      ' ',
    );
    q = q.replaceAll(RegExp(r'[,，、]+'), ' ');
    q = q.replaceAll(RegExp(r'\s+'), ' ').trim();
    return q.isEmpty ? raw.trim() : q;
  }

  Future<JasmrPage> search(String query, {int page = 1}) async {
    final keyword = _sanitizeSearchQuery(query);
    if (keyword.isEmpty) return const JasmrPage(works: []);

    final encoded = Uri.encodeComponent(keyword);
    final path = page <= 1
        ? '$baseUrl/search/$encoded/'
        : '$baseUrl/search/$encoded/page/$page/';

    try {
      final result = await fetchPageUrl(path);
      // 站内搜索地址正常返回 200 时，即使结果为 0 条也直接返回；
      // 之前会再回退到 `/?s=`，而该地址经常被 Cloudflare 返回 403，
      // 导致「搜不到」被误报成「需要人机验证」。
      return result;
    } on JasmrApiException catch (e) {
      // 已经明确是人机验证/挑战，不要换地址再撞一次。
      if (e.statusCode == 403 || e.message == challengeRequiredMessage) {
        rethrow;
      }
      // 仅当站内搜索路径本身不可用（如 404）时回退到 WordPress 原生查询参数。
    }

    final fallback = page <= 1
        ? '$baseUrl/?s=$encoded'
        : '$baseUrl/page/$page/?s=$encoded';
    return fetchPageUrl(fallback);
  }

  /// 判断响应体是否是 Cloudflare 的人机验证/挑战页。
  static bool _isChallengeBody(String body) {
    // 注意：正常页面也会引用 Cloudflare 的 challenge-platform 脚本，
    // 不能用它判断挑战页，必须看挑战页特有的标题/标记。
    final lower = body.toLowerCase();
    return lower.contains('<title>just a moment') ||
        lower.contains('<title>attention required! | cloudflare') ||
        body.contains('cf-browser-verification') ||
        body.contains('cf-challenge-running') ||
        lower.contains('checking if the site connection is secure');
  }

  static const String challengeRequiredMessage =
      'Japanese ASMR 需要先通过站点人机验证（Cloudflare）。'
      '请到「设置 → Japanese ASMR 站点验证」完成一次验证后再试。';

  /// 抓取一个列表页（首页、搜索页或分页链接）。
  Future<JasmrPage> fetchPageUrl(String url) async {
    final body = await _getHtml(url);
    if (_isChallengeBody(body)) {
      throw const JasmrApiException(challengeRequiredMessage, statusCode: 403);
    }
    return _parseListing(body);
  }

  /// 抓取作品详情页，解析标题、声优、社团、标签、音频地址和章节。
  Future<JasmrWork> fetchWorkDetails(JasmrWork work) async {
    final pageUrl = work.pageUrl;
    if (pageUrl == null || pageUrl.isEmpty) return work;

    final body = await _getHtml(pageUrl, ttl: const Duration(hours: 2));
    if (_isChallengeBody(body)) {
      throw const JasmrApiException(challengeRequiredMessage, statusCode: 403);
    }
    final doc = html_parser.parse(body);

    final h1Title = _cleanText(doc.querySelector('h1.page-title')?.text);
    final rawTitleBlock = _cleanText(doc.querySelector('#work_title_jp')?.text);

    final title = h1Title.isNotEmpty
        ? h1Title
        : (rawTitleBlock.isNotEmpty ? rawTitleBlock : work.title);

    final rjMatch = RegExp(
      r'RJ\s*Code\s*[:：]\s*([A-Za-z]{2}\d{5,})',
      caseSensitive: false,
    ).firstMatch(body);
    final rjFromTitle = RegExp(
      r'\b(RJ|RE|VJ|BJ)\d{5,}\b',
      caseSensitive: false,
    ).firstMatch('${work.id} $title $rawTitleBlock');
    final rjCode =
        (rjMatch?.group(1) ??
                (work.id.toUpperCase().startsWith('POST_')
                    ? rjFromTitle?.group(0)
                    : work.id))
            ?.toUpperCase();

    final cvText = _stripCvPrefix(
      _cleanText(doc.querySelector('#voice_actors')?.text),
    );
    final cv = cvText.isNotEmpty ? cvText : work.cv;

    final coverFromPage = _firstNonEmpty([
      doc.querySelector('a#img_cover')?.attributes['href'],
      doc.querySelector('video[poster]')?.attributes['poster'],
      _imgSource(doc.querySelector('#img_cover_thumbnail img')),
      _imgSource(doc.querySelector('.fotorama a img')),
    ]);

    // Japanese ASMR 详情页同时可能有视频预览和音频播放器两套资源。
    // 作品统一只取音频播放器对应的那一轨音频，绝不把 <video> 资源当作音频地址。
    final audioFromPage = extractJasmrAudioUrl(doc, body, rjCode: rjCode);
    var audioUrl = audioFromPage;
    if (audioUrl == null && rjCode != null && rjCode.isNotEmpty) {
      audioUrl = await _resolveFallbackAudio(rjCode);
    }
    // Japanese ASMR 全部按音频作品播放；旧版记录里的 isVideo 标记会在
    // jasmrDetailProvider 中被识别为过期缓存并重新抓取详情。
    const isVideo = false;

    final chapters = _parseChapters(doc);
    final meta = _parseCommentMetadata(body);
    final categoriesFromPage = doc
        .querySelectorAll('.entry-tagline .post-meta-span-category a')
        .map((e) => _cleanText(e.text))
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    final categories = categoriesFromPage.isNotEmpty
        ? categoriesFromPage
        : work.categories;

    final circle =
        _firstNonEmpty([meta.circle, work.circle]) ??
        _circleFromCategories(categories);

    final releaseDate = _firstNonEmpty([work.releaseDate, meta.releaseDate]);
    final ageRating = _firstNonEmpty([meta.ageRating, work.ageRating]);
    final tags = meta.tags.isNotEmpty ? meta.tags : work.tags;

    var description = _cleanText(
      doc.querySelector('meta[name="description"]')?.attributes['content'],
    );
    if (description.length > 1200) {
      description = '${description.substring(0, 1200)}…';
    }

    return work.copyWith(
      title: title,
      circle: circle,
      cv: cv,
      coverUrl: coverFromPage ?? work.coverUrl,
      audioUrl: audioUrl,
      isVideo: isVideo,
      releaseDate: releaseDate,
      ageRating: ageRating,
      tags: tags,
      categories: categories,
      synopsis: description.isNotEmpty ? description : work.synopsis,
      chapters: chapters.isNotEmpty ? chapters : work.chapters,
    );
  }

  String? _normalizeDate(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = RegExp(r'^(\d{4}-\d{2}-\d{2})').firstMatch(trimmed);
    return match?.group(1) ?? trimmed;
  }

  /// 提前在后台预热首页请求（音声模块启动时调用）：
  /// 首次 TLS 握手约 5~6 秒，提前完成后首页 HTML 已写入磁盘缓存且连接保持
  /// Keep-Alive，用户再点进 Japanese ASMR 时可直接秒开。
  Future<void> warmUp() async {
    if (_warmUpRunning) return;
    final now = DateTime.now();
    final last = _lastWarmUpAt;
    if (last != null && now.difference(last) < const Duration(seconds: 45)) {
      return;
    }
    _warmUpRunning = true;
    _lastWarmUpAt = now;
    const url = '$baseUrl/';
    const key = 'jasmr_html|$url';
    final existing = _inFlightHtml[url];
    if (existing != null) {
      try {
        await existing;
      } catch (_) {}
      _warmUpRunning = false;
      return;
    }
    final future = _warmLoad(url, key);
    _inFlightHtml[url] = future;
    try {
      await future;
    } catch (e) {
      JasmrWebBridge.diag('warmUp skipped url=$url: $e');
    } finally {
      if (identical(_inFlightHtml[url], future)) {
        _inFlightHtml.remove(url);
      }
      _warmUpRunning = false;
    }
  }

  Future<String> _warmLoad(String url, String cacheKey) async {
    await JasmrSession.ensureLoaded();
    final headers = _quickHeaders();
    final response = await _quickDio.get<String>(
      url,
      options: Options(headers: headers),
    );
    final status = response.statusCode ?? 0;
    final body = _bodyAsString(response.data);
    _mergeResponseCookies(response);
    if (status >= 200 &&
        status < 400 &&
        body.trim().isNotEmpty &&
        !_isChallengeBody(body) &&
        !_isCfMitigated(response)) {
      JasmrWebBridge.diag(
        'warmUp ok url=$url status=$status len=${body.length}',
      );
      await AudioHttpCache.writeText(cacheKey, body);
      return body;
    }
    throw StateError('warmUp status=$status');
  }

  Map<String, dynamic>? _quickHeaders() {
    return JasmrSession.siteHeaders.isEmpty
        ? null
        : Map<String, dynamic>.from(JasmrSession.siteHeaders);
  }

  static bool _isCfMitigated(Response response) {
    final value = response.headers.value('cf-mitigated') ?? '';
    return value.toLowerCase().contains('challenge');
  }

  void _mergeResponseCookies(Response response) {
    Object? setCookie;
    response.headers.forEach((name, values) {
      if (name.toLowerCase() == 'set-cookie') {
        setCookie = values;
      }
    });
    if (setCookie != null) {
      JasmrSession.mergeSetCookies(
        setCookie,
        fallbackUserAgent: browserUserAgent,
      );
    }
  }

  /// 抓取站点页面正文。结果按 URL 缓存（列表 30 分钟、详情 2 小时），
  /// 失败可回退 7 天内的旧缓存；同一 URL 的并发请求会合并为一次网络请求。
  Future<String> _getHtml(
    String url, {
    Duration ttl = const Duration(minutes: 30),
  }) async {
    final key = 'jasmr_html|$url';
    final hit = await AudioHttpCache.readText(key, ttl);
    if (hit != null) return hit;

    final existing = _inFlightHtml[url];
    if (existing != null) return existing;

    final future = () async {
      try {
        final body = await _getHtmlNetwork(url);
        await AudioHttpCache.writeText(key, body);
        return body;
      } catch (_) {
        final stale = await AudioHttpCache.readText(key, ttl, allowStale: true);
        if (stale != null) return stale;
        rethrow;
      }
    }();
    _inFlightHtml[url] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightHtml[url], future)) {
        _inFlightHtml.remove(url);
      }
    }
  }

  Future<String> _getHtmlNetwork(String url) async {
    await JasmrSession.ensureLoaded();
    final headers = _quickHeaders();

    // 1) 先用带会话 Cookie 的普通 HTTP 快速请求。成功就直接返回并缓存，
    // 不再为每个页面启动隐藏 WebView（那一步通常要花 8~12 秒）。
    int? dioChallengeStatus;
    try {
      final response = await _quickDio.get<String>(
        url,
        options: Options(headers: headers),
      );
      final status = response.statusCode ?? 0;
      final body = _bodyAsString(response.data);
      _mergeResponseCookies(response);
      final mitigated = _isCfMitigated(response);
      if (status >= 200 &&
          status < 400 &&
          body.trim().isNotEmpty &&
          !mitigated &&
          !_isChallengeBody(body)) {
        JasmrWebBridge.diag('_getHtml dio fast url=$url status=$status');
        return body;
      }
      if (status == 403 ||
          status == 503 ||
          mitigated ||
          _isChallengeBody(body)) {
        dioChallengeStatus = status == 503 ? 403 : status;
      } else if (status >= 400) {
        throw JasmrApiException(
          'Japanese ASMR 站点请求失败（HTTP $status）',
          statusCode: status,
        );
      }
      JasmrWebBridge.diag(
        '_getHtml dio not usable url=$url status=$status mitigated=$mitigated challenge=${_isChallengeBody(body)}',
      );
    } on JasmrApiException {
      rethrow;
    } catch (e) {
      JasmrWebBridge.diag('_getHtml dio error url=$url: $e');
    }

    // 2) 仅当普通 HTTP 被 Cloudflare 拦截或异常时，才复用隐藏 WebView 桥。
    // 不对 403/挑战页盲目重试；失败时保留现有 WebView 上下文与 Cookie，
    // 等用户在设置页完成一次验证后直接复用，避免每次重建会话。
    Object? bridgeError;
    try {
      final page = await JasmrWebBridge.instance.fetch(url);
      if (page.status == 403 ||
          page.status == 503 ||
          _isChallengeBody(page.body)) {
        JasmrWebBridge.diag(
          '_getHtml challenge url=$url status=${page.status}',
        );
        JasmrWebBridge.instance.markChallenge();
        throw JasmrApiException(
          challengeRequiredMessage,
          statusCode: page.status == 0 ? 403 : page.status,
        );
      }
      if (page.status < 200 || page.status >= 400) {
        throw JasmrApiException(
          'Japanese ASMR 站点请求失败（HTTP ${page.status}）',
          statusCode: page.status,
        );
      }
      if (page.body.trim().isNotEmpty) return page.body;
    } on JasmrApiException {
      rethrow;
    } catch (e) {
      bridgeError = e;
      JasmrWebBridge.diag('_getHtml bridge error url=$url: $e');
    }

    if (dioChallengeStatus != null) {
      throw JasmrApiException(
        challengeRequiredMessage,
        statusCode: dioChallengeStatus == 503 ? 403 : dioChallengeStatus,
      );
    }
    if (bridgeError != null) {
      throw JasmrApiException('Japanese ASMR 页面加载失败，请稍后重试。');
    }
    throw const JasmrApiException('Japanese ASMR 页面加载失败，请稍后重试。');
  }

  /// 封面图等媒体请求的请求头：站内图片带上 Cloudflare 会话 Cookie。
  static Map<String, String> headersForUrl(String? url) {
    if (!JasmrSession.isSiteHost(url)) return mediaHeaders;
    final headers = Map<String, String>.from(mediaHeaders);
    final cookie = JasmrSession.siteHeaders['Cookie'];
    if (cookie != null && cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    final ua = JasmrSession.siteHeaders['User-Agent'];
    if (ua != null && ua.isNotEmpty) {
      headers['User-Agent'] = ua;
    }
    return headers;
  }

  String _bodyAsString(dynamic data) {
    if (data is String) return data;
    if (data is List<int>) return utf8.decode(data, allowMalformed: true);
    return data?.toString() ?? '';
  }

  JasmrPage _parseListing(String html) {
    final doc = html_parser.parse(html);
    final works = <JasmrWork>[];

    for (final li in doc.querySelectorAll('li.site-archive-post')) {
      final work = _parseListingItem(li);
      if (work != null) works.add(work);
    }

    final nextLink =
        doc.querySelector('a.next.page-numbers') ??
        doc.querySelector('a[rel="next"]');
    final nextHref = nextLink?.attributes['href'];
    final nextPageUrl = (nextHref != null && nextHref.isNotEmpty)
        ? _absoluteUrl(nextHref)
        : null;

    return JasmrPage(works: works, nextPageUrl: nextPageUrl);
  }

  JasmrWork? _parseListingItem(dom.Element li) {
    final link =
        li.querySelector('h2.entry-title a') ??
        li.querySelector('.entry-title a');
    if (link == null) return null;

    final rawHref = link.attributes['href'];
    if (rawHref == null || rawHref.isEmpty) return null;

    final pageUrl = _absoluteUrl(rawHref);
    final title = _cleanText(link.text);
    if (title.isEmpty) return null;

    final postId = _postIdFromUrl(pageUrl);
    final date = _normalizeDate(
      li.querySelector('time')?.attributes['datetime'],
    );

    final img = li.querySelector('img');
    final coverUrl = _imgSource(img);

    final categories = li
        .querySelectorAll('.post-meta-span-category a')
        .map((e) => _cleanText(e.text))
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    // 列表页摘要节点的文本经常为空（内容嵌套在子 div 中），直接取整条列表文本。
    final excerpt = _cleanText(li.text);
    final rjRegex = RegExp(r'\b(RJ|RE|VJ|BJ)\d{5,}\b', caseSensitive: false);
    final rjMatch = rjRegex.firstMatch('$title $excerpt');
    final rjCode = rjMatch?.group(0)?.toUpperCase();

    final cvMatch = RegExp(
      r'CV\s*[:：]\s*(.+?)(?:\s+(?:RJ\s*Code|Release\s*Date)\s*[:：].*)?$',
      caseSensitive: false,
    ).firstMatch(excerpt);
    final cv = cvMatch?.group(1)?.trim();

    final circleMatch = RegExp(r'\[\d{6}\]\[([^\]]+)\]').firstMatch(excerpt);
    final circle =
        circleMatch?.group(1)?.trim() ?? _circleFromCategories(categories);

    final id = rjCode ?? (postId != null ? 'post_$postId' : pageUrl);

    return JasmrWork(
      id: id,
      postId: postId,
      title: title,
      circle: circle,
      cv: cv,
      coverUrl: coverUrl,
      pageUrl: pageUrl,
      releaseDate: date,
      categories: categories,
      tags: const [],
      chapters: const [],
    );
  }

  List<JasmrChapter> _parseChapters(dom.Document doc) {
    final tables = <dom.Element>[];
    final primary = doc.querySelector('#plyr-chapter-playlist');
    if (primary != null) tables.add(primary);
    if (tables.isEmpty) {
      final basic = doc.querySelector('#basic-chapter-playlist');
      if (basic != null) tables.add(basic);
    }
    if (tables.isEmpty) {
      for (final table in doc.querySelectorAll('table')) {
        if (table.querySelector('td.start_time') != null) {
          tables.add(table);
        }
      }
    }

    for (final table in tables) {
      final byStart = <int, String>{};
      for (final row in table.querySelectorAll('tr')) {
        final timeCell = row.querySelector('td.start_time');
        final titleCell = row.querySelector('td.chapter_title');
        if (timeCell == null || titleCell == null) continue;

        final timeLink = timeCell.querySelector('a');
        int? startMs;
        final dataValue = timeLink?.attributes['data-value'];
        if (dataValue != null) {
          final seconds = int.tryParse(dataValue.trim());
          if (seconds != null && seconds >= 0) {
            startMs = seconds * 1000;
          }
        }
        startMs ??= _parseTimecode(timeCell.text);
        if (startMs == null) continue;

        final titleLink = titleCell.querySelector('a');
        final title = _cleanText(
          titleLink?.attributes['data-track-title'] ??
              titleLink?.text ??
              titleCell.text,
        );
        if (title.isEmpty) continue;

        byStart.putIfAbsent(startMs, () => title);
      }

      if (byStart.isNotEmpty) {
        final chapters =
            byStart.entries
                .map(
                  (entry) =>
                      JasmrChapter(startMs: entry.key, title: entry.value),
                )
                .toList()
              ..sort((a, b) => a.startMs.compareTo(b.startMs));
        return chapters;
      }
    }
    return const [];
  }

  _CommentMetadata _parseCommentMetadata(String html) {
    final blockMatch = RegExp(
      r'<!--\s*\[eng rjcode[\s\S]*?-->',
    ).firstMatch(html);
    final block = blockMatch?.group(0) ?? '';

    String? pick(String pattern) {
      final match = RegExp(pattern, caseSensitive: false).firstMatch(block);
      final value = match?.group(1)?.trim();
      return (value == null || value.isEmpty) ? null : value;
    }

    final releaseDate = pick(r'RELEASE DATE\s*=\s*(.*?)\s+CIRCLE ID');
    final circle = pick(r'JP CIRCLE\s*=\s*(.*?)\s+ENG SERIES');
    final ageRating = pick(r'AGE RATING\s*=\s*(.*?)\s+Comments');
    final rawTags =
        pick(r'DLSITE EN TAGS\s*=\s*(.*?)\s+DLSITE JP TAGS') ??
        pick(r'TAGS\s*=\s*(.*?)\s+DLSITE EN TAGS');

    final tags = <String>[];
    if (rawTags != null) {
      for (final tag in rawTags.split(RegExp(r'[,，、]'))) {
        final trimmed = tag.trim();
        if (trimmed.isNotEmpty && !tags.contains(trimmed)) {
          tags.add(trimmed);
        }
      }
    }

    return _CommentMetadata(
      releaseDate: releaseDate,
      circle: circle,
      ageRating: ageRating,
      tags: tags,
    );
  }

  Future<String?> _resolveFallbackAudio(String rjCode) async {
    // 优先尝试纯音频直链；不再把 m3u8 视频流当作兜底，避免旧逻辑把
    // Japanese ASMR 作品误送进内置视频播放器。
    for (final ext in const [
      'mp3',
      'm4a',
      'wav',
      'flac',
      'ogg',
      'opus',
      'aac',
    ]) {
      final candidate = 'https://v.weeab0o.xyz/$rjCode.$ext';
      try {
        final response = await _dio.head<String>(
          candidate,
          options: Options(
            headers: mediaHeaders,
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
          ),
        );
        final status = response.statusCode ?? 0;
        if (status >= 200 && status < 400) {
          return candidate;
        }
      } catch (_) {
        // 尝试下一个候选地址。
      }
    }
    return null;
  }

  String? _imgSource(dom.Element? img) {
    if (img == null) return null;
    final lazy = img.attributes['data-src'];
    if (lazy != null && lazy.startsWith('http')) return lazy;
    final src = img.attributes['src'];
    if (src != null && src.startsWith('http')) return src;
    return null;
  }

  String _absoluteUrl(String input) {
    final trimmed = input.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.hasScheme) return trimmed;
    return Uri.parse('$baseUrl/').resolve(trimmed).toString();
  }

  int? _postIdFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    for (final segment in uri.pathSegments.reversed) {
      if (segment.isEmpty) continue;
      final id = int.tryParse(segment);
      if (id != null) return id;
      break;
    }
    return null;
  }

  int? _parseTimecode(String raw) {
    final value = raw.trim();
    final match = RegExp(r'(\d+):(\d{1,2}):(\d{1,2})').firstMatch(value);
    if (match != null) {
      final hours = int.parse(match.group(1)!);
      final minutes = int.parse(match.group(2)!);
      final seconds = int.parse(match.group(3)!);
      return ((hours * 3600) + (minutes * 60) + seconds) * 1000;
    }
    final shortMatch = RegExp(r'^(\d{1,2}):(\d{1,2})$').firstMatch(value);
    if (shortMatch != null) {
      final minutes = int.parse(shortMatch.group(1)!);
      final seconds = int.parse(shortMatch.group(2)!);
      return ((minutes * 60) + seconds) * 1000;
    }
    return null;
  }

  String _stripCvPrefix(String input) {
    return input
        .replaceFirst(RegExp(r'^\s*CV\s*[:：]\s*', caseSensitive: false), '')
        .trim();
  }

  String? _circleFromCategories(List<String> categories) {
    for (final category in categories) {
      final lower = category.toLowerCase();
      if (lower == 'nsfw' || lower == 'requested') continue;
      if (lower.startsWith('rating')) continue;
      return category;
    }
    return null;
  }

  String _cleanText(String? input) {
    if (input == null) return '';
    return input.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String? _firstNonEmpty(List<String?> candidates) {
    for (final candidate in candidates) {
      if (candidate != null) {
        final trimmed = candidate.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    return null;
  }
}

class _CommentMetadata {
  final String? releaseDate;
  final String? circle;
  final String? ageRating;
  final List<String> tags;

  const _CommentMetadata({
    this.releaseDate,
    this.circle,
    this.ageRating,
    this.tags = const [],
  });
}

/// 从 Japanese ASMR 详情页中提取“音频播放器”对应的音频地址。
///
/// 站点详情页可能同时嵌入视频预览（`<video>`）与纯音频播放器（`<audio>`
/// 或音频插件容器）。这里只信任音频播放器自身的地址；没有 `<audio>` 时，
/// 再从音频插件属性或页面脚本/HTML 中的音频扩展名直链里挑选，绝不把
/// `<video>` 的 m3u8/mp4 资源作为结果返回。
String? extractJasmrAudioUrl(
  dom.Document doc,
  String rawBody, {
  String? rjCode,
}) {
  String? normalizeUrl(String? raw) {
    if (raw == null) return null;
    var value = raw.trim();
    if (value.isEmpty) return null;
    value = value.replaceAll(r'\/', '/').replaceAll('&amp;', '&').trim();
    if (value.startsWith('javascript:') ||
        value.startsWith('blob:') ||
        value.startsWith('data:')) {
      return null;
    }
    if (value.contains(RegExp(r'\s'))) return null;
    if (value.startsWith('//')) return 'https:$value';
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) {
      if (uri.scheme == 'http' || uri.scheme == 'https') return value;
      return null;
    }
    return Uri.parse('${JasmrApiService.baseUrl}/').resolve(value).toString();
  }

  const audioAttrs = [
    'src',
    'data-src',
    'data-url',
    'data-audio',
    'data-audio-url',
    'data-audio-src',
    'data-source',
    'data-file',
    'data-mp3',
  ];

  String? firstUrl(dom.Element element, [List<String> attrs = audioAttrs]) {
    for (final attr in attrs) {
      final url = normalizeUrl(element.attributes[attr]);
      if (url != null) return url;
    }
    return null;
  }

  // 1. 优先读取真正的 <audio> 播放器（包含其 <source> 子节点）。
  final audioElementCandidates = <String>[];
  for (final audio in doc.querySelectorAll('audio')) {
    final ownUrl = firstUrl(audio);
    if (ownUrl != null && !VideoUrlUtils.isVideoUrl(ownUrl)) {
      audioElementCandidates.add(ownUrl);
    }
    for (final source in audio.querySelectorAll('source')) {
      final sourceUrl = firstUrl(source);
      if (sourceUrl != null && !VideoUrlUtils.isVideoUrl(sourceUrl)) {
        audioElementCandidates.add(sourceUrl);
      }
    }
  }

  // 2. 音频播放器插件有时把地址放在容器元素的 data-* 属性上。
  const dataAttrs = [
    'data-audio-url',
    'data-audio',
    'data-audio-src',
    'data-src',
    'data-url',
    'data-source',
    'data-file',
    'data-mp3',
  ];
  final widgetCandidates = <String>[];
  final dataElements = doc.querySelectorAll(
    '[data-audio-url], [data-audio], [data-audio-src], [data-src], '
    '[data-url], [data-source], [data-file], [data-mp3]',
  );
  for (final element in dataElements) {
    final tag = element.localName;
    if (tag == 'video' || tag == 'source' || tag == 'img') continue;
    final widgetHint = '${element.id} ${element.className}'.toLowerCase();
    final strongAudioWidget =
        widgetHint.contains('audio') || widgetHint.contains('clean');
    for (final attr in dataAttrs) {
      final url = normalizeUrl(element.attributes[attr]);
      if (url == null || VideoUrlUtils.isVideoUrl(url)) continue;
      if (VideoUrlUtils.isAudioUrl(url)) {
        widgetCandidates.add(url);
      } else if (strongAudioWidget && !_looksLikeImageUrl(url)) {
        // 部分插件地址不带扩展名，只在明确的音频容器上标记。
        widgetCandidates.add(url);
      }
    }
  }
  // 3. 最后扫描页面 HTML/内联脚本中的纯音频扩展名直链。
  final body = rawBody.replaceAll(r'\/', '/').replaceAll('&amp;', '&');
  final audioUrlPattern = RegExp(
    r'''(?:(?:https?:)?//|/)[^\s"'<>\\()]+?\.(?:mp3|m4a|m4b|wav|flac|aac|ogg|oga|opus|wma|aiff|aif|alac|ape|amr|caf)(?:\?[A-Za-z0-9_=&%.\-+:/]*)?''',
    caseSensitive: false,
  );
  final bodyCandidates = <String>[];
  for (final match in audioUrlPattern.allMatches(body)) {
    final url = normalizeUrl(match.group(0));
    if (url != null && VideoUrlUtils.isAudioUrl(url)) {
      bodyCandidates.add(url);
    }
  }
  return _pickBestAudioUrl(
    [...audioElementCandidates, ...widgetCandidates, ...bodyCandidates],
    rjCode,
    preferred: audioElementCandidates.toSet(),
  );
}

bool _looksLikeImageUrl(String url) {
  final lower = url.toLowerCase();
  return lower.contains('.jpg') ||
      lower.contains('.jpeg') ||
      lower.contains('.png') ||
      lower.contains('.webp') ||
      lower.contains('.gif') ||
      lower.contains('.avif') ||
      lower.contains('.svg');
}

String? _pickBestAudioUrl(
  List<String> rawCandidates,
  String? rjCode, {
  Set<String> preferred = const {},
}) {
  final seen = <String>{};
  final candidates = <String>[];
  for (final candidate in rawCandidates) {
    final trimmed = candidate.trim();
    if (trimmed.isEmpty) continue;
    if (seen.add(trimmed)) candidates.add(trimmed);
  }
  if (candidates.isEmpty) return null;
  if (candidates.length == 1) return candidates.first;

  final code = rjCode?.toLowerCase() ?? '';
  bool isPreview(String url) {
    final lower = url.toLowerCase();
    return lower.contains('sample') ||
        lower.contains('preview') ||
        lower.contains('teaser') ||
        lower.contains('trial') ||
        lower.contains('short');
  }

  int score(String url) {
    final lower = url.toLowerCase();
    var value = 0;
    if (preferred.contains(url)) value += 30;
    if (code.isNotEmpty && lower.contains(code)) value += 100;
    if (isPreview(url)) {
      value -= 150;
    } else {
      value += 20;
    }
    if (lower.contains('.mp3')) value += 10;
    if (lower.contains('/wp-content/uploads/')) value += 5;
    return value;
  }

  candidates.sort((a, b) {
    final diff = score(b) - score(a);
    return diff != 0 ? diff : a.compareTo(b);
  });
  return candidates.first;
}

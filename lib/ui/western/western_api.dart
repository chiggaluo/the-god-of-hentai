import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, SocketException;

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart' as dom;

import '../irm/irmlab_api.dart';
import 'western_models.dart';
import 'western_sites.dart';
import 'western_store.dart';
import 'western_web.dart';

class WesternApiException implements Exception {
  WesternApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

class WesternAuthRequiredException extends WesternApiException {
  WesternAuthRequiredException(super.message);
}

class WesternChallengeException extends WesternApiException {
  WesternChallengeException(super.message);
}

/// 将网络/解析异常转换成面向用户的中文提示，避免把英文异常原样显示在界面上。
String westernErrorMessage(Object error, {String fallback = '加载失败，请稍后重试'}) {
  if (error is WesternApiException) return error.message;
  if (error is DioException) return WesternApiService._friendlyError(error);
  if (error is TimeoutException) return '请求超时，请稍后重试';
  if (error is SocketException) return '网络连接失败，请检查网络或代理';
  return fallback;
}

class WesternHttpPage {
  const WesternHttpPage({
    required this.status,
    required this.url,
    required this.body,
    this.setCookies = const [],
  });

  final int status;
  final String url;
  final String body;
  final List<String> setCookies;

  bool get ok => status >= 200 && status < 300;

  bool get isChallenge => WesternApiService.looksLikeChallenge(body);
}

class WesternApiService {
  const WesternApiService._();

  static final Dio _dio = Dio();

  static String get browserUserAgent => westernBrowserUserAgent;

  static final Map<String, ({WesternPageResult result, DateTime at})>
  _pageCache = {};
  static const Duration _pageCacheTtl = Duration(seconds: 30);

  static WesternPageResult? _cachedPage(String url) {
    final hit = _pageCache[url];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.at) > _pageCacheTtl) {
      _pageCache.remove(url);
      return null;
    }
    return hit.result;
  }

  static void _putPageCache(String url, WesternPageResult result) {
    if (result.works.isEmpty) return;
    _pageCache[url] = (result: result, at: DateTime.now());
    if (_pageCache.length > 40) {
      final oldest = _pageCache.keys.first;
      _pageCache.remove(oldest);
    }
  }

  // ---------------------------------------------------------------------------
  // 基础网络与解析工具
  // ---------------------------------------------------------------------------

  static Future<WesternHttpPage> _get(
    String url, {
    String cookie = '',
    String userAgent = '',
    String referer = '',
    Map<String, String> extraHeaders = const {},
    int timeoutSeconds = 10,
  }) async {
    final headers = <String, String>{
      'User-Agent': userAgent.trim().isEmpty
          ? browserUserAgent
          : userAgent.trim(),
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
    };
    if (referer.trim().isNotEmpty) headers['Referer'] = referer.trim();
    if (cookie.trim().isNotEmpty) headers['Cookie'] = cookie.trim();
    headers.addAll(extraHeaders);
    try {
      final res = await _dio.get<String>(
        url,
        options: Options(
          headers: headers,
          followRedirects: true,
          maxRedirects: 6,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          sendTimeout: Duration(seconds: timeoutSeconds),
          receiveTimeout: Duration(seconds: timeoutSeconds),
        ),
      );
      return WesternHttpPage(
        status: res.statusCode ?? 0,
        url: res.realUri.toString(),
        body: res.data ?? '',
        setCookies:
            res.headers.map['set-cookie']?.toList(growable: false) ?? const [],
      );
    } on DioException catch (e) {
      throw WesternApiException(_friendlyError(e));
    } catch (e) {
      throw WesternApiException('网络请求失败：$e');
    }
  }

  static String _friendlyError(DioException e) {
    final type = e.type;
    if (type == DioExceptionType.connectionTimeout ||
        type == DioExceptionType.receiveTimeout ||
        type == DioExceptionType.sendTimeout) {
      return '请求超时，请稍后重试';
    }
    if (type == DioExceptionType.connectionError) {
      return '网络连接失败，请检查网络或代理';
    }
    final code = e.response?.statusCode;
    if (code != null) return '服务器返回 HTTP $code';
    return '网络请求失败';
  }

  static bool looksLikeChallenge(String body) {
    if (body.isEmpty) return true;
    return body.contains('Just a moment') ||
        body.contains('cf-challenge-running') ||
        body.contains('cf-browser-verification') ||
        body.contains('Attention Required! | Cloudflare') ||
        body.contains('challenge-platform') && body.length < 30000;
  }

  static String _clean(String? value) {
    if (value == null) return '';
    return value.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _absUrl(String base, String? href) {
    var raw = (href ?? '').trim();
    if (raw.isEmpty) return '';
    raw = raw.replaceAll('&amp;', '&');
    if (raw.startsWith('data:') || raw.startsWith('javascript:')) return '';
    if (raw.startsWith('//')) return 'https:$raw';
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.hasScheme) return raw;
    final baseUri = Uri.tryParse(base);
    if (baseUri == null) return raw;
    try {
      return baseUri.resolve(raw).toString();
    } catch (_) {
      return raw;
    }
  }

  static String _meta(dom.Document doc, String key) {
    final byName = doc.querySelector('meta[name="$key"]');
    final byProp = doc.querySelector('meta[property="$key"]');
    return _clean(
      byName?.attributes['content'] ?? byProp?.attributes['content'] ?? '',
    );
  }

  static String _hashId(String input) {
    var hash = 0;
    for (final c in input.codeUnits) {
      hash = (hash * 31 + c) & 0x7fffffff;
    }
    return hash.toRadixString(16);
  }

  static String _formatSeconds(int seconds) {
    if (seconds <= 0) return '';
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static String _nextPageFromDocument(dom.Document doc, String sourceUrl) {
    final selectors = [
      'a.pagination-next[href]',
      'li.page_next a[href]',
      'a[rel="next"][href]',
      '.pagination a.next[href]',
      '.pagination li.next a[href]',
      'a.next.page-numbers[href]',
      '.page-link[rel="next"][href]',
      'a[rel="next"]',
    ];
    for (final selector in selectors) {
      final node = doc.querySelector(selector);
      final href = node?.attributes['href'];
      final resolved = _absUrl(sourceUrl, href);
      if (resolved.isNotEmpty) return resolved;
    }
    final anchors = doc.querySelectorAll('a[href]');
    for (final a in anchors) {
      final href = a.attributes['href'] ?? '';
      if (!href.contains('page=') &&
          !href.contains('?p=') &&
          !href.contains('/page/')) {
        continue;
      }
      final text = _clean(a.text).toLowerCase();
      final cls = (a.attributes['class'] ?? '').toLowerCase();
      if (text.contains('next') ||
          text.contains('下一页') ||
          text == '›' ||
          text == '»' ||
          cls.contains('next')) {
        final resolved = _absUrl(sourceUrl, href);
        if (resolved.isNotEmpty) return resolved;
      }
    }
    return '';
  }

  // ---------------------------------------------------------------------------
  // Pornhub：推荐 / 订阅更新 / 详情与清晰度
  // ---------------------------------------------------------------------------

  static Future<WesternPageResult> fetchPornhubUrl(
    String url, {
    String cookie = '',
    String userAgent = '',
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'ph:${cookie.hashCode}:$url';
    if (!forceRefresh) {
      final cached = _cachedPage(cacheKey);
      if (cached != null) return cached;
    }
    final http = await _get(
      url,
      cookie: cookie,
      userAgent: userAgent,
      referer: '${WesternSites.phBase}/',
      timeoutSeconds: 12,
    );
    if (!http.ok || looksLikeChallenge(http.body)) {
      throw WesternChallengeException(
        'Pornhub 请求失败（HTTP ${http.status}），可尝试验证或稍后重试',
      );
    }
    final result = parsePornhubList(http.body, http.url);
    _putPageCache(cacheKey, result);
    return result;
  }

  static Future<WesternPageResult> fetchPornhubRecommended({
    int page = 1,
    String cookie = '',
    String userAgent = '',
  }) async {
    return fetchPornhubUrl(
      WesternSites.phRecommendedPage(page),
      cookie: cookie,
      userAgent: userAgent,
    );
  }

  static Future<WesternPageResult> fetchPornhubSubscriptions({
    required String cookie,
    required String userAgent,
  }) async {
    if (cookie.trim().isEmpty) {
      throw WesternAuthRequiredException('查看订阅更新需要先登录 Pornhub');
    }
    final http = await _get(
      WesternSites.phSubscriptionsUrl,
      cookie: cookie,
      userAgent: userAgent,
      referer: '${WesternSites.phBase}/',
    );
    if (looksLikeChallenge(http.body)) {
      throw WesternChallengeException(
        'Pornhub 订阅页被拦截（HTTP ${http.status}），请打开验证页完成验证',
      );
    }
    final lowerUrl = http.url.toLowerCase();
    final hasVideos =
        http.body.contains('data-video-vkey') ||
        http.body.contains('view_video.php');
    if (lowerUrl.contains('/login') ||
        (!hasVideos && _looksLikePornhubLoginPage(http.body))) {
      throw WesternAuthRequiredException('Pornhub 登录状态已失效，请重新登录');
    }
    if (!http.ok) {
      throw WesternApiException('Pornhub 订阅页请求失败（HTTP ${http.status}）');
    }
    return parsePornhubList(http.body, http.url);
  }

  static bool _looksLikePornhubLoginPage(String body) {
    final lower = body.toLowerCase();
    return lower.contains('id="loginform"') ||
        lower.contains('name="login"') && lower.contains('password') ||
        lower.contains('please log in') ||
        lower.contains('请登录');
  }

  static WesternPageResult parsePornhubList(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final works = <WesternWork>[];
    final seen = <String>{};
    final nodes = doc.querySelectorAll(
      'li.pcVideoListItem, li[data-video-vkey], .videoBox, .videoblock',
    );
    for (final node in nodes) {
      final anchor =
          node.querySelector(
            'a[href*="view_video.php"], a[href*="/view_video"]',
          ) ??
          node.querySelector('a[href]');
      final href = anchor?.attributes['href'] ?? '';
      var vkey = _clean(node.attributes['data-video-vkey']);
      if (vkey.isEmpty && href.isNotEmpty) {
        final uri = Uri.tryParse(href);
        vkey = _clean(uri?.queryParameters['viewkey']);
      }
      final pageUrl = href.isEmpty
          ? (vkey.isEmpty
                ? ''
                : '${WesternSites.phBase}/view_video.php?viewkey=$vkey')
          : _absUrl(sourceUrl, href);
      if (pageUrl.isEmpty) continue;
      final img = node.querySelector('img');
      final titleCandidates = [
        node.querySelector('.thumbnailTitle')?.text,
        anchor?.attributes['title'],
        img?.attributes['alt'],
        anchor?.text,
      ];
      var title = '';
      for (final c in titleCandidates) {
        final t = _clean(c);
        if (t.isNotEmpty && t != '...') {
          title = t;
          break;
        }
      }
      if (title.isEmpty) continue;
      final coverRaw =
          img?.attributes['data-mediumthumb'] ??
          img?.attributes['data-src'] ??
          img?.attributes['data-original'] ??
          img?.attributes['src'] ??
          '';
      final cover = _absUrl(sourceUrl, coverRaw);
      final duration = _clean(
        node.querySelector('var.duration, .duration')?.text,
      );
      final maker = _clean(
        node
            .querySelector(
              '.videoDetailBlock .username, .videoDetailBlock .name, .username',
            )
            ?.text,
      );
      final id = vkey.isEmpty ? 'pornhub:${_hashId(pageUrl)}' : 'pornhub:$vkey';
      if (!seen.add(id)) continue;
      works.add(
        WesternWork(
          id: id,
          source: 'pornhub',
          site: 'pornhub',
          siteName: 'Pornhub',
          title: title,
          cover: cover,
          pageUrl: pageUrl,
          duration: duration,
          maker: maker,
        ),
      );
    }
    return WesternPageResult(
      works: works,
      nextPageUrl: _nextPageFromDocument(doc, sourceUrl),
      sourceUrl: sourceUrl,
    );
  }

  static Future<WesternDetailData> fetchPornhubDetail(
    WesternWork work, {
    String cookie = '',
    String userAgent = '',
  }) async {
    final http = await _get(
      work.pageUrl,
      cookie: cookie,
      userAgent: userAgent,
      referer: '${WesternSites.phBase}/',
    );
    if (looksLikeChallenge(http.body)) {
      throw WesternChallengeException('Pornhub 详情页被拦截，请完成年龄验证或验证页后重试');
    }
    if (!http.ok) {
      throw WesternApiException('Pornhub 详情页请求失败（HTTP ${http.status}）');
    }
    return parsePornhubDetailHtml(
      http.body,
      http.url,
      work,
      cookie: cookie,
      userAgent: userAgent,
    );
  }

  static WesternDetailData parsePornhubDetailHtml(
    String body,
    String sourceUrl,
    WesternWork fallback, {
    String cookie = '',
    String userAgent = '',
  }) {
    final doc = html_parser.parse(body);
    var title = _meta(doc, 'og:title');
    title = title.replaceFirst(
      RegExp(r'\s*[-|]\s*Pornhub.*$', caseSensitive: false),
      '',
    );
    if (title.trim().isEmpty) {
      title = _clean(doc.querySelector('h1.title, h1')?.text);
    }
    if (title.trim().isEmpty) title = fallback.title;

    final cover = _meta(doc, 'og:image').isNotEmpty
        ? _meta(doc, 'og:image')
        : fallback.cover;
    var description = _meta(doc, 'description');
    if (description.isEmpty) description = _meta(doc, 'og:description');
    if (description.isEmpty) description = fallback.description;

    var duration = fallback.duration;
    final durationMeta = _meta(doc, 'video:duration');
    final seconds = int.tryParse(durationMeta);
    if (seconds != null && seconds > 0) {
      duration = _formatSeconds(seconds);
    } else if (duration.isEmpty) {
      duration = _clean(
        doc.querySelector('.duration, [class*="video-duration"]')?.text,
      );
    }

    final tags = <String>[];
    final seenTags = <String>{};
    for (final a in doc.querySelectorAll(
      '.tagsWrapper a, .video-tags a, #videoTags a, a[href*="/video?search="], a[href*="/tags/"]',
    )) {
      final t = _clean(a.text);
      if (t.isNotEmpty && t.length <= 40 && seenTags.add(t.toLowerCase())) {
        tags.add(t);
      }
      if (tags.length >= 24) break;
    }
    final actresses = <String>[];
    final seenActresses = <String>{};
    for (final a in doc.querySelectorAll(
      'a[href*="/pornstar/"], a[href*="/model/"], .pornstarsWrapper a',
    )) {
      final t = _clean(a.text);
      if (t.isNotEmpty &&
          t.length <= 60 &&
          seenActresses.add(t.toLowerCase())) {
        actresses.add(t);
      }
      if (actresses.length >= 12) break;
    }
    final maker = _clean(
      doc.querySelector('a[href*="/channels/"], .video-channel a')?.text,
    );

    final effectiveUa = userAgent.trim().isEmpty
        ? browserUserAgent
        : userAgent.trim();
    final variants = _extractPornhubVariants(body, sourceUrl);
    final headers = <String, String>{
      'Referer': sourceUrl,
      'User-Agent': effectiveUa,
      'Accept': '*/*',
    };
    final origin = WesternSites.originOf(sourceUrl);
    if (origin.isNotEmpty) headers['Origin'] = origin;
    if (cookie.trim().isNotEmpty) headers['Cookie'] = cookie.trim();

    final enriched = fallback.copyWith(
      title: title,
      cover: cover,
      description: description,
      duration: duration,
      tags: tags.isEmpty ? fallback.tags : tags,
      actresses: actresses.isEmpty ? fallback.actresses : actresses,
      maker: maker.isEmpty ? fallback.maker : maker,
    );
    return WesternDetailData(
      work: enriched,
      media: WesternMediaInfo(
        variants: variants,
        referer: sourceUrl,
        headers: headers,
      ),
    );
  }

  static List<WesternStreamVariant> _extractPornhubVariants(
    String body,
    String sourceUrl,
  ) {
    var arrayText = _extractBalancedArray(body, 'mediaDefinitions');
    if (arrayText == null) {
      final normalized = body.replaceAll(r'\"', '"').replaceAll(r'\/', '/');
      arrayText = _extractBalancedArray(normalized, 'mediaDefinitions');
    }
    final variants = <WesternStreamVariant>[];
    final seen = <String>{};
    if (arrayText != null) {
      try {
        final decoded = jsonDecode(arrayText);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final rawUrl = (item['videoUrl'] ?? '').toString().trim();
            if (rawUrl.isEmpty) continue;
            final url = _absUrl(sourceUrl, rawUrl);
            if (url.isEmpty || !seen.add(url)) continue;
            final formatRaw = (item['format'] ?? '').toString().toLowerCase();
            final isHls =
                formatRaw == 'hls' || url.toLowerCase().contains('.m3u8');
            var height = int.tryParse((item['height'] ?? '').toString()) ?? 0;
            final quality = (item['quality'] ?? '').toString();
            if (height == 0) {
              final m = RegExp(r'(\d{3,4})').firstMatch(quality);
              height = int.tryParse(m?.group(1) ?? '') ?? 0;
            }
            if (height == 0) height = isHls ? 1080 : 720;
            final label = isHls
                ? (height > 0 ? '${height}P HLS' : '自动 HLS')
                : '${height}P MP4';
            variants.add(
              WesternStreamVariant(
                url: url,
                label: label,
                height: height,
                format: isHls ? 'hls' : 'mp4',
              ),
            );
          }
        }
      } catch (_) {}
    }
    if (variants.isEmpty) {
      return extractMediaVariants(body, sourceUrl);
    }
    variants.sort((a, b) {
      final byHeight = b.height.compareTo(a.height);
      if (byHeight != 0) return byHeight;
      if (a.format == b.format) return 0;
      return a.format == 'hls' ? -1 : 1;
    });
    return variants;
  }

  static String? _extractBalancedArray(String text, String key) {
    final keyIndex = text.indexOf('"$key"');
    if (keyIndex < 0) return null;
    final start = text.indexOf('[', keyIndex);
    if (start < 0) return null;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
      } else {
        if (ch == '"') {
          inString = true;
        } else if (ch == '[') {
          depth++;
        } else if (ch == ']') {
          depth--;
          if (depth == 0) return text.substring(start, i + 1);
        }
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // DickDrainers 官方导览页
  // ---------------------------------------------------------------------------

  static Future<WesternPageResult> fetchDickDrainersLatest({
    bool forceRefresh = false,
  }) async {
    // 软件会记住上次看到的 DickDrainers 页面：默认直接返回本地快照，
    // 即使代理/IP 切换也不会变成另一个页面；只有手动刷新才重新抓取。
    if (!forceRefresh) {
      final cached = await WesternMetaStore.readDickDrainersCache();
      if (cached.isNotEmpty && !cached.every((w) => w.previewImages.isEmpty)) {
        return WesternPageResult(
          works: cached,
          sourceUrl: WesternSites.ddLatestUrl,
        );
      }
    }
    final savedCookie =
        (await WesternMetaStore.read(WesternMetaStore.ddCookieKey)) ?? '';
    var savedUa =
        (await WesternMetaStore.read(WesternMetaStore.ddCookieUaKey)) ?? '';
    if (savedUa.trim().isEmpty) savedUa = westernBrowserUserAgent;
    WesternHttpPage? http;
    try {
      final direct = await _get(
        WesternSites.ddLatestUrl,
        cookie: savedCookie,
        userAgent: savedUa,
        referer: '${WesternSites.ddBase}/',
      );
      if (direct.ok &&
          !looksLikeChallenge(direct.body) &&
          direct.body.trim().length > 350) {
        http = direct;
      }
    } catch (_) {
      http = null;
    }
    var parsed = http == null
        ? null
        : parseDickDrainersPage(http.body, http.url);
    if (parsed == null || parsed.works.isEmpty) {
      // 直连拿到的是空壳 / 挑战页时，用同源 WebView 再抓一次：
      // 浏览器能正常打开的页面，WebView 通常也能拿到真实 DOM。
      try {
        final bridged = await WesternBridgePool.instance.tryFetch(
          WesternSites.ddLatestUrl,
        );
        if (bridged != null &&
            bridged.body.trim().isNotEmpty &&
            !looksLikeChallenge(bridged.body)) {
          final bridgedParsed = parseDickDrainersPage(
            bridged.body,
            bridged.url,
          );
          if (bridgedParsed.works.isNotEmpty) parsed = bridgedParsed;
        }
      } catch (_) {}
    }
    if (parsed != null && parsed.works.isNotEmpty) {
      if (http != null) {
        final mergedCookie = _mergeSetCookies(savedCookie, http.setCookies);
        if (mergedCookie != savedCookie) {
          await WesternMetaStore.write(
            WesternMetaStore.ddCookieKey,
            mergedCookie,
          );
        }
        await WesternMetaStore.write(WesternMetaStore.ddCookieUaKey, savedUa);
      }
      await WesternMetaStore.writeDickDrainersCache(parsed.works);
      return parsed;
    }
    final cached = await WesternMetaStore.readDickDrainersCache();
    if (cached.isNotEmpty) {
      return WesternPageResult(
        works: cached,
        sourceUrl: WesternSites.ddLatestUrl,
      );
    }
    if (http == null) {
      throw WesternApiException('DickDrainers 主页加载失败（网络或 Cloudflare 验证）');
    }
    throw WesternApiException('DickDrainers 页面已打开，但没有找到预览图（页面结构可能变化）');
  }

  static String _mergeSetCookies(String existing, List<String> setCookies) {
    final jar = <String, String>{};
    for (final part in existing.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      jar[part.substring(0, idx).trim()] = part.substring(idx + 1).trim();
    }
    for (final raw in setCookies) {
      final first = raw.split(';').first;
      final idx = first.indexOf('=');
      if (idx <= 0) continue;
      final name = first.substring(0, idx).trim();
      final value = first.substring(idx + 1).trim();
      if (name.isEmpty) continue;
      if (value.isEmpty) {
        jar.remove(name);
      } else {
        jar[name] = value;
      }
    }
    return jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  static WesternPageResult parseDickDrainersPage(
    String body,
    String sourceUrl,
  ) {
    final doc = html_parser.parse(body);
    final baseHref = _clean(doc.querySelector('base')?.attributes['href']);
    final baseUrl = baseHref.isNotEmpty
        ? _absUrl(sourceUrl, baseHref)
        : sourceUrl;
    final works = <WesternWork>[];
    final seen = <String>{};

    // 官方 tour 页每部影片是一个 div.section-video（不是 li）：
    // 标题在 h3 > a，多张缩略图在 .episode_thumbs 中，图片地址使用
    // 懒加载属性 src0_1x / src0_2x / src0_3x，并没有 src。
    final containers = doc.querySelectorAll(
      'div.section-video, .videoDetails, article.video, div.video-item',
    );
    for (final box in containers) {
      // .videoDetails 可能只是 .section-video 的子节点，取最外层容器。
      if (box.classes.contains('videoDetails') &&
          box.parent != null &&
          box.parent!.classes.contains('section-video')) {
        continue;
      }
      final thumbImages = box.querySelectorAll('.episode_thumbs img');
      final images = thumbImages.isNotEmpty
          ? thumbImages
          : box.querySelectorAll('img');
      if (images.isEmpty) continue;
      // 官方导览页一个作品包含多张预览图（.episode_thumbs），
      // 这里全部收集：第一张作为主图，其余作为副预览图展示。
      final previews = <String>[];
      final seenImages = <String>{};
      for (final img in images) {
        final raw = _clean(
          img.attributes['src0_2x'] ??
              img.attributes['src0_1x'] ??
              img.attributes['src0'] ??
              img.attributes['data-zoom-image'] ??
              img.attributes['data-src'] ??
              img.attributes['data-original'] ??
              img.attributes['data-lazy-src'] ??
              img.attributes['src'],
        );
        if (raw.isEmpty) continue;
        final lower = raw.toLowerCase();
        if (lower.startsWith('data:') ||
            lower.contains('logo') ||
            lower.contains('header') ||
            lower.contains('sprite') ||
            lower.contains('placeholder') ||
            lower.contains('/models/') ||
            lower.contains('avatar')) {
          continue;
        }
        final abs = _absUrl(baseUrl, raw);
        if (abs.isEmpty) continue;
        if (seenImages.add(abs)) previews.add(abs);
      }
      if (previews.isEmpty) continue;
      final cover = previews.first;

      final headingLink =
          box.querySelector('h3 a[href]') ??
          box.querySelector('.videoDetails a[href]') ??
          box.querySelector('a[href]');
      final href = _clean(headingLink?.attributes['href']);
      final pageUrl = href.isEmpty
          ? WesternSites.ddLatestUrl
          : _absUrl(baseUrl, href);
      var title = _clean(
        box.querySelector('h3')?.text ??
            box.querySelector('.videoDetails h3')?.text ??
            box.querySelector('.title')?.text,
      );
      if (title.isEmpty) {
        title = _clean(box.querySelector('img')?.attributes['alt']);
      }
      if (title.isEmpty || title.toLowerCase() == 'logo') {
        final file = Uri.tryParse(cover)?.pathSegments.lastOrNull ?? '';
        final base = file.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
        title = base.isNotEmpty ? 'DickDrainers · $base' : 'DickDrainers 预览';
      }

      final detailText = _clean(box.text);
      final dateMatch = RegExp(
        r'Date Added:\s*([A-Za-z]{3,9}\s+\d{1,2},\s+\d{4})',
      ).firstMatch(detailText);
      final durationMatch =
          RegExp(
            r'(\d+\s*(?:min|mins|minutes?))\s*of\s*video',
            caseSensitive: false,
          ).firstMatch(detailText) ??
          RegExp(r'(\d+)\s*min', caseSensitive: false).firstMatch(detailText);
      final actresses = <String>[];
      for (final model in box.querySelectorAll(
        '.featuring a, a[href*="/models/"]',
      )) {
        final name = _clean(model.text);
        if (name.isNotEmpty && !actresses.contains(name)) actresses.add(name);
      }
      final tags = <String>[];
      for (final tagNode in box.querySelectorAll(
        '.categories a, .tags a, a[href*="/categories/"]',
      )) {
        final name = _clean(tagNode.text);
        final lower = name.toLowerCase();
        if (name.isEmpty ||
            lower == 'movies' ||
            lower == 'latest' ||
            tags.contains(name)) {
          continue;
        }
        tags.add(name);
      }
      final slugRaw = Uri.tryParse(pageUrl)?.pathSegments.lastOrNull ?? '';
      final slug = slugRaw
          .replaceAll(RegExp(r'\.(?:html?|php)$', caseSensitive: false), '')
          .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '');
      final id = 'dickdrainers:${slug.isEmpty ? _hashId(cover) : slug}';
      if (!seen.add(id)) continue;
      works.add(
        WesternWork(
          id: id,
          source: 'dickdrainers',
          site: 'dickdrainers',
          siteName: 'DickDrainers',
          title: title,
          cover: cover,
          previewImages: previews,
          pageUrl: pageUrl,
          date: dateMatch == null ? '' : _clean(dateMatch.group(1)),
          duration: durationMatch == null
              ? ''
              : _clean(
                  durationMatch.group(1),
                ).replaceAll(RegExp(r'minutes?', caseSensitive: false), 'min'),
          actresses: actresses,
          tags: tags,
          previewOnly: true,
          description: 'DickDrainers 官方导览页展示的预览条目；点击详情后可通过欧美板块已开启的片源识别并播放。',
        ),
      );
    }

    // 兜底：部分旧版页面把预览图放在 li 中。
    if (works.isEmpty) {
      for (final li in doc.querySelectorAll('li')) {
        final liImages = li.querySelectorAll('img');
        if (liImages.isEmpty) continue;
        final previews = <String>[];
        final seenLi = <String>{};
        for (final img in liImages) {
          final raw = _clean(
            img.attributes['src0_2x'] ??
                img.attributes['src0_1x'] ??
                img.attributes['data-src'] ??
                img.attributes['data-original'] ??
                img.attributes['src'] ??
                '',
          );
          if (raw.isEmpty) continue;
          final lower = raw.toLowerCase();
          if (lower.contains('logo') ||
              lower.contains('header') ||
              lower.contains('icon') ||
              lower.startsWith('data:')) {
            continue;
          }
          final abs = _absUrl(baseUrl, raw);
          if (abs.isNotEmpty && seenLi.add(abs)) previews.add(abs);
        }
        if (previews.isEmpty) continue;
        final cover = previews.first;
        final img = liImages.first;
        final anchor = li.querySelector('a[href]');
        final href = _clean(anchor?.attributes['href']);
        final pageUrl = href.isEmpty
            ? WesternSites.ddLatestUrl
            : _absUrl(baseUrl, href);
        var title = _clean(
          li.querySelector('h3')?.text ?? img.attributes['alt'],
        );
        if (title.isEmpty || title.toLowerCase() == 'logo') {
          final file = Uri.tryParse(cover)?.pathSegments.lastOrNull ?? '';
          final base = file.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
          title = base.isNotEmpty ? 'DickDrainers · $base' : 'DickDrainers 预览';
        }
        final code = title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '');
        final id = 'dickdrainers:${code.isEmpty ? _hashId(cover) : code}';
        if (!seen.add(id)) continue;
        works.add(
          WesternWork(
            id: id,
            source: 'dickdrainers',
            site: 'dickdrainers',
            siteName: 'DickDrainers',
            title: title,
            cover: cover,
            previewImages: previews,
            pageUrl: pageUrl,
            previewOnly: true,
            description: 'DickDrainers 官方导览页展示的预览条目；点击详情后可通过欧美板块已开启的片源识别并播放。',
          ),
        );
      }
    }
    return WesternPageResult(
      works: works,
      sourceUrl: sourceUrl,
      nextPageUrl: '',
    );
  }

  // ---------------------------------------------------------------------------
  // 聚合站：通用抓取 / 列表解析
  // ---------------------------------------------------------------------------

  static String buildAggregatorSearchUrl(
    WesternAggregator aggregator,
    String query,
  ) {
    final q = query.trim();
    if (q.isEmpty) return aggregator.url;
    final host = WesternSites.hostOf(aggregator.url);
    final origin = WesternSites.originOf(aggregator.url);
    final encodedPath = Uri.encodeComponent(q);
    final encodedQuery = Uri.encodeQueryComponent(q);
    if (WesternSites.isXvideosHost(host)) {
      return '$origin/?k=$encodedQuery';
    }
    if (WesternSites.isSpankbangHost(host)) {
      return '$origin/nsfw_search/$encodedPath';
    }
    if (host.contains('allpornstream')) {
      return '$origin/?s=$encodedQuery';
    }
    // 通用站点：若配置的网址本身带参数，则追加 s=关键词；否则走 WordPress 常见 ?s=。
    final uri = Uri.tryParse(aggregator.url);
    if (uri != null &&
        (uri.queryParameters.containsKey('s') ||
            aggregator.url.contains('?s='))) {
      return uri
          .replace(queryParameters: {...uri.queryParameters, 's': q})
          .toString();
    }
    return '$origin/?s=$encodedQuery';
  }

  static Future<WesternHttpPage> _fetchHtmlMaybeBridge(
    String url, {
    String referer = '',
    Map<String, String> extraHeaders = const {},
    int directTimeoutSeconds = 8,
  }) async {
    WesternHttpPage? direct;
    try {
      direct = await _get(
        url,
        referer: referer,
        extraHeaders: extraHeaders,
        timeoutSeconds: directTimeoutSeconds,
      );
    } catch (_) {
      direct = null;
    }
    if (direct != null &&
        direct.ok &&
        !looksLikeChallenge(direct.body) &&
        direct.body.trim().length > 350) {
      return direct;
    }
    final bridged = await WesternBridgePool.instance.tryFetch(url);
    if (bridged != null && bridged.body.trim().isNotEmpty) {
      return WesternHttpPage(status: 200, url: bridged.url, body: bridged.body);
    }
    if (direct != null && direct.ok && !looksLikeChallenge(direct.body)) {
      return direct;
    }
    throw WesternChallengeException('站点被 Cloudflare 拦截或需要验证，请点击「打开验证页」通过一次验证');
  }

  static Future<WesternPageResult> fetchAggregatorPage(
    String url, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _cachedPage(url);
      if (cached != null) return cached;
    }
    final origin = WesternSites.originOf(url);
    final http = await _fetchHtmlMaybeBridge(url, referer: origin);
    final result = parseAggregatorList(http.body, http.url);
    _putPageCache(url, result);
    return result;
  }

  static WesternPageResult parseAggregatorList(String body, String sourceUrl) {
    final host = WesternSites.hostOf(sourceUrl);
    if (WesternSites.isXvideosHost(host)) {
      return parseXvideosList(body, sourceUrl);
    }
    if (WesternSites.isSpankbangHost(host)) {
      return parseSpankbangList(body, sourceUrl);
    }
    return parseGenericList(body, sourceUrl);
  }

  static WesternPageResult parseXvideosList(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final works = <WesternWork>[];
    final seen = <String>{};
    final nodes = doc.querySelectorAll('div.thumb-block, div.thumb-inside');
    for (final node in nodes) {
      final anchor =
          node.querySelector('a[href*="/video"]') ??
          node.querySelector('a[href]');
      final href = _clean(anchor?.attributes['href'] ?? '');
      if (href.isEmpty) continue;
      final pageUrl = _absUrl(sourceUrl, href);
      if (pageUrl.isEmpty) continue;
      final eidMatch = RegExp(r'/video\.([A-Za-z0-9]+)').firstMatch(pageUrl);
      final eid = eidMatch?.group(1) ?? _hashId(pageUrl);
      final img = node.querySelector('img');
      final coverRaw =
          img?.attributes['data-src'] ??
          img?.attributes['data-original'] ??
          img?.attributes['src'] ??
          '';
      final cover = _absUrl(sourceUrl, coverRaw);
      final titleCandidates = [
        node.querySelector('.thumb-under .title a')?.text,
        node.querySelector('.title a')?.text,
        anchor?.attributes['title'],
        img?.attributes['alt'],
      ];
      var title = '';
      for (final c in titleCandidates) {
        final t = _clean(c);
        if (t.isNotEmpty && t != '...') {
          title = t;
          break;
        }
      }
      if (title.isEmpty) continue;
      final duration = _clean(node.querySelector('.duration')?.text);
      final maker = _clean(
        node.querySelector('.metadata .name, .inline-infos .name, .name')?.text,
      );
      final id = 'xvideos:$eid';
      if (!seen.add(id)) continue;
      works.add(
        WesternWork(
          id: id,
          source: 'aggregator',
          site: 'xvideos',
          siteName: 'XVideos',
          title: title,
          cover: cover,
          pageUrl: pageUrl,
          duration: duration,
          maker: maker,
        ),
      );
    }
    return WesternPageResult(
      works: works,
      nextPageUrl: _nextPageFromDocument(doc, sourceUrl),
      sourceUrl: sourceUrl,
    );
  }

  static WesternPageResult parseSpankbangList(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final works = <WesternWork>[];
    final seen = <String>{};

    void addNode(dom.Element node) {
      dom.Element? anchor;
      if (node.localName == 'a' && (node.attributes['href'] ?? '').isNotEmpty) {
        anchor = node;
      }
      if (anchor == null) {
        for (final a in node.querySelectorAll('a[href]')) {
          final href = a.attributes['href'] ?? '';
          if (href.contains('/video')) {
            anchor = a;
            break;
          }
        }
      }
      anchor ??= node.querySelector('a[href]');
      final href = _clean(anchor?.attributes['href'] ?? '');
      if (href.isEmpty || !href.contains('/video')) return;
      final pageUrl = _absUrl(sourceUrl, href);
      if (pageUrl.isEmpty) return;
      final img = node.querySelector('img') ?? anchor?.querySelector('img');
      String coverRaw = '';
      if (img != null) {
        final candidates = [
          img.attributes['data-src'],
          img.attributes['data-original'],
          img.attributes['data-lazy-src'],
          img.attributes['src'],
          img.attributes['data-srcset'],
        ];
        for (final c in candidates) {
          final v = _clean(c);
          if (v.isNotEmpty &&
              !v.contains('data:image') &&
              !v.startsWith('about:')) {
            coverRaw = v.split(',').first.trim().split(' ').first;
            break;
          }
        }
      }
      final cover = _absUrl(sourceUrl, coverRaw);
      final titleCandidates = [
        node.querySelector('h2')?.text,
        node.querySelector('.title, .video-title, .n')?.text,
        anchor?.attributes['title'],
        img?.attributes['alt'],
        anchor?.text,
      ];
      var title = '';
      for (final c in titleCandidates) {
        final t = _clean(c);
        if (t.isNotEmpty && t != '...') {
          title = t;
          break;
        }
      }
      if (title.isEmpty) return;
      final duration = _clean(
        node.querySelector('.duration, .length, .time, .video-duration')?.text,
      );
      final uri = Uri.tryParse(pageUrl);
      final segs = uri?.pathSegments.where((e) => e.isNotEmpty).toList() ?? [];
      var key = segs.isNotEmpty ? segs.first : '';
      if (key == 'video' && segs.length > 1) key = segs[1];
      if (key.isEmpty) key = _hashId(pageUrl);
      final id = 'spankbang:$key';
      if (!seen.add(id)) return;
      works.add(
        WesternWork(
          id: id,
          source: 'aggregator',
          site: 'spankbang',
          siteName: 'SpankBang',
          title: title,
          cover: cover,
          pageUrl: pageUrl,
          duration: duration,
        ),
      );
    }

    final containers = doc.querySelectorAll(
      '.video-item, .video-item-block, a.video-item, .js-video-item, div[data-vid]',
    );
    for (final node in containers) {
      addNode(node);
    }
    if (works.isEmpty) {
      for (final a in doc.querySelectorAll('a[href*="/video"]')) {
        if (a.querySelector('img') != null) addNode(a);
      }
    }
    return WesternPageResult(
      works: works,
      nextPageUrl: _nextPageFromDocument(doc, sourceUrl),
      sourceUrl: sourceUrl,
    );
  }

  static WesternPageResult parseGenericList(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final works = <WesternWork>[];
    final seenIds = <String>{};
    final host = WesternSites.hostOf(sourceUrl);
    final siteName = WesternSites.brandForHost(host);

    void addNode(dom.Element node) {
      dom.Element? anchor;
      for (final a in node.querySelectorAll('a[href]')) {
        if (a.querySelector('img') != null) {
          anchor = a;
          break;
        }
      }
      anchor ??= node.querySelector('a[href]');
      if (anchor == null) return;
      final href = _clean(anchor.attributes['href'] ?? '');
      if (href.isEmpty ||
          href.startsWith('#') ||
          href.startsWith('javascript:') ||
          href.startsWith('mailto:')) {
        return;
      }
      final pageUrl = _absUrl(sourceUrl, href);
      if (pageUrl.isEmpty || pageUrl == sourceUrl) return;
      final lowerUrl = pageUrl.toLowerCase();
      if (lowerUrl.contains('login') ||
          lowerUrl.contains('register') ||
          lowerUrl.contains('wp-login') ||
          lowerUrl.contains('privacy') ||
          lowerUrl.contains('dmca') ||
          lowerUrl.contains('terms') ||
          lowerUrl.contains('contact') ||
          lowerUrl.contains('subscribe')) {
        return;
      }
      final img = anchor.querySelector('img') ?? node.querySelector('img');
      if (img == null) return;
      String coverRaw = '';
      for (final attr in const [
        'data-src',
        'data-original',
        'data-lazy-src',
        'data-thumb',
        'src',
        'data-srcset',
      ]) {
        final v = _clean(img.attributes[attr]);
        if (v.isNotEmpty &&
            !v.contains('data:image') &&
            !v.startsWith('about:')) {
          coverRaw = v.split(',').first.trim().split(' ').first;
          break;
        }
      }
      final cover = _absUrl(sourceUrl, coverRaw);
      if (cover.isEmpty) return;
      final titleCandidates = [
        anchor.attributes['title'],
        img.attributes['alt'],
        node
            .querySelector('h1, h2, h3, h4, .title, .video-title, .entry-title')
            ?.text,
        anchor.text,
      ];
      var title = '';
      for (final c in titleCandidates) {
        final t = _clean(c);
        if (t.isNotEmpty && t != '...' && t.toLowerCase() != 'logo') {
          title = t;
          break;
        }
      }
      if (title.isEmpty) return;
      final duration = _clean(
        node.querySelector('.duration, .time, .length, .video-duration')?.text,
      );
      final uri = Uri.tryParse(pageUrl);
      final key = (uri?.path ?? pageUrl).replaceAll(RegExp(r'/+$'), '');
      final id = 'aggregator:${host.isEmpty ? 'site' : host}:${_hashId(key)}';
      if (!seenIds.add(id)) return;
      works.add(
        WesternWork(
          id: id,
          source: 'aggregator',
          site: host.isEmpty ? 'aggregator' : host,
          siteName: siteName,
          title: title,
          cover: cover,
          pageUrl: pageUrl,
          duration: duration,
        ),
      );
    }

    final containers = doc.querySelectorAll(
      '.video-item, .post-item, .video-card, article, .card, .thumb-block, .loop-item, .entry, .item',
    );
    for (final node in containers) {
      addNode(node);
    }
    if (works.isEmpty) {
      for (final a in doc.querySelectorAll('a[href]')) {
        if (a.querySelector('img') != null) addNode(a);
      }
    }
    return WesternPageResult(
      works: works,
      nextPageUrl: _nextPageFromDocument(doc, sourceUrl),
      sourceUrl: sourceUrl,
    );
  }

  // ---------------------------------------------------------------------------
  // 详情与流地址解析
  // ---------------------------------------------------------------------------

  static Future<WesternDetailData> fetchDetail(
    WesternWork work, {
    String cookie = '',
    String userAgent = '',
  }) async {
    if (work.source == 'pornhub') {
      return fetchPornhubDetail(work, cookie: cookie, userAgent: userAgent);
    }
    if (work.source == 'irm') {
      final detail = await IrmlabApiService.fetchDetail(work);
      return WesternDetailData(work: detail);
    }
    if (work.source == 'aggregator') {
      return fetchAggregatorDetail(work);
    }
    return WesternDetailData(work: work);
  }

  static Future<WesternDetailData> fetchAggregatorDetail(
    WesternWork work,
  ) async {
    final http = await _fetchHtmlMaybeBridge(
      work.pageUrl,
      referer: WesternSites.originOf(work.pageUrl),
    );
    return parseAggregatorDetailFromHtml(http.body, http.url, work);
  }

  static Future<WesternDetailData> parseAggregatorDetailFromHtml(
    String body,
    String sourceUrl,
    WesternWork fallback,
  ) async {
    final host = WesternSites.hostOf(sourceUrl);
    if (WesternSites.isXvideosHost(host)) {
      return _parseXvideosDetailFromHtml(body, sourceUrl, fallback);
    }
    if (WesternSites.isSpankbangHost(host)) {
      return _parseGenericDetail(body, sourceUrl, fallback);
    }
    return _parseGenericDetail(body, sourceUrl, fallback);
  }

  static Future<WesternDetailData> _parseXvideosDetailFromHtml(
    String body,
    String sourceUrl,
    WesternWork fallback,
  ) async {
    final doc = html_parser.parse(body);
    final eidMatch = RegExp(
      r'''setEncodedIdVideo\(\s*['"]([^'"]+)''',
    ).firstMatch(body);
    final pathMatch = RegExp(r'/video\.([A-Za-z0-9]+)').firstMatch(sourceUrl);
    final eid = eidMatch?.group(1) ?? pathMatch?.group(1) ?? '';
    final cdnMatch =
        RegExp(r'''setIdCdnHLS\(\s*['"]?(\d+)''').firstMatch(body) ??
        RegExp(r'''setIdCDN\(\s*['"]?(\d+)''').firstMatch(body) ??
        RegExp(r'''setIdCdn\(\s*['"]?(\d+)''').firstMatch(body);
    final cdn = cdnMatch?.group(1) ?? '21';

    var title = _meta(doc, 'og:title');
    title = title.replaceFirst(
      RegExp(r'\s*[-|]\s*(XVideos|XVIDEOS).*$', caseSensitive: false),
      '',
    );
    if (title.trim().isEmpty) {
      title = _clean(doc.querySelector('h2.page-title, h1')?.text);
      title = title.replaceFirst(
        RegExp(r'\s+\d+min.*$', caseSensitive: false),
        '',
      );
    }
    if (title.trim().isEmpty) title = fallback.title;
    final cover = _meta(doc, 'og:image').isNotEmpty
        ? _meta(doc, 'og:image')
        : fallback.cover;
    var description = _meta(doc, 'description');
    if (description.isEmpty) description = _meta(doc, 'og:description');
    var duration = _clean(doc.querySelector('.duration')?.text);
    if (duration.isEmpty) duration = fallback.duration;
    var date = fallback.date;
    final dateMeta = _meta(doc, 'upload_date');
    if (dateMeta.isNotEmpty) date = dateMeta;

    final tags = <String>[];
    final seenTags = <String>{};
    for (final a in doc.querySelectorAll(
      'a[href*="/tags/"], .video-tags-list a, .video-tags a',
    )) {
      final t = _clean(a.text);
      if (t.isNotEmpty && t.length <= 40 && seenTags.add(t.toLowerCase())) {
        tags.add(t);
      }
      if (tags.length >= 20) break;
    }
    final actresses = <String>[];
    final seenActresses = <String>{};
    for (final a in doc.querySelectorAll(
      'a[href*="/models/"], a[href*="/pornstars/"], .video-tags-list li.model a',
    )) {
      final t = _clean(a.text);
      if (t.isNotEmpty &&
          t.length <= 60 &&
          seenActresses.add(t.toLowerCase())) {
        actresses.add(t);
      }
      if (actresses.length >= 12) break;
    }
    final maker = _clean(
      doc.querySelector('.main-uploader .name, .uploader a, .name')?.text,
    );

    final enriched = fallback.copyWith(
      title: title,
      cover: cover,
      description: description,
      duration: duration,
      date: date,
      tags: tags.isEmpty ? fallback.tags : tags,
      actresses: actresses.isEmpty ? fallback.actresses : actresses,
      maker: maker.isEmpty ? fallback.maker : maker,
    );

    final origin = WesternSites.originOf(sourceUrl);
    final base = origin.isNotEmpty ? origin : WesternSites.xvBase;
    final headers = <String, String>{
      'Referer': sourceUrl,
      'User-Agent': browserUserAgent,
      'Accept': '*/*',
    };
    if (origin.isNotEmpty) headers['Origin'] = origin;
    if (eid.isNotEmpty) {
      try {
        final api = await _get(
          '$base/html5player/getvideo/$eid/$cdn',
          referer: sourceUrl,
          userAgent: browserUserAgent,
          extraHeaders: const {
            'X-Requested-With': 'XMLHttpRequest',
            'Accept': 'application/json, text/plain, */*',
          },
        );
        if (api.ok) {
          final parsed = parseXvideosGetVideoJson(
            api.body,
            sourceUrl,
            userAgent: browserUserAgent,
          );
          if (parsed.variants.isNotEmpty) {
            return WesternDetailData(work: enriched, media: parsed);
          }
        }
      } catch (_) {}
    }
    final extracted = _extractMediaInternal(body, sourceUrl);
    return WesternDetailData(
      work: enriched,
      media: extracted.variants.isEmpty
          ? null
          : WesternMediaInfo(
              variants: extracted.variants,
              referer: sourceUrl,
              headers: headers,
            ),
    );
  }

  static WesternMediaInfo parseXvideosGetVideoJson(
    String jsonBody,
    String sourceUrl, {
    String userAgent = '',
  }) {
    final variants = <WesternStreamVariant>[];
    final seen = <String>{};
    try {
      final decoded = jsonDecode(jsonBody);
      if (decoded is Map) {
        String pick(dynamic v) {
          if (v is String) return v.trim();
          if (v is Map) {
            for (final key in const ['url', 'src', 'videoUrl', 'hls']) {
              final s = v[key];
              if (s is String && s.trim().isNotEmpty) return s.trim();
            }
          }
          return '';
        }

        final hls = _absUrl(sourceUrl, pick(decoded['hls']));
        final high = _absUrl(sourceUrl, pick(decoded['mp4_high']));
        final low = _absUrl(sourceUrl, pick(decoded['mp4_low']));
        if (hls.isNotEmpty && seen.add(hls)) {
          variants.add(
            WesternStreamVariant(
              url: hls,
              label: '自动 HLS（高画质）',
              height: 1080,
              format: 'hls',
            ),
          );
        }
        if (high.isNotEmpty && seen.add(high)) {
          variants.add(
            WesternStreamVariant(
              url: high,
              label: '高画质 MP4',
              height: 720,
              format: 'mp4',
            ),
          );
        }
        if (low.isNotEmpty && seen.add(low)) {
          variants.add(
            WesternStreamVariant(
              url: low,
              label: '省流 MP4',
              height: 480,
              format: 'mp4',
            ),
          );
        }
      }
    } catch (_) {}
    variants.sort((a, b) => b.height.compareTo(a.height));
    return WesternMediaInfo(
      variants: variants,
      referer: sourceUrl,
      headers: {
        'Referer': sourceUrl,
        'User-Agent': userAgent.trim().isEmpty
            ? browserUserAgent
            : userAgent.trim(),
        'Accept': '*/*',
      },
    );
  }

  static Future<WesternDetailData> _parseGenericDetail(
    String body,
    String sourceUrl,
    WesternWork fallback,
  ) async {
    final doc = html_parser.parse(body);
    var title = _meta(doc, 'og:title');
    if (title.trim().isEmpty) {
      title = _clean(
        doc.querySelector('h1, .video-title, .entry-title, title')?.text,
      );
    }
    if (title.trim().isEmpty) title = fallback.title;
    title = title.replaceFirst(
      RegExp(r'\s*[-|]\s*(SpankBang|AllPornStream).*$', caseSensitive: false),
      '',
    );
    final cover = _meta(doc, 'og:image').isNotEmpty
        ? _meta(doc, 'og:image')
        : fallback.cover;
    var description = _meta(doc, 'description');
    if (description.isEmpty) description = _meta(doc, 'og:description');
    if (description.isEmpty) description = fallback.description;

    var duration = fallback.duration;
    final durationMeta = _meta(doc, 'video:duration');
    final seconds = int.tryParse(durationMeta);
    if (seconds != null && seconds > 0) {
      duration = _formatSeconds(seconds);
    } else if (duration.isEmpty) {
      duration = _clean(
        doc.querySelector('.duration, .time, .length, .video-duration')?.text,
      );
    }
    final date = _meta(doc, 'upload_date').isNotEmpty
        ? _meta(doc, 'upload_date')
        : fallback.date;

    final tags = <String>[];
    final seenTags = <String>{};
    for (final a in doc.querySelectorAll(
      'a[href*="/tag/"], a[href*="/tags/"], a[href*="/category/"], .tags a',
    )) {
      final t = _clean(a.text).replaceFirst('#', '');
      if (t.isNotEmpty && t.length <= 40 && seenTags.add(t.toLowerCase())) {
        tags.add(t);
      }
      if (tags.length >= 20) break;
    }
    final actresses = <String>[];
    final seenActresses = <String>{};
    for (final a in doc.querySelectorAll(
      'a[href*="/pornstar/"], a[href*="/actor/"], a[href*="/model/"]',
    )) {
      final t = _clean(a.text);
      if (t.isNotEmpty &&
          t.length <= 60 &&
          seenActresses.add(t.toLowerCase())) {
        actresses.add(t);
      }
      if (actresses.length >= 12) break;
    }
    final maker = _clean(
      doc.querySelector('.uploader a, .author a, .studio a, .channel a')?.text,
    );
    final enriched = fallback.copyWith(
      title: title,
      cover: cover,
      description: description,
      duration: duration,
      date: date,
      tags: tags.isEmpty ? fallback.tags : tags,
      actresses: actresses.isEmpty ? fallback.actresses : actresses,
      maker: maker.isEmpty ? fallback.maker : maker,
    );

    final extracted = _extractMediaInternal(body, sourceUrl);
    var variants = extracted.variants;
    var referer = sourceUrl;
    var headers = <String, String>{
      'Referer': sourceUrl,
      'User-Agent': browserUserAgent,
      'Accept': '*/*',
    };
    if (variants.isEmpty && extracted.iframes.isNotEmpty) {
      for (final iframe in extracted.iframes.take(4)) {
        try {
          final iframePage = await _fetchHtmlMaybeBridge(
            iframe,
            referer: sourceUrl,
          );
          final nested = _extractMediaInternal(iframePage.body, iframePage.url);
          if (nested.variants.isNotEmpty) {
            variants = nested.variants;
            referer = iframePage.url;
            final iframeOrigin = WesternSites.originOf(iframePage.url);
            headers = <String, String>{
              'Referer': iframePage.url,
              'User-Agent': browserUserAgent,
              'Accept': '*/*',
              if (iframeOrigin.isNotEmpty) 'Origin': iframeOrigin,
            };
            break;
          }
          if (nested.iframes.isNotEmpty) {
            for (final nestedIframe in nested.iframes.take(2)) {
              try {
                final page2 = await _fetchHtmlMaybeBridge(
                  nestedIframe,
                  referer: iframePage.url,
                );
                final nested2 = _extractMediaInternal(page2.body, page2.url);
                if (nested2.variants.isNotEmpty) {
                  variants = nested2.variants;
                  referer = page2.url;
                  final o = WesternSites.originOf(page2.url);
                  headers = <String, String>{
                    'Referer': page2.url,
                    'User-Agent': browserUserAgent,
                    'Accept': '*/*',
                    if (o.isNotEmpty) 'Origin': o,
                  };
                  break;
                }
              } catch (_) {}
            }
            if (variants.isNotEmpty) break;
          }
        } catch (_) {}
      }
    }
    return WesternDetailData(
      work: enriched,
      media: variants.isEmpty
          ? null
          : WesternMediaInfo(
              variants: variants,
              referer: referer,
              headers: headers,
            ),
    );
  }

  static List<WesternStreamVariant> extractMediaVariants(
    String rawBody,
    String sourceUrl,
  ) {
    return _extractMediaInternal(rawBody, sourceUrl).variants;
  }

  static _ExtractedMedia _extractMediaInternal(
    String rawBody,
    String sourceUrl,
  ) {
    final normalized = rawBody
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u002f', '/')
        .replaceAll(r'\u003A', ':')
        .replaceAll(r'\u003a', ':')
        .replaceAll('&amp;', '&')
        .replaceAll(r'\x22', '"');
    final doc = html_parser.parse(normalized);
    final candidates = <_MediaCandidate>[];
    final seenUrls = <String>{};
    final iframes = <String>[];
    final seenIframes = <String>{};

    void addUrl(String rawUrl, {String context = ''}) {
      final url = _absUrl(sourceUrl, rawUrl.trim());
      if (url.isEmpty) return;
      final lower = url.toLowerCase();
      if (!lower.contains('.m3u8') && !lower.contains('.mp4')) return;
      if (lower.contains('/preview')) return;
      if (!seenUrls.add(url)) return;
      final isHls = lower.contains('.m3u8');
      var height = 0;
      final urlHeight = RegExp(
        r'(2160|1440|1080|720|480|360|240)[pP]',
      ).firstMatch(url);
      if (urlHeight != null) {
        height = int.tryParse(urlHeight.group(1)!) ?? 0;
      }
      if (height == 0 && context.isNotEmpty) {
        final ctx = context.length > 500 ? context : context;
        final ctxHeight = RegExp(
          r'(2160|1440|1080|720|480|360|240)\s*[pP]',
        ).firstMatch(ctx);
        if (ctxHeight != null) {
          height = int.tryParse(ctxHeight.group(1)!) ?? 0;
        }
      }
      final label = isHls
          ? (height > 0 ? '${height}P HLS' : '自动 HLS')
          : (height > 0 ? '${height}P MP4' : 'MP4 直链');
      candidates.add(
        _MediaCandidate(
          url: url,
          height: isHls && height == 0 ? 1080 : (height == 0 ? 720 : height),
          isHls: isHls,
          label: label,
        ),
      );
    }

    for (final video in doc.querySelectorAll('video')) {
      final attrs = video.attributes;
      final ctx = video.outerHtml;
      for (final key in const [
        'src',
        'data-src',
        'data-video',
        'data-video-url',
        'data-mp4',
        'data-hls',
        'data-playlist',
      ]) {
        addUrl(attrs[key] ?? '', context: ctx);
      }
      for (final source in video.querySelectorAll('source')) {
        addUrl(source.attributes['src'] ?? '', context: source.outerHtml);
      }
    }

    for (final iframe in doc.querySelectorAll('iframe')) {
      final src = _absUrl(sourceUrl, iframe.attributes['src'] ?? '');
      if (src.isEmpty) continue;
      final lower = src.toLowerCase();
      if (lower.contains('doubleclick') ||
          lower.contains('googlesyndication') ||
          lower.contains('trafficjunky') ||
          lower.contains('exoclick') ||
          lower.contains('juicyads') ||
          lower.contains('about:blank')) {
        continue;
      }
      if (seenIframes.add(src)) iframes.add(src);
    }

    final urlPattern = RegExp(
      r'''(?:https?:)?//[^\s"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?''',
      caseSensitive: false,
    );
    for (final m in urlPattern.allMatches(normalized)) {
      final start = m.start;
      final context = normalized.substring(
        start > 120 ? start - 120 : 0,
        m.end + 120 < normalized.length ? m.end + 120 : normalized.length,
      );
      addUrl(m.group(0) ?? '', context: context);
    }

    candidates.sort((a, b) {
      final byHeight = b.height.compareTo(a.height);
      if (byHeight != 0) return byHeight;
      if (a.isHls == b.isHls) return 0;
      return a.isHls ? -1 : 1;
    });
    final variants = candidates
        .take(10)
        .map(
          (c) => WesternStreamVariant(
            url: c.url,
            label: c.label,
            height: c.height,
            format: c.isHls ? 'hls' : 'mp4',
          ),
        )
        .toList(growable: false);
    return _ExtractedMedia(variants: variants, iframes: iframes);
  }

  static WesternStreamSelection selectStream(
    WesternMediaInfo media, {
    String quality = 'auto',
    String userAgent = '',
  }) {
    if (media.variants.isEmpty) {
      throw WesternApiException('未解析到可播放的视频地址，可点击「原网页」在外部浏览器打开');
    }
    final variants = [...media.variants];
    variants.sort((a, b) {
      final byHeight = b.height.compareTo(a.height);
      if (byHeight != 0) return byHeight;
      if (a.format == b.format) return 0;
      return a.format == 'hls' ? -1 : 1;
    });

    int? target;
    final q = quality.toLowerCase();
    if (q == 'auto' || q.isEmpty) {
      target = Platform.isWindows ? null : 720;
    } else {
      final m = RegExp(r'(\d{3,4})').firstMatch(q);
      target = int.tryParse(m?.group(1) ?? '');
    }

    WesternStreamVariant picked;
    if (target == null) {
      picked = variants.first;
    } else {
      final targetHeight = target;
      final exact = variants.where((v) => v.height == targetHeight).toList();
      if (exact.isNotEmpty) {
        picked = exact.first;
      } else {
        picked = variants.reduce((best, cur) {
          final db = (best.height - targetHeight).abs();
          final dc = (cur.height - targetHeight).abs();
          if (dc < db) return cur;
          if (dc > db) return best;
          if (cur.height > best.height) return cur;
          if (cur.height == best.height && cur.format == 'hls') return cur;
          return best;
        });
      }
    }
    final headers = <String, String>{...media.headers};
    if (headers['Referer'] == null || headers['Referer']!.trim().isEmpty) {
      if (media.referer.trim().isNotEmpty) headers['Referer'] = media.referer;
    }
    if (headers['User-Agent'] == null ||
        headers['User-Agent']!.trim().isEmpty) {
      headers['User-Agent'] = userAgent.trim().isEmpty
          ? browserUserAgent
          : userAgent.trim();
    }
    if (!headers.containsKey('Accept')) headers['Accept'] = '*/*';
    return WesternStreamSelection(variant: picked, headers: headers);
  }
}

class _MediaCandidate {
  const _MediaCandidate({
    required this.url,
    required this.height,
    required this.isHls,
    required this.label,
  });

  final String url;
  final int height;
  final bool isHls;
  final String label;
}

class _ExtractedMedia {
  const _ExtractedMedia({required this.variants, required this.iframes});

  final List<WesternStreamVariant> variants;
  final List<String> iframes;
}

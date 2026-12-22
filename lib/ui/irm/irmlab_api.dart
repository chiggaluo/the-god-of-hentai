import 'dart:async';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../western/western_models.dart';

class IrmlabApiException implements Exception {
  IrmlabApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

String irmErrorMessage(Object error, {String fallback = 'IRMLAB 加载失败，请稍后重试'}) {
  if (error is IrmlabApiException) return error.message;
  if (error is TimeoutException) return '请求超时，请稍后重试';
  return fallback;
}

class IrmlabPageResult {
  const IrmlabPageResult({
    required this.works,
    this.nextPageUrl = '',
    this.sourceUrl = '',
    this.currentPage = 1,
    this.totalPages = 1,
    this.totalCount = 0,
  });

  final List<WesternWork> works;
  final String nextPageUrl;
  final String sourceUrl;
  final int currentPage;
  final int totalPages;
  final int totalCount;
}

/// IRMLAB（イラマチオ研究所）全作品一覧的抓取与解析。
///
/// 列表主入口：https://irm.avlabo.com/releasedate.php
/// 下一页是 /releasedate_2.php、/releasedate_3.php …（共 99 页）。
class IrmlabApiService {
  const IrmlabApiService._();

  static const baseUrl = 'https://irm.avlabo.com';
  static const releaseUrl = '$baseUrl/releasedate.php';
  static const siteName = 'IRMLAB';

  static const _browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Safari/537.36';

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
    ),
  );

  static Future<IrmlabPageResult> fetchReleasedPage(String url) async {
    final target = url.trim().isEmpty ? releaseUrl : url.trim();
    final http = await _getHtml(target, referer: '$baseUrl/releasedate.php');
    final result = parseReleasedPage(http.body, http.url);
    if (result.works.isEmpty) {
      throw IrmlabApiException('IRMLAB 页面已打开，但没有解析到作品（页面结构可能变化）');
    }
    return result;
  }

  static Future<WesternWork> fetchDetail(WesternWork work) async {
    final url = work.pageUrl.trim();
    if (url.isEmpty) return work;
    final http = await _getHtml(url, referer: releaseUrl);
    return parseDetailPage(http.body, http.url, work);
  }

  static Future<({int status, String url, String body})> _getHtml(
    String url, {
    String referer = '',
  }) async {
    try {
      final res = await _dio.get<String>(
        url,
        options: Options(
          headers: {
            'User-Agent': _browserUserAgent,
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            'Accept-Language': 'ja,en;q=0.8',
            if (referer.trim().isNotEmpty) 'Referer': referer.trim(),
          },
          followRedirects: true,
          maxRedirects: 6,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      final status = res.statusCode ?? 0;
      final body = res.data ?? '';
      if (status < 200 || status >= 300) {
        throw IrmlabApiException('IRMLAB 服务器返回 HTTP $status');
      }
      if (body.trim().length < 200) {
        throw IrmlabApiException('IRMLAB 返回了空页面，请稍后重试');
      }
      final lower = body.toLowerCase();
      if (lower.contains('just a moment') ||
          lower.contains('cf-challenge-running')) {
        throw IrmlabApiException('IRMLAB 触发了 Cloudflare 验证，请稍后重试');
      }
      return (status: status, url: res.realUri.toString(), body: body);
    } on IrmlabApiException {
      rethrow;
    } on DioException catch (e) {
      throw IrmlabApiException(_friendlyDioError(e));
    } catch (e) {
      throw IrmlabApiException('IRMLAB 网络请求失败：$e');
    }
  }

  static String _friendlyDioError(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return '请求超时，请稍后重试';
      case DioExceptionType.connectionError:
        return '网络连接失败，请检查网络或代理';
      case DioExceptionType.badCertificate:
        return 'TLS 证书校验失败，请检查网络环境';
      case DioExceptionType.cancel:
        return '请求已取消';
      case DioExceptionType.badResponse:
        return 'IRMLAB 服务器返回 HTTP ${e.response?.statusCode ?? '错误'}';
      case DioExceptionType.unknown:
        return 'IRMLAB 网络请求失败，请稍后重试';
    }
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

  static String _attr(dom.Element? element, String name) {
    final raw = element?.attributes[name] ?? '';
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// 解析 https://irm.avlabo.com/releasedate.php 这类列表页。
  ///
  /// 页面结构：
  /// `#sort-app.entries.thumb_list > .row > article > .thumb_link`
  /// 其中 `a[href]` 指向 /archives/...php，`.thumb_link_img img` 是封面，
  /// `.thumb_link_person` 是厂牌/人物，`.thumb_link_date` 是发售日。
  static IrmlabPageResult parseReleasedPage(String body, String sourceUrl) {
    final doc = html_parser.parse(body);
    final articles = <dom.Element>[];
    final root =
        doc.querySelector('#sort-app') ??
        doc.querySelector('.entries.thumb_list');
    if (root != null) {
      articles.addAll(root.querySelectorAll('article'));
    }
    if (articles.isEmpty) {
      for (final article in doc.querySelectorAll('main article, article')) {
        if (article.querySelector('.thumb_link') != null) {
          articles.add(article);
        }
      }
    }

    final works = <WesternWork>[];
    final seen = <String>{};
    for (final article in articles) {
      final box = article.querySelector('.thumb_link') ?? article;
      final link =
          box.querySelector('a[href]') ?? article.querySelector('a[href]');
      if (link == null) continue;
      final href = _attr(link, 'href');
      final pageUrl = _absUrl(sourceUrl, href);
      if (pageUrl.isEmpty) continue;

      final img =
          box.querySelector('.thumb_link_img img') ?? box.querySelector('img');
      final cover = _absUrl(
        sourceUrl,
        _attr(img, 'src').isNotEmpty
            ? _attr(img, 'src')
            : (_attr(img, 'data-src').isNotEmpty
                  ? _attr(img, 'data-src')
                  : _attr(img, 'data-original')),
      );

      var title = _clean(link.attributes['title']);
      if (title.isEmpty) {
        title = _clean(box.querySelector('.thumb_link_ttl')?.text);
      }
      if (title.isEmpty) title = _clean(img?.attributes['alt']);
      if (title.isEmpty && cover.isEmpty) continue;

      final rawId = _attr(box.querySelector('.thumb_link'), 'id').isNotEmpty
          ? _attr(box.querySelector('.thumb_link'), 'id')
          : _attr(article.querySelector('[id]'), 'id');
      final pathSlug = Uri.tryParse(pageUrl)?.pathSegments.lastOrNull ?? '';
      final fallbackId = pathSlug.replaceAll(
        RegExp(r'\.(?:html?|php)$', caseSensitive: false),
        '',
      );
      final mediaId = rawId.isNotEmpty ? rawId : fallbackId;
      final id = 'irm:${mediaId.isEmpty ? _hashId(pageUrl) : mediaId}';
      if (!seen.add(id)) continue;

      final personLink =
          box.querySelector('.thumb_link_person a') ??
          box.querySelector('.thumb_link_person');
      final maker = _clean(personLink?.text);

      final rawDate = _clean(box.querySelector('.thumb_link_date')?.text);
      final dateMatch = RegExp(
        r'\d{4}[.\-/]\d{1,2}[.\-/]\d{1,2}',
      ).firstMatch(rawDate);
      final date = dateMatch?.group(0) ?? rawDate;

      final expectation = _attr(
        box.querySelector('.thumb_link_kitai'),
        'title',
      );
      final tags = <String>[];
      if (expectation.isNotEmpty) tags.add(expectation);

      works.add(
        WesternWork(
          id: id,
          source: 'irm',
          site: 'irm',
          siteName: siteName,
          title: title.isEmpty ? 'IRMLAB 作品' : title,
          cover: cover,
          previewImages: cover.isEmpty ? const [] : [cover],
          pageUrl: pageUrl,
          date: date,
          maker: maker,
          tags: tags,
        ),
      );
    }

    int currentPage = 1;
    int totalPages = 1;
    int totalCount = 0;
    final counterText = _clean(doc.querySelector('#sort-counter')?.text);
    final countMatch = RegExp(r'([\d,]+)\s*タイトル').firstMatch(counterText);
    if (countMatch != null) {
      totalCount = int.tryParse(countMatch.group(1)!.replaceAll(',', '')) ?? 0;
    }
    final pageMatch = RegExp(
      r'ページ\s*(\d+)\s*/\s*(\d+)',
    ).firstMatch(counterText);
    if (pageMatch != null) {
      currentPage = int.tryParse(pageMatch.group(1)!) ?? 1;
      totalPages = int.tryParse(pageMatch.group(2)!) ?? 1;
    } else {
      final pageFromUrl = RegExp(
        r'releasedate_(\d+)\.php',
      ).firstMatch(sourceUrl);
      if (pageFromUrl != null) {
        currentPage = int.tryParse(pageFromUrl.group(1)!) ?? 1;
      }
    }

    var nextPageUrl = '';
    final nextLink =
        doc.querySelector('#sort-counter a[rel="next"]') ??
        doc.querySelector('a[rel="next"][href]');
    if (nextLink != null) {
      nextPageUrl = _absUrl(sourceUrl, _attr(nextLink, 'href'));
    }
    if (totalPages <= currentPage && nextPageUrl.isEmpty) {
      totalPages = totalPages < currentPage ? currentPage : totalPages;
    }

    return IrmlabPageResult(
      works: works,
      nextPageUrl: nextPageUrl,
      sourceUrl: sourceUrl,
      currentPage: currentPage,
      totalPages: totalPages,
      totalCount: totalCount,
    );
  }

  /// 解析 IRMLAB 作品详情页，并把简介、标签、厂牌、发售日合并回 [fallback]。
  static WesternWork parseDetailPage(
    String body,
    String sourceUrl,
    WesternWork fallback,
  ) {
    final doc = html_parser.parse(body);
    final article =
        doc.querySelector('article.entry') ??
        doc.querySelector('main article') ??
        doc.documentElement;
    if (article == null) return fallback;

    final header = article.querySelector('header');
    var title = _clean(header?.querySelector('h1')?.text);
    if (title.isEmpty) title = _clean(fallback.title);
    if (title.isEmpty) {
      title = _clean(
        doc.querySelector('meta[property="og:title"]')?.attributes['content'],
      );
    }

    final ogImage = _clean(
      doc.querySelector('meta[property="og:image"]')?.attributes['content'],
    );
    final packageImage = _attr(article.querySelector('.entryleft img'), 'src');
    final rawCover = ogImage.isNotEmpty ? ogImage : packageImage;
    final cover = rawCover.isEmpty
        ? fallback.cover
        : _absUrl(sourceUrl, rawCover);

    final release = _clean(article.querySelector('.date_release')?.text);
    final date = release.isNotEmpty ? release : fallback.date;

    var maker = _clean(header?.querySelector('a[href^="/archives/cat"]')?.text);
    if (maker.isEmpty) {
      maker = _clean(header?.querySelector('a[href*="/creator/"]')?.text);
    }
    if (maker.isEmpty) maker = fallback.maker;

    final genres = <String>[];
    for (final link in article.querySelectorAll('header .genre-line a')) {
      final name = _clean(link.text);
      if (name.isNotEmpty && !genres.contains(name)) genres.add(name);
    }

    final description = _descriptionText(
      article.querySelector('.entryright blockquote p') ??
          article.querySelector('blockquote p'),
    );

    final canonical = _absUrl(
      sourceUrl,
      doc.querySelector('link[rel="canonical"]')?.attributes['href'],
    );
    final pageUrl = canonical.isNotEmpty ? canonical : sourceUrl;

    return fallback.copyWith(
      source: 'irm',
      site: 'irm',
      siteName: siteName,
      title: title.isEmpty ? fallback.title : title,
      cover: cover,
      pageUrl: pageUrl,
      date: date,
      maker: maker,
      description: description.isNotEmpty ? description : fallback.description,
      tags: genres.isNotEmpty ? genres : fallback.tags,
    );
  }

  static String _descriptionText(dom.Element? paragraph) {
    if (paragraph == null) return '';
    final marked = paragraph.innerHtml.replaceAll(
      RegExp(r'<br\s*/?>', caseSensitive: false),
      '\u0001',
    );
    final text = html_parser.parseFragment(marked).text ?? '';
    return text
        .split('\u0001')
        .map((line) => line.replaceAll('\u00a0', ' ').trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  static String _hashId(String input) {
    var hash = 0;
    for (final c in input.codeUnits) {
      hash = (hash * 31 + c) & 0x7fffffff;
    }
    return hash.toRadixString(16);
  }
}

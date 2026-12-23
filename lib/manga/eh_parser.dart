import 'dart:ui' show Color;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'manga_models.dart';

/// ExHentai 页面解析器，规则对齐 JHenTai 的 EHSpiderParser，
/// 但只保留统一客户端漫画模块需要的最小字段。
class EhParser {
  static const Map<String, int> _favoriteColorIndex = {
    '000': 0,
    'f00': 1,
    'fa0': 2,
    'dd0': 3,
    '080': 4,
    '9f4': 5,
    '4bf': 6,
    '00f': 7,
    '508': 8,
    'e8e': 9,
  };

  static const List<Color> favoriteColors = [
    Color(0xFF9E9E9E),
    Color(0xFFFC4E4E),
    Color(0xFFFCB417),
    Color(0xFFDDE500),
    Color(0xFF17B91B),
    Color(0xFF36B940),
    Color(0xFF68C9DE),
    Color(0xFF5050D7),
    Color(0xFF9755F5),
    Color(0xFFFE93FF),
  ];

  static String _text(dom.Element? e) => (e?.text ?? '')
      .replaceAll('\u00a0', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static double _ratingFrom(dom.Element? root) {
    final style = root?.querySelector('.ir')?.attributes['style'] ?? '';
    if (style.isEmpty) return 0;
    final offsets = RegExp(r'-*(\d+)px').allMatches(style).toList();
    if (offsets.length < 2) return 0;
    final x = int.tryParse(offsets[0].group(0)!.replaceAll('px', '')) ?? 0;
    final y = int.tryParse(offsets[1].group(0)!.replaceAll('px', '')) ?? 0;
    var value = 5.0;
    value -= -x / 16;
    if (y == -21) value -= 0.5;
    if (value < 0) value = 0;
    return value;
  }

  static double _ratingFromStyle(String style) {
    if (style.isEmpty) return 0;
    final offsets = RegExp(r'-*(\d+)px').allMatches(style).toList();
    if (offsets.length < 2) return 0;
    final x = int.tryParse(offsets[0].group(0)!.replaceAll('px', '')) ?? 0;
    final y = int.tryParse(offsets[1].group(0)!.replaceAll('px', '')) ?? 0;
    var value = 5.0;
    value -= -x / 16;
    if (y == -21) value -= 0.5;
    if (value < 0) value = 0;
    return value;
  }

  static int? _favoriteIndexFromStyle(String? style) {
    if (style == null) return null;
    final m = RegExp(r'border-color:#(\w{3})').firstMatch(style);
    if (m == null) return null;
    return _favoriteColorIndex[m.group(1)!.toLowerCase()];
  }

  static int? _favoriteIndex(dom.Element? el) {
    if (el == null) return null;
    final style = el.attributes['style'];
    return _favoriteIndexFromStyle(style);
  }

  static ({int gid, String token})? _parseGalleryLink(String? href) {
    if (href == null) return null;
    final m = RegExp(r'/g/(\d+)/([0-9A-Za-z]+)').firstMatch(href);
    if (m == null) return null;
    final gid = int.tryParse(m.group(1)!);
    if (gid == null) return null;
    return (gid: gid, token: m.group(2)!);
  }

  /// 对齐 JHenTai `_parseCompactGalleryCover`：列表封面 img 的 style 里带有
  /// `height:296px;width:250px`，解析出来交给瀑布流提前预留封面尺寸。
  static ({double? width, double? height}) _parseCoverSize(String? style) {
    if (style == null || style.isEmpty) return (width: null, height: null);
    final width = double.tryParse(
      RegExp(
            r'(?:^|[;\s])width\s*:\s*(\d+(?:\.\d+)?)px',
            caseSensitive: false,
          ).firstMatch(style)?.group(1) ??
          '',
    );
    final height = double.tryParse(
      RegExp(
            r'(?:^|[;\s])height\s*:\s*(\d+(?:\.\d+)?)px',
            caseSensitive: false,
          ).firstMatch(style)?.group(1) ??
          '',
    );
    return (width: width, height: height);
  }

  static ({String url, double? width, double? height}) _parseCover(
    dom.Element? img,
  ) {
    if (img == null) return (url: '', width: null, height: null);
    var url = img.attributes['data-src'] ?? img.attributes['src'] ?? '';
    if (url.startsWith('data:')) url = img.attributes['data-src'] ?? '';
    if (url.startsWith('//')) url = 'https:$url';
    final size = _parseCoverSize(img.attributes['style']);
    final width = size.width ?? double.tryParse(img.attributes['width'] ?? '');
    final height =
        size.height ?? double.tryParse(img.attributes['height'] ?? '');
    return (
      url: url.replaceAll(r'\/', '/'),
      width: width != null && width > 0 ? width : null,
      height: height != null && height > 0 ? height : null,
    );
  }

  static String _parseBackgroundUrl(String style) {
    final m = RegExp(r'''url\(["']?(.*?)["']?\)''').firstMatch(style);
    return (m?.group(1) ?? '').replaceAll(r'\/', '/');
  }

  static String _category(dom.Element tr, String mode) {
    switch (mode) {
      case 'minimal':
        return _text(tr.querySelector('.gl1m .glcat > div'));
      case 'extended':
        return _text(tr.querySelector('.cn'));
      case 'thumbnail':
        return _text(tr.querySelector('.cs'));
      default:
        return _text(tr.querySelector('.cn'));
    }
  }

  static int? _pageCount(dom.Element tr, String mode) {
    List<dom.Element> divs;
    int index;
    if (mode == 'compact') {
      divs = tr.querySelectorAll('.gl4c.glhide > div');
      index = 1;
    } else if (mode == 'extended') {
      divs = tr.querySelectorAll('.gl3e > div');
      index = 4;
    } else if (mode == 'thumbnail') {
      divs = tr.querySelectorAll('.gl5t > div:nth-child(1) > div');
      index = 1;
    } else {
      return null;
    }
    if (divs.length <= index) return null;
    return int.tryParse(_text(divs[index]).split(' ').first);
  }

  static List<MangaTag> _tags(dom.Element tr, String mode) {
    final tags = <MangaTag>[];
    final seen = <String>{};
    void addPair(String rawPair) {
      final pair = rawPair.trim();
      if (pair.isEmpty) return;
      if (!seen.add(pair.toLowerCase())) return;
      tags.add(MangaTag.fromPair(pair));
    }

    // 兼容站点各列表模式：compact（.gt）以及部分页面直接给出的 .gt。
    if (mode == 'compact' || mode == 'extended') {
      for (final div in tr.querySelectorAll('.gt')) {
        addPair(div.attributes['title'] ?? '');
      }
    }
    if (mode == 'extended') {
      for (final div in tr.querySelectorAll(
        '.gl2e > div > a > div > div:nth-child(1) > table > tbody > tr > td > div',
      )) {
        addPair(div.attributes['title'] ?? '');
      }
    }
    return tags;
  }

  static String? _nextGid(dom.Document doc) {
    final href =
        doc.querySelector('#unext')?.attributes['href'] ??
        doc.querySelector('a[href*="next="]')?.attributes['href'];
    if (href == null) return null;
    final m = RegExp(r'next=(-?\d+)').firstMatch(href);
    return m?.group(1);
  }

  static String? _prevGid(dom.Document doc) {
    final href = doc.querySelector('#uprev')?.attributes['href'];
    if (href == null) return null;
    return RegExp(r'prev=(-?\d+)').firstMatch(href)?.group(1);
  }

  static String _plainText(String html) {
    final text = html
        .replaceAll(
          RegExp(
            r'<(script|style)[^>]*>.*?</\1>',
            caseSensitive: false,
            dotAll: true,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#039;', "'")
        .replaceAll('&#39;', "'");
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _sentenceAround(
    String text,
    String needle, {
    int maxLength = 480,
  }) {
    final lower = text.toLowerCase();
    final idx = lower.indexOf(needle.toLowerCase());
    if (idx < 0) return '';
    var start = text.lastIndexOf('.', idx);
    start = start < 0 ? 0 : start + 1;
    var end = text.indexOf('.', idx + needle.length);
    end = end < 0 ? text.length : end + 1;
    final sentence = text.substring(start, end).trim();
    if (sentence.isEmpty) return '';
    return sentence.length <= maxLength
        ? sentence
        : '${sentence.substring(0, maxLength)}…';
  }

  /// 尽量取 ExHentai / E-Hentai 原页面返回的错误文本，直接展示给用户，
  /// 而不是把它吞成“HTTP 403”之类的泛化提示。
  static String extractErrorMessage(String html) {
    final trimmed = html.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.contains('<')) {
      final plain = trimmed.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (plain.isEmpty) return '';
      return plain.length <= 500 ? plain : '${plain.substring(0, 500)}…';
    }
    final doc = html_parser.parse(trimmed);
    for (final selector in ['.err', '.error', '#message']) {
      final text = _text(doc.querySelector(selector));
      if (text.isNotEmpty) {
        return text.length <= 500 ? text : '${text.substring(0, 500)}…';
      }
    }
    final body = _text(doc.body);
    if (body.isEmpty) return '';
    return body.length <= 500 ? body : '${body.substring(0, 500)}…';
  }

  static String checkBlocked(String html) {
    final plain = _plainText(html);
    final low = plain.toLowerCase();
    for (final needle in const [
      'temporarily banned',
      'excessive request rate',
      'opening pages too fast',
    ]) {
      if (low.contains(needle)) {
        var message = _sentenceAround(plain, needle).trim();
        if (message.isEmpty) message = needle;
        if (low.contains('ban expires')) {
          final ban = RegExp(
            r'ban expires in [^\.]+',
            caseSensitive: false,
          ).firstMatch(plain)?.group(0)?.trim();
          if (ban != null &&
              ban.isNotEmpty &&
              !message.toLowerCase().contains('ban expires')) {
            message = '$message ${ban[0].toUpperCase()}${ban.substring(1)}.';
          }
        }
        return 'ExHentai 返回：$message';
      }
    }
    if (low.contains('just a moment') && low.contains('cloudflare')) {
      return 'ExHentai 返回 Cloudflare 验证页：Just a moment...（当前节点需要完成浏览器验证，请稍后重试或切换节点）';
    }
    if (low.contains('sad panda') || low.contains('sadpanda')) {
      return 'ExHentai 返回 Sad Panda：igneous 无效或该账号没有 ExHentai 里站访问权限。';
    }
    for (final needle in const [
      'requires you to be logged',
      'must be logged in',
    ]) {
      if (low.contains(needle)) {
        final original = _sentenceAround(plain, needle);
        return original.isEmpty
            ? 'ExHentai 返回：这个页面需要先登录 ExHentai 账户。'
            : 'ExHentai 返回：$original';
      }
    }
    return '';
  }

  static MangaPageResult parseGalleryPage(
    String html, {
    String baseUrl = 'https://exhentai.org',
  }) {
    final doc = html_parser.parse(html);
    final blocked = checkBlocked(html);
    if (blocked.isNotEmpty) throw Exception(blocked);

    List<dom.Element> rows = const [];
    String mode = 'compact';
    if (doc.querySelector('.itg.gltm') != null) {
      rows = doc.querySelectorAll('.itg.gltm > tbody > tr');
      mode = 'minimal';
    } else if (doc.querySelector('.itg.gltc') != null) {
      rows = doc.querySelectorAll('.itg.gltc > tbody > tr');
      mode = 'compact';
    } else if (doc.querySelector('.itg.glte') != null) {
      rows = doc.querySelectorAll('.itg.glte > tbody > tr');
      mode = 'extended';
    } else if (doc.querySelector('.itg.gld') != null) {
      rows = doc.querySelectorAll('.itg.gld > div');
      mode = 'thumbnail';
    }

    final galleries = <MangaGallery>[];
    final seen = <int>{};
    for (final row in rows) {
      if (mode != 'thumbnail' &&
          (row.children.length <= 1 || row.querySelector('th') != null)) {
        continue;
      }
      final g = _parseGallery(row, mode, baseUrl);
      if (g == null || g.gid <= 0 || !seen.add(g.gid)) continue;
      galleries.add(g);
    }

    final searchText = _text(doc.querySelector('.searchtext'));
    if (galleries.isEmpty &&
        doc.querySelector('.itg') == null &&
        searchText.isEmpty) {
      final explicitErr = doc.querySelector('.err, .error');
      final siteErr = _text(explicitErr);
      if (siteErr.isNotEmpty) throw Exception('ExHentai 返回：$siteErr');
    }
    final empty =
        galleries.isEmpty &&
        (searchText.toLowerCase().contains('no hits') ||
            searchText.toLowerCase().contains('no unfiltered'));
    return MangaPageResult(
      galleries: galleries,
      nextGid: _nextGid(doc),
      prevGid: _prevGid(doc),
      totalText: searchText.isEmpty ? null : searchText,
      empty: empty,
    );
  }

  static MangaGallery? _parseGallery(
    dom.Element row,
    String mode,
    String baseUrl,
  ) {
    dom.Element? link;
    if (mode == 'minimal') {
      link = row.querySelector('.gl3m.glname > a');
    } else if (mode == 'extended') {
      link = row.querySelector('.gl1e > div > a');
    } else if (mode == 'thumbnail') {
      link = row.querySelector('.gl3t > a') ?? row.querySelector('a');
    } else {
      link = row.querySelector('.gl3c.glname > a');
    }
    link ??= row.querySelector('a[href*="/g/"]');
    final parsed = _parseGalleryLink(link?.attributes['href']);
    if (parsed == null) return null;

    dom.Element? img;
    if (mode == 'minimal') {
      img = row.querySelector('.gl2m > .glthumb > div > img');
    } else if (mode == 'extended') {
      img = row.querySelector('.gl1e > div > a > img');
    } else if (mode == 'thumbnail') {
      img = row.querySelector('.gl3t > a > img');
    } else {
      img = row.querySelector('.gl2c > .glthumb > div > img');
    }
    img ??= row.querySelector('img');
    var cover = _parseCover(img);

    // E-Hentai 在列表项里把收藏夹标记放在 `#postedpop_<gid>`（部分视图为
    // `#posted_<gid>`）上：已收藏时带 `style="border-color:#xxx;..."`，
    // 且 title 属性是收藏夹名称；普通列表里该节点也存在，但没有 border-color。
    dom.Element? favEl;
    final postedCandidates = row.querySelectorAll(
      '[id^="postedpop_"], [id^="posted_"]',
    );
    for (final el in postedCandidates) {
      final style = el.attributes['style'] ?? '';
      if (style.contains('border-color:')) {
        favEl = el;
        break;
      }
    }
    favEl ??= postedCandidates.isEmpty ? null : postedCandidates.first;
    final favIndex = _favoriteIndex(favEl);
    final favName = favIndex == null ? null : favEl?.attributes['title'];

    String publishTime = '';
    if (mode == 'minimal') {
      publishTime = _text(row.querySelector('.gl2m > div:nth-child(2)'));
    } else if (mode == 'extended') {
      publishTime = _text(row.querySelector('.gl3e > div[id]'));
    } else if (mode == 'thumbnail') {
      publishTime = _text(row.querySelector('.gl5t > div > div[id]'));
    } else {
      publishTime = _text(row.querySelector('.gl2c > div:nth-child(2) > [id]'));
    }

    String? uploader;
    if (mode == 'minimal') {
      uploader = _text(row.querySelector('.gl5m.glhide > div > a'));
    } else if (mode == 'extended') {
      uploader = _text(row.querySelector('.gl3e > div > a'));
    } else if (mode == 'compact') {
      uploader = _text(row.querySelector('.gl4c.glhide > div > a'));
    }
    if (uploader != null && uploader.isEmpty) uploader = null;

    final tags = _tags(row, mode);
    final linkTitle = _text(row.querySelector('.glink'));
    final title = linkTitle.isNotEmpty ? linkTitle : _text(link);

    return MangaGallery(
      gid: parsed.gid,
      token: parsed.token,
      title: title.trim(),
      category: _category(row, mode),
      coverUrl: cover.url,
      coverWidth: cover.width,
      coverHeight: cover.height,
      pageCount: _pageCount(row, mode),
      rating: _ratingFrom(row.querySelector('.ir')?.parent ?? row),
      favoriteTagIndex: favIndex,
      favoriteTagName: favName,
      uploader: uploader,
      publishTime: publishTime,
      isExpunged: row.querySelector('s') != null,
      tags: tags,
      galleryUrl: '$baseUrl/g/${parsed.gid}/${parsed.token}/',
    );
  }

  static MangaDetail parseDetailPage(
    String html, {
    required MangaGallery base,
    String baseUrl = 'https://exhentai.org',
  }) {
    final doc = html_parser.parse(html);
    final blocked = checkBlocked(html);
    if (blocked.isNotEmpty) throw Exception(blocked);

    final title = _text(doc.querySelector('#gn'));
    final jpTitle = _text(doc.querySelector('#gj'));
    final category = _text(doc.querySelector('#gdc > .cs'));
    if (title.isEmpty &&
        doc.querySelector('#gd1') == null &&
        doc.querySelector('#gdt') == null) {
      final explicitErr = doc.querySelector('.err, .error');
      final siteErr = _text(explicitErr);
      if (siteErr.isNotEmpty) throw Exception('ExHentai 返回：$siteErr');
    }
    var cover = '';
    final coverStyle =
        doc.querySelector('#gd1 > div')?.attributes['style'] ?? '';
    cover = _parseBackgroundUrl(coverStyle);
    if (cover.isEmpty) {
      final meta = doc.querySelector('meta[property="og:image"]');
      cover = meta?.attributes['content'] ?? '';
    }
    if (cover.startsWith('//')) cover = 'https:$cover';
    final detailCoverSize = _parseCoverSize(coverStyle);

    // E-Hentai 的真实 HTML 里 `#gdd` 表格没有显式 tbody，按标签解析信息行。
    final info = <String, String>{};
    for (final tr in doc.querySelectorAll('#gdd > table tr')) {
      final tds = tr.children
          .where((e) => e.localName == 'td')
          .toList(growable: false);
      if (tds.length >= 2) {
        final key = _text(
          tds[0],
        ).replaceAll(RegExp(r'[:：]$'), '').toLowerCase();
        info[key] = _text(tds[1]);
      }
    }
    final pageText = info['length'] ?? '';
    var pageCount = int.tryParse(pageText.split(' ').first);
    pageCount ??= base.pageCount;

    final rating = _ratingFromStyle(
      doc.querySelector('#grt2 .ir')?.attributes['style'] ?? '',
    );
    final realRatingRaw = _text(doc.querySelector('#rating_label'));
    final realRating = double.tryParse(
      RegExp(r'Average:\s*([\d.]+)').firstMatch(realRatingRaw)?.group(1) ?? '',
    );
    final ratingCount =
        int.tryParse(
          _text(doc.querySelector('#rating_count')).replaceAll(',', ''),
        ) ??
        0;
    final hasRated =
        (doc.querySelector('#rating_image')?.classes.length ?? 0) > 1;
    final apiKey =
        RegExp(
          r'''var\s+apikey\s*=\s*["']([^"']+)["']''',
          caseSensitive: false,
        ).firstMatch(html)?.group(1) ??
        '';

    int? favoriteTagIndex;
    final favStyle = doc.querySelector('#fav > .i')?.attributes['style'];
    if (favStyle != null) {
      final m = RegExp(
        r'background-position:\s*0px\s*-(\d+)px',
      ).firstMatch(favStyle);
      if (m != null) {
        final offset = int.tryParse(m.group(1)!) ?? 2;
        favoriteTagIndex = (offset - 2) ~/ 19;
      }
    }
    final favoriteTagName = _text(doc.querySelector('#favoritelink'));

    final uploader = _text(doc.querySelector('#gdn > a'));
    final publishTime = info['posted'] ?? '';

    final tags = _parseTags(doc);
    final comments = _parseComments(doc);

    var favoriteCount = 0;
    final favCount = _text(doc.querySelector('#favcount'));
    if (favCount == 'Once') {
      favoriteCount = 1;
    } else if (favCount.isNotEmpty && favCount != 'Never') {
      favoriteCount =
          int.tryParse(favCount.split(' ').first.replaceAll(',', '')) ?? 0;
    }

    final thumbRoot = doc.querySelector('#gdt');
    final thumbs = <MangaThumb>[];
    if (thumbRoot != null) {
      final newStyle = thumbRoot.classes.isNotEmpty;
      final newLinks = newStyle
          ? thumbRoot.querySelectorAll('a').toList()
          : const <dom.Element>[];
      if (newLinks.isNotEmpty) {
        var i = 0;
        for (final a in newLinks) {
          var href = a.attributes['href'] ?? '';
          if (href.startsWith('/')) href = '$baseUrl$href';
          final div = a.querySelector('div[style]');
          final style = div?.attributes['style'] ?? '';
          var thumb = _parseBackgroundUrl(style);
          if (thumb.startsWith('/')) {
            thumb = '$baseUrl$thumb';
          }
          if (thumb.startsWith('//')) thumb = 'https:$thumb';
          final idx = _imageIndexFromHref(href) ?? i;
          final meta = _parseThumbStyle(style);
          thumbs.add(
            MangaThumb(
              href: href,
              thumbUrl: thumb,
              index: idx,
              thumbWidth: meta.hasOffset ? meta.width : 0,
              thumbHeight: meta.hasOffset ? meta.height : 0,
              offsetX: meta.offsetX,
              offsetY: meta.offsetY,
            ),
          );
          i++;
        }
      } else {
        final small = thumbRoot.children
            .where((e) => e.classes.contains('gdtm'))
            .toList();
        final large = thumbRoot.children
            .where((e) => e.classes.contains('gdtl'))
            .toList();
        var i = 0;
        for (final e in small) {
          final a = e.querySelector('a');
          var href = a?.attributes['href'] ?? '';
          if (href.startsWith('/')) href = '$baseUrl$href';
          final style = e.querySelector('div')?.attributes['style'] ?? '';
          var thumb = _parseBackgroundUrl(style);
          if (thumb.startsWith('/')) thumb = '$baseUrl$thumb';
          if (thumb.startsWith('//')) thumb = 'https:$thumb';
          final meta = _parseThumbStyle(style);
          thumbs.add(
            MangaThumb(
              href: href,
              thumbUrl: thumb,
              index: _imageIndexFromHref(href) ?? i,
              thumbWidth: meta.hasOffset ? meta.width : 0,
              thumbHeight: meta.hasOffset ? meta.height : 0,
              offsetX: meta.offsetX,
              offsetY: meta.offsetY,
            ),
          );
          i++;
        }
        for (final e in large) {
          final a = e.querySelector('a');
          var href = a?.attributes['href'] ?? '';
          if (href.startsWith('/')) href = '$baseUrl$href';
          var thumb = e.querySelector('img')?.attributes['src'] ?? '';
          if (thumb.startsWith('//')) thumb = 'https:$thumb';
          thumbs.add(
            MangaThumb(
              href: href,
              thumbUrl: thumb,
              index: _imageIndexFromHref(href) ?? i,
            ),
          );
          i++;
        }
      }
    }

    var pageCountThumbs = 1;
    try {
      final rows = doc.querySelectorAll('.ptt tr');
      if (rows.isNotEmpty) {
        final tr = rows.first;
        if (tr.children.length >= 2) {
          final td = tr.children[tr.children.length - 2];
          pageCountThumbs = int.tryParse(_text(td.querySelector('a'))) ?? 1;
        }
      }
    } catch (_) {}
    if (pageCountThumbs < 1) pageCountThumbs = 1;

    final sizeText = info['file size'] ?? '';

    final merged = base.copyWith(
      title: title.isEmpty ? base.title : title,
      category: category.isEmpty ? base.category : category,
      coverUrl: cover.isEmpty ? base.coverUrl : cover,
      coverWidth: detailCoverSize.width ?? base.coverWidth,
      coverHeight: detailCoverSize.height ?? base.coverHeight,
      pageCount: pageCount,
      rating: rating == 0 ? base.rating : rating,
      favoriteTagIndex: favoriteTagIndex,
      favoriteTagName: favoriteTagName.isEmpty ? null : favoriteTagName,
      uploader: uploader.isEmpty ? base.uploader : uploader,
      publishTime: publishTime.isEmpty ? base.publishTime : publishTime,
      tags: tags.isEmpty ? base.tags : tags,
    );

    return MangaDetail(
      gallery: merged,
      japaneseTitle: jpTitle.isEmpty ? null : jpTitle,
      thumbnails: thumbs,
      thumbsPageCount: pageCountThumbs,
      favoriteTagIndex: favoriteTagIndex,
      favoriteTagName: favoriteTagName.isEmpty ? null : favoriteTagName,
      realRating: realRating,
      favoriteCount: favoriteCount,
      size: sizeText,
      ratingCount: ratingCount,
      hasRated: hasRated,
      apiKey: apiKey,
      comments: comments,
    );
  }

  /// 解析 `#taglist`。真实页面的结构是：
  /// `<div id="taglist"><table><tr><td class="tc">parody:</td>
  /// <td><div id="td_parody:xxx" class="gtl">...`（没有显式 tbody，
  /// 而且 id 带 `td_` 前缀，旧逻辑只找 tbody 和 `tag_` 会解析不到任何标签）。
  static List<MangaTag> _parseTags(dom.Document doc) {
    final result = <MangaTag>[];
    final seen = <String>{};

    void addTag(String namespace, String key) {
      var ns = namespace.trim().toLowerCase();
      if (ns.startsWith('td_')) ns = ns.substring(3);
      if (ns.startsWith('tag_')) ns = ns.substring(4);
      if (ns.isEmpty) ns = 'temp';
      final k = key.trim().replaceAll('_', ' ');
      if (k.isEmpty) return;
      final dedupe = '$ns:$k'.toLowerCase();
      if (!seen.add(dedupe)) return;
      result.add(MangaTag(namespace: ns, key: k));
    }

    void parseDiv(dom.Element div, String rowNamespace) {
      final raw = div.attributes['id'] ?? '';
      if (!raw.startsWith('td_') && !raw.startsWith('tag_')) return;
      final body = raw.startsWith('td_') ? raw.substring(3) : raw.substring(4);
      final colon = body.indexOf(':');
      if (colon > 0) {
        addTag(body.substring(0, colon), body.substring(colon + 1));
      } else {
        addTag(rowNamespace.isEmpty ? 'temp' : rowNamespace, body);
      }
    }

    for (final tr in doc.querySelectorAll('#taglist tr')) {
      final tds = tr.children
          .where((e) => e.localName == 'td')
          .toList(growable: false);
      final rowNamespace = tds.isEmpty
          ? ''
          : _text(tds.first).replaceAll(RegExp(r'[:：]\s*$'), '').trim();
      final container = tds.length >= 2 ? tds[1] : tr;
      for (final div in container.querySelectorAll('div[id]')) {
        parseDiv(div, rowNamespace);
      }
    }

    if (result.isEmpty) {
      for (final div in doc.querySelectorAll('#taglist div[id]')) {
        parseDiv(div, '');
      }
    }
    return result;
  }

  /// 解析 `#cdiv > .c1` 评论卡片（详情页带 `hc=1` 时会包含全部评论）。
  static List<MangaComment> _parseComments(dom.Document doc) {
    final result = <MangaComment>[];
    var fallbackIndex = 0;
    for (final el in doc.querySelectorAll('#cdiv > .c1')) {
      fallbackIndex++;
      final contentEl = el.querySelector('.c6');
      final content = _text(contentEl);
      if (content.isEmpty) continue;

      final c3 = el.querySelector('.c3');
      final c3Text = _text(c3);
      final postedMatch = RegExp(
        r'Posted on\s+(.+?)(?:\s+by:|\s*$)',
      ).firstMatch(c3Text);
      final timeText = postedMatch != null
          ? postedMatch.group(1)!.trim()
          : c3Text;

      var author = _text(el.querySelector('.c3 a'));
      if (author.isEmpty) author = _text(el.querySelector('.c2 a'));
      if (author.isEmpty) {
        final byMatch = RegExp(r'by:\s*(.+)$').firstMatch(c3Text);
        if (byMatch != null) author = byMatch.group(1)!.trim();
      }

      final rawId = contentEl?.attributes['id'] ?? '';
      final idMatch = RegExp(r'(\d+)').firstMatch(rawId);
      final scoreText = _text(el.querySelector('.c5'));
      final c4Text = _text(el.querySelector('.c4')).toLowerCase();

      result.add(
        MangaComment(
          id: idMatch?.group(1) ?? 'c$fallbackIndex',
          author: author.isEmpty ? '匿名用户' : author,
          timeText: timeText,
          content: content,
          score: scoreText.isEmpty ? null : scoreText,
          isUploader: c4Text.contains('uploader'),
        ),
      );
    }
    return result;
  }

  static ({
    double width,
    double height,
    double offsetX,
    double offsetY,
    bool hasOffset,
  })
  _parseThumbStyle(String style) {
    if (style.isEmpty) {
      return (width: 0, height: 0, offsetX: 0, offsetY: 0, hasOffset: false);
    }
    double parsePx(RegExp re) {
      return double.tryParse(re.firstMatch(style)?.group(1) ?? '') ?? 0;
    }

    final width = parsePx(
      RegExp(r'width:\s*(\d+(?:\.\d+)?)px', caseSensitive: false),
    );
    final height = parsePx(
      RegExp(r'height:\s*(\d+(?:\.\d+)?)px', caseSensitive: false),
    );
    // 保留 CSS 里的原始宽高用于按原比例排版；裁剪雪碧图时再由 MangaThumb.cropHeight
    // 减 1px，避免把下一行的边缘像素带进来。
    final pos = RegExp(
      r'url\([^)]*\)\s*(-?\d+(?:\.\d+)?)(?:px)?\s+(-?\d+(?:\.\d+)?)(?:px)?',
      caseSensitive: false,
    ).firstMatch(style);
    if (pos == null) {
      return (width: 0, height: 0, offsetX: 0, offsetY: 0, hasOffset: false);
    }
    final ox = (double.tryParse(pos.group(1) ?? '') ?? 0).abs();
    final oy = (double.tryParse(pos.group(2) ?? '') ?? 0).abs();
    return (
      width: width,
      height: height,
      offsetX: ox,
      offsetY: oy,
      hasOffset: true,
    );
  }

  static int? _imageIndexFromHref(String href) {
    final m = RegExp(r'-(\d+)/?$').firstMatch(href);
    return int.tryParse(m?.group(1) ?? '');
  }

  static MangaImageInfo parseImagePage(String html) {
    final doc = html_parser.parse(html);
    final blocked = checkBlocked(html);
    if (blocked.isNotEmpty) throw Exception(blocked);
    final img = doc.querySelector('#img');
    if (img == null) {
      final pane = doc.querySelector('#pane_images');
      if (pane != null) throw Exception('暂不支持这种图片页面样式');
      throw Exception('没有找到图片地址，可能需要重新登录 ExHentai');
    }
    final url = img.attributes['src'] ?? '';
    if (url.contains('509.gif')) {
      throw Exception('ExHentai 图片配额已用完，请稍后再试');
    }
    final style = img.attributes['style'] ?? '';
    final w =
        double.tryParse(
          RegExp(r'width:\s*(\d+)px').firstMatch(style)?.group(1) ?? '',
        ) ??
        0;
    final h =
        double.tryParse(
          RegExp(r'height:\s*(\d+)px').firstMatch(style)?.group(1) ?? '',
        ) ??
        0;
    return MangaImageInfo(url: url, width: w, height: h);
  }
}

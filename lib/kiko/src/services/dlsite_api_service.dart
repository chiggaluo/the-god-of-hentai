import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/dlsite_work.dart';
import '../utils/rj_code_utils.dart';
import 'audio_http_cache.dart';
import 'dlsite_jp_proxy_service.dart';
import 'proxy_config.dart';
import 'tag_translation_service.dart';

enum DlsiteCatalog { voice, game }

class DlsitePageResult {
  final List<DlsiteWork> works;
  final bool hasNextPage;

  const DlsitePageResult({required this.works, required this.hasNextPage});
}

/// 抓取并解析 DLsite 音声 / 游戏更新列表。
///
/// DLsite 服务端直接返回带作品卡片的 HTML，销量位于 `.work_dl` /
/// `[class*="_dl_count_"]`。这里不依赖页面 Vue 运行时，因此翻页和过滤都能
/// 在 App 内稳定完成。
class DlsiteApiService {
  DlsiteApiService({Dio? dio, this.catalog = DlsiteCatalog.voice})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
              sendTimeout: const Duration(seconds: 20),
              followRedirects: true,
              headers: {
                'User-Agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                    'AppleWebKit/537.36 (KHTML, like Gecko) '
                    'Chrome/148.0.0.0 Safari/537.36 Edg/148.0.0.0',
                'Accept':
                    'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
                'Accept-Language': 'ja,en;q=0.8',
                'Cookie': 'adultchecked=1; locale=ja-jp',
              },
            ),
          );

  final DlsiteCatalog catalog;
  final Dio _dio;

  Dio? _systemDioInstance;
  String _systemProxySignature = '';
  DateTime _lastSystemProxyRefresh = DateTime.fromMillisecondsSinceEpoch(0);

  DateTime? _jpProxySkipUntil;
  DateTime? _preferJpUntil;

  bool get _jpProxyUsable {
    final proxy = DlsiteJpProxyService.instance;
    if (!proxy.isReady) return false;
    final message = proxy.message ?? '';
    if (message.contains('未通过')) return false;
    final skipUntil = _jpProxySkipUntil;
    if (skipUntil != null && DateTime.now().isBefore(skipUntil)) return false;
    return true;
  }

  /// 与用户指定的 DLsite 音声列表原始链接保持一致（仅包含 adult，
  /// 已去掉全年龄与 R15）：ボイスコミック + ボイス・ASMR，按发售日倒序，
  /// 每页 100 条，分页只替换其中的 `/page/1/`。
  static const String _voiceBaseUrl =
      'https://www.dlsite.com/maniax/fsr/=/'
      'language/jp/'
      'sex_category%5B0%5D/male/'
      'age_category%5B0%5D/adult/'
      'order%5B0%5D/release_d/'
      'work_type%5B0%5D/VCM/'
      'work_type_name%5B0%5D/%E3%83%9C%E3%82%A4%E3%82%B9%E3%82%B3%E3%83%9F%E3%83%83%E3%82%AF/'
      'work_type_category%5B0%5D/audio/'
      'work_type_category_name%5B0%5D/%E3%83%9C%E3%82%A4%E3%82%B9%E3%83%BBASMR/'
      'options_and_or/and/'
      'options%5B0%5D/JPN/'
      'options%5B1%5D/NM/'
      'options_name%5B0%5D/%E6%97%A5%E6%9C%AC%E8%AA%9E%E4%BD%9C%E5%93%81/'
      'options_name%5B1%5D/%E8%A8%80%E8%AA%9E%E4%B8%8D%E5%95%8F%E4%BD%9C%E5%93%81/'
      'per_page/100/'
      'page/1/'
      'show_type/3/'
      'lang_options%5B0%5D/%E6%97%A5%E6%9C%AC%E8%AA%9E/'
      'lang_options%5B1%5D/%E8%A8%80%E8%AA%9E%E4%B8%8D%E8%A6%81';

  /// 「ゲーム」作品一覧：与音声列表使用同一套 DLsite 现代 fsr 参数格式，
  /// 包含分类名、语言过滤、每页 100 条，并显式带 `/page/1/`。
  /// 旧版裸参数地址会被 DLsite 重定向，表现为首页可正常加载而这里提示
  /// 「列表加载失败」。
  static const String _gameBaseUrl =
      'https://www.dlsite.com/maniax/fsr/=/'
      'language/jp/'
      'sex_category%5B0%5D/male/'
      'order%5B0%5D/release_d/'
      'work_type_category%5B0%5D/game/'
      'work_type_category%5B1%5D/movie/'
      'work_type_category_name%5B0%5D/%E3%82%B2%E3%83%BC%E3%83%A0/'
      'work_type_category_name%5B1%5D/%E5%8B%95%E7%94%BB/'
      'options_and_or/and/'
      'options%5B0%5D/JPN/'
      'options%5B1%5D/NM/'
      'options_name%5B0%5D/%E6%97%A5%E6%9C%AC%E8%AA%9E%E4%BD%9C%E5%93%81/'
      'options_name%5B1%5D/%E8%A8%80%E8%AA%9E%E4%B8%8D%E5%95%8F%E4%BD%9C%E5%93%81/'
      'per_page/100/'
      'page/1/'
      'show_type/3/'
      'lang_options%5B0%5D/%E6%97%A5%E6%9C%AC%E8%AA%9E/'
      'lang_options%5B1%5D/%E8%A8%80%E8%AA%9E%E4%B8%8D%E8%A6%81';

  String listUrl(int page) {
    final safePage = page < 1 ? 1 : page;
    final base = catalog == DlsiteCatalog.game ? _gameBaseUrl : _voiceBaseUrl;
    if (safePage <= 1) return base;
    return base.replaceFirst('/page/1/', '/page/$safePage/');
  }

  Future<void> _waitForDlsiteProxy() async {
    try {
      await DlsiteJpProxyService.instance.ensureReady().timeout(
        const Duration(seconds: 8),
      );
    } catch (_) {
      // 日本线路尚未就绪时继续尝试当前网络，避免页面无限等待。
    }
  }

  /// 跟随用户当前系统代理 / VPN：定期重读系统代理设置；当地址或模式变化时
  /// 重建客户端连接池，避免 VPN 切换节点/端口后继续复用旧连接。
  Future<Dio> _systemDio({bool rebuild = false}) async {
    final now = DateTime.now();
    if (rebuild ||
        now.difference(_lastSystemProxyRefresh) > const Duration(seconds: 10)) {
      _lastSystemProxyRefresh = now;
      try {
        await ProxyConfig.refreshSystemProxy();
      } catch (_) {}
    }
    final signature =
        '${ProxyConfig.mode.name}|${ProxyConfig.address}|'
        '${ProxyConfig.httpProxyUrl}|${ProxyConfig.httpsProxyUrl}';
    final existing = _systemDioInstance;
    if (!rebuild && existing != null && signature == _systemProxySignature) {
      return existing;
    }
    try {
      existing?.close(force: true);
    } catch (_) {}
    final dio =
        Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 7),
              receiveTimeout: const Duration(seconds: 12),
              sendTimeout: const Duration(seconds: 7),
              followRedirects: true,
              headers: Map<String, dynamic>.from(_dio.options.headers),
            ),
          )
          ..httpClientAdapter = IOHttpClientAdapter(
            createHttpClient: () {
              final client = HttpClient()
                ..connectionTimeout = const Duration(seconds: 7)
                ..idleTimeout = const Duration(minutes: 2)
                ..findProxy = (uri) =>
                    ProxyConfig.findProxyFor(uri, ignoreDlsiteProxy: true);
              return client;
            },
          );
    _systemDioInstance = dio;
    _systemProxySignature = signature;
    return dio;
  }

  final Map<String, (DlsiteWorkDetail, DateTime)> _detailMemory = {};

  /// 列表/搜索卡片的基础信息缓存：当 DLsite 详情页偶发网络失败时，
  /// 用它拼出可打开的兜底详情，避免整页显示「详情加载失败」。
  static final Map<String, DlsiteWork> _cardFallbacks = {};

  static void rememberCardFallback(DlsiteWork work) {
    if (work.id.trim().isNotEmpty) {
      _cardFallbacks[work.id.trim().toUpperCase()] = work;
    }
    final url = normalizeWorkUrl(work.url);
    if (url.isNotEmpty && url.contains('://')) {
      _cardFallbacks[url] = work;
    }
    while (_cardFallbacks.length > 600) {
      _cardFallbacks.remove(_cardFallbacks.keys.first);
    }
  }

  static DlsiteWork? _lookupCardFallback(String url, String? id) {
    if (id != null && id.isNotEmpty) {
      final hit = _cardFallbacks[id.toUpperCase()];
      if (hit != null) return hit;
    }
    return _cardFallbacks[url];
  }

  /// 将详情页地址统一成 DLsite 标准作品页，兼容收藏/旧记录里带参数的链接，
  /// 同时让列表、搜索、详情共用同一份 HTML 缓存键。
  ///
  /// 保留原网址的分区（maniax / pro / aix 等）：游戏列表混有 VJ（pro）和
  /// aix 作品，不能一律改写成 maniax。
  static String normalizeWorkUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final id = RjCodeUtils.extract(trimmed);
    if (id == null) return trimmed;
    final uri = Uri.tryParse(trimmed);
    final path = uri?.path.toLowerCase() ?? '';
    if (uri != null &&
        uri.host.toLowerCase().endsWith('dlsite.com') &&
        path.contains('/work/')) {
      final firstSegment = uri.pathSegments.isNotEmpty
          ? uri.pathSegments.first.toLowerCase()
          : 'maniax';
      final section = RegExp(r'^[a-z0-9_-]+$').hasMatch(firstSegment)
          ? firstSegment
          : 'maniax';
      return 'https://www.dlsite.com/$section/work/=/product_id/$id.html';
    }
    return workUrlForId(id);
  }

  static String _htmlCacheKey(String url) => 'dlsite_html|$url';

  /// 列表页 / 搜索页 / 详情页共用的 HTML 缓存。命中时不再等待日本线路就绪，
  /// 失败时回退到过期缓存，减少转圈与偶发网络失败。
  Future<String> _fetchHtml(
    String url, {
    required Duration ttl,
    required String emptyMessage,
    required String errorMessage,
    Duration receiveTimeout = const Duration(seconds: 11),
  }) async {
    final key = _htmlCacheKey(url);
    final hit = await AudioHttpCache.readText(key, ttl);
    if (hit != null) return hit;
    try {
      final body = await _fetchHtmlWithFallback(
        url,
        receiveTimeout: receiveTimeout,
      );
      unawaited(AudioHttpCache.writeText(key, body));
      return body;
    } catch (_) {
      final stale = await AudioHttpCache.readText(key, ttl, allowStale: true);
      if (stale != null) return stale;
      rethrow;
    }
  }

  /// 只读旧缓存（不受 3 分钟新鲜期限制），用于页面首次打开时先把列表铺出来，
  /// 再后台刷新最新内容，避免网络慢时整页一直转圈。
  Future<DlsitePageResult?> peekCachedPage(int page) async {
    final body = await AudioHttpCache.readText(
      _htmlCacheKey(listUrl(page)),
      Duration.zero,
      allowStale: true,
    );
    if (body == null || body.isEmpty) return null;
    try {
      return parseHtml(body, page: page);
    } catch (_) {
      return null;
    }
  }

  Future<({String body, String finalUrl})> _requestHtml(
    Dio dio,
    String url, {
    Duration receiveTimeout = const Duration(seconds: 11),
  }) async {
    final response = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: receiveTimeout,
        sendTimeout: const Duration(seconds: 7),
      ),
    );
    final body = response.data;
    if (response.statusCode != null &&
        (response.statusCode! < 200 || response.statusCode! >= 300)) {
      throw StateError('HTTP ${response.statusCode}');
    }
    if (body == null || body.isEmpty) {
      throw StateError('HTTP ${response.statusCode}');
    }
    return (body: body, finalUrl: response.realUri.toString());
  }

  /// 用户 VPN 节点可能临时切到任意国家：DLsite 会把非日本出口重定向到首页、
  /// 年龄确认页或返回地域限制提示。识别这些响应后立即改用独立日本线路兜底。
  bool _looksGeoRestricted(String requestedUrl, String body, String finalUrl) {
    final reqUri = Uri.tryParse(requestedUrl);
    final finUri = Uri.tryParse(finalUrl);
    if (reqUri != null && finUri != null) {
      final reqPath = reqUri.path.toLowerCase();
      final finPath = finUri.path.toLowerCase();
      if (reqPath.contains('/work/') && !finPath.contains('/work/')) {
        return true;
      }
      if (reqPath.contains('/fsr/=/')) {
        if (finPath == '/' ||
            finPath == '/home' ||
            finPath.startsWith('/home/') ||
            finPath.contains('age_check')) {
          return true;
        }
      }
      if (finPath.contains('age_check')) return true;
    }
    if (body.length < 60000) {
      final lower = body.toLowerCase();
      if ((body.contains('お住まいの地域') &&
              (body.contains('ご利用いただけません') || body.contains('表示できません'))) ||
          lower.contains('not available in your region') ||
          lower.contains('not available in your country')) {
        return true;
      }
    }
    return false;
  }

  Future<({String body, String finalUrl})> _requestViaSystem(
    String url, {
    bool rebuild = false,
    Duration receiveTimeout = const Duration(seconds: 11),
  }) async {
    final dio = await _systemDio(rebuild: rebuild);
    return _requestHtml(dio, url, receiveTimeout: receiveTimeout);
  }

  static bool _isRetryableNetworkError(Object error) {
    if (error is DioException) {
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return true;
      }
      final inner = error.error;
      if (inner != null && !identical(inner, error)) {
        return _isRetryableNetworkError(inner);
      }
    }
    if (error is HandshakeException ||
        error is SocketException ||
        error is HttpException ||
        error is TimeoutException) {
      return true;
    }
    final text = error.toString().toLowerCase();
    return text.contains('handshake') ||
        text.contains('connection terminated') ||
        text.contains('connection closed') ||
        text.contains('timed out');
  }

  Future<String> _fetchHtmlWithFallback(
    String url, {
    Duration receiveTimeout = const Duration(seconds: 11),
  }) async {
    final now = DateTime.now();
    final preferJp = _preferJpUntil != null && now.isBefore(_preferJpUntil!);
    Object? systemError;
    Object? jpError;
    var systemTried = false;
    var jpTried = false;

    Future<String?> trySystem({bool rebuild = false}) async {
      if (systemTried) return null;
      systemTried = true;
      // 系统代理/VPN 刚切换节点、或复用到了旧连接池时，握手可能被中途
      // 断开（HandshakeException）。重新读取系统代理并重建连接池再试一次，
      // 避免偶发失败直接落到「加载失败」。
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final result = await _requestViaSystem(
            url,
            rebuild: rebuild || attempt > 0,
            receiveTimeout: receiveTimeout,
          );
          if (_looksGeoRestricted(url, result.body, result.finalUrl)) {
            systemError = StateError('当前 VPN 出口被 DLsite 地区限制');
            return null;
          }
          _preferJpUntil = null;
          return result.body;
        } catch (e) {
          systemError = e;
          if (attempt == 0 && _isRetryableNetworkError(e)) {
            await Future<void>.delayed(const Duration(milliseconds: 350));
            continue;
          }
          return null;
        }
      }
      return null;
    }

    Future<String?> tryJp() async {
      if (jpTried || !_jpProxyUsable) return null;
      jpTried = true;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final result = await _requestHtml(
            _dio,
            url,
            receiveTimeout: receiveTimeout,
          );
          if (!_looksGeoRestricted(url, result.body, result.finalUrl)) {
            // 已验证可用的日本线路在接下来一段时间内保持优先，
            // 不再每次先探一次可能被地区重定向的系统出口。
            _preferJpUntil = DateTime.now().add(const Duration(minutes: 10));
            return result.body;
          }
          jpError = StateError('日本线路也被 DLsite 地区限制');
          break;
        } catch (e) {
          jpError = e;
          if (attempt == 0 && _isRetryableNetworkError(e)) {
            await Future<void>.delayed(const Duration(milliseconds: 350));
            continue;
          }
          _jpProxySkipUntil = DateTime.now().add(const Duration(minutes: 2));
          break;
        }
      }
      return null;
    }

    // 1) 日本线路已经就绪时直接优先走它：本地已经选定可用东京节点，
    // 直接用日本 IP 出站，省掉先被系统出口地区重定向再回退的一次往返。
    if (_jpProxyUsable) {
      final body = await tryJp();
      if (body != null) return body;
    }

    // 2) 系统代理 / VPN 可用时（或日本线路尚在启动）先用系统出口，
    // 这样 VPN 节点本身就是日本时也能直接秒开。
    if (!preferJp) {
      final body = await trySystem();
      if (body != null) return body;
    }

    // 3) 当前出口失败或被地区限制时，等待并回退到本机独立的日本线路。
    if (!jpTried &&
        (_jpProxyUsable || DlsiteJpProxyService.instance.enabled)) {
      await _waitForDlsiteProxy();
      if (_jpProxyUsable) {
        final body = await tryJp();
        if (body != null) return body;
      }
    }

    // 4) 如果刚才因「优先日本线路」跳过了系统出口，再试一次当前 VPN，
    // 覆盖用户在 10 分钟内切换了 VPN 节点的情况。
    if (preferJp && !systemTried) {
      final body = await trySystem(rebuild: true);
      if (body != null) return body;
    }

    if (systemError != null && jpError != null) {
      throw StateError('当前 VPN 线路失败（$systemError），日本线路也失败（$jpError）');
    }
    if (systemError != null) throw systemError!;
    if (jpError != null) throw jpError!;
    throw StateError('DLsite 请求失败');
  }

  Future<DlsitePageResult> fetchPage(int page) async {
    final body = await _fetchHtml(
      listUrl(page),
      ttl: const Duration(minutes: 3),
      emptyMessage: 'DLsite 返回内容为空',
      errorMessage: 'DLsite 请求失败',
    );
    return parseHtml(body, page: page);
  }

  static String workUrlForId(String id) {
    final normalized =
        RjCodeUtils.normalizeInput(id) ?? id.trim().toUpperCase();
    // VJ 编号属于 DLsite Pro（商业/主机系）作品，其余默认走 maniax。
    final section = normalized.startsWith('VJ') ? 'pro' : 'maniax';
    return 'https://www.dlsite.com/$section/work/=/product_id/$normalized.html';
  }

  Future<DlsiteWorkDetail> fetchWorkDetailById(String id) {
    return fetchWorkDetail(workUrlForId(id));
  }

  /// 主页卡片专用的轻量元数据：只返回标题、社团、CV、类型标签，
  /// 不保留封面/简介/价格等其他内容；其余信息等进入详情页时再抓取。
  Future<DlsiteCardMeta> fetchCardMetaById(String id) async {
    final detail = await fetchWorkDetail(workUrlForId(id));
    return DlsiteCardMeta(
      id: detail.id,
      title: detail.title,
      circle: detail.circle,
      voiceActors: detail.voiceActors,
      genres: detail.genres,
    );
  }

  /// 判断整个输入是否就是一个 DLsite 作品编号（允许 `rj 01234567` 这类写法）。
  /// 带其它文本（例如“RJ01234567 社团名”）仍按普通关键词搜索。
  static String? _exactCodeQuery(String keyword) {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return null;
    final code = RjCodeUtils.normalizeInput(trimmed);
    if (code == null) return null;
    return RjCodeUtils.normalize(trimmed) == code ? code : null;
  }

  /// 用任意关键词（社团、声优、标题、RJ 号等）在当前类型（音声 / 游戏）中搜索。
  ///
  /// 注意：DLsite 的搜索接口给 `work_type[0]=SOU/` 加上 RJ 号关键词时会返回
  /// 0 个结果（实测），所以纯 RJ/RE/VJ/BJ 编号必须走不带类型过滤的 keyword
  /// 搜索，才能把对应作品搜出来。
  String searchUrl(String keyword, {int page = 1}) {
    final safePage = page < 1 ? 1 : page;
    final exactCode = _exactCodeQuery(keyword);
    final encoded = Uri.encodeComponent(exactCode ?? keyword.trim());
    final String base;
    if (exactCode != null) {
      base =
          'https://www.dlsite.com/maniax/fsr/=/'
          'keyword/$encoded/';
    } else if (catalog == DlsiteCatalog.game) {
      base =
          'https://www.dlsite.com/maniax/fsr/=/'
          'work_type_category%5B0%5D/game/'
          'keyword/$encoded/';
    } else {
      base =
          'https://www.dlsite.com/maniax/fsr/=/'
          'work_type%5B0%5D/SOU/'
          'keyword/$encoded/';
    }
    if (safePage <= 1) return base;
    return '$base'
        'page/$safePage/';
  }

  Future<DlsitePageResult> searchWorks(String keyword, {int page = 1}) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return const DlsitePageResult(works: [], hasNextPage: false);
    }
    final body = await _fetchHtml(
      searchUrl(trimmed, page: page),
      ttl: const Duration(minutes: 3),
      emptyMessage: 'DLsite 搜索返回内容为空',
      errorMessage: 'DLsite 搜索失败',
    );
    return parseHtml(body, page: page);
  }

  /// 用 RJ 番号在 DLsite 搜索页中查找作品，返回与编号完全匹配的卡片。
  /// 搜索接口偶尔不收录某个编号时，兜底直接打开该编号的作品详情页。
  Future<DlsiteWork?> searchByCode(String code) async {
    final normalized =
        RjCodeUtils.normalizeInput(code) ?? code.trim().toUpperCase();
    if (normalized.isEmpty) return null;
    try {
      final page = await searchWorks(normalized, page: 1);
      for (final work in page.works) {
        if (work.id.trim().toUpperCase() == normalized) return work;
      }
    } catch (_) {
      // 搜索页失败继续尝试直达作品页。
    }
    try {
      final url = workUrlForId(normalized);
      final body = await _fetchHtml(
        url,
        ttl: const Duration(minutes: 15),
        emptyMessage: 'DLsite 作品页返回内容为空',
        errorMessage: 'DLsite 作品页请求失败',
      );
      final detail = parseDetailHtml(body, url: url);
      final detailId =
          RjCodeUtils.extract(detail.id) ?? detail.id.trim().toUpperCase();
      if (detail.title.isNotEmpty && detailId == normalized) {
        return DlsiteWork.fromDetail(detail);
      }
    } catch (_) {
      // 直达作品页也失败时返回 null，由上层展示其它站点结果。
    }
    return null;
  }

  Future<DlsiteWorkDetail> fetchWorkDetail(String url) async {
    final normalizedUrl = normalizeWorkUrl(url);
    if (normalizedUrl.isEmpty) {
      throw StateError('DLsite 详情页地址为空');
    }
    final id = RjCodeUtils.extract(normalizedUrl);
    final mem = _detailMemory[normalizedUrl];
    if (mem != null &&
        DateTime.now().difference(mem.$2) < const Duration(minutes: 10)) {
      return mem.$1;
    }
    try {
      final body = await _fetchHtml(
        normalizedUrl,
        ttl: const Duration(minutes: 15),
        emptyMessage: 'DLsite 详情页返回内容为空',
        errorMessage: 'DLsite 详情页请求失败',
        // 详情页包含画廊、简介和大量脚本，体积明显大于列表页；手机或
        // 代理线路偏慢时 11 秒会误判超时，这里放宽到 22 秒。
        receiveTimeout: const Duration(seconds: 22),
      );
      var detail = parseDetailHtml(body, url: normalizedUrl);
      if (!_isUsableDetail(detail)) {
        throw StateError('DLsite 详情页内容异常');
      }
      // 类型标签统一显示中文；社团名 / CV 名保持原文。
      try {
        final zhGenres = await TagTranslationService.instance.translateTags(
          detail.genres,
        );
        if (zhGenres.isNotEmpty) {
          detail = detail.copyWith(genres: zhGenres);
        }
      } catch (_) {
        // 标签翻译失败不影响详情页展示。
      }
      _detailMemory[normalizedUrl] = (detail, DateTime.now());
      if (_detailMemory.length > 300) {
        _detailMemory.remove(_detailMemory.keys.first);
      }
      return detail;
    } catch (_) {
      final fallback = _lookupCardFallback(normalizedUrl, id);
      if (fallback != null) {
        return DlsiteWorkDetail.fromWork(
          fallback,
          url: normalizedUrl,
          isPartial: true,
        );
      }
      rethrow;
    }
  }

  static bool _isUsableDetail(DlsiteWorkDetail detail) {
    if (detail.title.isEmpty) return false;
    final hasRealTitle =
        detail.id.isEmpty || detail.title.trim() != detail.id.trim();
    final hasContent =
        detail.images.isNotEmpty ||
        detail.circle.isNotEmpty ||
        detail.description.isNotEmpty ||
        detail.genres.isNotEmpty ||
        detail.info.isNotEmpty ||
        detail.priceText.isNotEmpty;
    return hasContent && (hasRealTitle || detail.images.isNotEmpty);
  }

  static DlsiteWorkDetail parseDetailHtml(String html, {required String url}) {
    final document = html_parser.parse(html);

    Map<String, dynamic>? product;
    for (final script in document.querySelectorAll(
      'script[type="application/ld+json"]',
    )) {
      try {
        final decoded = jsonDecode(script.text);
        if (decoded is Map<String, dynamic> && decoded['@type'] == 'Product') {
          product = decoded;
          break;
        }
      } catch (_) {
        // 页面里可能还有别的 JSON-LD，解析失败直接跳过。
      }
    }

    final urlId = RjCodeUtils.extract(url);
    final rawId = _clean(product?['sku']?.toString()) ?? urlId ?? '';
    final id = RjCodeUtils.extract(rawId) ?? RjCodeUtils.extract(url) ?? rawId;
    final title =
        _clean(document.querySelector('#work_name')?.text) ??
        _clean(product?['name']?.toString()) ??
        id;

    final images = <String>[];
    void addImage(String? raw) {
      if (raw == null) return;
      var value = raw.trim();
      if (value.isEmpty) return;
      if (value.startsWith('//')) value = 'https:$value';
      if (!value.startsWith('http')) return;
      if (!images.contains(value)) images.add(value);
    }

    void addImageElement(dynamic img) {
      // 兼容懒加载图片：src 可能为空/占位，真实地址在 data-src / srcset 中。
      addImage(img.attributes['src']);
      addImage(img.attributes['data-src']);
      addImage(img.attributes['data-original']);
      addImage(img.attributes['data-lazy-src']);
      final srcset = img.attributes['srcset'];
      if (srcset != null && srcset.trim().isNotEmpty) {
        for (final candidate in srcset.split(',')) {
          final parts = candidate.trim().split(RegExp(r'\s+'));
          if (parts.isNotEmpty && parts.first.startsWith('http')) {
            addImage(parts.first);
            break;
          }
        }
      }
    }

    void addProductImage(dynamic raw) {
      if (raw is Map) {
        addImage((raw['url'] ?? raw['contentUrl'])?.toString());
      } else {
        addImage(raw?.toString());
      }
    }

    final productImages = product?['image'];
    if (productImages is List) {
      for (final raw in productImages) {
        addProductImage(raw);
      }
    } else if (productImages != null) {
      addProductImage(productImages);
    }
    // 同时合并页面画廊节点，避免 JSON-LD 缺少部分样张或懒加载图片。
    for (final img in document.querySelectorAll(
      '#work_visual .keen-slider__slide img, #work_visual picture img, #work_visual img',
    )) {
      addImageElement(img);
    }

    final circle =
        _clean(document.querySelector('.c-productInfo__makerName')?.text) ??
        _brandName(product) ??
        '';

    String description = '';
    final contentEl = document.querySelector('.c-productContent__text');
    if (contentEl != null) {
      final withBreaks = contentEl.innerHtml.replaceAll(
        RegExp(r'<br\s*/?>', caseSensitive: false),
        '\n',
      );
      description = _cleanMultiline(
        html_parser.parseFragment(withBreaks).text ?? '',
      );
    }
    if (description.isEmpty) {
      description = _clean(product?['description']?.toString()) ?? '';
    }

    final info = <String, String>{};
    final genres = <String>[];
    final voiceActors = <String>[];
    for (final item in document.querySelectorAll('.c-productInfo__item')) {
      final key = _clean(item.querySelector('.c-productInfo__key')?.text);
      final valueEl = item.querySelector('.c-productInfo__value');
      if (key == null || valueEl == null) continue;

      final anchors = valueEl.querySelectorAll('a');
      final anchorTexts = anchors
          .map((a) => _clean(a.text))
          .whereType<String>()
          .where((t) => t.isNotEmpty)
          .toList();

      if (key.contains('ジャンル')) {
        if (anchorTexts.isNotEmpty) {
          genres.addAll(anchorTexts);
        } else {
          final raw = _clean(valueEl.text);
          if (raw != null) genres.add(raw);
        }
        continue;
      }

      final isMultiPerson =
          key.contains('声優') ||
          key.contains('音楽') ||
          key.contains('シナリオ') ||
          key.contains('イラスト');
      if (key.contains('声優') && anchorTexts.isNotEmpty) {
        voiceActors.addAll(anchorTexts);
      }
      final value = isMultiPerson && anchorTexts.isNotEmpty
          ? anchorTexts.join(' / ')
          : (_clean(valueEl.text) ?? '');
      if (value.isNotEmpty) info[key] = value;
    }
    if (genres.isEmpty) {
      for (final tag in document.querySelectorAll('a.tag_general')) {
        final text = _clean(tag.text);
        if (text != null && !genres.contains(text)) genres.add(text);
      }
    }

    int? sales;
    int? favorites;
    for (final item in document.querySelectorAll('.c-productStatsItemPc')) {
      final term =
          _clean(item.querySelector('.c-productStatsItemPc__term')?.text) ?? '';
      final count = _toInt(
        _clean(item.querySelector('.c-productStatsItemPc__value')?.text),
      );
      if (term.contains('販売数')) {
        sales = count;
      } else if (term.contains('お気に入り')) {
        favorites = count;
      }
    }

    String priceText = '';
    String? originalPriceText;
    final priceInfo = document.querySelector('.c-purchaseBox__priceInfo');
    if (priceInfo != null) {
      String? current;
      String? original;
      for (final price in priceInfo.querySelectorAll('.app-price')) {
        final base = _clean(price.querySelector('.app-price_base')?.text);
        if (base == null) continue;
        final suffix =
            _clean(price.querySelector('.app-price_suffix')?.text) ?? '';
        final text = '$base$suffix';
        final isStrike = price.className.contains('app-price_strike');
        if (isStrike) {
          original ??= text;
        } else {
          current ??= text;
        }
      }
      priceText = current ?? original ?? '';
      if (current != null && original != null && current != original) {
        originalPriceText = original;
      }
    }
    if (priceText.isEmpty) {
      final offer = product?['offers'];
      if (offer is Map) {
        final rawPrice = _clean(offer['price']?.toString());
        if (rawPrice != null) priceText = '$rawPrice円';
      }
    }

    return DlsiteWorkDetail(
      id: id,
      title: title,
      url: url,
      circle: circle,
      description: description,
      images: images,
      voiceActors: voiceActors,
      genres: genres,
      info: info,
      priceText: priceText,
      originalPriceText: originalPriceText,
      sales: sales,
      favorites: favorites,
    );
  }

  static String? _brandName(Map<String, dynamic>? product) {
    final brand = product?['brand'];
    if (brand is Map) return _clean(brand['name']?.toString());
    return null;
  }

  static DlsitePageResult parseHtml(String html, {int page = 1}) {
    final document = html_parser.parse(html);
    final cards = document.querySelectorAll(
      'li[data-component="search-result-item"], '
      'li.search_result_img_box_inner, '
      '#search_result_img_box > li',
    );

    final works = <DlsiteWork>[];
    final seenIds = <String>{};
    for (final card in cards) {
      final work = _parseCard(card);
      if (work == null || work.id.isEmpty || !seenIds.add(work.id)) continue;
      works.add(work);
      rememberCardFallback(work);
    }

    final nextLink = document.querySelector('link[rel="next"]');
    final nextHref = nextLink?.attributes['href']?.trim();
    var hasNumericNextPage = false;
    for (final link in document.querySelectorAll(
      'table.global_pagination a[data-value], '
      'table.global_pagination a[href*="/page/"], '
      '.page_no a[data-value]',
    )) {
      final raw = link.attributes['data-value'] ?? _clean(link.text) ?? '';
      final value = int.tryParse(raw);
      if (value != null && value > page) {
        hasNumericNextPage = true;
        break;
      }
    }
    final hasNext =
        hasNumericNextPage ||
        (nextHref != null && nextHref.isNotEmpty) ||
        works.length >= 100;

    return DlsitePageResult(works: works, hasNextPage: hasNext);
  }

  static DlsiteWork? _parseCard(dom.Element card) {
    final rawId =
        card.attributes['data-list_item_product_id']?.trim() ??
        card.attributes['data-product_id']?.trim() ??
        card
            .querySelector('[data-product_id]')
            ?.attributes['data-product_id']
            ?.trim() ??
        '';
    final id = RjCodeUtils.extract(rawId) ?? rawId;

    final titleAnchor = card.querySelector(
      'a[data-component="search-result-title-link"], .work_name a',
    );
    final title =
        _clean(titleAnchor?.attributes['title']) ??
        _clean(titleAnchor?.text) ??
        id;
    final href =
        titleAnchor?.attributes['href']?.trim() ??
        (id.isNotEmpty
            ? 'https://www.dlsite.com/maniax/work/=/product_id/$id.html'
            : '');
    if (href.isEmpty) return null;
    final url = Uri.parse('https://www.dlsite.com/').resolve(href).toString();

    final imageUrl = _parseImage(card);
    final makerAnchor = card.querySelector('.maker_name > a');
    final authorAnchor = card.querySelector('.maker_name .author a');
    final circle = _clean(makerAnchor?.text) ?? '';
    final author =
        _clean(card.querySelector('.maker_name .author')?.text) ??
        _clean(authorAnchor?.text) ??
        '';

    final priceBase = _clean(card.querySelector('.work_price_base')?.text);
    final priceSuffix = _clean(card.querySelector('.work_price_suffix')?.text);
    final priceText = priceBase != null
        ? '$priceBase${priceSuffix ?? '円'}'
        : (_clean(card.querySelector('.work_price')?.text) ?? '');

    final salesText = _clean(card.querySelector('.work_dl')?.text) ?? '';
    final sales = _parseSales(card, salesText);
    final ratingInfo = _parseRating(card);

    return DlsiteWork(
      id: id,
      title: title,
      url: url,
      imageUrl: imageUrl,
      circle: circle,
      author: author,
      priceText: priceText,
      salesText: salesText,
      sales: sales,
      rating: ratingInfo.$1,
      reviewCount: ratingInfo.$2,
    );
  }

  static String _parseImage(dom.Element card) {
    final candidates = <String>[];

    void addFromAttr(String? value) {
      if (value == null || value.isEmpty) return;
      final unescaped = value.replaceAll(r'\/', '/');
      final matches = RegExp(
        r'(?:https?:)?//[^\s"\]\[<>]+?\.(?:webp|jpe?g|png)',
        caseSensitive: false,
      ).allMatches(unescaped);
      for (final match in matches) {
        var u = match.group(0)!.replaceAll("'", '').replaceAll('"', '');
        if (u.startsWith('//')) u = 'https:$u';
        candidates.add(u);
      }
    }

    for (final el in card.querySelectorAll(
      'thumb-with-ng-filter-block, [data-view_samples], .work_thumb img',
    )) {
      addFromAttr(el.attributes[':thumb-candidates']);
      addFromAttr(el.attributes['thumb-candidates']);
      addFromAttr(el.attributes['data-view_samples']);
      addFromAttr(el.attributes['src']);
      addFromAttr(el.attributes['data-src']);
    }

    // 优先使用列表缩略图（webp / 240x240），减少移动端流量。
    for (final u in candidates) {
      if (u.contains('img_main_240x240')) return u;
    }

    return candidates.firstWhere(
      (u) => !u.contains('data:image/gif'),
      orElse: () => '',
    );
  }

  static int? _parseSales(dom.Element card, String workDlText) {
    final countEl = card.querySelector('[class*="_dl_count_"]');
    final fromSpan = _toInt(countEl?.text);
    if (fromSpan != null) return fromSpan;

    final match = RegExp(r'販売数\s*[:：]?\s*([\d,，]+)').firstMatch(workDlText);
    return _toInt(match?.group(1));
  }

  static (double?, int?) _parseRating(dom.Element card) {
    final ratingEl = card.querySelector('.work_rating .star_rating');
    final className = ratingEl?.className ?? '';
    final starMatch = RegExp(r'star_(\d+)').firstMatch(className);
    double? rating;
    if (starMatch != null) {
      final raw = int.tryParse(starMatch.group(1)!);
      if (raw != null) rating = raw / 10.0;
    }

    final reviewText = _clean(ratingEl?.text) ?? '';
    final reviewMatch = RegExp(r'(\d+)').firstMatch(reviewText);
    final reviews = reviewMatch == null
        ? null
        : int.tryParse(reviewMatch.group(1)!);
    return (rating, reviews);
  }

  static int? _toInt(String? value) {
    if (value == null) return null;
    final normalized = value.replaceAll(RegExp(r'[,，\s]'), '');
    if (normalized.isEmpty) return null;
    return int.tryParse(normalized);
  }

  static String _cleanMultiline(String value) {
    final lines = value
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00a0', ' ')
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .toList();
    final out = <String>[];
    var blank = 0;
    for (final line in lines) {
      if (line.isEmpty) {
        blank++;
        if (blank <= 2 && out.isNotEmpty) out.add('');
      } else {
        blank = 0;
        out.add(line);
      }
    }
    while (out.isNotEmpty && out.last.isEmpty) {
      out.removeLast();
    }
    return out.join('\n');
  }

  static String? _clean(String? value) {
    if (value == null) return null;
    final text = value
        .replaceAll('\u00a0', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return text.isEmpty ? null : text;
  }
}

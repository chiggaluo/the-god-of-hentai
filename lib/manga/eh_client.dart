import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../kiko/src/services/audio_http_cache.dart';
import 'eh_parser.dart';
import 'manga_models.dart';
import 'manga_network.dart';
import 'manga_store.dart';

class MangaException implements Exception {
  MangaException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 统一漫画模块的 EH/EX 请求客户端。登录 Cookie、站点与网络设置全部读取自
/// 本软件自己的独立数据库（manga_data.sqlite），不依赖设备上的 JHenTai。
/// ExHentai 对单个 IP 有严格的页面访问频率限制（短时间连续打开过多 HTML
/// 页面会触发 “temporarily banned for excessive pageloads”）。所有进入
/// exhentai.org 的页面请求统一经过这里的串行节流，避免封面/详情预载、
/// 收藏夹同步、阅读器预取等多条链路并发把 IP 打进临时封禁。
class _ExPagePacer {
  Future<void> _tail = Future<void>.value();
  DateTime _lastStarted = DateTime.fromMillisecondsSinceEpoch(0);

  /// 两次页面请求的最小间隔。JHenTai 本身没有 1.2 秒级别的强制等待，
  /// 这里保留一个很短的串行间隔防止连续翻页/阅读预取把 IP 打进临时封禁，
  /// 同时避免打开详情页时被明显卡住。
  static const Duration minGap = Duration(milliseconds: 350);

  Future<T> run<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      final wait = _lastStarted.add(minGap).difference(DateTime.now());
      if (wait > Duration.zero) {
        await Future<void>.delayed(wait);
      }
      _lastStarted = DateTime.now();
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }
}

class EhClient {
  EhClient._();

  static final EhClient instance = EhClient._();

  MangaSettingsSnapshot? _snap;
  DateTime _snapAt = DateTime.fromMillisecondsSinceEpoch(0);
  final _ExPagePacer _pagePacer = _ExPagePacer();
  Future<String>? _refreshInFlight;
  final Map<String, Dio> _dioPool = {};
  final Map<String, ({MangaDetail detail, DateTime at})> _detailCache = {};
  final Map<String, Future<MangaDetail>> _detailInFlight = {};
  final Map<int, Set<String>> _detailDiskKeys = {};
  final Map<String, Future<String>> _htmlInFlight = {};
  final Map<String, ({MangaImageInfo info, DateTime at})> _imagePageCache = {};
  final Map<String, Future<MangaImageInfo>> _imagePageInFlight = {};

  Duration _pageCacheTtl(MangaSettingsSnapshot snap) {
    final ms = snap.pageCacheMaxAgeMs.clamp(60 * 1000, 30 * 60 * 1000);
    return Duration(milliseconds: ms);
  }

  /// 复用同一个 HttpClient 的连接池（HTTP keep-alive），避免每次请求都重新
  /// DNS + TLS 握手；Cookie、代理或超时变化时会自动换用新的客户端。
  Future<Dio> _makeDio(
    MangaSettingsSnapshot snap, {
    String? proxyOverride,
    bool direct = false,
    bool fresh = false,
  }) async {
    final connect = snap.connectTimeoutMs;
    final receive = snap.receiveTimeoutMs;
    final proxy = direct
        ? ''
        : (proxyOverride ?? await resolveEffectiveProxy(snap) ?? '');
    final poolKey = [
      snap.site,
      direct ? 'direct' : 'auto',
      proxy,
      snap.cookiesHeader.hashCode,
      snap.connectTimeoutMs,
      snap.receiveTimeoutMs,
      snap.perHostProxyRouting,
    ].join('|');
    if (!fresh) {
      final pooled = _dioPool[poolKey];
      if (pooled != null) return pooled;
    }
    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: connect.clamp(3000, 60000))
      // 长期保留 Keep-Alive 连接，回看已浏览页面或连续分页时无需重复握手。
      ..idleTimeout = const Duration(seconds: 90)
      ..maxConnectionsPerHost = 6
      ..autoUncompress = true;
    client.findProxy = (uri) =>
        proxy.isEmpty ? 'DIRECT' : proxyDirectiveFor(proxy, snap, uri.host);
    final adapter = IOHttpClientAdapter(createHttpClient: () => client);
    final dio = Dio(
      BaseOptions(
        connectTimeout: Duration(milliseconds: connect.clamp(3000, 60000)),
        receiveTimeout: Duration(milliseconds: receive.clamp(5000, 120000)),
        followRedirects: true,
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9,ja;q=0.8,en;q=0.7',
          if (snap.cookiesHeader.isNotEmpty) 'Cookie': snap.requestCookieHeader,
        },
      ),
    )..httpClientAdapter = adapter;
    if (fresh) return dio;
    if (_dioPool.length > 8) {
      final oldest = _dioPool.keys.first;
      try {
        _dioPool.remove(oldest)?.close(force: true);
      } catch (_) {}
    }
    _dioPool[poolKey] = dio;
    return dio;
  }

  void invalidateDetailCache([int? gid]) {
    if (gid == null) {
      _detailCache.clear();
      _detailInFlight.clear();
      for (final keys in _detailDiskKeys.values) {
        for (final key in keys) {
          unawaited(AudioHttpCache.removeText(key));
        }
      }
      _detailDiskKeys.clear();
      return;
    }
    _detailCache.removeWhere((key, _) => key.contains('|$gid|'));
    _detailInFlight.removeWhere((key, _) => key.contains('|$gid|'));
    final keys = _detailDiskKeys.remove(gid);
    if (keys != null) {
      for (final key in keys) {
        unawaited(AudioHttpCache.removeText(key));
      }
    }
  }

  Future<MangaSettingsSnapshot> snapshot({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _snap != null &&
        now.difference(_snapAt) < const Duration(seconds: 4)) {
      return _snap!;
    }
    _snap = await JhentaiStore.instance.loadSnapshot(force: force);
    _snapAt = now;
    return _snap!;
  }

  Future<void> refreshSettings() async {
    _snap = await JhentaiStore.instance.loadSnapshot(force: true);
    _snapAt = DateTime.now();
  }

  String _baseFor(MangaSettingsSnapshot snap) {
    // 漫画模块只使用 ExHentai（里站）；不再回落到 e-hentai.org。
    return 'https://exhentai.org';
  }

  static const Map<String, String> _defaultPageHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'zh-CN,zh;q=0.9,ja;q=0.8,en;q=0.7',
  };

  static const Set<String> _cookieAttributeNames = {
    'path',
    'domain',
    'expires',
    'max-age',
    'samesite',
    'secure',
    'httponly',
    'priority',
    'partitioned',
    'version',
    'comment',
  };

  bool _isValidIgneous(String? raw) {
    final value = (raw ?? '').trim().toLowerCase();
    return value.isNotEmpty &&
        value != 'mystery' &&
        value != 'deleted' &&
        value != 'null';
  }

  static final RegExp _cookieNamePattern = RegExp(r'^[A-Za-z0-9_\-\.]+$');

  bool _isCookieName(String name) {
    final lower = name.toLowerCase();
    if (lower.isEmpty || _cookieAttributeNames.contains(lower)) return false;
    return _cookieNamePattern.hasMatch(name);
  }

  Map<String, String> _cookieMapFromHeader(String raw) {
    final out = <String, String>{};
    for (final part in raw.split(';')) {
      final s = part.trim();
      final eq = s.indexOf('=');
      if (eq <= 0) continue;
      final name = s.substring(0, eq).trim();
      final value = s.substring(eq + 1).trim();
      if (!_isCookieName(name) || value.isEmpty || name == '__utmp') continue;
      if (name == 'igneous' && !_isValidIgneous(value)) continue;
      out[name] = value;
    }
    return out;
  }

  String _cookieHeaderFromMap(Map<String, String> map) {
    final pairs = <String>[];
    for (final entry in map.entries) {
      if (entry.key == 'igneous' && !_isValidIgneous(entry.value)) continue;
      if (entry.value.trim().isEmpty) continue;
      pairs.add('${entry.key}=${entry.value}');
    }
    return cookieHeaderWithDefaults(pairs.join('; '));
  }

  Map<String, String> _setCookiesFromHeaders(Headers headers) {
    final out = <String, String>{};
    final raw = headers['set-cookie'];
    final values = <String>[];
    if (raw != null) {
      for (final item in raw) {
        values.add(item.toString());
      }
    }
    for (final header in values) {
      for (final line in header.split(RegExp(r',\s*(?=[A-Za-z0-9_\-]+=)'))) {
        final first = line.split(';').first.trim();
        final eq = first.indexOf('=');
        if (eq <= 0) continue;
        final name = first.substring(0, eq).trim();
        final value = first.substring(eq + 1).trim();
        if (!_isCookieName(name) || name == '__utmp') continue;
        if (name == 'igneous' && !_isValidIgneous(value)) {
          // mystery / deleted / null 也记录下来，便于登录/刷新流程明确报错。
          out[name] = value;
          continue;
        }
        if (value.isNotEmpty) out[name] = value;
      }
    }
    return out;
  }

  void _mergeResponseCookies(
    Map<String, String> target,
    Map<String, String> raw,
  ) {
    for (final entry in raw.entries) {
      if (entry.key == '__utmp') continue;
      if (entry.key == 'igneous') {
        if (!_isValidIgneous(entry.value)) continue;
        target[entry.key] = entry.value;
        continue;
      }
      if (entry.value.isNotEmpty) target[entry.key] = entry.value;
    }
  }

  Future<
    ({int status, String body, Map<String, String> setCookies, Headers headers})
  >
  _rawHttpGet(
    String url,
    Map<String, String> cookies,
    MangaSettingsSnapshot snap, {
    bool direct = false,
    bool includeCookieDefaults = true,
  }) async {
    final proxy = direct ? '' : ((await resolveEffectiveProxy(snap)) ?? '');
    final client = HttpClient()
      ..connectionTimeout = Duration(
        milliseconds: snap.connectTimeoutMs.clamp(3000, 60000),
      )
      ..idleTimeout = const Duration(seconds: 30)
      ..autoUncompress = true;
    client.findProxy = (uri) =>
        proxy.isEmpty ? 'DIRECT' : proxyDirectiveFor(proxy, snap, uri.host);
    try {
      final uri = Uri.parse(normalizeExhentaiUrl(url));
      final result = await _pagePacer.run(() async {
        final req = await client
            .getUrl(uri)
            .timeout(
              Duration(milliseconds: snap.connectTimeoutMs.clamp(3000, 60000)),
            );
        req.headers.set(
          HttpHeaders.userAgentHeader,
          _defaultPageHeaders['User-Agent']!,
        );
        req.headers.set(
          HttpHeaders.acceptHeader,
          _defaultPageHeaders['Accept']!,
        );
        req.headers.set(
          HttpHeaders.acceptLanguageHeader,
          _defaultPageHeaders['Accept-Language']!,
        );
        req.headers.set(HttpHeaders.refererHeader, 'https://exhentai.org/');
        final rawCookieHeader = cookies.entries
            .map((e) => '${e.key}=${e.value}')
            .join('; ');
        req.headers.set(
          HttpHeaders.cookieHeader,
          includeCookieDefaults
              ? cookieHeaderWithDefaults(rawCookieHeader)
              : rawCookieHeader,
        );
        final resp = await req.close().timeout(
          Duration(milliseconds: snap.receiveTimeoutMs.clamp(5000, 120000)),
        );
        final redirectedToEh = resp.redirects.any((r) {
          final host = r.location.host.toLowerCase();
          return host == 'e-hentai.org' || host.endsWith('.e-hentai.org');
        });
        if (redirectedToEh) {
          throw MangaException(
            'ExHentai 将请求重定向到了 E-Hentai 表站：当前 Cookie / igneous 无效，或该账号没有 ExHentai（里站）访问权限。',
          );
        }
        final bytes = await resp.fold<List<int>>(
          <int>[],
          (a, b) => a..addAll(b),
        );
        final body = utf8.decode(bytes, allowMalformed: true);
        final setCookies = <String, String>{};
        final rawSetCookies =
            resp.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
        for (final header in rawSetCookies) {
          for (final line in header.split(
            RegExp(r',\s*(?=[A-Za-z0-9_\-]+=)'),
          )) {
            final first = line.split(';').first.trim();
            final eq = first.indexOf('=');
            if (eq <= 0) continue;
            final name = first.substring(0, eq).trim();
            final value = first.substring(eq + 1).trim();
            if (_isCookieName(name) && name != '__utmp') {
              if (name != 'igneous' || value.isNotEmpty) {
                setCookies[name] = value;
              }
            }
          }
        }
        final wrappedHeaders = Headers();
        for (final entry in setCookies.entries) {
          wrappedHeaders.add(
            'set-cookie',
            '${entry.key}=${entry.value}; Path=/',
          );
        }
        return (
          status: resp.statusCode,
          body: body,
          setCookies: setCookies,
          headers: wrappedHeaders,
        );
      });
      return result;
    } finally {
      client.close(force: true);
    }
  }

  Future<
    ({int status, String body, Map<String, String> setCookies, Headers headers})
  >
  _rawExGetWithFallback(
    String url,
    Map<String, String> cookies,
    MangaSettingsSnapshot snap, {
    bool includeCookieDefaults = true,
  }) async {
    final proxy = await resolveEffectiveProxy(snap);
    final hasProxy = proxy != null && proxy.isNotEmpty;
    Object? firstError;
    for (var attempt = 0; attempt < (hasProxy ? 2 : 1); attempt++) {
      final direct = hasProxy && attempt == 1;
      try {
        return await _rawHttpGet(
          url,
          cookies,
          snap,
          direct: direct,
          includeCookieDefaults: includeCookieDefaults,
        );
      } catch (e) {
        if (attempt == 0) {
          firstError = e;
          continue;
        }
      }
    }
    throw MangaException(
      hasProxy
          ? '无法连接 ExHentai：代理线路失败（$firstError），直连也失败。请检查 VPN / 代理后再试。'
          : '无法连接 ExHentai：$firstError',
    );
  }

  void _validateExHomePage(int status, String body) {
    final text = body.trim();
    if (status >= 400) {
      throw MangaException('ExHentai 登录验证失败：HTTP $status');
    }
    if (text.isEmpty) {
      throw MangaException(
        'ExHentai 返回空页面（Sad Panda）：igneous 无效、登录已过期，或该账号没有 ExHentai（里站）访问权限。',
      );
    }
    final blocked = EhParser.checkBlocked(text);
    if (blocked.isNotEmpty) throw MangaException(blocked);
    final lower = text.toLowerCase();
    if (lower.contains('sad panda') || lower.contains('sadpanda')) {
      throw MangaException(
        'ExHentai 返回 Sad Panda：该账号当前无法访问里站，请确认账号权限、Cookie 和 VPN 节点。',
      );
    }
    final looksLikeGallery =
        text.contains('class="itg') ||
        text.contains("class='itg") ||
        text.contains('class="gl1') ||
        text.contains("class='gl1") ||
        RegExp("href=[\"'][^\"']*/g/\\d+/[0-9A-Za-z]+").hasMatch(text) ||
        lower.contains('showkey');
    if (!looksLikeGallery) {
      throw MangaException(
        'ExHentai 登录验证失败：返回的不是可用画廊页面，可能账号没有里站权限或 Cookie 已失效。',
      );
    }
  }

  /// 完全按 JHenTai 的 ExHentai 凭证流程执行：
  /// 1. 只用 ipb_member_id + ipb_pass_hash 请求 https://exhentai.org/，
  ///    从 Set-Cookie 中取 igneous（拒绝 mystery/deleted/null）。
  /// 2. 带上完整 Cookie 再请求 https://exhentai.org/，确认页面真实包含画廊
  ///    并收集响应头里新下发的 sk 等 Cookie。
  Future<Map<String, String>> _prepareExSessionCookies(
    Map<String, String> input,
    MangaSettingsSnapshot snap,
  ) async {
    final cookies = Map<String, String>.from(input);
    final memberId = (cookies['ipb_member_id'] ?? '').trim();
    final passHash = (cookies['ipb_pass_hash'] ?? '').trim();
    if (memberId.isEmpty || passHash.isEmpty) {
      throw MangaException('Cookie 不完整：需要同时包含 ipb_member_id 和 ipb_pass_hash。');
    }
    cookies.removeWhere((name, value) {
      if (name == '__utmp') return true;
      if (name == 'igneous' && !_isValidIgneous(value)) return true;
      return false;
    });

    final refresh = await _rawExGetWithFallback(
      'https://exhentai.org/',
      {'ipb_member_id': memberId, 'ipb_pass_hash': passHash},
      snap,
      includeCookieDefaults: false,
    );
    final refreshIgn = refresh.setCookies['igneous'];
    if (refreshIgn != null && !_isValidIgneous(refreshIgn)) {
      throw MangaException(
        'ExHentai 没有授予访问权限（igneous=$refreshIgn）。'
        '请确认该账号已获得 ExHentai 里站访问权限、Cookie 未过期，并尝试更换 VPN 节点。',
      );
    }
    _mergeResponseCookies(cookies, refresh.setCookies);
    if (!_isValidIgneous(cookies['igneous'])) {
      throw MangaException(
        '未能从 ExHentai 获取有效 igneous 访问凭证。'
        '请确认账号有里站权限，或从已登录的浏览器重新复制完整 ExHentai Cookie。',
      );
    }

    final verify = await _rawExGetWithFallback(
      'https://exhentai.org/',
      cookies,
      snap,
    );
    final verifyIgn = verify.setCookies['igneous'];
    if (verifyIgn != null && !_isValidIgneous(verifyIgn)) {
      throw MangaException(
        'ExHentai 验证时返回无效 igneous（$verifyIgn）。请更换 VPN 节点或重新登录后重试。',
      );
    }
    _mergeResponseCookies(cookies, verify.setCookies);
    _validateExHomePage(verify.status, verify.body);
    if (!_isValidIgneous(cookies['igneous'])) {
      throw MangaException('ExHentai 登录验证失败：igneous 已失效。');
    }
    return cookies;
  }

  Future<({String body, MangaSettingsSnapshot snap, String base})> _get(
    String path, {
    Map<String, dynamic>? query,
    String? absoluteUrl,
    bool authRetried = false,
    bool bypassCache = false,
  }) async {
    var snap = await snapshot();
    // 旧版本保存的 Cookie 可能只有 ipb_member_id/ipb_pass_hash，没有
    // ExHentai 必需的 igneous；首次请求前先按 JHenTai 流程补齐。
    if (snap.isLoggedIn && !snap.hasValidIgneousCookie && !authRetried) {
      await refreshExSession();
      snap = await snapshot(force: true);
    }
    final base = _baseFor(snap);
    var url = absoluteUrl ?? '$base$path';
    if (absoluteUrl != null) url = normalizeExhentaiUrl(url);
    final proxy = await resolveEffectiveProxy(snap);
    final hasProxy = proxy != null && proxy.isNotEmpty;
    Response<String>? resp;
    DioException? proxyError;
    DioException? lastError;
    final attempts = hasProxy ? 2 : 1;
    for (var attempt = 0; attempt < attempts; attempt++) {
      final direct = hasProxy && attempt == 1;
      final dio = await _makeDio(snap, direct: direct);
      try {
        resp = await _pagePacer.run(
          () => dio.get<String>(
            url,
            queryParameters: query,
            options: Options(
              responseType: ResponseType.plain,
              validateStatus: (_) => true,
              headers: bypassCache
                  ? const {
                      'Cache-Control': 'no-cache, no-store, must-revalidate',
                      'Pragma': 'no-cache',
                    }
                  : null,
            ),
          ),
        );
        break;
      } on DioException catch (e) {
        lastError = e;
        if (attempt == 0) {
          proxyError = e;
          continue;
        }
      }
    }
    if (resp == null) {
      final first = proxyError;
      final directMessage =
          lastError?.message ?? lastError?.type.name ?? '未知错误';
      if (first != null && hasProxy) {
        final proxyMessage = first.message ?? first.type.name;
        if (first.type == DioExceptionType.connectionError &&
            (first.message ?? '').contains('拒绝')) {
          throw MangaException(
            '网络请求失败：当前代理连接被拒绝（$proxyMessage），直连也失败（$directMessage）。'
            '请检查 VPN / 代理是否正在运行或切换节点后重试。',
          );
        }
        throw MangaException(
          '网络请求失败：代理线路失败（$proxyMessage），直连也失败（$directMessage）。'
          '若使用 ExHentai，请检查当前 VPN 节点是否可用。',
        );
      }
      throw MangaException('网络请求失败：$directMessage');
    }
    final redirectedToEh = resp.redirects.any((r) {
      final host = r.location.host.toLowerCase();
      return host == 'e-hentai.org' || host.endsWith('.e-hentai.org');
    });
    if (redirectedToEh) {
      if (snap.isLoggedIn && !authRetried) {
        await refreshExSession();
        return _get(
          path,
          query: query,
          absoluteUrl: absoluteUrl,
          authRetried: true,
          bypassCache: bypassCache,
        );
      }
      throw MangaException(
        'ExHentai 将请求重定向到了 E-Hentai 表站：当前 Cookie / igneous 无效，或该账号没有 ExHentai（里站）访问权限。',
      );
    }
    final capturedCookies = _setCookiesFromHeaders(resp.headers);
    var gotNewIgneous = false;
    if (capturedCookies.isNotEmpty) {
      await JhentaiStore.instance.mergeAccountCookies(capturedCookies);
      await refreshSettings();
      snap = await snapshot(force: true);
      gotNewIgneous =
          capturedCookies['igneous'] != null &&
          _isValidIgneous(capturedCookies['igneous']);
    }
    final body = (resp.data ?? '').trim();
    final status = resp.statusCode ?? 0;
    final blocked = EhParser.checkBlocked(body);
    final blockedLower = blocked.toLowerCase();
    final authFailure =
        body.isEmpty ||
        blockedLower.contains('sad panda') ||
        blockedLower.contains('logged') ||
        blocked.contains('登录');
    if (authFailure && !authRetried && snap.isLoggedIn) {
      if (!gotNewIgneous) {
        await refreshExSession();
      }
      return _get(
        path,
        query: query,
        absoluteUrl: absoluteUrl,
        authRetried: true,
        bypassCache: bypassCache,
      );
    }
    if (body.isEmpty) {
      if (status == 200) {
        throw MangaException(
          snap.isLoggedIn
              ? 'ExHentai 返回空页面（Sad Panda），当前 Cookie / igneous 无法访问里站，请到设置里重新登录或刷新 ExHentai 凭证。'
              : 'ExHentai 需要登录后才能浏览：请到「我的 → 漫画设置 → 账户」登录 ExHentai 账户。',
        );
      }
      throw MangaException('ExHentai 请求失败：HTTP $status');
    }
    if (blocked.isNotEmpty) throw MangaException(blocked);
    // ExHentai 的部分错误会直接以纯文本返回（例如
    // “Key missing, or incorrect key provided.”），不能当作正常 HTML 吞掉。
    if (!body.contains('<') && body.length <= 800) {
      throw MangaException('ExHentai 返回：$body');
    }
    if (status >= 400) {
      final siteMessage = EhParser.extractErrorMessage(body);
      if (siteMessage.isNotEmpty) {
        throw MangaException('ExHentai 返回 HTTP $status：$siteMessage');
      }
      throw MangaException('ExHentai 请求失败：HTTP $status');
    }
    return (body: body, snap: snap, base: base);
  }

  /// 通过官方论坛接口登录，然后按 JHenTai 流程向 ExHentai 获取 igneous
  /// 并验证里站页面可用后才保存登录态。
  Future<String> login(String username, String password) async {
    final snap = await snapshot();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..findProxy = (_) => 'DIRECT';
    final proxy = await resolveEffectiveProxy(snap);
    client.findProxy = (uri) => proxyDirectiveFor(proxy ?? '', snap, uri.host);
    try {
      final cookies = <String, String>{};
      Uri current = Uri.parse(
        'https://forums.e-hentai.org/index.php?act=Login&CODE=01',
      );
      String method = 'POST';
      var body =
          'referer=${Uri.encodeQueryComponent('https://forums.e-hentai.org/index.php?')}'
          '&b=&bt='
          '&UserName=${Uri.encodeQueryComponent(username)}'
          '&PassWord=${Uri.encodeQueryComponent(password)}'
          '&CookieDate=365';
      String finalBody = '';
      for (var hop = 0; hop < 8; hop++) {
        final req = method == 'POST'
            ? await client.postUrl(current)
            : await client.getUrl(current);
        req.followRedirects = false;
        req.headers.set(
          HttpHeaders.userAgentHeader,
          _defaultPageHeaders['User-Agent']!,
        );
        req.headers.set(
          HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,*/*;q=0.8',
        );
        req.headers.set(
          HttpHeaders.refererHeader,
          'https://forums.e-hentai.org/index.php?act=Login&CODE=00',
        );
        if (cookies.isNotEmpty) {
          req.headers.set(
            HttpHeaders.cookieHeader,
            cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
          );
        }
        if (method == 'POST') {
          req.headers.contentType = ContentType(
            'application',
            'x-www-form-urlencoded',
          );
          req.add(utf8.encode(body));
        }
        final resp = await req.close().timeout(const Duration(seconds: 25));
        final setCookies =
            resp.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
        for (final sc in setCookies) {
          for (final line in sc.split(RegExp(r',\s*(?=[A-Za-z0-9_\-]+=)'))) {
            final first = line.split(';').first.trim();
            final eq = first.indexOf('=');
            if (eq <= 0) continue;
            final name = first.substring(0, eq).trim();
            final value = first.substring(eq + 1).trim();
            if (!_isCookieName(name) || name == '__utmp') continue;
            if (name == 'igneous' && !_isValidIgneous(value)) continue;
            if (value.isNotEmpty) cookies[name] = value;
          }
        }
        final status = resp.statusCode;
        final location = resp.headers.value(HttpHeaders.locationHeader);
        final respBytes = await resp.fold<List<int>>(
          <int>[],
          (a, b) => a..addAll(b),
        );
        finalBody = utf8.decode(respBytes, allowMalformed: true);
        if (status >= 300 &&
            status < 400 &&
            location != null &&
            location.isNotEmpty) {
          current = current.resolve(location);
          method = 'GET';
          body = '';
          continue;
        }
        break;
      }
      if (!cookies.containsKey('ipb_member_id') ||
          !cookies.containsKey('ipb_pass_hash')) {
        // 部分情况下登录页返回 200 但含错误提示。
        if (finalBody.contains('Forgot your password') ||
            finalBody.contains('Sign up')) {
          throw MangaException('登录失败：请检查用户名或密码是否正确。');
        }
        throw MangaException(
          '登录失败：论坛没有返回登录 Cookie，可能被 Cloudflare 拦截，请检查代理或稍后重试。',
        );
      }
      final prepared = await _prepareExSessionCookies(cookies, snap);
      final memberId = (prepared['ipb_member_id'] ?? '').trim();
      await JhentaiStore.instance.saveAccountCookies(
        _cookieHeaderFromMap(prepared),
        userName: username,
        memberId: memberId,
      );
      await refreshSettings();
      return '已登录 ExHentai：$username（UID $memberId）';
    } on MangaException {
      rethrow;
    } catch (e) {
      throw MangaException('登录请求失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 解析剪贴板 / WebView 拿到的 Cookie。
  /// 支持 `a=b; c=d`、带 `Cookie:` 前缀的多行文本，以及 Cookie-Editor
  /// 导出的 JSON 数组/对象。只保留实际 Cookie，忽略 Path、Expires 等属性。
  Map<String, String> parseCookieMap(String raw) {
    final out = <String, String>{};
    final text = raw.trim();
    if (text.isEmpty) return out;

    try {
      final decoded = jsonDecode(text);
      if (decoded is String) {
        return parseCookieMap(decoded);
      }
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            final name = (item['name'] ?? '').toString().trim();
            final value = (item['value'] ?? '').toString().trim();
            if (_isCookieName(name) && value.isNotEmpty) out[name] = value;
          }
        }
        if (out.isNotEmpty) return out;
      } else if (decoded is Map) {
        for (final entry in decoded.entries) {
          final name = entry.key.toString().trim();
          final value = entry.value?.toString().trim() ?? '';
          if (_isCookieName(name) && value.isNotEmpty) out[name] = value;
        }
        if (out.isNotEmpty) return out;
      }
    } catch (_) {}

    for (final rawLine in text.replaceAll('\r', '\n').split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.toLowerCase().startsWith('cookie:')) {
        line = line.substring('cookie:'.length).trim();
      }
      for (final part in line.split(';')) {
        final s = part.trim();
        final eq = s.indexOf('=');
        if (eq <= 0) continue;
        final name = s.substring(0, eq).trim();
        var value = s.substring(eq + 1).trim();
        if (value.length >= 2 &&
            ((value.startsWith('"') && value.endsWith('"')) ||
                (value.startsWith("'") && value.endsWith("'")))) {
          value = value.substring(1, value.length - 1).trim();
        }
        if (!_isCookieName(name) || value.isEmpty) continue;
        out[name] = value;
      }
    }
    return out;
  }

  /// 用从已登录 ExHentai 的浏览器 / WebView 拿到的 Cookie 登录。
  /// 会先向 ExHentai 刷新 igneous 并验证里站首页真实可读，验证失败绝不
  /// 显示“登录成功”。
  Future<String> loginWithCookies(String rawCookie, {String? userName}) async {
    final cookies = parseCookieMap(rawCookie);
    final memberId = (cookies['ipb_member_id'] ?? '').trim();
    final passHash = (cookies['ipb_pass_hash'] ?? '').trim();
    if (memberId.isEmpty || passHash.isEmpty) {
      throw MangaException(
        'Cookie 不完整：需要同时包含 ipb_member_id 和 ipb_pass_hash。'
        '请先在浏览器登录 ExHentai 后复制完整 Cookie，或使用 Cookie-Editor 导出。',
      );
    }
    final snap = await snapshot(force: true);
    final prepared = await _prepareExSessionCookies(cookies, snap);
    final member = (prepared['ipb_member_id'] ?? memberId).trim();
    final trimmedName = (userName ?? '').trim();
    final displayName = trimmedName.isEmpty ? 'ExHentai 账户' : trimmedName;
    await JhentaiStore.instance.saveAccountCookies(
      _cookieHeaderFromMap(prepared),
      userName: displayName,
      memberId: member,
    );
    await refreshSettings();
    return '已登录 ExHentai：$displayName（UID $member）';
  }

  /// 用已保存的 Cookie 重新向 ExHentai 获取 igneous 并验证里站可用性。
  /// 设置页的“刷新凭证”按钮以及请求失败后的自动重试都会调用这里。
  /// 多个页面同时触发时合并为单次刷新，避免并发重复请求首页。
  Future<String> refreshExSession({String? userName}) {
    final running = _refreshInFlight;
    if (running != null) return running;
    final future = _refreshExSessionImpl(userName: userName);
    _refreshInFlight = future;
    return future.whenComplete(() {
      if (identical(_refreshInFlight, future)) _refreshInFlight = null;
    });
  }

  Future<String> _refreshExSessionImpl({String? userName}) async {
    final snap = await snapshot(force: true);
    if (!snap.isLoggedIn) {
      throw MangaException('请先登录 ExHentai 账户。');
    }
    final prepared = await _prepareExSessionCookies(
      _cookieMapFromHeader(snap.cookiesHeader),
      snap,
    );
    final member = (prepared['ipb_member_id'] ?? snap.memberId).trim();
    final oldName = snap.userName.trim();
    final trimmedName = (userName ?? '').trim();
    final displayName = trimmedName.isNotEmpty
        ? trimmedName
        : (oldName.isEmpty || oldName == '未登录' || oldName == 'E-Hentai 账户'
              ? 'ExHentai 账户'
              : oldName);
    await JhentaiStore.instance.saveAccountCookies(
      _cookieHeaderFromMap(prepared),
      userName: displayName,
      memberId: member,
    );
    await refreshSettings();
    return 'ExHentai 登录有效：$displayName（UID $member）';
  }

  Future<MangaPageResult> _parseGalleryPageOffThread(
    String body,
    String base,
  ) async {
    if (body.length < 6000) {
      return EhParser.parseGalleryPage(body, baseUrl: base);
    }
    try {
      return await Isolate.run(
        () => EhParser.parseGalleryPage(body, baseUrl: base),
      );
    } catch (_) {
      return EhParser.parseGalleryPage(body, baseUrl: base);
    }
  }

  Future<MangaDetail> _parseDetailPageOffThread(
    String body,
    MangaGallery base,
    String baseUrl,
  ) async {
    if (body.length < 6000) {
      return EhParser.parseDetailPage(body, base: base, baseUrl: baseUrl);
    }
    try {
      return await Isolate.run(
        () => EhParser.parseDetailPage(body, base: base, baseUrl: baseUrl),
      );
    } catch (_) {
      return EhParser.parseDetailPage(body, base: base, baseUrl: baseUrl);
    }
  }

  Future<MangaPageResult> _cachedGalleryPage({
    required String rawCacheKey,
    required String base,
    required Duration ttl,
    required Future<({String body, MangaSettingsSnapshot snap, String base})>
    Function()
    fetch,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'eh_ex_page|$rawCacheKey';
    if (!forceRefresh) {
      final hit = await AudioHttpCache.readText(cacheKey, ttl);
      if (hit != null) {
        return _parseGalleryPageOffThread(hit, base);
      }
    }
    // 强制刷新必须真正向服务器重新请求；不能复用刷新前仍在途的旧请求，
    // 否则旧响应返回后界面会显示“刷新成功”但内容仍然是刷新前的。
    if (!forceRefresh) {
      final running = _htmlInFlight[cacheKey];
      if (running != null) {
        final body = await running;
        return _parseGalleryPageOffThread(body, base);
      }
    }
    final future = () async {
      final r = await fetch();
      await AudioHttpCache.writeText(cacheKey, r.body);
      return r.body;
    }();
    _htmlInFlight[cacheKey] = future;
    try {
      final body = await future;
      return await _parseGalleryPageOffThread(body, base);
    } catch (_) {
      // 只有非强制刷新（正常浏览、翻页）才允许使用旧缓存兜底。
      // 用户明确点刷新 / 下拉刷新时必须把真实失败抛给界面，不能静默显示旧页面。
      if (!forceRefresh) {
        final stale = await AudioHttpCache.readText(
          cacheKey,
          ttl,
          allowStale: true,
        );
        if (stale != null) {
          return _parseGalleryPageOffThread(stale, base);
        }
      }
      rethrow;
    } finally {
      if (identical(_htmlInFlight[cacheKey], future)) {
        _htmlInFlight.remove(cacheKey);
      }
    }
  }

  Future<MangaPageResult> fetchFrontPage({
    String? nextGid,
    bool forceRefresh = false,
  }) async {
    final snap = await snapshot();
    final base = _baseFor(snap);
    return _cachedGalleryPage(
      rawCacheKey: '$base|front_v2|${nextGid ?? ''}',
      base: base,
      ttl: _pageCacheTtl(snap),
      forceRefresh: forceRefresh,
      fetch: () => _get(
        '/',
        query: {
          // 固定为 Compact 视图，确保列表自带 .gt 标签，
          // 本地 tag 屏蔽规则才能在所有列表页生效。
          'inline_set': 'dm_c',
          if (nextGid != null) 'next': nextGid,
        },
        bypassCache: forceRefresh,
      ),
    );
  }

  Future<MangaPageResult> search(
    String keyword, {
    String? nextGid,
    bool forceRefresh = false,
  }) async {
    final trimmed = keyword.trim();
    final snap = await snapshot();
    final base = _baseFor(snap);
    return _cachedGalleryPage(
      rawCacheKey: '$base|search_v3|${trimmed.toLowerCase()}|${nextGid ?? ''}',
      base: base,
      ttl: _pageCacheTtl(snap),
      forceRefresh: forceRefresh,
      fetch: () => _get(
        '/',
        query: {
          'f_search': trimmed,
          // 显式开启标题 + 标签搜索，避免受站点账户里保存的搜索选项影响；
          // 同时关闭语言 / 上传者 / 标签过滤器，保证搜索按全站内容返回。
          'f_sname': 'on',
          'f_stags': 'on',
          'f_sfl': 'on',
          'f_sfu': 'on',
          'f_sft': 'on',
          'f_sdt1': 'on',
          'f_sdt2': 'on',
          'f_cats': '0',
          'inline_set': 'dm_c',
          if (nextGid != null) 'next': nextGid,
        },
        bypassCache: forceRefresh,
      ),
    );
  }

  Future<MangaPageResult> fetchTopList({
    String? nextGid,
    String? tl,
    bool forceRefresh = false,
  }) async {
    final snap = await snapshot();
    final base = _baseFor(snap);
    final safeTl = tl ?? '15';
    return _cachedGalleryPage(
      rawCacheKey: '$base|top_v2|$safeTl|${nextGid ?? ''}',
      base: base,
      ttl: _pageCacheTtl(snap),
      forceRefresh: forceRefresh,
      fetch: () => _get(
        '/toplist.php',
        query: {
          'tl': safeTl,
          'inline_set': 'dm_c',
          if (nextGid != null) 'next': nextGid,
        },
        bypassCache: forceRefresh,
      ),
    );
  }

  Future<MangaPageResult> fetchFavorites({
    int? categoryIndex,
    String? nextGid,
    bool forceRefresh = false,
  }) async {
    final snap = await snapshot();
    if (!snap.isLoggedIn) {
      throw MangaException('请先登录 ExHentai 账户：进入「我的 → 漫画设置 → 账户」登录。');
    }
    final base = _baseFor(snap);
    return _cachedGalleryPage(
      rawCacheKey:
          '$base|favorites|v2|${categoryIndex ?? 'all'}|${nextGid ?? ''}',
      base: base,
      ttl: _pageCacheTtl(snap),
      forceRefresh: forceRefresh,
      fetch: () => _get(
        '/favorites.php',
        query: {
          // 固定为 Compact 视图，确保列表页带有 tag（.gt），
          // 供“我的收藏”跨收藏夹的标题 / tag 搜索使用。
          'inline_set': 'dm_c',
          if (categoryIndex != null) 'favcat': '$categoryIndex',
          if (nextGid != null) 'next': nextGid,
        },
        bypassCache: forceRefresh,
      ),
    );
  }

  /// 完整翻页读取某个收藏夹分类的全部作品（用于随机池收藏同步 / 全收藏搜索）。
  Future<List<MangaGallery>> fetchAllFavorites(
    int categoryIndex, {
    void Function(int page, int total)? onProgress,
    bool Function()? shouldStop,
    int maxPages = 500,
    bool forceRefresh = true,
    Duration pageDelay = const Duration(milliseconds: 350),
  }) async {
    final seen = <int>{};
    final out = <MangaGallery>[];
    String? next;
    for (var page = 1; page <= maxPages; page++) {
      if (shouldStop?.call() == true) break;
      final result = await fetchFavorites(
        categoryIndex: categoryIndex,
        nextGid: next,
        forceRefresh: forceRefresh,
      );
      if (shouldStop?.call() == true) break;
      for (final g in result.galleries) {
        if (seen.add(g.gid)) out.add(g);
      }
      onProgress?.call(page, out.length);
      next = result.nextGid;
      if (next == null || result.galleries.isEmpty) break;
      if (pageDelay > Duration.zero) {
        await Future<void>.delayed(pageDelay);
      }
    }
    return out;
  }

  Future<MangaPageResult> fetchWatched({
    String? nextGid,
    bool forceRefresh = false,
  }) async {
    final snap = await snapshot();
    if (!snap.isLoggedIn) {
      throw MangaException('请先登录 ExHentai 账户才能查看关注列表。');
    }
    final base = _baseFor(snap);
    return _cachedGalleryPage(
      rawCacheKey: '$base|watched_v2|${nextGid ?? ''}',
      base: base,
      ttl: _pageCacheTtl(snap),
      forceRefresh: forceRefresh,
      fetch: () => _get(
        '/watched',
        query: {'inline_set': 'dm_c', if (nextGid != null) 'next': nextGid},
        bypassCache: forceRefresh,
      ),
    );
  }

  Future<MangaDetail> fetchDetail(
    MangaGallery gallery, {
    int thumbPage = 0,
    bool forceRefresh = false,
  }) async {
    final snap = await snapshot();
    final base = _baseFor(snap);
    final memKey = 'v2|${snap.site}|${gallery.gid}|${gallery.token}|$thumbPage';
    final ttl = _pageCacheTtl(snap);
    final diskKey =
        'eh_detail|v2|${snap.site}|${gallery.gid}|${gallery.token}|$thumbPage';
    _detailDiskKeys.putIfAbsent(gallery.gid, () => <String>{}).add(diskKey);

    if (!forceRefresh) {
      final cached = _detailCache[memKey];
      if (cached != null && DateTime.now().difference(cached.at) <= ttl) {
        return cached.detail;
      }
      final running = _detailInFlight[memKey];
      if (running != null) return running;
      final disk = await AudioHttpCache.readText(diskKey, ttl);
      if (disk != null) {
        final parsed = await _parseDetailPageOffThread(disk, gallery, base);
        _detailCache[memKey] = (detail: parsed, at: DateTime.now());
        return parsed;
      }
    }
    var url = gallery.url;
    if (url.contains('/g/${gallery.gid}/${gallery.token}/') == false) {
      url = '$base/g/${gallery.gid}/${gallery.token}/';
    }
    final future = () async {
      final r = await _get(
        '',
        absoluteUrl: url,
        query: {
          if (thumbPage > 0) 'p': '$thumbPage',
          // hc=1：首页详情默认把全部评论带上，用于横向评论区；
          // 后续翻页只补充缩略图，不必重复拉全部评论。
          if (thumbPage == 0) 'hc': '1',
        },
      );
      final detail = await _parseDetailPageOffThread(r.body, gallery, r.base);
      await AudioHttpCache.writeText(diskKey, r.body);
      _detailCache[memKey] = (detail: detail, at: DateTime.now());
      if (_detailCache.length > 80) {
        _detailCache.remove(_detailCache.keys.first);
      }
      return detail;
    }();
    _detailInFlight[memKey] = future;
    try {
      return await future;
    } catch (_) {
      // 强制刷新详情失败时向上抛出 ExHentai 原始原因，由详情页保留旧内容并弹框提示。
      if (!forceRefresh) {
        final stale = await AudioHttpCache.readText(
          diskKey,
          ttl,
          allowStale: true,
        );
        if (stale != null) {
          final parsed = await _parseDetailPageOffThread(stale, gallery, base);
          _detailCache[memKey] = (detail: parsed, at: DateTime.now());
          return parsed;
        }
      }
      rethrow;
    } finally {
      if (identical(_detailInFlight[memKey], future)) {
        _detailInFlight.remove(memKey);
      }
    }
  }

  Future<MangaImageInfo> fetchImagePage(String href) async {
    final snap = await snapshot();
    final cacheKey = 'eh_imgpage|${snap.site}|$href';
    const ttl = Duration(hours: 2);
    final mem = _imagePageCache[cacheKey];
    if (mem != null && DateTime.now().difference(mem.at) <= ttl) {
      return mem.info;
    }
    final running = _imagePageInFlight[cacheKey];
    if (running != null) return running;
    final future = () async {
      final r = await _get('', absoluteUrl: href);
      final info = EhParser.parseImagePage(r.body);
      await AudioHttpCache.writeText(cacheKey, r.body);
      _imagePageCache[cacheKey] = (info: info, at: DateTime.now());
      if (_imagePageCache.length > 200) {
        _imagePageCache.remove(_imagePageCache.keys.first);
      }
      return info;
    }();
    _imagePageInFlight[cacheKey] = future;
    try {
      return await future;
    } catch (_) {
      final stale = await AudioHttpCache.readText(
        cacheKey,
        ttl,
        allowStale: true,
      );
      if (stale != null) {
        final info = EhParser.parseImagePage(stale);
        _imagePageCache[cacheKey] = (info: info, at: DateTime.now());
        return info;
      }
      rethrow;
    } finally {
      if (identical(_imagePageInFlight[cacheKey], future)) {
        _imagePageInFlight.remove(cacheKey);
      }
    }
  }

  Future<void> setFavorite(MangaGallery gallery, {int? categoryIndex}) async {
    var snap = await snapshot();
    if (!snap.isLoggedIn) {
      throw MangaException('请先登录 ExHentai 账户。');
    }
    if (!snap.hasValidIgneousCookie) {
      await refreshExSession();
      snap = await snapshot(force: true);
    }
    final base = _baseFor(snap);
    final removing = categoryIndex == null;
    const maxAttempts = 3;
    String? lastFailure;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      // 收藏是写操作，必须使用全新的连接，不能复用可能已被代理/服务器
      // 静默关闭的 Keep-Alive 连接；失败时自动重试（同一收藏夹重复提交是幂等的）。
      final dio = await _makeDio(snap, fresh: true);
      try {
        final resp = await dio.post<String>(
          '$base/gallerypopups.php',
          queryParameters: {
            'gid': gallery.gid,
            't': gallery.token,
            'act': 'addfav',
          },
          data: removing
              ? {
                  'favcat': 'favdel',
                  'favnote': '',
                  'apply': 'Apply Changes',
                  'update': '1',
                }
              : {
                  'favcat': '$categoryIndex',
                  'favnote': '',
                  'apply': 'Add to Favorites',
                  'update': '1',
                },
          options: Options(
            contentType: Headers.formUrlEncodedContentType,
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
            followRedirects: false,
            sendTimeout: const Duration(seconds: 20),
            receiveTimeout: Duration(
              milliseconds: snap.receiveTimeoutMs.clamp(15000, 45000),
            ),
          ),
        );
        final status = resp.statusCode ?? 0;
        final body = resp.data ?? '';
        if (status >= 300 && status < 400) {
          final location = (resp.headers.value('location') ?? '').trim();
          final host = Uri.tryParse(location)?.host.toLowerCase() ?? '';
          if (host == 'exhentai.org' || host.endsWith('.exhentai.org')) {
            // 原站有时以站内跳转作为成功结果；不继续下载整页，避免误报超时。
          } else if (location.toLowerCase().contains('login') ||
              host == 'e-hentai.org' ||
              host.endsWith('.e-hentai.org')) {
            throw MangaException('修改收藏失败：ExHentai 登录状态已失效，请重新登录。');
          } else {
            throw MangaException('修改收藏失败：原站返回了异常跳转（HTTP $status）。');
          }
        } else if (status >= 400) {
          if (status >= 500 && attempt < maxAttempts) {
            lastFailure = '服务器暂时不可用（HTTP $status）';
            await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
            continue;
          }
          throw MangaException('修改收藏失败：HTTP $status');
        } else {
          final failReason = _favoriteResponseError(body);
          if (failReason != null) {
            throw MangaException('修改收藏失败：$failReason');
          }
        }
        if (!removing && snap.autoAddFavorite) {
          await _appendToCurrentPoolIfNeeded(gallery);
        }
        invalidateDetailCache(gallery.gid);
        return;
      } on DioException catch (e) {
        lastFailure = _describeDioFailure(e);
        if (attempt < maxAttempts) {
          await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
          continue;
        }
      } finally {
        try {
          dio.close(force: true);
        } catch (_) {}
      }
    }
    throw MangaException('修改收藏失败：${lastFailure ?? '请稍后重试。'}');
  }

  String? _favoriteResponseError(String body) {
    final lower = body.toLowerCase();
    if (lower.contains('no gallery specified') ||
        lower.contains('invalid gallery')) {
      return '没有找到这个画廊（链接或令牌可能已失效）';
    }
    if (lower.contains('not logged in') ||
        lower.contains('must be logged in') ||
        lower.contains('you are not logged in')) {
      return 'ExHentai 登录状态已失效，请重新登录';
    }
    if (lower.contains('temporarily banned') ||
        lower.contains('excessive pageloads')) {
      return '当前 IP 被 ExHentai 临时限制访问，请稍后再试';
    }
    if (lower.contains('this gallery does not exist') ||
        lower.contains('gallery not found')) {
      return '画廊不存在或已被删除';
    }
    return null;
  }

  String _describeDioFailure(DioException e) {
    String detail(Object? value) {
      var s = (value ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (s.startsWith('HttpException: ')) {
        s = s.substring('HttpException: '.length);
      }
      if (s.startsWith('SocketException: ')) {
        s = s.substring('SocketException: '.length);
      }
      if (s.length > 140) s = '${s.substring(0, 140)}…';
      return s;
    }

    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '请求超时，请检查网络或代理后重试';
      case DioExceptionType.connectionError:
        final d = detail(e.error);
        return d.isEmpty ? '无法连接 ExHentai，请检查网络或代理' : '无法连接 ExHentai：$d';
      case DioExceptionType.badCertificate:
        return 'HTTPS 证书校验失败';
      case DioExceptionType.cancel:
        return '请求已取消';
      default:
        final d = detail(e.error ?? e.message);
        return d.isEmpty ? '连接异常，请稍后重试' : '连接异常：$d';
    }
  }

  /// 提交半星评分（0.5~5.0 → ExHentai API 的 1~10）。成功后返回原站最新
  /// 平均分、当前用户评分和评分人数。
  Future<({double averageRating, double userRating, int ratingCount})>
  submitRating(
    MangaGallery gallery, {
    required double rating,
    required String apiKey,
    required String token,
  }) async {
    var snap = await snapshot(force: true);
    if (!snap.isLoggedIn) {
      throw MangaException('请先登录 ExHentai 账户后再评分。');
    }
    if (!snap.hasValidIgneousCookie) {
      await refreshExSession();
      snap = await snapshot(force: true);
    }
    final apiUid = int.tryParse(snap.memberId.trim());
    if (apiUid == null || apiUid <= 0) {
      throw MangaException('账户信息里缺少会员编号，请打开“漫画设置 → 账户”刷新登录信息后重试。');
    }
    if (apiKey.trim().isEmpty) {
      throw MangaException('详情页里没有拿到评分密钥，请点右上角刷新详情后重试。');
    }
    final base = _baseFor(snap);
    final apiUrl = 'https://exhentai.org/api.php';
    final dio = await _makeDio(snap);
    try {
      final resp = await dio.post<String>(
        apiUrl,
        data: {
          'apikey': apiKey.trim(),
          'apiuid': apiUid,
          'gid': gallery.gid,
          'method': 'rategallery',
          'rating': (rating * 2).round().clamp(1, 10),
          'token': token.trim().isEmpty ? gallery.token : token.trim(),
        },
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          headers: {
            'Referer': '$base/',
            'Origin': base,
            'Accept': 'application/json, text/plain, */*',
          },
        ),
      );
      final body = (resp.data ?? '').trim();
      if ((resp.statusCode ?? 500) >= 400) {
        throw MangaException('评分失败：HTTP ${resp.statusCode}');
      }
      dynamic decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        throw MangaException('评分失败：原站返回的不是有效 JSON，可能登录已过期或评分密钥失效。');
      }
      if (decoded is! Map) {
        throw MangaException('评分失败：原站返回格式异常。');
      }
      final error = decoded['error'];
      if (error != null && '$error'.trim().isNotEmpty) {
        final message = '$error'.trim();
        if (message.toLowerCase().contains('apikey') ||
            message.toLowerCase().contains('token')) {
          throw MangaException('评分密钥已过期，请刷新详情页后重试（$message）。');
        }
        throw MangaException('评分失败：$message');
      }
      final avgRaw = decoded['rating_avg'];
      final usrRaw = decoded['rating_usr'];
      final cntRaw = decoded['rating_cnt'];
      if (avgRaw == null || usrRaw == null) {
        throw MangaException('评分失败：原站未返回评分结果，请稍后重试。');
      }
      final avg = double.tryParse(avgRaw.toString());
      final usr = double.tryParse(usrRaw.toString());
      final cnt = int.tryParse(cntRaw.toString());
      if (avg == null || usr == null || cnt == null) {
        throw MangaException('评分失败：原站评分结果解析失败。');
      }
      invalidateDetailCache(gallery.gid);
      return (averageRating: avg, userRating: usr, ratingCount: cnt);
    } on DioException catch (e) {
      throw MangaException('评分失败：${e.message ?? e.type.name}');
    }
  }

  Future<void> _appendToCurrentPoolIfNeeded(MangaGallery gallery) async {
    try {
      final snap = await snapshot(force: true);
      if (snap.randomPools.isEmpty) return;
      final idx = snap.currentPoolIndex.clamp(0, snap.randomPools.length - 1);
      final pool = snap.randomPools[idx];
      final exists = pool.galleries.any(
        (u) => u.contains('/g/${gallery.gid}/'),
      );
      if (exists) return;
      final updated = List<MangaRandomPool>.from(snap.randomPools);
      updated[idx] = MangaRandomPool(
        name: pool.name,
        galleries: [...pool.galleries, gallery.url],
      );
      await JhentaiStore.instance.updateRandomPoolConfig(pools: updated);
    } catch (_) {}
  }

  /// 在线随机抽兜底：利用 ExHentai `/random` 的跳转拿到随机作品地址。
  Future<MangaGallery?> fetchRandomOnline() async {
    var snap = await snapshot();
    if (snap.isLoggedIn && !snap.hasValidIgneousCookie) {
      try {
        await refreshExSession();
        snap = await snapshot(force: true);
      } catch (_) {}
    }
    final base = _baseFor(snap);
    final dio = await _makeDio(snap);
    try {
      final resp = await _pagePacer.run(
        () => dio.get<String>(
          '$base/random',
          options: Options(
            followRedirects: false,
            validateStatus: (_) => true,
            responseType: ResponseType.plain,
          ),
        ),
      );
      var location = resp.headers.value('location') ?? '';
      if (location.isEmpty && (resp.data ?? '').isNotEmpty) {
        final html = resp.data!;
        final m = RegExp(
          r'''href=["']([^"']*/g/\d+/[0-9A-Za-z]+/?)["']''',
        ).firstMatch(html);
        location = m?.group(1) ?? '';
      }
      final m = RegExp(r'/g/(\d+)/([0-9A-Za-z]+)').firstMatch(location);
      if (m == null) return null;
      return MangaGallery(
        gid: int.parse(m.group(1)!),
        token: m.group(2)!,
        title: '随机作品 #${m.group(1)}',
        galleryUrl: '$base/g/${m.group(1)}/${m.group(2)}/',
      );
    } catch (_) {
      return null;
    }
  }

  Future<MangaGallery> fetchRandomFromPool(
    MangaRandomPool pool, {
    Random? random,
  }) async {
    final rnd = random ?? Random();
    if (pool.galleries.isEmpty) {
      throw MangaException('当前随机池是空的，请先导入 TXT 或同步收藏夹。');
    }
    final raw = pool.galleries[rnd.nextInt(pool.galleries.length)];
    final m = RegExp(r'/g/(\d+)/([0-9A-Za-z]+)').firstMatch(raw);
    if (m == null) throw MangaException('随机池条目地址无效：$raw');
    final gid = int.parse(m.group(1)!);
    final token = m.group(2)!;
    final snap = await snapshot();
    final base = _baseFor(snap);
    return MangaGallery(
      gid: gid,
      token: token,
      title: '随机作品 #$gid',
      galleryUrl: '$base/g/$gid/$token/',
    );
  }
}

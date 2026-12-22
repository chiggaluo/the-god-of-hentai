import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../kiko/src/services/jasmr_web_bridge.dart';
import 'western_sites.dart';

class WesternWebPage {
  const WesternWebPage({
    required this.status,
    required this.url,
    required this.body,
  });

  final int status;
  final String url;
  final String body;
}

class WesternWebResult {
  const WesternWebResult({
    required this.html,
    required this.url,
    required this.cookie,
  });

  final String html;
  final String url;
  final String cookie;
}

class WesternLoginResult {
  const WesternLoginResult({required this.cookie, required this.userAgent});

  final String cookie;
  final String userAgent;
}

Future<Map<String, dynamic>?> _decodeMap(dynamic raw) async {
  dynamic value = raw;
  for (var i = 0; i < 3 && value is String; i++) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      return null;
    }
  }
  return value is Map ? Map<String, dynamic>.from(value) : null;
}

bool _isChallengeTitle(String title) {
  final t = title.toLowerCase();
  return t.isEmpty ||
      t.contains('just a moment') ||
      t.contains('attention required') ||
      t.contains('checking your browser') ||
      t.contains('one more step') ||
      t.contains('请稍候') ||
      t.contains('ddos-guard');
}

String _stripQuotes(String value) {
  var s = value.trim();
  while (s.length >= 2 &&
      ((s.startsWith('"') && s.endsWith('"')) ||
          (s.startsWith("'") && s.endsWith("'")))) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

class _PageState {
  const _PageState({
    required this.title,
    required this.href,
    required this.ready,
    required this.bodyLen,
    required this.hasLogout,
    required this.hasContent,
  });

  final String title;
  final String href;
  final String ready;
  final int bodyLen;
  final bool hasLogout;
  final bool hasContent;
}

Future<_PageState?> _readPageState(
  InAppWebViewController controller, {
  String contentSelector = '',
}) async {
  try {
    final selectorJson = jsonEncode(contentSelector);
    final raw = await controller
        .evaluateJavascript(
          source:
              'JSON.stringify({'
              'title: document.title,'
              'href: location.href,'
              'ready: document.readyState,'
              'bodyLen: document.body && document.body.innerText ? document.body.innerText.trim().length : 0,'
              'hasLogout: !!document.querySelector("a[href*=\\"/logout\\"], a[href*=\\"logout\\"], .logout, .signout, .userMenu, .user-menu, .userInfo"),'
              'hasContent: !!document.querySelector($selectorJson)'
              '})',
        )
        .timeout(const Duration(seconds: 10));
    final map = await _decodeMap(raw);
    if (map == null) return null;
    return _PageState(
      title: map['title']?.toString() ?? '',
      href: map['href']?.toString() ?? '',
      ready: map['ready']?.toString() ?? '',
      bodyLen: (map['bodyLen'] as num?)?.toInt() ?? 0,
      hasLogout: map['hasLogout'] == true,
      hasContent: map['hasContent'] == true,
    );
  } catch (_) {
    return null;
  }
}

Future<String> _cookiesForOrigin(String origin, WebViewEnvironment? env) async {
  try {
    final cookies = await CookieManager.instance(
      webViewEnvironment: env,
    ).getCookies(url: WebUri(origin));
    return cookies
        .where((c) => c.value.isNotEmpty)
        .map((c) => '${c.name}=${c.value}')
        .join('; ');
  } catch (_) {
    return '';
  }
}

class _SiteBridge {
  _SiteBridge(this.origin, this.entryUrl);

  final String origin;
  final String entryUrl;

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  WebViewEnvironment? _env;
  Future<void>? _starting;
  bool _ready = false;
  int _generation = 0;
  Future<void> _tail = Future<void>.value();

  Future<void> reset() async {
    _generation++;
    _ready = false;
    _controller = null;
    _starting = null;
    final old = _headless;
    _headless = null;
    if (old != null) {
      try {
        await old.dispose();
      } catch (_) {}
    }
  }

  Future<void> _ensureReady() {
    final pending = _starting;
    if (pending != null) return pending;
    if (_ready && _headless != null) return Future<void>.value();
    final gen = _generation;
    final future = _start(gen);
    _starting = future;
    return future.whenComplete(() {
      if (identical(_starting, future)) _starting = null;
    });
  }

  Future<bool> _waitNormal(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final c = _controller;
      if (c != null) {
        final state = await _readPageState(c, contentSelector: 'body');
        if (state != null &&
            !_isChallengeTitle(state.title) &&
            (state.ready.isEmpty || state.ready == 'complete') &&
            state.bodyLen > 70) {
          return true;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  Future<void> _start(int gen) async {
    _env = await JasmrWebBridge.ensureSharedEnvironment();
    if (gen != _generation) return;
    final headless = HeadlessInAppWebView(
      webViewEnvironment: _env,
      initialUrlRequest: URLRequest(url: WebUri(entryUrl)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        sharedCookiesEnabled: true,
        isInspectable: false,
      ),
      onWebViewCreated: (controller) => _controller = controller,
      onLoadStop: (controller, url) => _controller = controller,
    );
    if (gen != _generation) return;
    _headless = headless;
    _controller = null;
    try {
      await headless.run();
      var ok = await _waitNormal(const Duration(seconds: 10));
      if (gen != _generation) return;
      if (!ok) {
        try {
          await _controller?.reload();
        } catch (_) {}
        ok = await _waitNormal(const Duration(seconds: 12));
        if (!ok) throw StateError('WebView did not pass challenge');
      }
      _ready = true;
    } catch (_) {
      _ready = false;
      if (identical(_headless, headless)) {
        _headless = null;
        _controller = null;
      }
      try {
        await headless.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  Future<WesternWebPage> _fetchOnce(String url) async {
    final controller = _controller;
    if (controller == null) throw StateError('Western bridge not ready');
    final result = await controller
        .callAsyncJavaScript(
          functionBody: r'''
            try {
              const resp = await fetch(url, { credentials: 'include', cache: 'no-store' });
              const text = await resp.text();
              return JSON.stringify({ status: resp.status, url: resp.url || url, text: text });
            } catch (e) {
              return JSON.stringify({ error: String(e) });
            }
          ''',
          arguments: {'url': url},
        )
        .timeout(const Duration(seconds: 26));
    final map = await _decodeMap(result?.value);
    if (result?.error != null || map == null || map['error'] != null) {
      throw StateError('Western bridge fetch failed');
    }
    final status = (map['status'] as num?)?.toInt() ?? 0;
    final finalUrl = (map['url'] ?? url).toString();
    final body = (map['text'] ?? '').toString();
    final challenged =
        status == 403 ||
        status == 503 ||
        body.contains('Just a moment') ||
        body.contains('cf-challenge-running') ||
        body.contains('cf-browser-verification') ||
        body.contains('Attention Required');
    if (challenged) throw StateError('Western challenge');
    return WesternWebPage(status: status, url: finalUrl, body: body);
  }

  Future<T> serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<WesternWebPage> fetch(String url) async {
    await _ensureReady();
    return serialized(() => _fetchOnce(url));
  }
}

/// 按站点 origin 复用的隐藏 WebView 抓取池。
///
/// 聚合站和部分欧美站点对 Dart HTTP/1.1 直接返回 Cloudflare 403；
/// 这里在对应站点的 WebView 页内执行 `fetch()`，共享浏览器指纹与 Cookie。
class WesternBridgePool {
  WesternBridgePool._();

  static final WesternBridgePool instance = WesternBridgePool._();

  final Map<String, _SiteBridge> _bridges = {};

  _SiteBridge _bridgeFor(String origin, String entryUrl) {
    return _bridges.putIfAbsent(
      origin,
      () => _SiteBridge(origin, entryUrl),
    );
  }

  Future<WesternWebPage> fetch(
    String url, {
    String? entryUrl,
  }) async {
    final origin = WesternSites.originOf(url);
    if (origin.isEmpty) throw StateError('bad url');
    final entry = (entryUrl == null || entryUrl.trim().isEmpty)
        ? '$origin/'
        : entryUrl.trim();
    final bridge = _bridgeFor(origin, entry);
    return bridge.fetch(url);
  }

  Future<WesternWebPage?> tryFetch(String url, {String? entryUrl}) async {
    try {
      return await fetch(url, entryUrl: entryUrl);
    } catch (_) {
      final origin = WesternSites.originOf(url);
      final bridge = _bridges[origin];
      if (bridge != null) await bridge.reset();
      return null;
    }
  }

  Future<void> resetOrigin(String url) async {
    final origin = WesternSites.originOf(url);
    final bridge = _bridges[origin];
    if (bridge != null) await bridge.reset();
  }

  Future<void> resetAll() async {
    for (final bridge in _bridges.values) {
      await bridge.reset();
    }
  }
}

/// 通用站点验证页：完成 Cloudflare/年龄验证后自动提取当前页 HTML。
class WesternVerifyScreen extends StatefulWidget {
  const WesternVerifyScreen({
    super.key,
    required this.initialUrl,
    this.title = '站点验证',
    this.contentSelector =
        'main, article, .video-item, .thumb-block, #content, video, li[data-video-vkey], .videoBox',
  });

  final String initialUrl;
  final String title;
  final String contentSelector;

  @override
  State<WesternVerifyScreen> createState() => _WesternVerifyScreenState();
}

class _WesternVerifyScreenState extends State<WesternVerifyScreen> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _env;
  Timer? _timer;
  bool _checking = false;
  bool _finished = false;
  int _normalTicks = 0;
  String? _hint;

  @override
  void initState() {
    super.initState();
    JasmrWebBridge.ensureSharedEnvironment().then((env) {
      if (mounted) setState(() => _env = env);
    });
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final c = _controller;
      if (c != null && !_finished) _poll(c);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll(InAppWebViewController controller) async {
    if (_checking || _finished || !mounted) return;
    _checking = true;
    try {
      final state = await _readPageState(
        controller,
        contentSelector: widget.contentSelector,
      );
      if (state == null || _finished) return;
      final normal =
          !_isChallengeTitle(state.title) &&
          (state.ready.isEmpty || state.ready == 'complete') &&
          state.bodyLen > 120 &&
          state.hasContent;
      if (!normal) {
        _normalTicks = 0;
        if (mounted) {
          setState(() {
            _hint = '如出现人机验证或年龄/登录提示，请在上方网页完成；内容出现后会自动提取。';
          });
        }
        return;
      }
      _normalTicks++;
      if (_normalTicks < 2) return;
      await _extract(controller);
    } finally {
      _checking = false;
    }
  }

  Future<void> _extract([InAppWebViewController? controller]) async {
    if (_finished) return;
    final c = controller ?? _controller;
    if (c == null) return;
    _finished = true;
    _timer?.cancel();
    String html = '';
    String href = widget.initialUrl;
    try {
      final state = await _readPageState(c, contentSelector: 'body');
      href = state?.href ?? widget.initialUrl;
      final raw = await c.evaluateJavascript(
        source: 'document.documentElement.outerHTML',
      );
      if (raw is String) html = _stripQuotes(raw);
    } catch (_) {}
    if (html.trim().length < 150) {
      _finished = false;
      _normalTicks = 0;
      if (mounted) {
        setState(() => _hint = '页面尚未完全加载，请稍等或完成验证后再点「提取当前页」。');
      }
      return;
    }
    final origin = WesternSites.originOf(href);
    final cookie = origin.isEmpty ? '' : await _cookiesForOrigin(origin, _env);
    if (!mounted) return;
    Navigator.of(context).pop(
      WesternWebResult(html: html, url: href, cookie: cookie),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            onPressed: () => _extract(),
            child: const Text('提取当前页'),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              _hint ?? '正在打开页面，请稍候…',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: Platform.isWindows && _env == null
                ? const Center(child: CircularProgressIndicator())
                : InAppWebView(
                    webViewEnvironment: _env,
                    initialUrlRequest: URLRequest(
                      url: WebUri(widget.initialUrl),
                    ),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      thirdPartyCookiesEnabled: true,
                      sharedCookiesEnabled: true,
                      isInspectable: false,
                    ),
                    onWebViewCreated: (controller) => _controller = controller,
                    onLoadStop: (controller, url) async {
                      _controller = controller;
                      await _poll(controller);
                    },
                    onReceivedError: (controller, request, error) {
                      if ((request.isForMainFrame ?? true) &&
                          mounted &&
                          !_finished) {
                        setState(() {
                          _hint = '网页加载失败，请检查网络后点「提取当前页」或重新进入重试。';
                        });
                      }
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Pornhub 内置登录页：完成登录后抓取 Cookie 和 UA 保存到本地。
class PornhubLoginWebScreen extends StatefulWidget {
  const PornhubLoginWebScreen({super.key});

  @override
  State<PornhubLoginWebScreen> createState() => _PornhubLoginWebScreenState();
}

class _PornhubLoginWebScreenState extends State<PornhubLoginWebScreen> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _env;
  Timer? _timer;
  bool _checking = false;
  bool _finished = false;
  int _loginTicks = 0;
  String? _hint;

  @override
  void initState() {
    super.initState();
    JasmrWebBridge.ensureSharedEnvironment().then((env) {
      if (mounted) setState(() => _env = env);
    });
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final c = _controller;
      if (c != null && !_finished) _poll(c);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<String> _cookieHeader() async {
    final origin = WesternSites.phBase;
    return _cookiesForOrigin(origin, _env);
  }

  Future<void> _poll(InAppWebViewController controller) async {
    if (_checking || _finished || !mounted) return;
    _checking = true;
    try {
      final state = await _readPageState(controller, contentSelector: 'body');
      if (state == null || _finished) return;
      if (_isChallengeTitle(state.title)) {
        _loginTicks = 0;
        if (mounted) setState(() => _hint = '如出现 Cloudflare 验证，请先在上方网页完成。');
        return;
      }
      final leftLogin = !state.href.contains('/login');
      if (leftLogin && state.hasLogout && state.bodyLen > 120) {
        _loginTicks++;
        if (_loginTicks >= 2) await _finish(auto: true);
      } else {
        _loginTicks = 0;
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> _finish({bool auto = false}) async {
    if (_finished) return;
    _finished = true;
    _timer?.cancel();
    final cookie = await _cookieHeader();
    if (cookie.trim().isEmpty) {
      _finished = false;
      _loginTicks = 0;
      if (mounted) {
        setState(() => _hint = '还没有抓到登录 Cookie，请确认已登录成功后再点「完成登录」。');
      }
      return;
    }
    String ua = '';
    try {
      final raw = await _controller?.evaluateJavascript(
        source: 'navigator.userAgent',
      );
      if (raw is String) ua = _stripQuotes(raw);
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pop(
      WesternLoginResult(cookie: cookie, userAgent: ua),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录 Pornhub'),
        actions: [
          TextButton(
            onPressed: () => _finish(),
            child: const Text('完成登录'),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              _hint ??
                  '请在上方网页登录 Pornhub；如出现年龄验证也请一并完成。登录成功会自动保存 Cookie，也可点右上角「完成登录」。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: Platform.isWindows && _env == null
                ? const Center(child: CircularProgressIndicator())
                : InAppWebView(
                    webViewEnvironment: _env,
                    initialUrlRequest: URLRequest(
                      url: WebUri(WesternSites.phLoginUrl),
                    ),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      thirdPartyCookiesEnabled: true,
                      sharedCookiesEnabled: true,
                      isInspectable: false,
                    ),
                    onWebViewCreated: (controller) => _controller = controller,
                    onLoadStop: (controller, url) async {
                      _controller = controller;
                      await _poll(controller);
                    },
                    onReceivedError: (controller, request, error) {
                      if ((request.isForMainFrame ?? true) &&
                          mounted &&
                          !_finished) {
                        setState(() {
                          _hint = '网页加载失败，请检查网络后重试或重新打开登录页。';
                        });
                      }
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
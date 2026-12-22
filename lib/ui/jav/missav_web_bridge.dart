import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../kiko/src/services/jasmr_web_bridge.dart';
import 'jav_cloudflare.dart';

class MissAvWebPage {
  const MissAvWebPage({
    required this.status,
    required this.url,
    required this.body,
  });

  final int status;
  final String url;
  final String body;
}

class MissAvWebResult {
  const MissAvWebResult({
    required this.html,
    required this.url,
    required this.cookie,
    this.userAgent = '',
  });

  final String html;
  final String url;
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

bool _challengeTitle(String title) {
  final t = title.toLowerCase();
  return t.isEmpty ||
      t.contains('just a moment') ||
      t.contains('attention required') ||
      t.contains('checking your browser') ||
      t.contains('one more step') ||
      t.contains('请稍候');
}

String _stripQuotes(String v) {
  var s = v.trim();
  while (s.length >= 2 &&
      ((s.startsWith('"') && s.endsWith('"')) ||
          (s.startsWith("'") && s.endsWith("'")))) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

class _MissAvPageState {
  const _MissAvPageState({
    required this.title,
    required this.href,
    required this.ready,
    required this.bodyLen,
    required this.hasContent,
  });

  final String title;
  final String href;
  final String ready;
  final int bodyLen;
  final bool hasContent;
}

Future<_MissAvPageState?> _readMissAvState(
  InAppWebViewController controller,
) async {
  try {
    final raw = await controller
        .evaluateJavascript(
          source:
              'JSON.stringify({title: document.title, href: location.href, ready: document.readyState, bodyLen: document.body && document.body.innerText ? document.body.innerText.trim().length : 0, hasContent: !!document.querySelector(".thumbnail, video.player, a[href*=\\"/cn/\\"], main, nav")})',
        )
        .timeout(const Duration(seconds: 10));
    final map = await _decodeMap(raw);
    if (map == null) return null;
    return _MissAvPageState(
      title: map['title']?.toString() ?? '',
      href: map['href']?.toString() ?? '',
      ready: map['ready']?.toString() ?? '',
      bodyLen: (map['bodyLen'] as num?)?.toInt() ?? 0,
      hasContent: map['hasContent'] == true,
    );
  } catch (_) {
    return null;
  }
}

bool _isNormalMissAv(_MissAvPageState? state) {
  if (state == null) return false;
  return state.href.contains('missav') &&
      !_challengeTitle(state.title) &&
      (state.ready.isEmpty || state.ready == 'complete') &&
      state.bodyLen > 140 &&
      state.hasContent;
}

Future<String> _missAvCookie(WebViewEnvironment? env) async {
  try {
    final cookies = await CookieManager.instance(
      webViewEnvironment: env,
    ).getCookies(url: WebUri('https://missav123.com'));
    return cookies
        .where((c) => c.value.isNotEmpty)
        .map((c) => '${c.name}=${c.value}')
        .join('; ');
  } catch (_) {
    return '';
  }
}

/// MissAV 的隐藏 WebView 抓取桥。
///
/// Dart `HttpClient` 是 HTTP/1.1，MissAV 的搜索/详情接口会被 Cloudflare
/// 直接拦截（curl HTTP/2 可以通过）。这里用与 Japanese ASMR 相同的方式，
/// 把请求放进站内 WebView 执行 `fetch()`，自然带浏览器指纹、Cookie 和 HTTP/2。
class MissAvBridge {
  MissAvBridge._();

  static final MissAvBridge instance = MissAvBridge._();

  static const _entryUrl = 'https://missav123.com/dm247/cn/new';

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  WebViewEnvironment? _env;
  Future<void>? _starting;
  bool _ready = false;
  int _generation = 0;
  String _lastSavedCookie = '';
  String _cachedUa = '';
  final Map<String, _MissAvCacheEntry> _cache = {};

  Future<void> reset() async {
    _generation++;
    _ready = false;
    _controller = null;
    _starting = null;
    _cache.clear();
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
      if (c != null && _isNormalMissAv(await _readMissAvState(c))) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return false;
  }

  Future<void> _start(int gen) async {
    _env = await JasmrWebBridge.ensureSharedEnvironment();
    if (gen != _generation) return;
    final saved = await JavCloudflareSession.read(JavCloudflareSession.siteMissav);
    if (gen != _generation) return;
    if (saved.cookie.isNotEmpty) {
      await JavCloudflareSession.applyCookieHeader(
        env: _env,
        origin: JavCloudflareSession.missavOrigin,
        cookie: saved.cookie,
      );
    }
    if (gen != _generation) return;
    final headless = HeadlessInAppWebView(
      webViewEnvironment: _env,
      initialUrlRequest: URLRequest(url: WebUri(_entryUrl)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        sharedCookiesEnabled: true,
        userAgent: saved.userAgent.isEmpty ? null : saved.userAgent,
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
      var ok = await _waitNormal(const Duration(seconds: 8));
      if (gen != _generation) return;
      if (!ok) {
        try {
          await _controller?.reload();
        } catch (_) {}
        ok = await _waitNormal(const Duration(seconds: 8));
        if (!ok) throw StateError('MissAV WebView did not pass challenge');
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

  Future<MissAvWebPage> _fetchOnce(String url) async {
    final controller = _controller;
    if (controller == null) {
      throw StateError('MissAV bridge not ready');
    }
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
        .timeout(const Duration(seconds: 24));
    final map = await _decodeMap(result?.value);
    if (result?.error != null || map == null || map['error'] != null) {
      throw StateError('MissAV bridge fetch failed');
    }
    final status = (map['status'] as num?)?.toInt() ?? 0;
    final finalUrl = (map['url'] ?? url).toString();
    final body = (map['text'] ?? '').toString();
    final challenged = status == 403 ||
        status == 503 ||
        body.contains('Just a moment') ||
        body.contains('cf-challenge-running') ||
        body.contains('cf-browser-verification');
    if (challenged) {
      throw StateError('MissAV challenge');
    }
    return MissAvWebPage(status: status, url: finalUrl, body: body);
  }

  Future<MissAvWebPage> fetch(String url) async {
    final cached = _cache[url];
    if (cached != null &&
        DateTime.now().difference(cached.at) < const Duration(seconds: 15)) {
      return cached.page;
    }
    await _ensureReady();
    final page = await _fetchOnce(url);
    _cache[url] = _MissAvCacheEntry(page, DateTime.now());
    await _persistCurrentSession();
    return page;
  }

  Future<void> _persistCurrentSession() async {
    try {
      final cookie = await _missAvCookie(_env);
      if (cookie.isEmpty) return;
      // Cookie 没变就不重复写偏好与读取 UA，减少每次抓取的额外桥接开销。
      if (cookie == _lastSavedCookie && _cachedUa.isNotEmpty) return;
      var ua = _cachedUa;
      if (ua.isEmpty) {
        try {
          final raw = await _controller?.evaluateJavascript(
            source: 'navigator.userAgent',
          );
          if (raw is String) ua = _stripQuotes(raw);
          if (ua.isNotEmpty) _cachedUa = ua;
        } catch (_) {}
      }
      _lastSavedCookie = cookie;
      await JavCloudflareSession.save(
        JavCloudflareSession.siteMissav,
        cookie: cookie,
        userAgent: ua,
      );
    } catch (_) {}
  }

  /// 抓取失败（通常是需要人工通过一次 Cloudflare 或 WebView 启动失败）时返回 null。
  Future<MissAvWebPage?> tryFetch(String url) async {
    try {
      return await fetch(url);
    } catch (_) {
      await reset();
      return null;
    }
  }
}

class _MissAvCacheEntry {
  const _MissAvCacheEntry(this.page, this.at);

  final MissAvWebPage page;
  final DateTime at;
}

/// MissAV 可见验证页：用于首次通过 Cloudflare 或隐藏 WebView 启动失败时，
/// 用户手动进入页面完成验证后，直接提取当前页 HTML 返回。
class MissAvVerifyScreen extends StatefulWidget {
  const MissAvVerifyScreen({
    super.key,
    this.initialUrl = 'https://missav123.com/dm247/cn/new',
  });

  final String initialUrl;

  @override
  State<MissAvVerifyScreen> createState() => _MissAvVerifyScreenState();
}

class _MissAvVerifyScreenState extends State<MissAvVerifyScreen> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _env;
  Timer? _timer;
  bool _checking = false;
  bool _finished = false;
  bool _prepared = false;
  String _savedUserAgent = '';
  int _normalTicks = 0;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _prepare();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final c = _controller;
      if (c != null && !_finished) _poll(c);
    });
  }

  Future<void> _prepare() async {
    WebViewEnvironment? env;
    try {
      env = await JasmrWebBridge.ensureSharedEnvironment();
      final saved =
          await JavCloudflareSession.read(JavCloudflareSession.siteMissav);
      if (saved.cookie.isNotEmpty) {
        await JavCloudflareSession.applyCookieHeader(
          env: env,
          origin: JavCloudflareSession.missavOrigin,
          cookie: saved.cookie,
        );
      }
      _savedUserAgent = saved.userAgent;
    } catch (_) {}
    if (mounted) {
      setState(() {
        _env = env;
        _prepared = true;
      });
    }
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
      final state = await _readMissAvState(controller);
      if (state == null || _finished) return;
      if (!_isNormalMissAv(state)) {
        _normalTicks = 0;
        if (mounted) {
          setState(() {
            _hint = '如出现 Cloudflare 人机验证，请在上方网页完成；通过后会自动提取当前页。';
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
      final state = await _readMissAvState(c);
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
    final cookie = await _missAvCookie(_env);
    var ua = _savedUserAgent;
    try {
      final rawUa = await c.evaluateJavascript(source: 'navigator.userAgent');
      if (rawUa is String && rawUa.trim().isNotEmpty) {
        ua = _stripQuotes(rawUa);
      }
    } catch (_) {}
    await JavCloudflareSession.save(
      JavCloudflareSession.siteMissav,
      cookie: cookie,
      userAgent: ua,
    );
    if (!mounted) return;
    Navigator.of(context).pop(
      MissAvWebResult(
        html: html,
        url: href,
        cookie: cookie,
        userAgent: ua,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MissAV 验证'),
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
              _hint ?? '正在打开 MissAV，请稍候…',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: !_prepared
                ? const Center(child: CircularProgressIndicator())
                : InAppWebView(
                    webViewEnvironment: _env,
                    initialUrlRequest: URLRequest(url: WebUri(widget.initialUrl)),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      thirdPartyCookiesEnabled: true,
                      sharedCookiesEnabled: true,
                      userAgent:
                          _savedUserAgent.isEmpty ? null : _savedUserAgent,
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
                          _hint = '网页加载失败，请检查网络后重试或重新进入验证页。';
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
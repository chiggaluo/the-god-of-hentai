import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, FileMode, Platform;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'jasmr_session.dart';
import 'jasmr_web_adblock.dart';

/// 通过应用内 WebView 抓取 Japanese ASMR 页面。
///
/// 站点被 Cloudflare 保护：用普通 HTTP 客户端（即使带上 cf_clearance）
/// 也经常因为 TLS/浏览器指纹不一致继续 403。这里用一个不可见的 WebView
/// 驻留站内，抓取时在已通过验证的页面上下文里用 `fetch()` 取 HTML ——
/// 请求由真正的浏览器内核发出，Cookie、UA、指纹都和用户手动验证时一致。
class JasmrFetchedPage {
  final int status;
  final String url;
  final String body;

  const JasmrFetchedPage({
    required this.status,
    required this.url,
    required this.body,
  });
}

class JasmrWebBridge {
  JasmrWebBridge._();

  static final JasmrWebBridge instance = JasmrWebBridge._();

  static const String _entryUrl = 'https://japaneseasmr.com/';

  /// 轻量诊断日志（写入系统临时目录，方便定位 Cloudflare 验证后的抓取问题）。
  static void diag(String message) {
    try {
      final f = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}kikoflu_jasmr_diag.log',
      );
      if (f.existsSync() && f.lengthSync() > 256 * 1024) {
        f.writeAsStringSync('', mode: FileMode.write);
      }
      f.writeAsStringSync(
        '${DateTime.now().toIso8601String()} $message\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  Future<void>? _starting;
  bool _ready = false;
  bool _needsReload = false;
  int _generation = 0;
  Future<void> _tail = Future<void>.value();

  bool get isReady => _ready && _headless != null && !_needsReload;

  /// 检测到 Cloudflare 挑战时只标记需要重载首页，不销毁 WebView 上下文，
  /// 保留同一份 Cookie 罐和渲染进程，验证通过后可立刻恢复。
  void markChallenge() {
    _needsReload = true;
    diag('bridge marked challenge (keep context)');
  }

  /// 用户在设置页完成验证并保存 Cookie 后调用：复用现有隐藏 WebView，
  /// 仅重新加载首页让新 Cookie 生效；没有现成 WebView 时什么都不做。
  void refreshAfterVerify() {
    if (_headless == null) return;
    _needsReload = true;
    if (_starting != null) return;
    final future = _recoverSession();
    _starting = future;
    unawaited(
      future.catchError((_) {}).whenComplete(() {
        if (identical(_starting, future)) _starting = null;
      }),
    );
  }

  static WebViewEnvironment? _sharedEnvironment;

  /// Windows 端让验证页和后台抓取共用一个 WebView2 环境（同一份 Cookie 罐）。
  /// iOS/Android 不需要显式环境，返回 null 即可。
  static WebViewEnvironment? get sharedEnvironment => _sharedEnvironment;

  static Future<WebViewEnvironment?> ensureSharedEnvironment() async {
    if (!Platform.isWindows) return null;
    if (_sharedEnvironment != null) return _sharedEnvironment;
    try {
      _sharedEnvironment = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(),
      );
    } catch (_) {
      _sharedEnvironment = null;
    }
    return _sharedEnvironment;
  }

  static bool _isChallengeTitle(String title) {
    final t = title.toLowerCase();
    return t.contains('just a moment') ||
        t.contains('attention required') ||
        t.contains('checking your browser') ||
        t.contains('one more step') ||
        t.contains('请稍候');
  }

  static bool _isChallengeHtml(String body) {
    // 注意：正常页面也会引用 Cloudflare 的 challenge-platform 脚本，
    // 不能用它判断挑战页，必须看挑战页特有的标题/标记。
    final lower = body.toLowerCase();
    return lower.contains('<title>just a moment') ||
        lower.contains('<title>attention required! | cloudflare') ||
        body.contains('cf-browser-verification') ||
        body.contains('cf-challenge-running') ||
        lower.contains('checking if the site connection is secure');
  }

  Future<Map<String, dynamic>?> _readPageState(
    InAppWebViewController controller,
  ) async {
    try {
      final raw = await controller
          .evaluateJavascript(
            source:
                'JSON.stringify({title: document.title, href: location.href, ready: document.readyState, bodyLen: document.body && document.body.innerText ? document.body.innerText.trim().length : 0, hasContent: !!document.querySelector("article, .post, .entry-title, .site-content, .post-item, h1.page-title, main")})',
          )
          .timeout(const Duration(seconds: 10));
      dynamic data = raw;
      if (data is String) {
        data = jsonDecode(data);
      }
      if (data is String) {
        data = jsonDecode(data);
      }
      if (data is Map) return Map<String, dynamic>.from(data);
    } catch (_) {}
    return null;
  }

  static bool _isNormalSiteState(Map<String, dynamic>? state) {
    if (state == null) return false;
    final href = (state['href'] ?? '').toString();
    final title = (state['title'] ?? '').toString();
    final ready = (state['ready'] ?? '').toString();
    final bodyLen = (state['bodyLen'] as num?)?.toInt() ?? 0;
    final hasContent = state['hasContent'] == true;
    return href.contains('japaneseasmr.com') &&
        !_isChallengeTitle(title) &&
        (ready.isEmpty || ready == 'complete') &&
        // 挑战页加载过程中标题可能暂时为空/是站点标题，不能只看标题；
        // 必须确认页面真的渲染出了站点正文和文章结构。
        bodyLen > 150 &&
        hasContent;
  }

  /// 轮询隐藏 WebView，直到页面真正进入站点正常页面（不是 CF 挑战页）。
  Future<bool> _waitUntilNormalPage({required Duration timeout}) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final controller = _controller;
      if (controller != null) {
        final state = await _readPageState(controller);
        if (_isNormalSiteState(state)) return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  /// 重置后台抓取会话（验证页重新通过、手动保存/清除 Cookie 后调用），
  /// 丢弃可能卡在旧挑战页上的隐藏 WebView，下次抓取会用新会话重新建立。
  Future<void> reset() async {
    _generation++;
    diag('bridge reset -> generation=$_generation');
    _ready = false;
    _needsReload = false;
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

  Future<void> _ensureStarted() {
    final pending = _starting;
    if (pending != null) return pending;
    if (_ready && _headless != null && !_needsReload) {
      return Future<void>.value();
    }
    if (_headless != null && _ready) {
      final future = _recoverSession();
      _starting = future;
      return future.whenComplete(() {
        if (identical(_starting, future)) _starting = null;
      });
    }
    final gen = _generation;
    final future = _start(gen);
    _starting = future;
    return future.whenComplete(() {
      if (identical(_starting, future)) _starting = null;
    });
  }

  /// 复用已存在的隐藏 WebView 重新加载首页，等待新会话生效。
  Future<void> _recoverSession() async {
    final ok = await _reloadHome();
    if (!ok) {
      _needsReload = true;
      throw StateError('Japanese ASMR WebView did not recover to normal page');
    }
    _needsReload = false;
    _ready = true;
    await _syncCookiesToSession();
    diag('bridge recovered with existing context');
  }

  Future<void> _syncCookiesToSession() async {
    try {
      final cookies = await CookieManager.instance(
        webViewEnvironment: _sharedEnvironment,
      ).getCookies(url: WebUri(_entryUrl));
      final header = cookies
          .where((c) => c.value.isNotEmpty)
          .map((c) => '${c.name}=${c.value}')
          .join('; ');
      if (header.isEmpty) return;
      String? ua;
      try {
        final result = await _controller?.evaluateJavascript(
          source: 'navigator.userAgent',
        );
        if (result is String && result.trim().isNotEmpty) {
          var value = result.trim();
          while (value.length >= 2 &&
              ((value.startsWith('"') && value.endsWith('"')) ||
                  (value.startsWith("'") && value.endsWith("'")))) {
            value = value.substring(1, value.length - 1).trim();
          }
          ua = value;
        }
      } catch (_) {}
      await JasmrSession.save(
        cookie: header,
        userAgent: (ua ?? JasmrSession.userAgent ?? '').trim().isEmpty
            ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                  'AppleWebKit/537.36 (KHTML, like Gecko) '
                  'Chrome/128.0.0.0 Safari/537.36'
            : (ua ?? JasmrSession.userAgent!),
      );
      diag('bridge synced cookies len=${header.length}');
    } catch (e) {
      diag('bridge sync cookies failed: $e');
    }
  }

  Future<void> _start(int gen) async {
    diag('bridge _start gen=$gen');
    final sharedEnv = await ensureSharedEnvironment();
    if (gen != _generation) {
      throw StateError('Japanese ASMR bridge was reset');
    }
    final settings = InAppWebViewSettings(
      javaScriptEnabled: true,
      domStorageEnabled: true,
      thirdPartyCookiesEnabled: true,
      sharedCookiesEnabled: true,
      isInspectable: false,
    );
    JasmrWebAdBlock.applySettings(settings);
    final headless = HeadlessInAppWebView(
      webViewEnvironment: sharedEnv,
      initialUrlRequest: URLRequest(url: WebUri(_entryUrl)),
      initialSettings: settings,
      initialUserScripts: JasmrWebAdBlock.userScripts,
      onCreateWindow: JasmrWebAdBlock.handleCreateWindow,
      shouldOverrideUrlLoading: JasmrWebAdBlock.shouldOverrideUrlLoading,
      onWebViewCreated: (controller) {
        _controller = controller;
      },
      onLoadStop: (controller, url) {
        _controller = controller;
        unawaited(JasmrWebAdBlock.inject(controller));
      },
    );
    if (gen != _generation) {
      throw StateError('Japanese ASMR bridge was reset');
    }
    _headless = headless;
    _controller = null;
    try {
      await headless.run();
      if (gen != _generation) {
        throw StateError('Japanese ASMR bridge was reset');
      }
      var ok = await _waitUntilNormalPage(timeout: const Duration(seconds: 10));
      if (gen != _generation) {
        throw StateError('Japanese ASMR bridge was reset');
      }
      if (!ok) {
        // 验证页刚放行时 cf_clearance 可能稍晚才写入 Cookie 罐；重新加载一次
        // 让隐藏 WebView 用新 Cookie 重走请求，而不是直接失败回退到 Dio。
        try {
          await _controller?.reload();
        } catch (_) {}
        ok = await _waitUntilNormalPage(timeout: const Duration(seconds: 18));
      }
      if (gen != _generation) {
        throw StateError('Japanese ASMR bridge was reset');
      }
      if (!ok) {
        throw StateError('Japanese ASMR WebView did not reach a normal page');
      }
      // 给 Cloudflare 一点时间把会话 Cookie 落稳，避免紧接着的 fetch 抢跑。
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (gen != _generation) {
        throw StateError('Japanese ASMR bridge was reset');
      }
      _needsReload = false;
      _ready = true;
      await _syncCookiesToSession();
      diag('bridge _start gen=$gen ready');
    } catch (e) {
      diag('bridge _start gen=$gen failed: $e');
      _ready = false;
      if (identical(_headless, headless)) {
        _controller = null;
        _headless = null;
      }
      try {
        await headless.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  Future<JasmrFetchedPage> _fetchOnce(String url) async {
    final controller = _controller;
    if (controller == null) {
      throw StateError('Japanese ASMR WebView bridge is not ready');
    }

    final result = await controller
        .callAsyncJavaScript(
          functionBody: r'''
            try {
              const resp = await fetch(url, {
                credentials: 'include',
                cache: 'no-store'
              });
              const text = await resp.text();
              return JSON.stringify({ status: resp.status, url: resp.url || url, text: text });
            } catch (e) {
              return JSON.stringify({ error: String(e) });
            }
          ''',
          arguments: {'url': url},
        )
        .timeout(const Duration(seconds: 20));

    if (result?.error != null) {
      throw StateError('JS error: ${result!.error}');
    }

    dynamic value = result?.value;
    // 某些平台会把返回值再 JSON 编码一层。
    if (value is String) {
      try {
        value = jsonDecode(value);
      } catch (_) {}
    }

    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      if (map['error'] != null) {
        throw StateError('fetch failed: ${map['error']}');
      }
      return JasmrFetchedPage(
        status: (map['status'] as num?)?.toInt() ?? 0,
        url: (map['url'] ?? url).toString(),
        body: (map['text'] ?? '').toString(),
      );
    }

    throw StateError(
      'Unexpected WebView fetch result type: ${value.runtimeType}',
    );
  }

  static bool _isChallenged(JasmrFetchedPage page) {
    return page.status == 403 ||
        page.status == 503 ||
        _isChallengeHtml(page.body);
  }

  /// 串行执行抓取，避免多个并发请求互相干扰。
  Future<T> _serialized<T>(Future<T> Function() action) {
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

  /// 让隐藏 WebView 重新加载站点首页，等 Cloudflare 自动放行。
  Future<bool> _reloadHome() async {
    final controller = _controller;
    if (controller == null) return false;
    try {
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(_entryUrl)));
    } catch (_) {}
    return _waitUntilNormalPage(timeout: const Duration(seconds: 12));
  }

  /// 在站内页面上下文执行 fetch，返回响应状态码、最终 URL 和 HTML 文本。
  Future<JasmrFetchedPage> fetch(String url) async {
    // 刚通过验证、页面切换或后台 WebView 销毁重建的瞬间，隐藏 WebView 偶尔
    // 启动失败一次；这里重试一次，避免直接回退到普通 HTTP 被 Cloudflare 拒绝。
    try {
      await _ensureStarted();
    } catch (e) {
      diag('bridge ensureStarted failed, retrying once: $e');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _ensureStarted();
    }
    return _serialized(() async {
      var page = await _fetchOnce(url);
      diag('bridge fetch $url -> ${page.status} len=${page.body.length}');
      if (!_isChallenged(page)) return page;

      // 偶尔被 Cloudflare 挑战：等会话生效后重试一次。
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      page = await _fetchOnce(url);
      if (!_isChallenged(page)) return page;

      // 仍然被挑战：重新加载一次首页让浏览器刷新会话，再试一次。
      final homeOk = await _reloadHome();
      if (homeOk) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        page = await _fetchOnce(url);
      }
      return page;
    });
  }
}

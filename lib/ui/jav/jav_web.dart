import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../kiko/src/services/jasmr_web_bridge.dart';
import 'jav_api.dart';
import 'jav_cloudflare.dart';
import 'jav_models.dart';
import 'jav_store.dart';

class JavWebLoginResult {
  const JavWebLoginResult({
    required this.cookie,
    required this.userAgent,
  });

  final String cookie;
  final String userAgent;
}

class JavLibWebResult {
  const JavLibWebResult({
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

class _WebPageState {
  const _WebPageState({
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

Future<_WebPageState?> _readWebPageState(
  InAppWebViewController controller,
  String contentSelector,
) async {
  try {
    final raw = await controller
        .evaluateJavascript(
          source:
              'JSON.stringify({title: document.title, href: location.href, ready: document.readyState, bodyLen: document.body && document.body.innerText ? document.body.innerText.trim().length : 0, hasContent: !!document.querySelector(${jsonEncode(contentSelector)})})',
        )
        .timeout(const Duration(seconds: 10));
    final map = decodeJsMap(raw);
    if (map == null) return null;
    return _WebPageState(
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

bool _isChallengeTitle(String title) {
  final t = title.toLowerCase();
  return t.contains('just a moment') ||
      t.contains('attention required') ||
      t.contains('checking your browser') ||
      t.contains('one more step') ||
      t.contains('请稍候') ||
      t.isEmpty;
}

String _stripQuotes(String value) {
  var v = value.trim();
  while (v.length >= 2 &&
      ((v.startsWith('"') && v.endsWith('"')) ||
          (v.startsWith("'") && v.endsWith("'")))) {
    v = v.substring(1, v.length - 1).trim();
  }
  return v;
}

Future<String> _captureCookieHeader(
  WebViewEnvironment? env,
  String url,
) async {
  try {
    final urls = <String>[
      url,
      if (url.contains('javdb.com')) ...['https://javdb.com/', 'https://javdb.com/users/lists'],
    ];
    final seen = <String>{};
    final parts = <String>[];
    final manager = CookieManager.instance(webViewEnvironment: env);
    for (final u in urls) {
      List<Cookie> cookies;
      try {
        cookies = await manager.getCookies(url: WebUri(u));
      } catch (_) {
        continue;
      }
      for (final c in cookies) {
        if (c.value.isEmpty) continue;
        if (seen.add(c.name)) parts.add('${c.name}=${c.value}');
      }
    }
    return parts.join('; ');
  } catch (_) {
    return '';
  }
}

class _WebViewFetchResult {
  const _WebViewFetchResult({
    required this.status,
    required this.url,
    required this.html,
  });

  final int status;
  final String url;
  final String html;

  bool get ok => status >= 200 && status < 300 && html.isNotEmpty;

  bool get looksLikeLogin =>
      url.contains('/login') ||
      url.contains('/sign_in') ||
      url.contains('/users/sign_in');
}

Future<_WebViewFetchResult?> _xhrGetHtmlFromWebView(
  InAppWebViewController controller,
  String url,
) async {
  try {
    final absoluteUrl = Uri.parse(JavApiService.javdbBase).resolve(url).toString();
    final raw = await controller
        .evaluateJavascript(
          source: '''
(function () {
  try {
    var xhr = new XMLHttpRequest();
    xhr.open('GET', ${jsonEncode(absoluteUrl)}, false);
    xhr.withCredentials = true;
    xhr.setRequestHeader('Accept', 'text/html,application/xhtml+xml');
    xhr.send(null);
    return JSON.stringify({
      status: xhr.status,
      url: xhr.responseURL || '',
      html: xhr.responseText || ''
    });
  } catch (e) {
    return JSON.stringify({status: 0, url: '', html: '', error: String(e)});
  }
})()
''',
        )
        .timeout(const Duration(seconds: 20));
    final map = decodeJsMap(raw);
    if (map == null) return null;
    return _WebViewFetchResult(
      status: (map['status'] as num?)?.toInt() ?? 0,
      url: (map['url'] ?? '').toString(),
      html: (map['html'] ?? '').toString(),
    );
  } catch (_) {
    return null;
  }
}

/// 登录 / 验证成功后，用 WebView 自身会话把账号下所有子清单以及每个清单
/// 里的全部作品（番号、标题、封面、链接）直接抓取并写入本地数据库。
///
/// JavDB 的登录态绑定 IP，导出 Cookie 给 Dio 很容易在切换节点或刷新会话后
/// 失效；在登录页内同源请求能自动携带 HttpOnly 的 `_jdb_session` 与
/// `cf_clearance`，所以这一轮本地化必须在登录当刻完成。
Future<void> _captureAllListsFromWebView(
  InAppWebViewController controller, {
  void Function(String message)? onProgress,
}) async {
  try {
    onProgress?.call('登录成功，正在读取「我的清单」目录…');
    final index = await _xhrGetHtmlFromWebView(controller, '/users/lists');
    if (index == null || !index.ok || index.looksLikeLogin) return;
    final html = index.html;
    final lists = JavApiService.parseJavDbListsHtml(
      html,
      sourceUrl: '${JavApiService.javdbBase}/users/lists',
    );
    final looksLikeIndex = html.contains('id="lists"') ||
        html.contains("id='lists'") ||
        html.contains('list-name') ||
        lists.isNotEmpty;
    if (!looksLikeIndex) return;
    await JavMetaStore.write(
      JavMetaStore.javdbListsSnapshotKey,
      jsonEncode(lists.map((e) => e.toJson()).toList(growable: false)),
    );

    var totalWorks = 0;
    var okLists = 0;
    var failedLists = 0;
    for (var i = 0; i < lists.length; i++) {
      final list = lists[i];
      final listKey = list.id.isNotEmpty ? list.id : list.url;
      final expected = int.tryParse(list.count.trim()) ?? 0;
      if (expected == 0) {
        await JavMetaStore.writeWorks(
          JavMetaStore.listWorksKey(listKey),
          const [],
        );
        okLists++;
        continue;
      }
      onProgress?.call(
        '正在抓取清单 ${i + 1}/${lists.length}：${list.title}（$expected 部）…',
      );
      final works = <JavWork>[];
      final seen = <String>{};
      final visited = <String>{};
      var url = list.url;
      var page = 0;
      var ok = true;
      while (url.isNotEmpty && !visited.contains(url) && page < 120) {
        visited.add(url);
        final response = await _xhrGetHtmlFromWebView(controller, url);
        if (response == null ||
            !response.ok ||
            response.looksLikeLogin ||
            !response.html.contains('movie-list')) {
          ok = false;
          break;
        }
        final pageResult = JavApiService.parseJavDbList(
          response.html,
          response.url.isEmpty ? url : response.url,
        );
        if (pageResult.works.isEmpty) break;
        for (final work in pageResult.works) {
          if (seen.add(work.id)) works.add(work);
        }
        page++;
        if (expected > 0 && works.length >= expected) break;
        url = pageResult.nextPageUrl;
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      if (ok && works.isNotEmpty) {
        await JavMetaStore.writeWorks(
          JavMetaStore.listWorksKey(listKey),
          works,
        );
        totalWorks += works.length;
        okLists++;
      } else if (!ok) {
        failedLists++;
      }
    }
    if (failedLists == 0) {
      await JavMetaStore.write(
        JavMetaStore.javdbListsSyncedAtKey,
        DateTime.now().toIso8601String(),
      );
    }
    onProgress?.call(
      '清单同步完成：$okLists/${lists.length} 个清单，共 $totalWorks 部作品'
      '${failedLists > 0 ? '，$failedLists 个失败' : ''}',
    );
  } catch (_) {}
}

/// JavDB 应用内登录页（Windows / iOS 共用 WebView）。
///
/// 登录完成后把 Cookie 与 UA 返回给调用方持久化，Dio 后续请求
/// 带上同一份 Cookie 即可访问「我想看的」和「我的清单」。
class JavLoginWebScreen extends StatefulWidget {
  const JavLoginWebScreen({
    super.key,
    this.initialUrl = 'https://javdb.com/login',
  });

  final String initialUrl;

  @override
  State<JavLoginWebScreen> createState() => _JavLoginWebScreenState();
}

class _JavLoginWebScreenState extends State<JavLoginWebScreen> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _env;
  Timer? _timer;
  bool _checking = false;
  bool _finished = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    JasmrWebBridge.ensureSharedEnvironment().then((env) async {
      try {
        await JavCloudflareSession.applySavedToWebView(
          JavCloudflareSession.siteJavdb,
          env: env,
        );
      } catch (_) {}
      if (mounted) setState(() => _env = env);
    });
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final c = _controller;
      if (c != null && !_finished) _pollLoginState(c);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _pollLoginState(InAppWebViewController controller) async {
    if (_checking || _finished || !mounted) return;
    _checking = true;
    try {
      final state = await _readWebPageState(controller, 'body');
      if (state == null || _finished) return;
      final cookie = await _captureCookieHeader(_env, 'https://javdb.com');
      final hasAuthCookie =
          cookie.contains('_session') || cookie.contains('remember');
      final onLoginPage = state.href.contains('/login') ||
          state.href.contains('/sign_in') ||
          state.href.contains('/users/sign_in');
      if (hasAuthCookie && !onLoginPage && state.ready == 'complete') {
        await _finish(controller, cookie);
      } else if (mounted) {
        final nextHint = onLoginPage
            ? '请在上方网页完成 JavDB 登录，登录成功后会自动返回。'
            : hasAuthCookie
                ? '已检测到登录 Cookie，正在等待页面跳转…'
                : '请在上方网页完成 JavDB 登录，或完成后点击右上角「完成登录」。';
        if (_hint != nextHint) setState(() => _hint = nextHint);
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> _finish(
    InAppWebViewController controller, [
    String? preselectedCookie,
  ]) async {
    if (_finished) return;
    _finished = true;
    _timer?.cancel();
    final cookie =
        preselectedCookie ?? await _captureCookieHeader(_env, 'https://javdb.com');
    if (cookie.trim().isEmpty) {
      _finished = false;
      if (mounted) {
        setState(() => _hint = '没有检测到登录 Cookie，请确认已登录后再点「完成登录」。');
      }
      return;
    }
    String ua = '';
    try {
      final raw = await controller.evaluateJavascript(source: 'navigator.userAgent');
      if (raw is String) ua = _stripQuotes(raw);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _hint = '登录成功，正在同步「我的清单」及全部作品，请稍候…');
    await _captureAllListsFromWebView(
      controller,
      onProgress: (message) {
        if (mounted) setState(() => _hint = message);
      },
    );
    if (!mounted) return;
    Navigator.of(context).pop(
      JavWebLoginResult(
        cookie: cookie,
        userAgent: ua.isEmpty ? javBrowserUserAgent : ua,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录 JavDB'),
        actions: [
          TextButton(
            onPressed: () {
              final c = _controller;
              if (c != null) _finish(c);
            },
            child: const Text('完成登录'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_hint != null)
            Container(
              width: double.infinity,
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(_hint!, style: Theme.of(context).textTheme.bodySmall),
            ),
          Expanded(
            child: Platform.isWindows && _env == null
                ? const Center(child: CircularProgressIndicator())
                : InAppWebView(
                    webViewEnvironment: _env,
                    initialUrlRequest: URLRequest(url: WebUri(widget.initialUrl)),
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
                      await _pollLoginState(controller);
                    },
                    onReceivedError: (controller, request, error) {
                      if ((request.isForMainFrame ?? true) &&
                          mounted &&
                          !_finished) {
                        setState(() {
                          _hint = '网页加载失败，请检查网络后重试。';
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

/// JavDB 的 Cloudflare 验证页：通过验证后自动保存 Cookie 与 UA。
class JavDbVerifyResult {
  const JavDbVerifyResult({required this.cookie, required this.userAgent});

  final String cookie;
  final String userAgent;
}

class JavDbVerifyScreen extends StatefulWidget {
  const JavDbVerifyScreen({
    super.key,
    this.initialUrl = 'https://javdb.com/',
  });

  final String initialUrl;

  @override
  State<JavDbVerifyScreen> createState() => _JavDbVerifyScreenState();
}

class _JavDbVerifyScreenState extends State<JavDbVerifyScreen> {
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
      if (c != null && !_finished) _poll(controller: c);
    });
  }

  Future<void> _prepare() async {
    WebViewEnvironment? env;
    try {
      env = await JasmrWebBridge.ensureSharedEnvironment();
      final saved = await JavCloudflareSession.read(
        JavCloudflareSession.siteJavdb,
      );
      if (saved.cookie.isNotEmpty) {
        await JavCloudflareSession.applyCookieHeader(
          env: env,
          origin: JavCloudflareSession.javdbOrigin,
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

  Future<void> _poll({InAppWebViewController? controller}) async {
    if (_checking || _finished || !mounted) return;
    _checking = true;
    try {
      final c = controller ?? _controller;
      if (c == null) return;
      final state = await _readWebPageState(c, 'body');
      if (state == null || _finished) return;
      final normal = (state.href.contains('javdb.com') ||
              state.href.contains('javdb')) &&
          !_isChallengeTitle(state.title) &&
          (state.ready.isEmpty || state.ready == 'complete') &&
          state.bodyLen > 180;
      if (!normal) {
        _normalTicks = 0;
        if (mounted) {
          setState(() {
            _hint = '如出现 Cloudflare 人机验证，请在上方网页完成；验证通过后会自动保存 JavDB 会话。';
          });
        }
        return;
      }
      _normalTicks++;
      if (_normalTicks < 2) return;
      await _extract(c);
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
    final cookie = await _captureCookieHeader(_env, 'https://javdb.com');
    if (cookie.trim().isEmpty) {
      _finished = false;
      _normalTicks = 0;
      if (mounted) {
        setState(() => _hint = '尚未检测到 JavDB Cookie，请等待页面加载完成后再点「完成验证」。');
      }
      return;
    }
    var ua = _savedUserAgent;
    try {
      final rawUa = await c.evaluateJavascript(source: 'navigator.userAgent');
      if (rawUa is String && rawUa.trim().isNotEmpty) {
        ua = _stripQuotes(rawUa);
      }
    } catch (_) {}
    if (ua.trim().isEmpty) ua = javBrowserUserAgent;
    await JavCloudflareSession.save(
      JavCloudflareSession.siteJavdb,
      cookie: cookie,
      userAgent: ua,
    );
    if (mounted) setState(() => _hint = '验证通过，正在同步「我的清单」及全部作品，请稍候…');
    await _captureAllListsFromWebView(
      c,
      onProgress: (message) {
        if (mounted) setState(() => _hint = message);
      },
    );
    if (!mounted) return;
    Navigator.of(context).pop(JavDbVerifyResult(cookie: cookie, userAgent: ua));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('JavDB Cloudflare 验证'),
        actions: [
          TextButton(
            onPressed: () => _extract(),
            child: const Text('完成验证'),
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
              _hint ?? '正在打开 JavDB，如出现 Cloudflare 人机验证请在上方完成，通过后会自动保存会话…',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: !_prepared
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
                      userAgent: _savedUserAgent.isEmpty
                          ? null
                          : _savedUserAgent,
                      isInspectable: false,
                    ),
                    onWebViewCreated: (controller) => _controller = controller,
                    onLoadStop: (controller, url) async {
                      _controller = controller;
                      await _poll(controller: controller);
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

/// JavLib 的 Cloudflare 验证页：通过验证后自动提取当前页面 HTML 返回。
class JavLibVerifyScreen extends StatefulWidget {
  const JavLibVerifyScreen({
    super.key,
    this.initialUrl = 'https://www.javlibrary.com/cn/vl_newrelease.php',
  });

  final String initialUrl;

  @override
  State<JavLibVerifyScreen> createState() => _JavLibVerifyScreenState();
}

class _JavLibVerifyScreenState extends State<JavLibVerifyScreen> {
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
      if (c != null && !_finished) _poll(controller: c);
    });
  }

  Future<void> _prepare() async {
    WebViewEnvironment? env;
    try {
      env = await JasmrWebBridge.ensureSharedEnvironment();
      final saved =
          await JavCloudflareSession.read(JavCloudflareSession.siteJavlib);
      if (saved.cookie.isNotEmpty) {
        await JavCloudflareSession.applyCookieHeader(
          env: env,
          origin: JavCloudflareSession.javlibOrigin,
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

  Future<void> _poll({InAppWebViewController? controller}) async {
    if (_checking || _finished || !mounted) return;
    _checking = true;
    try {
      final c = controller ?? _controller;
      if (c == null) return;
      final state = await _readWebPageState(
        c,
        '.video, #video_title, .videos, #rightcolumn',
      );
      if (state == null || _finished) return;
      final normal = state.href.contains('javlibrary.com') &&
          !_isChallengeTitle(state.title) &&
          (state.ready.isEmpty || state.ready == 'complete') &&
          state.bodyLen > 180 &&
          state.hasContent;
      if (!normal) {
        _normalTicks = 0;
        if (mounted) {
          setState(() {
            _hint = '如出现 Cloudflare 人机验证，请在上方网页完成；验证通过后会自动提取页面。';
          });
        }
        return;
      }
      _normalTicks++;
      if (_normalTicks < 2) return;
      await _extract(c);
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
      final state = await _readWebPageState(
        c,
        '.video, #video_title, .videos, #rightcolumn',
      );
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
        setState(() => _hint = '当前页面尚未加载完成，请稍等或完成验证后再点「提取当前页」。');
      }
      return;
    }
    final cookie = await _captureCookieHeader(_env, 'https://www.javlibrary.com');
    var ua = _savedUserAgent;
    try {
      final rawUa = await c.evaluateJavascript(source: 'navigator.userAgent');
      if (rawUa is String && rawUa.trim().isNotEmpty) {
        ua = _stripQuotes(rawUa);
      }
    } catch (_) {}
    await JavCloudflareSession.save(
      JavCloudflareSession.siteJavlib,
      cookie: cookie,
      userAgent: ua,
    );
    if (!mounted) return;
    Navigator.of(context).pop(
      JavLibWebResult(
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
        title: const Text('JavLib 验证'),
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
              _hint ?? '正在打开 JavLib，请稍候…',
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
                      await _poll(controller: controller);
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

/// JavLib 的后台抓取桥：与 Japanese ASMR 相同的思路，使用驻留站内的隐藏
/// WebView 发 `fetch()`，天然带着浏览器指纹和 Cloudflare 会话。
class JavLibBridge {
  JavLibBridge._();

  static final JavLibBridge instance = JavLibBridge._();

  static const _entryUrl = 'https://www.javlibrary.com/cn/vl_newrelease.php';

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  WebViewEnvironment? _env;
  Future<void>? _starting;
  bool _ready = false;
  int _generation = 0;
  String _effectiveUserAgent = '';
  String _lastSavedCookie = '';
  DateTime? _lastCaptureAt;
  final Map<String, _JavLibCacheEntry> _cache = {};

  /// 进入视频资讯页时后台预热隐藏 WebView，首次打开 JavLib 时少等一轮。
  Future<void> warmUp() async {
    try {
      await _ensureReady();
    } catch (_) {}
  }

  Future<void> reset() async {
    _generation++;
    _ready = false;
    _controller = null;
    _starting = null;
    _cache.clear();
    _lastCaptureAt = null;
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
        final state = await _readWebPageState(
          c,
          '.video, #video_title, .videos, #rightcolumn',
        );
        if (state != null &&
            state.href.contains('javlibrary.com') &&
            !_isChallengeTitle(state.title) &&
            (state.ready.isEmpty || state.ready == 'complete') &&
            state.bodyLen > 120) {
          return true;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return false;
  }

  Future<void> _start(int gen) async {
    _env = await JasmrWebBridge.ensureSharedEnvironment();
    if (gen != _generation) return;
    final saved =
        await JavCloudflareSession.read(JavCloudflareSession.siteJavlib);
    if (gen != _generation) return;
    if (saved.cookie.isNotEmpty) {
      await JavCloudflareSession.applyCookieHeader(
        env: _env,
        origin: JavCloudflareSession.javlibOrigin,
        cookie: saved.cookie,
      );
    }
    if (gen != _generation) return;
    _effectiveUserAgent = saved.userAgent;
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
      final ok = await _waitNormal(const Duration(seconds: 8));
      if (gen != _generation) return;
      if (!ok) {
        try {
          await _controller?.reload();
        } catch (_) {}
        final retryOk = await _waitNormal(const Duration(seconds: 8));
        if (!retryOk) {
          throw const JavLibChallengeException();
        }
      }
      _ready = true;
    } catch (e) {
      _ready = false;
      if (identical(_headless, headless)) {
        _headless = null;
        _controller = null;
      }
      try {
        await headless.dispose();
      } catch (_) {}
      if (e is JavApiException) rethrow;
      throw const JavLibChallengeException();
    }
  }

  Future<_BridgePage> _fetchOnce(String url) async {
    final controller = _controller;
    if (controller == null) {
      throw const JavLibChallengeException();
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
        .timeout(const Duration(seconds: 22));
    final map = decodeJsMap(result?.value);
    if (result?.error != null || map == null || map['error'] != null) {
      throw const JavLibChallengeException();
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
      throw const JavLibChallengeException();
    }
    return _BridgePage(status: status, url: finalUrl, body: body);
  }

  Future<JavLibWebResult> fetch(String url, {bool force = false}) async {
    final cached = _cache[url];
    if (!force &&
        cached != null &&
        DateTime.now().difference(cached.at) < const Duration(minutes: 3)) {
      return cached.result;
    }
    final snapshot = await JavCloudflareSession.read(
      JavCloudflareSession.siteJavlib,
    );
    if (_ready && _headless != null) {
      // 隐藏 WebView 已经预热好，直接走同源 fetch，不再先等直连超时。
      return _fetchViaBridge(url);
    }
    if (snapshot.cookie.isEmpty) {
      return _fetchViaBridge(url);
    }
    // 首次冷启动：直连测试和隐藏 WebView 预热并行，谁先成功用谁。
    final bridgeFuture = _ensureReady();
    unawaited(bridgeFuture.catchError((_) {}));
    final ua = snapshot.userAgent.isEmpty
        ? javBrowserUserAgent
        : snapshot.userAgent;
    final direct = await JavApiService.fetchJavLibDirect(
      url,
      cookie: snapshot.cookie,
      userAgent: ua,
    );
    if (direct != null) {
      final result = JavLibWebResult(
        html: direct.body,
        url: direct.url,
        cookie: snapshot.cookie,
        userAgent: ua,
      );
      _cache[url] = _JavLibCacheEntry(result, DateTime.now());
      return result;
    }
    await bridgeFuture;
    return _fetchViaBridge(url);
  }

  Future<JavLibWebResult> _fetchViaBridge(String url) async {
    await _ensureReady();
    final page = await _fetchOnce(url);
    if (page.status < 200 || page.status >= 300) {
      throw JavApiException('JavLib 请求失败（HTTP ${page.status}）');
    }
    final saved = await JavCloudflareSession.read(
      JavCloudflareSession.siteJavlib,
    );
    var cookie = saved.cookie;
    var ua = _effectiveUserAgent.isEmpty ? saved.userAgent : _effectiveUserAgent;
    if (ua.isEmpty) ua = javBrowserUserAgent;
    // Cookie 捕获比较耗时，节流到最多每 60 秒一次。
    final now = DateTime.now();
    if (_lastCaptureAt == null ||
        now.difference(_lastCaptureAt!) > const Duration(seconds: 60)) {
      _lastCaptureAt = now;
      try {
        final captured = await _captureCookieHeader(
          _env,
          'https://www.javlibrary.com',
        );
        if (captured.isNotEmpty) cookie = captured;
      } catch (_) {}
    }
    if (cookie.isNotEmpty && cookie != _lastSavedCookie) {
      _lastSavedCookie = cookie;
      await JavCloudflareSession.save(
        JavCloudflareSession.siteJavlib,
        cookie: cookie,
        userAgent: ua,
      );
    }
    final result = JavLibWebResult(
      html: page.body,
      url: page.url,
      cookie: cookie,
      userAgent: ua,
    );
    _cache[url] = _JavLibCacheEntry(result, DateTime.now());
    return result;
  }

  /// 优先走隐藏 WebView 桥；若验证已失效，则返回 null 让界面引导用户验证，
  /// 同时支持调用方把可见验证页返回的 HTML 直接交给解析器。
  Future<JavLibWebResult?> tryFetch(String url, {bool force = false}) async {
    try {
      return await fetch(url, force: force);
    } on JavLibChallengeException {
      await reset();
      return null;
    } on JavApiException {
      rethrow;
    } catch (_) {
      await reset();
      return null;
    }
  }
}

class _JavLibCacheEntry {
  const _JavLibCacheEntry(this.result, this.at);

  final JavLibWebResult result;
  final DateTime at;
}

class _BridgePage {
  const _BridgePage({
    required this.status,
    required this.url,
    required this.body,
  });

  final int status;
  final String url;
  final String body;
}
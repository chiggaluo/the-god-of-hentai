import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../kiko/src/services/jasmr_web_bridge.dart';
import 'idj_source.dart';

class IdjPluginException implements Exception {
  const IdjPluginException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 在隐藏 WebView 中运行导入的 IDJ / i短剧 JS 片源脚本。
///
/// 片源脚本的 `host.http.request` 通过 console 消息桥接回 Dart 执行，
/// 这样请求会复用应用的全局代理、Cookie 和 TLS 会话，也不受 WebView CORS 限制。
class IdjRuntime {
  IdjRuntime._();

  static final IdjRuntime instance = IdjRuntime._();

  static const _nativePrefix = '__IDJ_NATIVE__';

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  Future<void>? _starting;
  final Set<String> _loaded = {};
  final Map<String, Future<void>> _loading = {};
  final Map<String, String> _cookieJar = {};
  HttpClient? _http;
  String? _bridgeScript;
  String? _lastLoadError;
  int _callSeq = 0;

  Future<void> dispose() async {
    final headless = _headless;
    _headless = null;
    _controller = null;
    _loaded.clear();
    _starting = null;
    _http?.close(force: true);
    _http = null;
    if (headless != null) {
      await headless.dispose();
    }
  }

  /// 把已保存的站点 Cookie 同步进 IDJ 片源请求的 Cookie 罐，
  /// 让需要 Cloudflare 会话的站点在冷启动后也能直接复用。
  void rememberCookie(String host, String cookie) {
    final key = host.trim().toLowerCase();
    if (key.isEmpty) return;
    final value = cookie.trim();
    if (value.isEmpty) {
      _cookieJar.remove(key);
      return;
    }
    _cookieJar[key] = value;
  }

  Future<void> _ensureStarted() {
    if (_controller != null) return Future.value();
    final existing = _starting;
    if (existing != null) return existing;
    final future = _start();
    _starting = future;
    return future;
  }

  Future<void> _start() async {
    final bridge = _bridgeScript ??= await rootBundle.loadString(
      'assets/idj_plugins/runtime_bridge.js',
    );
    final env = await JasmrWebBridge.ensureSharedEnvironment();
    final loadDone = Completer<void>();
    final html =
        '<!doctype html><html><head><meta charset="utf-8"></head><body>'
        '<script>$bridge</script></body></html>';
    final headless = HeadlessInAppWebView(
      webViewEnvironment: env,
      initialData: InAppWebViewInitialData(data: html, mimeType: 'text/html'),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        transparentBackground: true,
        supportZoom: false,
        mediaPlaybackRequiresUserGesture: false,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
      },
      onLoadStop: (controller, url) {
        if (!loadDone.isCompleted) loadDone.complete();
      },
      onConsoleMessage: (controller, consoleMessage) {
        _onConsole(consoleMessage.message);
      },
    );
    _headless = headless;
    await headless.run();
    await loadDone.future.timeout(const Duration(seconds: 20));
    final controller = _controller;
    if (controller == null) throw const IdjPluginException('片源运行时启动失败');
    // initialData 在部分平台会先触发一次空的 loadStop，随后才真正加载桥接页；
    // 这里轮询确认桥接对象已注入，避免第一条脚本打到空白页上。
    var ready = false;
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final v = await controller.evaluateJavascript(
          source:
              'JSON.stringify({ok: typeof window.__idjDefine === "function" && typeof window.__idjCall === "function" && typeof window.host === "object"})',
        );
        if (v.toString().contains('"ok":true')) {
          ready = true;
          break;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    if (!ready) throw const IdjPluginException('片源运行时桥接初始化失败');
  }

  void _onConsole(String rawMessage) {
    // Windows WebView2 会把 console.log 的整条字符串再做一次 JSON 编码，
    // 例如 `"__IDJ_NATIVE__{\"id\":...}"`，这里先还原成原始文本。
    var message = rawMessage;
    final trimmed = rawMessage.trim();
    if (trimmed.startsWith('"') && trimmed.endsWith('"')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is String) message = decoded;
      } catch (_) {}
    }
    if (message.startsWith('__IDJ_LOAD_ERROR__')) {
      _lastLoadError = message.substring('__IDJ_LOAD_ERROR__'.length);
      debugPrint('IDJ插件加载错误: $_lastLoadError');
      return;
    }
    if (!message.startsWith(_nativePrefix)) return;
    final raw = message.substring(_nativePrefix.length);
    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      payload = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }
    final id = (payload['id'] ?? '').toString();
    final method = (payload['method'] ?? '').toString();
    final args = payload['payload'] is Map
        ? Map<String, dynamic>.from(payload['payload'] as Map)
        : <String, dynamic>{};
    if (id.isEmpty) return;
    Future(() async {
      try {
        if (method == 'http') {
          final result = await _httpRequest(args);
          await _resolveNative(id, true, result, '');
        } else {
          await _resolveNative(
            id,
            false,
            null,
            'unknown native method: $method',
          );
        }
      } catch (e) {
        await _resolveNative(id, false, null, e.toString());
      }
    });
  }

  Future<void> _resolveNative(
    String id,
    bool ok,
    Object? data,
    String error,
  ) async {
    final controller = _controller;
    if (controller == null) return;
    final encoded = jsonEncode(data);
    final source =
        'window.__idjNativeResolve(${jsonEncode(id)}, $ok, $encoded, ${jsonEncode(error)});';
    try {
      await controller.evaluateJavascript(source: source);
    } catch (_) {}
  }

  HttpClient get _client => _http ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 20);

  Map<String, String> _parseHeaders(dynamic raw) {
    final out = <String, String>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        out[k.toString().toLowerCase()] = v.toString();
      });
    }
    return out;
  }

  Future<Map<String, dynamic>> _httpRequest(Map<String, dynamic> args) async {
    Map<String, dynamic>? direct;
    try {
      direct = await _httpDirect(args);
    } catch (_) {
      direct = null;
    }
    final status = direct?['status'];
    final body = (direct?['body'] ?? '').toString();
    final badStatus = status is! num || status >= 400 || status == 403;
    final hasPageContent =
        body.contains('movie-list') ||
        body.contains('video-title') ||
        body.contains('movie-panel-info') ||
        body.contains('current-title');
    final challenge =
        body.contains('Just a moment') ||
        body.contains('cf-challenge') ||
        body.contains('Attention Required! | Cloudflare') ||
        (body.contains('challenge-platform') &&
            !hasPageContent &&
            body.length < 30000);
    if (direct == null || badStatus || challenge) {
      // Dart HttpClient 的 TLS/HTTP 指纹容易被部分站点（Cloudflare）判 403，
      // 此时在同源 WebView 页面内用浏览器 fetch 重试一次，和浏览器完全同源同指纹。
      final viaWeb = await _IdjWebFetcher.instance.request(args);
      if (viaWeb != null) {
        final webStatus = viaWeb['status'];
        final webBody = (viaWeb['body'] ?? '').toString();
        if (webStatus is num &&
            webStatus > 0 &&
            webStatus < 400 &&
            webBody.trim().isNotEmpty) {
          return viaWeb;
        }
      }
    }
    if (direct != null) return direct;
    throw const IdjPluginException('网络请求失败');
  }

  Future<Map<String, dynamic>> _httpDirect(Map<String, dynamic> args) async {
    final url = (args['url'] ?? '').toString().trim();
    if (url.isEmpty) throw const IdjPluginException('请求地址为空');
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      throw IdjPluginException('无效请求地址：$url');
    }
    final method = (args['method'] ?? 'GET').toString().toUpperCase();
    final headers = _parseHeaders(args['headers']);
    final timeoutMs = (args['timeoutMs'] is num)
        ? (args['timeoutMs'] as num).toInt()
        : 15000;
    final timeout = Duration(milliseconds: timeoutMs.clamp(3000, 45000));
    final req = await _client.openUrl(method, uri).timeout(timeout);
    req.followRedirects = args['redirect'] != false;
    req.maxRedirects = 5;
    headers.forEach((k, v) {
      if (k == 'content-length' || k == 'host') return;
      req.headers.set(k, v);
    });
    final hostKey = uri.host.toLowerCase();
    final jarCookie = _cookieJar[hostKey];
    if (jarCookie != null &&
        jarCookie.isNotEmpty &&
        !headers.containsKey('cookie')) {
      req.headers.set('cookie', jarCookie);
    }
    req.headers.set('accept-language', 'zh-CN,zh;q=0.9,en;q=0.8');
    final body = (args['body'] ?? '').toString();
    if (body.isNotEmpty && method != 'GET' && method != 'HEAD') {
      final bytes = utf8.encode(body);
      req.add(bytes);
    }
    final res = await req.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(timeout)) {
      builder.add(chunk);
      // 防止异常大响应拖垮内存；片源页面一般远小于 8 MB。
      if (builder.length > 8 * 1024 * 1024) break;
    }
    final bytes = builder.takeBytes();
    String text;
    try {
      text = utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      text = latin1.decode(bytes, allowInvalid: true);
    }
    final responseHeaders = <String, String>{};
    res.headers.forEach((name, values) {
      responseHeaders[name.toLowerCase()] = values.join(', ');
    });
    final setCookies = res.headers['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      _mergeCookies(hostKey, setCookies);
    }
    final finalUrl = res.redirects.isNotEmpty
        ? res.redirects.last.location.toString()
        : url;
    return {
      'status': res.statusCode,
      'url': finalUrl,
      'body': text,
      'headers': responseHeaders,
    };
  }

  void _mergeCookies(String host, List<String> setCookies) {
    final jar = <String, String>{};
    final existing = _cookieJar[host] ?? '';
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
    _cookieJar[host] = jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  Future<void> _loadPlugin(IdjSource source) async {
    if (_loaded.contains(source.id)) return;
    final pending = _loading[source.id];
    if (pending != null) return pending;
    final future = _doLoadPlugin(source);
    _loading[source.id] = future;
    try {
      await future;
      _loaded.add(source.id);
    } finally {
      _loading.remove(source.id);
    }
  }

  Future<void> _doLoadPlugin(IdjSource source) async {
    final controller = _controller;
    if (controller == null) throw const IdjPluginException('片源运行时未启动');
    final raw = await rootBundle.loadString(source.assetPath);
    final decoded = jsonDecode(raw);
    if (decoded is! Map) throw IdjPluginException('${source.name} 片源包格式错误');
    final files = decoded['files'];
    if (files is! Map) throw IdjPluginException('${source.name} 缺少脚本文件');
    final mainJs = (files['main.js'] ?? '').toString();
    if (mainJs.trim().isEmpty) throw IdjPluginException('${source.name} 主脚本为空');
    final transformed = mainJs.replaceFirst(
      RegExp(r'export\s+default\s+'),
      'return ',
    );
    _lastLoadError = null;
    final script =
        'try { window.__idjDefine(${jsonEncode(source.id)}, function(){\n'
        '$transformed\n'
        '}); } catch (e) { console.log("__IDJ_LOAD_ERROR__" + String((e && e.stack) || e)); }';
    await controller.evaluateJavascript(source: script);
    // 确认脚本确实注册成功（语法错误只会打印日志，不会抛回 Dart）。
    final check = await controller.evaluateJavascript(
      source:
          'JSON.stringify({ok: !!(window.__idjPlugins && window.__idjPlugins[${jsonEncode(source.id)}])})',
    );
    Map<String, dynamic>? parsed;
    try {
      final decodedCheck = jsonDecode(check.toString());
      if (decodedCheck is Map) parsed = Map<String, dynamic>.from(decodedCheck);
    } catch (_) {}
    if (parsed == null || parsed['ok'] != true) {
      final detail = _lastLoadError == null
          ? ''
          : '（${_lastLoadError!.split('\n').first}）';
      throw IdjPluginException('${source.name} 片源脚本加载失败$detail');
    }
  }

  /// 调用片源脚本方法，例如 `home` / `category` / `search` / `detail` / `play`。
  Future<dynamic> call(
    IdjSource source,
    String method, {
    Map<String, dynamic> args = const {},
  }) async {
    await _ensureStarted();
    await _loadPlugin(source);
    final controller = _controller;
    if (controller == null) throw const IdjPluginException('片源运行时未启动');
    final callId = 'r${++_callSeq}_${DateTime.now().microsecondsSinceEpoch}';
    try {
      await controller.evaluateJavascript(
        source:
            'window.__idjInvoke(${jsonEncode(source.id)}, ${jsonEncode(method)}, ${jsonEncode(args)}, ${jsonEncode(callId)});',
      );
    } catch (e) {
      throw IdjPluginException('${source.name} 调用失败：$e');
    }
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    Map<String, dynamic>? decoded;
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final raw = await controller.evaluateJavascript(
        source:
            'JSON.stringify((window.__idjResults && window.__idjResults[${jsonEncode(callId)}]) || {done:false})',
      );
      try {
        final parsed = jsonDecode(raw.toString());
        if (parsed is Map && parsed['done'] == true) {
          decoded = Map<String, dynamic>.from(parsed);
          break;
        }
      } catch (_) {}
    }
    try {
      await controller.evaluateJavascript(
        source:
            'if (window.__idjResults) { delete window.__idjResults[${jsonEncode(callId)}]; } true;',
      );
    } catch (_) {}
    if (decoded == null) {
      throw IdjPluginException('${source.name} 响应超时');
    }
    if (decoded['ok'] == true) {
      final payload = decoded['payload'];
      if (payload is String && payload.isNotEmpty) {
        return jsonDecode(payload);
      }
      return payload;
    }
    final msg = (decoded['error'] ?? '片源调用失败').toString();
    throw IdjPluginException(msg);
  }
}

/// 兜底：在真实浏览器内核里做同源 fetch，绕过 Dart HttpClient 被 Cloudflare
/// 403 的问题。通过先打开站点首页再 fetch，避免跨域限制并复用 WebView Cookie。
class _IdjWebFetcher {
  _IdjWebFetcher._();
  static final _IdjWebFetcher instance = _IdjWebFetcher._();

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  Future<void>? _starting;
  String _currentOrigin = '';
  Completer<void>? _loadDone;
  Future<void> _queue = Future.value();

  Future<void> _ensureStarted() {
    if (_controller != null) return Future.value();
    final existing = _starting;
    if (existing != null) return existing;
    final future = _start();
    _starting = future;
    return future;
  }

  Future<void> _start() async {
    final env = await JasmrWebBridge.ensureSharedEnvironment();
    final headless = HeadlessInAppWebView(
      webViewEnvironment: env,
      initialData: InAppWebViewInitialData(
        data: '<!doctype html><html><body></body></html>',
        mimeType: 'text/html',
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        transparentBackground: true,
        supportZoom: false,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
      },
      onLoadStop: (controller, url) {
        final c = _loadDone;
        if (c != null && !c.isCompleted) c.complete();
      },
    );
    _headless = headless;
    await headless.run();
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  Future<Map<String, dynamic>?> request(Map<String, dynamic> args) async {
    final previous = _queue;
    final gate = Completer<void>();
    _queue = gate.future;
    await previous;
    try {
      return await _requestSerial(args);
    } finally {
      gate.complete();
    }
  }

  Future<Map<String, dynamic>?> _requestSerial(
    Map<String, dynamic> args,
  ) async {
    final rawUrl = (args['url'] ?? '').toString().trim();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final timeoutMs = (args['timeoutMs'] is num)
        ? (args['timeoutMs'] as num).toInt()
        : 15000;
    final timeout = Duration(milliseconds: timeoutMs.clamp(5000, 45000));
    try {
      await _ensureStarted();
      final controller = _controller;
      if (controller == null) return null;
      final origin =
          '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
      if (_currentOrigin != origin) {
        final c = Completer<void>();
        _loadDone = c;
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri('$origin/')),
        );
        try {
          await c.future.timeout(timeout);
        } catch (_) {}
        _loadDone = null;
        _currentOrigin = origin;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      final method = (args['method'] ?? 'GET').toString().toUpperCase();
      final headers = <String, String>{};
      final incoming = args['headers'];
      if (incoming is Map) {
        const forbidden = {
          'cookie',
          'host',
          'user-agent',
          'referer',
          'origin',
          'content-length',
          'connection',
          'accept-encoding',
        };
        incoming.forEach((k, v) {
          final key = k.toString().toLowerCase();
          if (forbidden.contains(key)) return;
          headers[k.toString()] = v.toString();
        });
      }
      final body = (args['body'] ?? '').toString();
      final hasBody = body.isNotEmpty && method != 'GET' && method != 'HEAD';
      final js =
          '''
window.__idjFetchResult = null;
(async function () {
  try {
    var opt = {
      method: ${jsonEncode(method)},
      headers: ${jsonEncode(headers)},
      credentials: 'include',
      redirect: 'follow'
    };
    if (${hasBody ? 'true' : 'false'}) opt.body = ${jsonEncode(body)};
    var res = await fetch(${jsonEncode(rawUrl)}, opt);
    var text = await res.text();
    var h = {};
    res.headers.forEach(function (v, k) { h[k] = v; });
    window.__idjFetchResult = {
      done: true, ok: true, status: res.status,
      url: res.url || ${jsonEncode(rawUrl)}, body: text, headers: h
    };
  } catch (e) {
    window.__idjFetchResult = { done: true, ok: false, error: String((e && e.message) || e) };
  }
})();
true;
''';
      await controller.evaluateJavascript(source: js);
      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        final raw = await controller.evaluateJavascript(
          source: 'JSON.stringify(window.__idjFetchResult || {done:false})',
        );
        try {
          final decoded = jsonDecode(raw.toString());
          if (decoded is Map && decoded['done'] == true) {
            if (decoded['ok'] != true) return null;
            return {
              'status': decoded['status'],
              'url': decoded['url'] ?? rawUrl,
              'body': decoded['body'] ?? '',
              'headers': decoded['headers'] is Map
                  ? Map<String, dynamic>.from(decoded['headers'] as Map)
                  : <String, dynamic>{},
            };
          }
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }
}

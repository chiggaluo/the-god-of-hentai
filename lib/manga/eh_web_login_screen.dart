import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 应用内打开 E-Hentai / ExHentai 原站登录页。
///
/// 登录成功后自动收集 forums.e-hentai.org、e-hentai.org 与 exhentai.org 的
/// Cookie（包含 EX 需要的 igneous），随后返回 Cookie 请求头给账户页保存。
class EhWebLoginScreen extends StatefulWidget {
  const EhWebLoginScreen({super.key});

  @override
  State<EhWebLoginScreen> createState() => _EhWebLoginScreenState();
}

class _EhWebLoginScreenState extends State<EhWebLoginScreen> {
  static WebViewEnvironment? _sharedEnvironment;

  static Future<WebViewEnvironment?> _ensureEnvironment() async {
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

  static const String _loginEntryUrl =
      'https://forums.e-hentai.org/index.php?act=Login&CODE=00';
  static const List<String> _cookieUrls = [
    'https://forums.e-hentai.org/',
    'https://e-hentai.org/',
    'https://exhentai.org/',
  ];

  InAppWebViewController? _webController;
  WebViewEnvironment? _environment;
  bool _environmentLoading = Platform.isWindows;
  Timer? _timer;
  bool _checking = false;
  bool _finishing = false;
  int _postLoginStep = 0;
  DateTime? _stepStartedAt;
  String _lastHref = _loginEntryUrl;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _ensureEnvironment().then((env) {
      if (!mounted) return;
      setState(() {
        _environment = env;
        _environmentLoading = false;
      });
    });
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      _poll();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String _hostOf(String url) {
    final uri = Uri.tryParse(url.trim());
    return (uri?.host ?? '').toLowerCase();
  }

  static bool _isEhHost(String host) {
    if (host.startsWith('forums.')) return false;
    return host == 'e-hentai.org' || host.endsWith('.e-hentai.org');
  }

  static bool _isExHost(String host) {
    return host == 'exhentai.org' || host.endsWith('.exhentai.org');
  }

  static bool _hasAuthCookies(Map<String, String> cookies) {
    return (cookies['ipb_member_id'] ?? '').isNotEmpty &&
        (cookies['ipb_pass_hash'] ?? '').isNotEmpty;
  }

  Future<Map<String, String>> _collectCookies() async {
    final result = <String, String>{};
    try {
      final manager = CookieManager.instance(webViewEnvironment: _environment);
      final urls = [..._cookieUrls];
      if (_lastHref.startsWith('http') &&
          (_isEhHost(_hostOf(_lastHref)) || _isExHost(_hostOf(_lastHref)))) {
        urls.add(_lastHref);
      }
      for (final url in urls) {
        try {
          final list = await manager.getCookies(url: WebUri(url));
          for (final cookie in list) {
            if (cookie.name.isNotEmpty && cookie.value.isNotEmpty) {
              result[cookie.name] = cookie.value;
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
    return result;
  }

  Future<void> _poll() async {
    if (_checking || _finishing || !mounted) return;
    final controller = _webController;
    if (controller == null) return;
    _checking = true;
    try {
      final cookies = await _collectCookies();
      if (!_hasAuthCookies(cookies)) {
        const hint = '请登录 E-Hentai 账号；登录成功后会自动保存 Cookie 并返回软件。';
        if (mounted && _hint != hint) {
          setState(() => _hint = hint);
        }
        return;
      }
      await _advanceAfterLogin(controller);
    } finally {
      _checking = false;
    }
  }

  Future<void> _advanceAfterLogin(InAppWebViewController controller) async {
    if (_finishing || !mounted) return;
    final host = _hostOf(_lastHref);
    final now = DateTime.now();
    final elapsed = _stepStartedAt == null
        ? Duration.zero
        : now.difference(_stepStartedAt!);

    if (_postLoginStep == 0) {
      _stepStartedAt = now;
      if (_isEhHost(host)) {
        _postLoginStep = 2;
        setState(() {
          _hint = '登录成功，正在获取 ExHentai 访问凭证…';
        });
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri('https://exhentai.org/')),
        );
      } else {
        _postLoginStep = 1;
        setState(() {
          _hint = '登录成功，正在获取 E-Hentai 站点 Cookie…';
        });
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri('https://e-hentai.org/')),
        );
      }
      return;
    }

    if (_postLoginStep == 1) {
      if (_isEhHost(host)) {
        _postLoginStep = 2;
        _stepStartedAt = now;
        setState(() {
          _hint = '登录成功，正在获取 ExHentai 访问凭证…';
        });
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri('https://exhentai.org/')),
        );
        return;
      }
      if (_isExHost(host) || elapsed > const Duration(seconds: 8)) {
        await _finish();
      }
      return;
    }

    if (_postLoginStep == 2 &&
        (_isExHost(host) || elapsed > const Duration(seconds: 8))) {
      await _finish();
    }
  }

  Future<void> _finish() async {
    if (_finishing || !mounted) return;
    _finishing = true;
    try {
      final cookies = await _collectCookies();
      if (!_hasAuthCookies(cookies)) {
        _finishing = false;
        if (mounted) {
          setState(() {
            _hint = '还没有检测到登录 Cookie，请确认已登录成功后再点「完成」。';
          });
        }
        return;
      }
      final header = cookies.entries
          .map((entry) => '${entry.key}=${entry.value}')
          .join('; ');
      _timer?.cancel();
      if (!mounted) return;
      Navigator.of(context).pop(header);
    } catch (_) {
      _finishing = false;
      if (mounted) {
        setState(() {
          _hint = '读取 Cookie 失败，请点击右上角「完成」重试。';
        });
      }
    }
  }

  void _onPageFinished(InAppWebViewController controller, WebUri? url) {
    _webController = controller;
    if (url != null && url.toString().isNotEmpty) {
      _lastHref = url.toString();
    }
    _poll();
  }

  Future<void> _manualFinish() async {
    final controller = _webController;
    if (controller == null) return;
    final cookies = await _collectCookies();
    if (!_hasAuthCookies(cookies)) {
      if (mounted) {
        setState(() {
          _hint = '还没有检测到登录 Cookie，请先在上方网页完成登录。';
        });
      }
      return;
    }
    // 刚在论坛登录成功就点「完成」时，先把站点 Cookie 补齐再保存，
    // 避免 ExHentai 因为缺少 igneous 等 Cookie 仍然打不开。
    if (_postLoginStep == 0 && !_isExHost(_hostOf(_lastHref))) {
      if (_checking || _finishing) return;
      _checking = true;
      try {
        await _advanceAfterLogin(controller);
      } finally {
        _checking = false;
      }
      return;
    }
    await _finish();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录 E-Hentai / ExHentai'),
        actions: [
          IconButton(
            tooltip: '刷新网页',
            onPressed: () => _webController?.reload(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          TextButton(onPressed: _manualFinish, child: const Text('完成')),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: theme.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              _hint ?? '正在打开 E-Hentai 登录页…登录成功后会自动保存 Cookie 并返回。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: _environmentLoading
                ? const Center(child: CircularProgressIndicator())
                : InAppWebView(
                    webViewEnvironment: _environment,
                    initialUrlRequest: URLRequest(url: WebUri(_loginEntryUrl)),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      thirdPartyCookiesEnabled: true,
                      sharedCookiesEnabled: true,
                      isInspectable: false,
                    ),
                    onWebViewCreated: (controller) {
                      _webController = controller;
                    },
                    onLoadStop: _onPageFinished,
                    onProgressChanged: (controller, progress) {
                      _webController = controller;
                      if (progress >= 100) _poll();
                    },
                    onReceivedError: (controller, request, error) {
                      _webController = controller;
                      if (request.isForMainFrame ?? true) {
                        if (_postLoginStep >= 1) {
                          _poll();
                        } else if (mounted) {
                          setState(() {
                            _hint = '网页加载失败，请检查手机 VPN / 网络后点击右上角刷新重试。';
                          });
                        }
                      }
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

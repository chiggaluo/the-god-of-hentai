import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 应用内打开官方账户登录页，只负责拿到 ipb_member_id / ipb_pass_hash。
///
/// 按 JHenTai 的流程，登录页完成后不在 WebView 中跳转 e-hentai.org 或
/// exhentai.org（避免 Cloudflare 反复验证）；返回 Cookie 后由
/// [EhClient.loginWithCookies] 直接向 exhentai.org 刷新 igneous 并验证里站。
class EhWebLoginScreen extends StatefulWidget {
  const EhWebLoginScreen({super.key});

  @override
  State<EhWebLoginScreen> createState() => _EhWebLoginScreenState();
}

class _EhWebLoginScreenState extends State<EhWebLoginScreen> {
  static WebViewEnvironment? _sharedEnvironment;

  static const String _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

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
  ];

  InAppWebViewController? _webController;
  WebViewEnvironment? _environment;
  bool _environmentLoading = Platform.isWindows;
  Timer? _timer;
  bool _checking = false;
  bool _finishing = false;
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
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _poll();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static bool _hasAuthCookies(Map<String, String> cookies) {
    return (cookies['ipb_member_id'] ?? '').isNotEmpty &&
        (cookies['ipb_pass_hash'] ?? '').isNotEmpty;
  }

  Future<Map<String, String>> _collectCookies() async {
    final result = <String, String>{};
    try {
      final manager = CookieManager.instance(webViewEnvironment: _environment);
      for (final url in _cookieUrls) {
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
        const hint =
            '请登录官方账户页；登录成功后会返回软件，由软件向 exhentai.org 获取并验证里站凭证。'
            '如出现 Cloudflare 验证，请手动完成一次验证。';
        if (mounted && _hint != hint) {
          setState(() => _hint = hint);
        }
        return;
      }
      final memberId = cookies['ipb_member_id']!.trim();
      final passHash = cookies['ipb_pass_hash']!.trim();
      final header =
          'ipb_member_id=$memberId; ipb_pass_hash=$passHash; '
          '${cookies.entries.where((e) => e.key != 'ipb_member_id' && e.key != 'ipb_pass_hash').map((e) => '${e.key}=${e.value}').join('; ')}';
      _finishing = true;
      _timer?.cancel();
      if (!mounted) return;
      Navigator.of(context).pop(header.trim());
    } finally {
      _checking = false;
    }
  }

  Future<void> _manualFinish() async {
    if (_checking || _finishing) return;
    setState(() => _hint = '正在读取登录 Cookie…');
    await _poll();
    if (!_finishing && mounted) {
      setState(() {
        _hint = '还没有检测到登录 Cookie，请先在上方网页完成登录。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录 ExHentai 账户'),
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
              _hint ??
                  '正在打开官方登录页…这个页面只用于提交账号；完成登录后，软件会用返回的 Cookie 直接向 exhentai.org 请求并验证里站访问凭证。',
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
                      userAgent: Platform.isWindows ? _desktopUserAgent : null,
                    ),
                    onWebViewCreated: (controller) {
                      _webController = controller;
                    },
                    onLoadStop: (controller, url) {
                      _webController = controller;
                      _poll();
                    },
                    onProgressChanged: (controller, progress) {
                      _webController = controller;
                      if (progress >= 100) _poll();
                    },
                    onReceivedError: (controller, request, error) {
                      _webController = controller;
                      if (request.isForMainFrame ?? true) {
                        if (mounted) {
                          setState(() {
                            _hint =
                                '网页加载失败或正在 Cloudflare 验证，请检查 VPN / 网络后点击右上角刷新重试。';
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

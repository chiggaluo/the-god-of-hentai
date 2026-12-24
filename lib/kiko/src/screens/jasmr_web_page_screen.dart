import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../services/jasmr_web_adblock.dart';
import '../services/jasmr_web_bridge.dart';

/// 应用内打开 Japanese ASMR 原网页（如作品原页面），统一启用广告/弹窗拦截。
class JasmrWebPageScreen extends StatefulWidget {
  final String url;
  final String? title;

  const JasmrWebPageScreen({super.key, required this.url, this.title});

  static Route<void> route({required String url, String? title}) {
    return MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/jasmr-web-page'),
      builder: (_) => JasmrWebPageScreen(url: url, title: title),
    );
  }

  @override
  State<JasmrWebPageScreen> createState() => _JasmrWebPageScreenState();
}

class _JasmrWebPageScreenState extends State<JasmrWebPageScreen> {
  WebViewEnvironment? _environment;
  bool _loading = true;
  bool _adBlockInjectedEarly = false;
  double _progress = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    JasmrWebBridge.ensureSharedEnvironment().then((env) {
      if (mounted) setState(() => _environment = env);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final webSettings = InAppWebViewSettings(
      javaScriptEnabled: true,
      domStorageEnabled: true,
      thirdPartyCookiesEnabled: true,
      sharedCookiesEnabled: true,
      isInspectable: false,
      mediaPlaybackRequiresUserGesture: true,
    );
    JasmrWebAdBlock.applySettings(webSettings);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title?.trim().isNotEmpty == true
              ? widget.title!.trim()
              : 'Japanese ASMR',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Column(
        children: [
          if (_loading)
            LinearProgressIndicator(
              value: _progress > 0 && _progress < 1 ? _progress : null,
            ),
          if (_error != null)
            Container(
              width: double.infinity,
              color: theme.colorScheme.errorContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          Expanded(
            child: Platform.isWindows && _environment == null
                ? const Center(child: CircularProgressIndicator())
                : InAppWebView(
                    webViewEnvironment: _environment,
                    initialUrlRequest: URLRequest(url: WebUri(widget.url)),
                    initialSettings: webSettings,
                    initialUserScripts: JasmrWebAdBlock.userScripts,
                    onCreateWindow: JasmrWebAdBlock.handleCreateWindow,
                    shouldOverrideUrlLoading:
                        JasmrWebAdBlock.shouldOverrideUrlLoading,
                    onLoadStart: (controller, url) {
                      if (!mounted) return;
                      _adBlockInjectedEarly = false;
                      setState(() {
                        _loading = true;
                        _progress = 0;
                        _error = null;
                      });
                    },
                    onProgressChanged: (controller, progress) {
                      if (!_adBlockInjectedEarly &&
                          progress > 0 &&
                          progress < 100) {
                        _adBlockInjectedEarly = true;
                        unawaited(JasmrWebAdBlock.inject(controller));
                      }
                      if (!mounted) return;
                      setState(() {
                        _progress = progress / 100.0;
                        _loading = progress < 100;
                      });
                    },
                    onLoadStop: (controller, url) async {
                      await JasmrWebAdBlock.inject(controller);
                      if (mounted) setState(() => _loading = false);
                    },
                    onReceivedError: (controller, request, error) {
                      if ((request.isForMainFrame ?? true) && mounted) {
                        setState(() {
                          _loading = false;
                          _error = '网页加载失败，请检查网络后重试。';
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

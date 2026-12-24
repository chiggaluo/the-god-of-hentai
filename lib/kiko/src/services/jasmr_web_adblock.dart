import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Japanese ASMR 站内 WebView 的广告与弹窗拦截。
///
/// 站点使用 Ad Inserter + MagSrv/ExoClick（popMagic）脚本：除了页面内广告位，
/// 它还会在用户点击封面、作品链接或任意按钮时触发点击劫持并 `window.open`
/// 打开动态弹窗广告。这里在页面脚本执行前禁用弹窗、把 popMagic 固定为空壳，
/// 同时用 CSS + MutationObserver 清理动态插入的广告节点，并在原生层限制
/// 页面导航只能停留在站点自身与 Cloudflare 验证域内。
class JasmrWebAdBlock {
  const JasmrWebAdBlock._();

  static const String scriptSource = r'''
(function() {
  if (window.__jasmrAdBlockInstalled) return;
  window.__jasmrAdBlockInstalled = true;

  // 禁止 window.open 打开新窗口/弹窗广告。
  try {
    var blockedOpen = function() { return null; };
    try {
      Object.defineProperty(window, 'open', {
        value: blockedOpen,
        writable: false,
        configurable: false
      });
    } catch (_) {
      try { window.open = blockedOpen; } catch (_) {}
    }
  } catch (_) {}

  // 站点加载的 popMagic 会监听 capture 阶段的 click/touchstart/touchend，
  // 劫持封面/链接/按钮点击后打开动态广告。在页面脚本运行前把 popMagic
  // 固定为一个不注册事件监听的空壳，彻底断开点击劫持链路。
  try {
    var stub = {
      version: 0,
      config: {},
      init: function() {},
      shouldShow: function() { return false; },
      canOpen: function() { return false; },
      isFollowUp: function() { return false; },
      isNativeAdTarget: function() { return true; },
      isTriggerTarget: function() { return false; },
      addEvents: function() {},
      addEventToElement: function() {},
      preparePop: function() {},
      loadHosted: function() {},
      setAsOpened: function() {},
      findLinkElement: function() { return null; },
      getEventTarget: function() { return null; },
      cancelLinkClick: function() {},
      navigateAfterClick: function() {},
      executeOnRedirect: function() {},
      followClickedLink: function() {}
    };
    try {
      Object.defineProperty(window, 'popMagic', {
        value: stub,
        writable: false,
        configurable: false
      });
    } catch (_) {
      try { window.popMagic = stub; } catch (_) {}
    }
  } catch (_) {}

  try {
    var ads = { push: function() {} };
    try {
      Object.defineProperty(window, 'adsbygoogle', {
        value: ads,
        writable: false,
        configurable: false
      });
    } catch (_) {}
  } catch (_) {}

  var blockedHosts = [
    'pemsrv.com', 'magsrv.com', 'exdynsrv.com', 'exosrv.com', 'exoclick.com',
    'opoxv.com', 'exacdn.com', 'doubleclick.net', 'googlesyndication.com',
    'googleadservices.com', 'adservice.google.com', 'amazon-adsystem.com',
    'adnxs.com', 'popunder', 'popmagic'
  ];
  function isBlockedUrl(url) {
    if (!url) return false;
    var lower = String(url).toLowerCase();
    for (var i = 0; i < blockedHosts.length; i++) {
      if (lower.indexOf(blockedHosts[i]) !== -1) return true;
    }
    return false;
  }

  var selectors = [
    'ins[data-zoneid]',
    'ins[data-keywords]',
    '.ai-viewports',
    '.ai-viewport-0',
    '.ai-viewport-1',
    '.ai-viewport-2',
    '.ai-viewport-3',
    '.ai-insert',
    '.ai-track',
    '.ai-attributes',
    '.ai-check-block',
    '[data-ai]',
    '[data-ai-block]',
    'div[id^="ai_widget-"]',
    'script[src*="pemsrv.com"]',
    'script[src*="magsrv.com"]',
    'script[src*="exdynsrv.com"]',
    'script[src*="exosrv.com"]',
    'script[src*="exoclick.com"]',
    'script[src*="opoxv.com"]',
    'script[src*="exacdn.com"]',
    'script[src*="doubleclick.net"]',
    'script[src*="googlesyndication.com"]',
    'script[src*="googleadservices.com"]',
    'script[src*="amazon-adsystem.com"]',
    'script[id="popmagicldr"]',
    'link[href*="pemsrv.com"]',
    'link[href*="magsrv.com"]',
    'iframe[src*="doubleclick.net"]',
    'iframe[src*="googlesyndication.com"]',
    'iframe[src*="googleadservices.com"]',
    'iframe[src*="amazon-adsystem.com"]',
    'iframe[src*="adnxs.com"]',
    'iframe[src*="pemsrv.com"]',
    'iframe[src*="magsrv.com"]',
    'iframe[src*="exoclick.com"]',
    'iframe[src*="exdynsrv.com"]',
    'iframe[src*="exosrv.com"]',
    'iframe[id^="google_ads_iframe"]',
    'ins.adsbygoogle',
    '.adsbygoogle',
    '[id^="google_ads_iframe"]',
    '[id^="div-gpt-ad"]',
    '[data-ad-slot]',
    '[data-google-query-id]',
    '.adthrive-ad',
    '.ad-container',
    '.ad-banner',
    '.ad-wrapper',
    '.ad-slot',
    '.ad-popup',
    '.ads-container',
    '.ads-wrapper',
    '.advertisement',
    '#advertisement',
    '#ads',
    '.ads',
    '.msg-native-widget-item',
    '.msg-native-widget',
    '[id*="popunder"]',
    '[class*="popunder"]'
  ];
  var selectorText = selectors.join(',');
  var css = selectorText + '{display:none !important;visibility:hidden !important;' +
      'height:0 !important;width:0 !important;margin:0 !important;' +
      'padding:0 !important;overflow:hidden !important;}';

  function injectStyle() {
    try {
      if (document.getElementById('jasmr-adblock-style')) return;
      var style = document.createElement('style');
      style.id = 'jasmr-adblock-style';
      style.textContent = css;
      var target = document.head || document.documentElement;
      if (target) target.appendChild(style);
    } catch (_) {}
  }

  function removeNode(node) {
    try {
      if (!node || node.nodeType !== 1) return;
      if (isBlockedUrl(node.src) || isBlockedUrl(node.href)) {
        node.remove();
        return;
      }
      var tag = (node.tagName || '').toLowerCase();
      if (tag === 'script' &&
          isBlockedUrl(node.getAttribute && node.getAttribute('src'))) {
        node.remove();
        return;
      }
      if (typeof node.matches === 'function' && node.matches(selectorText)) {
        node.remove();
        return;
      }
      if (typeof node.querySelectorAll === 'function') {
        var hits = node.querySelectorAll(selectorText);
        for (var i = 0; i < hits.length; i++) {
          try { hits[i].remove(); } catch (_) {}
        }
      }
    } catch (_) {}
  }

  function cleanTree(root) {
    try {
      if (!root) return;
      injectStyle();
      removeNode(root);
      if (root.querySelectorAll) {
        var nodes = root.querySelectorAll(
          'script,iframe,ins,div[data-ai],div[id^="ai_widget-"],div[class*="ai-"]'
        );
        for (var i = 0; i < nodes.length; i++) {
          removeNode(nodes[i]);
        }
      }
    } catch (_) {}
  }

  function startObserver() {
    try {
      injectStyle();
      var target = document.documentElement || document;
      if (!target) return;
      var observer = new MutationObserver(function(mutations) {
        for (var i = 0; i < mutations.length; i++) {
          var m = mutations[i];
          if (m.type === 'childList') {
            for (var j = 0; j < m.addedNodes.length; j++) {
              removeNode(m.addedNodes[j]);
            }
          }
        }
      });
      observer.observe(target, {childList: true, subtree: true});
      window.__jasmrAdBlockObserver = observer;
      cleanTree(document);
    } catch (_) {}
  }

  if (document.readyState === 'loading') {
    if (document.documentElement) {
      startObserver();
    } else {
      document.addEventListener('DOMContentLoaded', startObserver, {once: true});
    }
    document.addEventListener('DOMContentLoaded', function() {
      injectStyle();
      cleanTree(document);
    }, {once: true});
  } else {
    startObserver();
  }
})();
''';

  static UnmodifiableListView<UserScript> get userScripts =>
      UnmodifiableListView([
        UserScript(
          source: scriptSource,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
        UserScript(
          source: scriptSource,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
        ),
      ]);

  /// 关闭新窗口/弹窗，并启用导航拦截。
  static void applySettings(InAppWebViewSettings settings) {
    settings.supportMultipleWindows = false;
    settings.javaScriptCanOpenWindowsAutomatically = false;
    settings.useShouldOverrideUrlLoading = true;
    settings.allowsLinkPreview = false;
  }

  static Future<bool?> handleCreateWindow(
    InAppWebViewController controller,
    CreateWindowAction action,
  ) async {
    return false;
  }

  /// 只允许 Japanese ASMR 站点自身和 Cloudflare 验证页面导航，阻断广告跳转。
  static bool shouldAllowUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return true;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'about' || scheme == 'blob' || scheme == 'data') return true;
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;

    const allowedHosts = [
      'japaneseasmr.com',
      'cloudflare.com',
      'challenge-platform.com',
      'hcaptcha.com',
      'recaptcha.net',
    ];
    for (final allowed in allowedHosts) {
      if (host == allowed || host.endsWith('.$allowed')) return true;
    }
    return false;
  }

  static Future<NavigationActionPolicy?> shouldOverrideUrlLoading(
    InAppWebViewController controller,
    NavigationAction navigationAction,
  ) async {
    final url = navigationAction.request.url?.toString() ?? '';
    return shouldAllowUrl(url)
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL;
  }

  static Future<void> inject(InAppWebViewController controller) async {
    try {
      await controller.evaluateJavascript(source: scriptSource);
    } catch (_) {}
  }
}

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../kiko/src/services/jasmr_web_bridge.dart';
import 'jav_store.dart';

/// JavDB / JavLib / MissAV 的 Cloudflare 会话持久化。
///
/// 与 Japanese ASMR 的做法一致：用户在可见 WebView 通过一次人机验证后，
/// 保存 `cf_clearance` 等 Cookie 与当时的 User-Agent；后续隐藏 WebView 启动
/// 前先把 Cookie 写回 WebView Cookie 管理器，并复用同一个 UA，避免每次
/// 抓列表/详情都重新弹验证页。Cookie 与 UA 同时保存在本地 meta 表，
/// Windows 与 iOS 冷启动后也能复用。
class JavCloudflareSession {
  const JavCloudflareSession._();

  static const siteJavdb = 'javdb';
  static const siteJavlib = 'javlib';
  static const siteMissav = 'missav';

  static const javdbOrigin = 'https://javdb.com/';
  static const javlibOrigin = 'https://www.javlibrary.com/';
  static const missavOrigin = 'https://missav123.com/';

  static String _cookieKey(String site) => switch (site) {
    siteJavdb => JavMetaStore.cookieKey,
    siteMissav => JavMetaStore.missavCookieKey,
    _ => JavMetaStore.javlibCookieKey,
  };

  static String _uaKey(String site) => switch (site) {
    siteJavdb => JavMetaStore.cookieUaKey,
    siteMissav => JavMetaStore.missavCookieUaKey,
    _ => JavMetaStore.javlibCookieUaKey,
  };

  static String originFor(String site) => switch (site) {
    siteJavdb => javdbOrigin,
    siteMissav => missavOrigin,
    _ => javlibOrigin,
  };

  static Future<JavCloudflareSnapshot> read(String site) async {
    try {
      final cookie = (await JavMetaStore.read(_cookieKey(site)) ?? '').trim();
      final ua = (await JavMetaStore.read(_uaKey(site)) ?? '').trim();
      return JavCloudflareSnapshot(cookie: cookie, userAgent: ua);
    } catch (_) {
      return const JavCloudflareSnapshot();
    }
  }

  static Future<void> save(
    String site, {
    required String cookie,
    String userAgent = '',
  }) async {
    try {
      final normalizedCookie = cookie.trim();
      final normalizedUa = userAgent.trim();
      if (normalizedCookie.isNotEmpty) {
        await JavMetaStore.write(_cookieKey(site), normalizedCookie);
      }
      if (normalizedUa.isNotEmpty) {
        await JavMetaStore.write(_uaKey(site), normalizedUa);
      }
    } catch (_) {
      // 本地存储失败不阻断页面访问，WebView 仍保留当前会话。
    }
  }

  static Future<void> clear(String site) async {
    try {
      await JavMetaStore.write(_cookieKey(site), '');
      await JavMetaStore.write(_uaKey(site), '');
    } catch (_) {}
  }

  /// 把 Cookie 字符串写回 Flutter WebView 的 Cookie 罐（必须用 CookieManager，
  /// 因为 `cf_clearance` 是 HttpOnly，页面 JS 无法设置）。
  static Future<void> applyCookieHeader({
    WebViewEnvironment? env,
    required String origin,
    required String cookie,
  }) async {
    if (cookie.trim().isEmpty) return;
    try {
      final uri = Uri.tryParse(origin);
      final host = uri?.host ?? '';
      if (host.isEmpty) return;
      final manager = CookieManager.instance(webViewEnvironment: env);
      for (final raw in cookie.split(';')) {
        final idx = raw.indexOf('=');
        if (idx <= 0) continue;
        final name = raw.substring(0, idx).trim();
        final value = raw.substring(idx + 1).trim();
        if (name.isEmpty || value.isEmpty) continue;
        try {
          await manager.setCookie(
            url: WebUri(origin),
            name: name,
            value: value,
            domain: host,
            path: '/',
            isSecure: (uri?.scheme ?? 'https') == 'https',
          );
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<void> applySavedToWebView(
    String site, {
    WebViewEnvironment? env,
  }) async {
    final snapshot = await read(site);
    if (snapshot.cookie.isEmpty) return;
    final targetEnv = env ?? await JasmrWebBridge.ensureSharedEnvironment();
    await applyCookieHeader(
      env: targetEnv,
      origin: originFor(site),
      cookie: snapshot.cookie,
    );
  }
}

class JavCloudflareSnapshot {
  const JavCloudflareSnapshot({this.cookie = '', this.userAgent = ''});

  final String cookie;
  final String userAgent;

  bool get hasCookie => cookie.isNotEmpty;
}
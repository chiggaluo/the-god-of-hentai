import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Japanese ASMR 站点会话（Cloudflare 人机验证通过后的凭据）。
///
/// 站点被 Cloudflare 托管，直接发 HTTP 请求经常返回 403 / 验证页。
/// 用户在应用内浏览器完成一次验证后，会产生 `cf_clearance` Cookie；
/// 该 Cookie 与发起请求时的 User-Agent 绑定，所以两者必须成对保存、成对使用。
class JasmrSession {
  static const String _kCookie = 'jasmr_cf_cookie';
  static const String _kUserAgent = 'jasmr_cf_user_agent';
  static const String _kSavedAt = 'jasmr_cf_saved_at';

  /// 每次保存或清除会话时自增，页面据此自动重试之前失败的请求。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static bool _loaded = false;
  static String? _cookie;
  static String? _userAgent;
  static int? _savedAt;

  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _cookie = prefs.getString(_kCookie);
      _userAgent = prefs.getString(_kUserAgent);
      _savedAt = prefs.getInt(_kSavedAt);
    } catch (_) {
      // 读取失败视为未保存会话。
    }
    _loaded = true;
  }

  static String? get cookie => _cookie;
  static String? get userAgent => _userAgent;
  static DateTime? get savedAt =>
      _savedAt == null ? null : DateTime.fromMillisecondsSinceEpoch(_savedAt!);

  static bool get hasClearance =>
      _cookie != null && _cookie!.contains('cf_clearance=');

  /// 保存从应用内浏览器拿到的 Cookie 头与 User-Agent。
  static Future<void> save({
    required String cookie,
    required String userAgent,
  }) async {
    final normalizedCookie = cookie.trim();
    final normalizedUa = userAgent.trim();
    if (_cookie == normalizedCookie &&
        _userAgent == normalizedUa &&
        _savedAt != null) {
      return;
    }
    _cookie = normalizedCookie;
    _userAgent = normalizedUa;
    _savedAt = DateTime.now().millisecondsSinceEpoch;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCookie, normalizedCookie);
    await prefs.setString(_kUserAgent, normalizedUa);
    await prefs.setInt(_kSavedAt, _savedAt!);
    revision.value++;
  }

  /// 把普通 HTTP 响应里的 Set-Cookie 合并进已保存的会话，保留
  /// `cf_clearance`、`__cf_bm` 等全部 Cookie；只有内容变化时才写盘。
  static void mergeSetCookies(
    Object? setCookieHeader, {
    required String fallbackUserAgent,
  }) {
    final raws = <String>[];
    if (setCookieHeader is List) {
      for (final item in setCookieHeader) {
        raws.add(item.toString());
      }
    } else if (setCookieHeader != null) {
      raws.add(setCookieHeader.toString());
    }
    if (raws.isEmpty) return;

    final jar = <String, String>{};
    void addPairs(String header) {
      final first = header.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) return;
      final name = first.substring(0, eq).trim();
      final value = first.substring(eq + 1).trim();
      if (name.isEmpty) return;
      jar[name] = value;
    }

    _cookie?.split(';').forEach(addPairs);
    for (final raw in raws) {
      // 有些平台会把多个 Set-Cookie 用换行拼在一起。
      for (final part in raw.split('\n')) {
        addPairs(part);
      }
    }
    if (jar.isEmpty) return;
    final merged = jar.entries
        .map((e) => '${e.key}=${e.value}')
        .join('; ');
    if (merged == _cookie) return;
    unawaited(
      save(
        cookie: merged,
        userAgent: (_userAgent ?? '').trim().isEmpty
            ? fallbackUserAgent
            : _userAgent!,
      ),
    );
  }

  static Future<void> clear() async {
    _cookie = null;
    _userAgent = null;
    _savedAt = null;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kCookie);
    await prefs.remove(_kUserAgent);
    await prefs.remove(_kSavedAt);
    revision.value++;
  }

  /// 给站点域名（japaneseasmr.com）请求追加的请求头。
  /// 没有保存会话时返回空表，走默认请求头。
  static Map<String, String> get siteHeaders {
    final headers = <String, String>{};
    if (_cookie != null && _cookie!.isNotEmpty) {
      headers['Cookie'] = _cookie!;
    }
    if (_userAgent != null && _userAgent!.isNotEmpty) {
      headers['User-Agent'] = _userAgent!;
    }
    return headers;
  }

  /// 给封面图等媒体请求用的请求头：仅对站点自身域名附带会话 Cookie，
  /// 音频 CDN（weeab0o）不需要也不应拿到站点的 cf_clearance。
  static bool isSiteHost(String? url) {
    final host = Uri.tryParse(url ?? '')?.host ?? '';
    return host == 'japaneseasmr.com' || host.endsWith('.japaneseasmr.com');
  }
}

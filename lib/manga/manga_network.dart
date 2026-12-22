import 'dart:async';
import 'dart:io';

import 'eh_client.dart' show MangaException;
import 'manga_models.dart';

String? _cachedSystemProxy;
DateTime _cachedSystemProxyAt = DateTime.fromMillisecondsSinceEpoch(0);

bool isEhHost(String host) {
  final h = host.toLowerCase();
  return h == 'e-hentai.org' ||
      h.endsWith('.e-hentai.org') ||
      h == 'exhentai.org' ||
      h.endsWith('.exhentai.org') ||
      h == 'ehgt.org' ||
      h.endsWith('.ehgt.org') ||
      h.contains('hath.network') ||
      h.endsWith('.hath.network');
}

String _cleanProxy(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return '';
  // 支持 "http=127.0.0.1:7890;https=127.0.0.1:7890" 这种 Windows 写法。
  if (s.contains('=')) {
    final parts = s.split(';');
    for (final p in parts) {
      final kv = p.split('=');
      if (kv.length == 2 && (kv.first.trim().toLowerCase() == 'https' || kv.first.trim().toLowerCase() == 'http')) {
        s = kv.last.trim();
        if (kv.first.trim().toLowerCase() == 'http') break;
      }
    }
  }
  s = s.replaceFirst(RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://'), '');
  s = s.split('/').first.trim();
  return s;
}

/// 读取系统代理：Windows 注册表 Internet Settings / 环境变量。
String? _readSystemProxyEnv() {
  for (final key in ['HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy', 'ALL_PROXY', 'all_proxy']) {
    final v = Platform.environment[key];
    if (v != null && v.trim().isNotEmpty) return _cleanProxy(v);
  }
  return null;
}

Future<String?> resolveSystemProxy() async {
  final env = _readSystemProxyEnv();
  if (env != null && env.isNotEmpty) return env;
  if (!Platform.isWindows) return null;
  final now = DateTime.now();
  if (now.difference(_cachedSystemProxyAt) < const Duration(seconds: 5)) {
    return _cachedSystemProxy;
  }
  _cachedSystemProxyAt = now;
  try {
    final r = await Process.run(
      'reg',
      ['query', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings'],
      runInShell: false,
    ).timeout(const Duration(seconds: 2));
    final text = '${r.stdout}';
    final enabled = RegExp(r'ProxyEnable\s+REG_DWORD\s+0x([0-9a-fA-F]+)').firstMatch(text);
    if (enabled != null && int.parse(enabled.group(1)!, radix: 16) != 0) {
      final server = RegExp(r'ProxyServer\s+REG_SZ\s+(.+)').firstMatch(text);
      if (server != null) {
        _cachedSystemProxy = _cleanProxy(server.group(1)!);
        return _cachedSystemProxy;
      }
    }
    _cachedSystemProxy = null;
  } catch (_) {
    _cachedSystemProxy = null;
  }
  return _cachedSystemProxy;
}

/// 有些旧配置里的 localhost 代理可能已经不再运行。对本地代理做一次
/// 350ms 的 TCP 探测并短暂缓存结果，端口拒绝连接时自动回退直连，
/// 避免每个请求都先等一轮连接失败。远程代理保持不变。
final Map<String, DateTime> _deadLocalProxies = {};

bool _isLocalProxyHost(String proxy) {
  final host = proxy.toLowerCase().split(':').first;
  return host == 'localhost' || host == '127.0.0.1' || host == '::1' || host == '[::1]';
}

Future<bool> _isProxyReachable(String proxy) async {
  if (!_isLocalProxyHost(proxy)) return true;
  final deadUntil = _deadLocalProxies[proxy];
  if (deadUntil != null && DateTime.now().isBefore(deadUntil)) return false;
  final sep = proxy.lastIndexOf(':');
  if (sep <= 0) return true;
  var host = proxy.substring(0, sep);
  if (host.startsWith('[') && host.endsWith(']')) host = host.substring(1, host.length - 1);
  final port = int.tryParse(proxy.substring(sep + 1));
  if (port == null || port <= 0) return true;
  try {
    final socket = await Socket.connect(host, port, timeout: const Duration(milliseconds: 350));
    socket.destroy();
    _deadLocalProxies.remove(proxy);
    return true;
  } catch (_) {
    _deadLocalProxies[proxy] = DateTime.now().add(const Duration(seconds: 15));
    return false;
  }
}

/// 设置页代理地址为空 => 使用系统代理；填写后优先使用自定义地址。
/// 自定义代理端口未监听 / 无法连接时，不应直接掉到直连，而是回退到当前
/// 可用的系统代理（例如 Clash / VPN 的 127.0.0.1:7897），否则开了 VPN 也会失败。
Future<String?> resolveEffectiveProxy(MangaSettingsSnapshot snap) async {
  final custom = _cleanProxy(snap.proxyAddress);
  if (custom.isNotEmpty && await _isProxyReachable(custom)) {
    return custom;
  }
  final system = await resolveSystemProxy();
  if (system == null || system.isEmpty) return null;
  if (!await _isProxyReachable(system)) return null;
  return system;
}

String proxyDirectiveFor(String proxy, MangaSettingsSnapshot snap, String host) {
  if (proxy.isEmpty) return 'DIRECT';
  if (snap.perHostProxyRouting && !isEhHost(host)) return 'DIRECT';
  return 'PROXY $proxy';
}

Future<void> configureHttpClientProxy(
  HttpClient client,
  MangaSettingsSnapshot snap,
  String url,
) async {
  final host = Uri.tryParse(url)?.host ?? '';
  final proxy = await resolveEffectiveProxy(snap);
  if (proxy == null || proxy.isEmpty) {
    client.findProxy = (_) => 'DIRECT';
  } else {
    client.findProxy = (_) => proxyDirectiveFor(proxy, snap, host);
  }
}

/// 用于设置页/错误信息：不暴露代理凭据的简短描述。
Future<String> describeProxy(MangaSettingsSnapshot snap) async {
  final custom = _cleanProxy(snap.proxyAddress);
  final sys = await resolveSystemProxy();
  final sysUsable = sys != null && sys.isNotEmpty && await _isProxyReachable(sys);
  if (custom.isNotEmpty) {
    if (await _isProxyReachable(custom)) {
      return snap.perHostProxyRouting ? '自定义代理 $custom（仅 EH 域名）' : '自定义代理 $custom';
    }
    if (sysUsable) {
      return '自定义代理 $custom 不可用，已回退系统代理 $sys${snap.perHostProxyRouting ? '（仅 EH 域名）' : ''}';
    }
    return '自定义代理 $custom 不可用，且未检测到可用系统代理（当前将直连）';
  }
  if (sys == null || sys.isEmpty) return '未检测到系统代理（直连）';
  return snap.perHostProxyRouting ? '系统代理 $sys（仅 EH 域名）' : '系统代理 $sys';
}

Never throwNetworkError(Object e) {
  throw MangaException('网络连接失败：$e');
}
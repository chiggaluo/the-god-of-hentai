import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_config.dart';

enum DlsiteProxyStatus {
  disabled,
  unsupported,
  initializing,
  ready,
  failed,
}

/// 为 DLsite 单独维护一条日本东京出口线路。
///
/// DLsite 会对日本以外的 IP（以及部分云机房 IP）隐藏受限作品，表现为：
/// - 搜索不到某些作品；
/// - 打开详情页被重定向回首页；
/// - 页面提示「你的地理位置不能显示这个作品」。
///
/// 这里复用本机已安装的 Clash Verge / mihomo 内核：读取当前订阅配置，在临时
/// 工作目录启动一个仅本机可访问的独立代理进程，测试并选中可用的日本东京节点。
/// 代理只通过 [ProxyConfig.findProxyFor] 作用于 DLsite 域名，不会改动用户
/// 正在使用的 Clash 主进程或全局节点。
class DlsiteJpProxyService extends ChangeNotifier {
  DlsiteJpProxyService._();

  static final DlsiteJpProxyService instance = DlsiteJpProxyService._();

  static const _prefEnabledKey = 'dlsite_jp_proxy_enabled';
  static const _secret = 'hentai-god-dlsite-local';
  static const _testWorkUrl =
      'https://www.dlsite.com/maniax/work/=/product_id/RJ01225894.html';
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/148.0.0.0 Safari/537.36';

  bool _enabled = true;
  bool _initialized = false;
  DlsiteProxyStatus _status = DlsiteProxyStatus.disabled;
  String? _nodeName;
  String? _message;
  Future<void>? _pendingStart;
  Process? _process;
  Directory? _workDir;
  int _attemptToken = 0;

  bool get enabled => _enabled;
  DlsiteProxyStatus get status => _status;
  String? get nodeName => _nodeName;
  String? get message => _message;
  bool get isReady =>
      _status == DlsiteProxyStatus.ready && ProxyConfig.dlsiteProxyPort != null;
  bool get isSupported => Platform.isWindows;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_prefEnabledKey) ?? true;
    } catch (_) {
      _enabled = true;
    }
    if (!_enabled) {
      _setStatus(DlsiteProxyStatus.disabled);
      return;
    }
    if (!isSupported) {
      _setStatus(DlsiteProxyStatus.unsupported);
      return;
    }
    _setStatus(DlsiteProxyStatus.initializing);
    unawaited(ensureReady().catchError((_) {}));
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefEnabledKey, value);
    } catch (_) {
      // 偏好保存失败不影响本次会话生效。
    }
    if (!value) {
      _attemptToken++;
      await _stopWorker();
      ProxyConfig.setDlsiteProxyPort(null);
      _nodeName = null;
      _message = null;
      _setStatus(DlsiteProxyStatus.disabled);
      return;
    }
    if (!isSupported) {
      _setStatus(DlsiteProxyStatus.unsupported);
      return;
    }
    _setStatus(DlsiteProxyStatus.initializing);
    await ensureReady();
  }

  Future<void> retry() async {
    if (!_enabled) return;
    if (!isSupported) {
      _setStatus(DlsiteProxyStatus.unsupported);
      return;
    }
    _attemptToken++;
    await _stopWorker();
    ProxyConfig.setDlsiteProxyPort(null);
    _setStatus(DlsiteProxyStatus.initializing);
    await ensureReady();
  }

  /// 供 DLsite 网络请求调用：确保独立日本线路已启动并设置好本地代理端口。
  Future<void> ensureReady() async {
    if (!_initialized) await initialize();
    if (!_enabled) return;
    if (!isSupported) {
      if (_status != DlsiteProxyStatus.unsupported) {
        _setStatus(DlsiteProxyStatus.unsupported);
      }
      return;
    }
    if (ProxyConfig.dlsiteProxyPort != null) return;
    if (_pendingStart != null) {
      await _pendingStart;
      return;
    }
    // 失败后不自动无限重试，避免每次搜索都卡在 12 秒等待；由设置页「重新检测」恢复。
    if (_status == DlsiteProxyStatus.failed) return;
    final completer = Completer<void>();
    _pendingStart = completer.future;
    try {
      await _startOrReuseWorker();
    } finally {
      _pendingStart = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<void> _startOrReuseWorker() async {
    final token = ++_attemptToken;
    _setStatus(DlsiteProxyStatus.initializing, message: '正在检测本机 Clash Verge 配置…');
    final workDir = await _resolveWorkDir();
    _workDir = workDir;

    // 先尝试复用上次启动的独立代理进程。
    final meta = await _readMeta(workDir);
    if (meta != null && await _probeWorker(meta)) {
      if (token != _attemptToken) return;
      await _selectNode(meta, workDir);
      return;
    }

    await _stopWorker();
    final corePath = _findClashCore();
    if (corePath == null) {
      _setStatus(
        DlsiteProxyStatus.failed,
        message: '未找到 Clash Verge / mihomo 内核，请先安装并启动 Clash Verge',
      );
      return;
    }
    final profilePath = _findActiveProfile();
    if (profilePath == null) {
      _setStatus(
        DlsiteProxyStatus.failed,
        message: '未找到 Clash Verge 订阅配置',
      );
      return;
    }

    final apiPort = await _findFreePort();
    final mixedPort = await _findFreePort();
    final configFile = File(p.join(workDir.path, 'config.yaml'));
    try {
      final raw = await File(profilePath).readAsString();
      final derived = _deriveConfig(raw, mixedPort: mixedPort, apiPort: apiPort);
      await configFile.writeAsString(derived, flush: true);
      await _prepareGeoData(corePath, workDir);
    } catch (e) {
      _setStatus(DlsiteProxyStatus.failed, message: '生成日本线路配置失败：$e');
      return;
    }
    if (token != _attemptToken) return;

    try {
      final process = await Process.start(
        corePath,
        ['-f', configFile.path, '-d', workDir.path],
        workingDirectory: workDir.path,
        runInShell: false,
      );
      _process = process;
      process.stdout.listen((_) {});
      process.stderr.listen((_) {});
      unawaited(process.exitCode.then((_) {
        if (_process == process) {
          _process = null;
          ProxyConfig.setDlsiteProxyPort(null);
          if (_enabled && _status == DlsiteProxyStatus.ready) {
            _setStatus(
              DlsiteProxyStatus.failed,
              message: '日本线路进程已退出，点击「重新检测」可恢复',
            );
          }
        }
      }));
    } catch (e) {
      _setStatus(DlsiteProxyStatus.failed, message: '启动日本线路失败：$e');
      return;
    }

    final meta2 = _WorkerMeta(
      pid: _process?.pid ?? 0,
      apiPort: apiPort,
      mixedPort: mixedPort,
      node: '',
    );
    final started = await _waitForApi(apiPort);
    if (!started || token != _attemptToken) {
      await _stopWorker();
      if (token == _attemptToken) {
        _setStatus(DlsiteProxyStatus.failed, message: '日本线路启动超时');
      }
      return;
    }
    await _writeMeta(workDir, meta2);
    if (token != _attemptToken) return;
    await _selectNode(meta2, workDir);
  }

  /// 选择并验证可用的日本东京节点。
  Future<void> _selectNode(
    _WorkerMeta meta,
    Directory workDir,
  ) async {
    final token = _attemptToken;
    _setStatus(DlsiteProxyStatus.initializing, message: '正在检测日本线路节点…');

    List<String> candidates = const [];
    try {
      final proxies = await _apiJson(meta.apiPort, 'GET', '/proxies');
      final global = (proxies?['proxies'] as Map?) ?['GLOBAL'] as Map?;
      final allRaw = global?['all'];
      if (allRaw is List) {
        final all = allRaw.map((e) => e.toString()).toList();
        final tokyo = all
            .where(
              (name) =>
                  (name.contains('东京') ||
                      name.contains('東京') ||
                      name.toLowerCase().contains('tokyo')) &&
                  !name.toUpperCase().contains('AWS'),
            )
            .toList();
        final japan = all
            .where(
              (name) =>
                  (name.contains('日本') ||
                      name.toLowerCase().contains('japan') ||
                      RegExp(r'(^|[^A-Za-z])JP([^A-Za-z]|$)').hasMatch(name)) &&
                  !name.toUpperCase().contains('AWS'),
            )
            .toList();
        candidates = <String>{...tokyo, ...japan}.toList();
      }
    } catch (e) {
      _message = '读取节点列表失败：$e';
    }

    if (candidates.isEmpty) {
      await _stopWorker();
      ProxyConfig.setDlsiteProxyPort(null);
      _setStatus(
        DlsiteProxyStatus.failed,
        message: 'Clash 订阅中没有可用的日本东京节点',
      );
      return;
    }

    Object? lastError;
    final tryCount = min(candidates.length, 4);
    for (var i = 0; i < tryCount; i++) {
      if (token != _attemptToken) return;
      final node = candidates[i];
      try {
        await _apiRequest(
          meta.apiPort,
          'PUT',
          '/proxies/GLOBAL',
          body: {'name': node},
        );
        await Future<void>.delayed(const Duration(milliseconds: 350));
        final ok = await _testFullAccess(meta.mixedPort);
        if (ok) {
          if (token != _attemptToken) return;
          _nodeName = node;
          _message = null;
          ProxyConfig.setDlsiteProxyPort(meta.mixedPort);
          await _updateMetaNode(workDir, meta, node);
          _setStatus(DlsiteProxyStatus.ready);
          return;
        }
        lastError = '该节点仍被 DLsite 限制';
      } catch (e) {
        lastError = e;
      }
    }

    // 所有候选都没通过全量检测时，不再把请求导向坏掉的代理端口（会导致
// DLsite 页面和封面图全部 SSL 握手失败）。这里关闭独立线路端口，让
// DLsite 请求和图片统一回退到系统/手动代理。
    final fallback = candidates.first;
    await _stopWorker();
    ProxyConfig.setDlsiteProxyPort(null);
    _nodeName = fallback;
    _setStatus(
      DlsiteProxyStatus.failed,
      message:
          '日本节点全量检测未通过（${lastError ?? '未知错误'}），已自动改用系统代理，可在设置中重新检测',
    );
  }

  Future<bool> _testFullAccess(int proxyPort) async {
    final client = HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 8);
      client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
      final request = await client
          .getUrl(Uri.parse(_testWorkUrl))
          .timeout(const Duration(seconds: 8));
      request.followRedirects = true;
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'ja,en;q=0.8');
      request.headers.set(HttpHeaders.cookieHeader, 'adultchecked=1; locale=ja-jp');
      final response = await request.close().timeout(const Duration(seconds: 12));
      await response.drain<void>();
      if (response.statusCode != HttpStatus.ok) return false;
      for (final redirect in response.redirects) {
        if (redirect.location.path.toLowerCase().contains('/home')) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  String _deriveConfig(
    String raw, {
    required int mixedPort,
    required int apiPort,
  }) {
    var text = raw;
    text = _replaceOrPrepend(
      text,
      RegExp(r'^mixed-port:.*$', multiLine: true),
      'mixed-port: $mixedPort',
    );
    text = _replaceOrPrepend(
      text,
      RegExp(r'^external-controller:.*$', multiLine: true),
      "external-controller: '127.0.0.1:$apiPort'",
    );
    text = _replaceOrPrepend(
      text,
      RegExp(r'^secret:.*$', multiLine: true),
      "secret: '$_secret'",
    );
    text = _replaceOrPrepend(
      text,
      RegExp(r'^mode:.*$', multiLine: true),
      'mode: global',
    );
    if (!RegExp(
      r'^geodata-mode:',
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(text)) {
      text = 'geodata-mode: true\n$text';
    }
    // 独立实例不需要接管系统 TUN，避免与正在运行的 Clash Verge 冲突。
    text = _disableTunBlock(text);
    return text;
  }

  String _disableTunBlock(String text) {
    final lines = text.split('\n');
    var inTun = false;
    var tunIndent = 0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmed = line.trimLeft();
      final indent = line.length - trimmed.length;
      if (!inTun) {
        if (RegExp(r'^tun:\s*$', caseSensitive: false).hasMatch(trimmed)) {
          inTun = true;
          tunIndent = indent;
        }
        continue;
      }
      if (trimmed.isEmpty) continue;
      if (indent <= tunIndent) {
        inTun = false;
        if (RegExp(r'^tun:\s*$', caseSensitive: false).hasMatch(trimmed)) {
          inTun = true;
          tunIndent = indent;
        }
        continue;
      }
      if (RegExp(r'^enable:\s*true\s*$', caseSensitive: false).hasMatch(trimmed)) {
        lines[i] = '${line.substring(0, indent)}enable: false';
      }
    }
    return lines.join('\n');
  }

  String _replaceOrPrepend(String text, RegExp pattern, String replacement) {
    if (pattern.hasMatch(text)) {
      return text.replaceFirst(pattern, replacement);
    }
    return '$replacement\n$text';
  }

  Future<void> _prepareGeoData(String corePath, Directory workDir) async {
    final resourcesDir = p.join(p.dirname(corePath), 'resources');
    for (final name in ['geoip.dat', 'geosite.dat']) {
      final target = File(p.join(workDir.path, name));
      final source = File(p.join(resourcesDir, name));
      if (!await source.exists()) continue;
      if (await target.exists() && await target.length() == await source.length()) {
        continue;
      }
      await source.copy(target.path);
    }
  }

  String? _findClashCore() {
    final candidates = <String>[];
    final env = Platform.environment;
    for (final key in [
      'CLASH_VERGE_HOME',
      'CLASH_VERGE_DIR',
      'DLSITE_CLASH_CORE_DIR',
    ]) {
      final value = env[key];
      if (value != null && value.isNotEmpty) {
        candidates.add(p.join(value, 'verge-mihomo.exe'));
        candidates.add(p.join(value, 'verge-mihomo-alpha.exe'));
      }
    }
    if (Platform.isWindows) {
      final drives = <String>{};
      final systemDrive = env['SystemDrive']?.trim();
      if (systemDrive != null && systemDrive.isNotEmpty) drives.add(systemDrive);
      for (var code = 'A'.codeUnitAt(0); code <= 'Z'.codeUnitAt(0); code++) {
        final drive = '${String.fromCharCode(code)}:';
        try {
          if (Directory('$drive\\').existsSync()) drives.add(drive);
        } catch (_) {
          // 忽略不存在或无权限访问的盘符。
        }
      }
      for (final drive in drives) {
        final root = '$drive\\';
        candidates.add(p.join(root, 'Clash Verge', 'verge-mihomo.exe'));
        candidates.add(p.join(root, 'Clash Verge', 'verge-mihomo-alpha.exe'));
      }
    }
    candidates.addAll([
      if (env['LOCALAPPDATA'] != null)
        p.join(env['LOCALAPPDATA']!, 'Programs', 'Clash Verge', 'verge-mihomo.exe'),
      if (env['ProgramFiles'] != null)
        p.join(env['ProgramFiles']!, 'Clash Verge', 'verge-mihomo.exe'),
      if (env['ProgramFiles(x86)'] != null)
        p.join(env['ProgramFiles(x86)']!, 'Clash Verge', 'verge-mihomo.exe'),
    ]);
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  String? _findActiveProfile() {
    final appData = Platform.environment['APPDATA'];
    if (appData == null) return null;
    final dir = Directory(
      p.join(appData, 'io.github.clash-verge-rev.clash-verge-rev'),
    );
    if (!dir.existsSync()) return null;
    try {
      final profilesYaml = File(p.join(dir.path, 'profiles.yaml'));
      if (profilesYaml.existsSync()) {
        final content = profilesYaml.readAsStringSync();
        final match = RegExp(
          r'^current:\s*([^\s#]+)',
          multiLine: true,
        ).firstMatch(content);
        if (match != null) {
          final uid = match
            .group(1)!
            .trim()
            .replaceAll('"', '')
            .replaceAll("'", '');
          final profile = File(p.join(dir.path, 'profiles', '$uid.yaml'));
          if (profile.existsSync()) return profile.path;
        }
      }
      final merged = File(p.join(dir.path, 'clash-verge.yaml'));
      if (merged.existsSync()) return merged.path;
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<Directory> _resolveWorkDir() async {
    try {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      final dir = Directory(p.join(exeDir, 'dlsite_jp_proxy'));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } catch (_) {
      final temp = await getTemporaryDirectory();
      final dir = Directory(p.join(temp.path, 'dlsite_jp_proxy'));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
  }

  Future<int> _findFreePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  Future<void> _stopWorker() async {
    final process = _process;
    _process = null;
    if (process != null) {
      try {
        process.kill();
      } catch (_) {}
    }
    final dir = _workDir;
    if (dir != null) {
      final meta = await _readMeta(dir);
      if (meta != null && meta.pid > 0 && meta.pid != process?.pid) {
        try {
          Process.killPid(meta.pid);
        } catch (_) {}
      }
    }
  }

  Future<bool> _probeWorker(_WorkerMeta meta) async {
    if (meta.pid <= 0 || meta.mixedPort <= 0 || meta.apiPort <= 0) return false;
    try {
      final version = await _apiJson(meta.apiPort, 'GET', '/version');
      if (version == null) return false;
      return await _testFullAccess(meta.mixedPort);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _waitForApi(int apiPort) async {
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      try {
        final version = await _apiJson(apiPort, 'GET', '/version');
        if (version != null) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<Map<String, dynamic>?> _apiJson(
    int port,
    String method,
    String path,
  ) async {
    final raw = await _apiRequest(port, method, path);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  Future<String?> _apiRequest(
    int port,
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client
          .openUrl(method, Uri.parse('http://127.0.0.1:$port$path'))
          .timeout(const Duration(seconds: 4));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_secret');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(const Duration(seconds: 4));
      final text = await utf8.decoder.bind(response).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('HTTP ${response.statusCode}: $text');
      }
      return text;
    } finally {
      client.close(force: true);
    }
  }

  Future<_WorkerMeta?> _readMeta(Directory dir) async {
    try {
      final file = File(p.join(dir.path, 'worker_meta.json'));
      if (!await file.exists()) return null;
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return _WorkerMeta(
        pid: (map['pid'] as num?)?.toInt() ?? 0,
        apiPort: (map['apiPort'] as num?)?.toInt() ?? 0,
        mixedPort: (map['mixedPort'] as num?)?.toInt() ?? 0,
        node: '${map['node'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeMeta(Directory dir, _WorkerMeta meta) async {
    try {
      await File(p.join(dir.path, 'worker_meta.json')).writeAsString(
        jsonEncode({
          'pid': meta.pid,
          'apiPort': meta.apiPort,
          'mixedPort': meta.mixedPort,
          'node': meta.node,
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<void> _updateMetaNode(
    Directory dir,
    _WorkerMeta meta,
    String node,
  ) async {
    await _writeMeta(
      dir,
      _WorkerMeta(
        pid: meta.pid,
        apiPort: meta.apiPort,
        mixedPort: meta.mixedPort,
        node: node,
      ),
    );
  }

  void _setStatus(DlsiteProxyStatus status, {String? message}) {
    _status = status;
    _message = message;
    notifyListeners();
  }
}

class _WorkerMeta {
  final int pid;
  final int apiPort;
  final int mixedPort;
  final String node;

  const _WorkerMeta({
    required this.pid,
    required this.apiPort,
    required this.mixedPort,
    required this.node,
  });
}
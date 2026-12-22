import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:real_liquid_glass/real_liquid_glass.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'src/services/account_database.dart';
import 'src/services/cache_service.dart';
import 'src/services/download_service.dart';
import 'src/services/dlsite_jp_proxy_service.dart';
import 'src/services/log_service.dart';
import 'src/services/proxy_config.dart';
import 'src/services/storage_service.dart';
import 'src/services/subtitle_library_service.dart';

bool _kikoInitialized = false;

void _setEnv(String key, String value) {
  if (Platform.isWindows) {
    final keyNative = key.toNativeUtf16();
    final valueNative = value.toNativeUtf16();
    try {
      final setEnvironmentVariable = ffi.DynamicLibrary.open('kernel32.dll')
          .lookupFunction<
        ffi.Int32 Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>),
        int Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>)
      >('SetEnvironmentVariableW');
      setEnvironmentVariable(keyNative, valueNative);
    } finally {
      calloc.free(keyNative);
      calloc.free(valueNative);
    }
  } else if (Platform.isMacOS || Platform.isLinux) {
    final keyNative = key.toNativeUtf8();
    final valueNative = value.toNativeUtf8();
    try {
      final setenv = ffi.DynamicLibrary.process().lookupFunction<
        ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>, ffi.Int32),
        int Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>, int)
      >('setenv');
      setenv(keyNative, valueNative, 1);
    } finally {
      calloc.free(keyNative);
      calloc.free(valueNative);
    }
  }
}

Future<void> _configureMpv() async {
  if (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final passthrough = prefs.getBool('audio_passthrough_enabled') ?? false;
    final httpProxyUrl = ProxyConfig.httpProxyUrl;
    final httpsProxyUrl = ProxyConfig.httpsProxyUrl;
    final hasProxy = httpProxyUrl != null || httpsProxyUrl != null;

    if (hasProxy) {
      if (httpProxyUrl != null) {
        _setEnv('http_proxy', httpProxyUrl);
        _setEnv('HTTP_PROXY', httpProxyUrl);
      }
      if (httpsProxyUrl != null) {
        _setEnv('https_proxy', httpsProxyUrl);
        _setEnv('HTTPS_PROXY', httpsProxyUrl);
      }
      // libcurl（libmpv 的 HTTP 后端）只认逗号分隔的 no_proxy；空格分隔会被
      // 当成一个主机名，导致本机 127.0.0.1 播放流被错误送进系统代理。
      const noProxy = 'localhost,127.0.0.1,::1,[::1],0.0.0.0';
      _setEnv('no_proxy', noProxy);
      _setEnv('NO_PROXY', noProxy);
      LogService.instance.captureOutput(
        '[Audio] Native proxy configured: http=$httpProxyUrl https=$httpsProxyUrl',
      );
    } else {
      _setEnv('no_proxy', '*');
      _setEnv('NO_PROXY', '*');
    }

    Directory configDir;
    if (Platform.isWindows) {
      configDir = Directory(
        p.join(p.dirname(Platform.resolvedExecutable), 'portable_config'),
      );
    } else {
      final appSupportDir = await getApplicationSupportDirectory();
      configDir = Directory(p.join(appSupportDir.path, 'mpv_config'));
    }
    if (!await configDir.exists()) {
      await configDir.create(recursive: true);
    }
    final configFile = File(p.join(configDir.path, 'mpv.conf'));
    _setEnv('MPV_HOME', configDir.path);

    if (passthrough) {
      final content = Platform.isWindows
          ? '''
ao=wasapi
audio-exclusive=yes
audio-spdif=ac3,dts,eac3
volume-max=400
log-file=mpv_debug.log
msg-level=all=v
video=no
sub-auto=no
'''
          : Platform.isLinux
          ? '''
audio-spdif=ac3,dts,eac3
volume-max=400
log-file=${p.join(configDir.path, 'mpv_debug.log')}
msg-level=all=v
video=no
sub-auto=no
'''
          : '''
ao=coreaudio
audio-exclusive=yes
audio-spdif=ac3,dts,eac3
volume-max=400
log-file=${p.join(configDir.path, 'mpv_debug.log')}
msg-level=all=v
video=no
sub-auto=no
''';
      await configFile.writeAsString(content);
    } else {
      final logFile = Platform.isWindows
          ? 'mpv_debug.log'
          : p.join(configDir.path, 'mpv_debug.log');
      await configFile.writeAsString('''
volume-max=400
log-file=$logFile
msg-level=all=v
video=no
sub-auto=no
''');
    }
  } catch (e) {
    LogService.instance.captureOutput('[Audio] Error configuring mpv: $e');
  }
}

/// 初始化从 KikoFlu 移植过来的音频模块；重复调用安全。
/// 顺序尽量与原版 KikoFlu 的 main() 保持一致，尤其是代理和登录态恢复。
Future<void> initKikoAudio() async {
  if (_kikoInitialized) return;
  _kikoInitialized = true;

  await ProxyConfig.init();
  HttpOverrides.global = KikoFluHttpOverrides();
  setupLogCapture();
  LogService.instance.captureOutput(
    '[Proxy] mode=${ProxyConfig.mode.name} http=${ProxyConfig.httpProxyUrl} https=${ProxyConfig.httpsProxyUrl}',
  );
  unawaited(
    DlsiteJpProxyService.instance.initialize().catchError((Object e) {
      LogService.instance.captureOutput('[DLsiteProxy] 初始化失败: $e');
    }),
  );

  // 把音频模块运行日志镜像到临时文件，方便排查网络/播放问题。
  // 已定位并修复启动期存储初始化失败问题，不再周期性落盘大量请求日志。

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    try {
      await _configureMpv();
    } catch (e, st) {
      LogService.instance.error('配置 mpv 失败: $e\n$st', tag: 'Init');
    }
    try {
      JustAudioMediaKit.ensureInitialized();
    } catch (e, st) {
      LogService.instance.error('初始化 media_kit 失败: $e\n$st', tag: 'Init');
    }
  }
  if (Platform.isWindows || Platform.isLinux) {
    try {
      sqfliteFfiInit();
      databaseFactory = createDatabaseFactoryFfi(ffiInit: sqfliteFfiInit);
    } catch (e, st) {
      LogService.instance.error('初始化 sqflite 失败: $e\n$st', tag: 'Init');
    }
  }

  // 与 KikoFlu 共用同一个数据目录，旧软件里的本地收藏可以直接读取。
  try {
    final appDocDir = await getApplicationDocumentsDirectory();
    final hivePath = p.join(appDocDir.path, 'KikoFlu');
    LogService.instance.captureOutput('[Init] Hive path: $hivePath');
    await Hive.initFlutter(hivePath);
    LogService.instance.captureOutput('[Init] Hive initialized');
  } catch (e, st) {
    LogService.instance.error('初始化 Hive 失败: $e\n$st', tag: 'Init');
  }
  try {
    await StorageService.init();
    LogService.instance.captureOutput('[Init] StorageService initialized');
  } catch (e, st) {
    LogService.instance.error('初始化 StorageService 失败: $e\n$st', tag: 'Init');
  }

  unawaited(
    SubtitleLibraryService.ensureInitialized().catchError((Object e) {
      LogService.instance.captureOutput(
        '[SubtitleLibrary] 字幕路径检查未完成，可在字幕库重试: $e',
      );
    }),
  );

  await AccountDatabase.instance.database;

  CacheService.checkAndCleanCache(force: true).catchError((e) {
    LogService.instance.captureOutput('[Cache] 启动时检查缓存失败: $e');
  });

  await DownloadService.instance.initialize();
  await LiquidGlass.capabilities();
}
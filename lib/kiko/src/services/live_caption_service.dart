import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/audio_track.dart';
import '../models/work.dart';
import 'log_service.dart';

/// 桌面端 Live Caption（Windows Live Captions + LiveCaptions Translator）联动。
///
/// 规则：
/// - 自带中文字幕的作品（例如标题/标记带“简体中文版”“繁體中文版”，
///   或 ASMR.one 的 hasSubtitle=true）：不启动，并停止由本功能打开的进程。
/// - 无字幕的日语原版作品：自动启动 LiveCaptionsTranslator（其会自动拉起
///   Windows Live Captions 进行实时识别与日译中）。
/// - 仅桌面端生效（iOS 不调用本服务）。
class LiveCaptionService {
  static final LiveCaptionService instance = LiveCaptionService._();

  LiveCaptionService._();

  static const String _translatorExeName = 'LiveCaptionsTranslator.exe';
  static const String _translatorPathConfigFileName =
      'live_caption_translator_path.txt';
  static const String _windowsLiveCaptionsPath =
      r'C:\Windows\System32\LiveCaptions.exe';

  /// 查找 LiveCaptionsTranslator 的可执行文件。
  ///
  /// 不把任何本机目录写死在源码里，按以下顺序查找：
  /// 1. 环境变量 `LIVECAPTIONS_TRANSLATOR_PATH`（exe 完整路径）；
  /// 2. 环境变量 `LIVECAPTIONS_TRANSLATOR_DIR` / `LIVE_CAPTIONS_TRANSLATOR_DIR`；
  /// 3. 程序目录下 `userdata/live_caption_translator_path.txt`（目录或 exe 路径）；
  /// 4. 程序目录旁的 `LiveCaptionsTranslator/`、`LiveCaptionTranslator/`、`tools/LiveCaptionsTranslator/`；
  /// 5. PATH 中的 `LiveCaptionsTranslator.exe`。
  File? _resolveTranslatorExe() {
    final env = Platform.environment;
    final explicitPath = env['LIVECAPTIONS_TRANSLATOR_PATH']?.trim();
    if (explicitPath != null && explicitPath.isNotEmpty) {
      final file = File(explicitPath);
      if (file.existsSync()) return file;
    }

    final dirs = <String>[];
    for (final key in const [
      'LIVECAPTIONS_TRANSLATOR_DIR',
      'LIVE_CAPTIONS_TRANSLATOR_DIR',
    ]) {
      final value = env[key]?.trim();
      if (value != null && value.isNotEmpty) dirs.add(value);
    }

    final exeDir = File(Platform.resolvedExecutable).parent.path;
    dirs.addAll([
      p.join(exeDir, 'LiveCaptionsTranslator'),
      p.join(exeDir, 'LiveCaptionTranslator'),
      p.join(exeDir, 'tools', 'LiveCaptionsTranslator'),
    ]);

    for (final configFile in [
      File(p.join(exeDir, 'userdata', _translatorPathConfigFileName)),
      File(p.join(exeDir, _translatorPathConfigFileName)),
    ]) {
      try {
        if (!configFile.existsSync()) continue;
        for (final rawLine in configFile.readAsLinesSync()) {
          final line = rawLine.trim();
          if (line.isEmpty || line.startsWith('#')) continue;
          if (line.toLowerCase().endsWith('.exe')) {
            final file = File(line);
            if (file.existsSync()) return file;
          } else {
            dirs.add(line);
          }
        }
      } catch (_) {
        // 配置不可读时忽略，继续尝试其他位置。
      }
    }

    try {
      final result = Process.runSync(
        'where',
        [_translatorExeName],
        runInShell: true,
      );
      if (result.exitCode == 0) {
        for (final line in '${result.stdout}'.split(RegExp(r'[\r\n]+'))) {
          final path = line.trim();
          if (path.isEmpty) continue;
          final file = File(path);
          if (file.existsSync()) return file;
        }
      }
    } catch (_) {
      // PATH 查找失败不影响后续兜底。
    }

    for (final dir in dirs) {
      final file = File(p.join(dir, _translatorExeName));
      if (file.existsSync()) return file;
    }
    return null;
  }

  static final RegExp _chineseSubtitlePattern = RegExp(
    r'(简体中文版|簡體中文版|繁体中文版|繁體中文版|简中版|繁中版|简中|繁中|中文版|中文字幕|中国語版|中文翻譯|中文翻译|chinese\s*sub(?:title|s)?|subbed)',
    caseSensitive: false,
  );

  bool _active = false;
  Future<void> _queue = Future<void>.value();
  final _log = LogService.instance;

  /// 判断标题/文本里是否带中文字幕版本标记。
  static bool hasChineseSubtitleHint(String? text) {
    if (text == null || text.trim().isEmpty) return false;
    return _chineseSubtitlePattern.hasMatch(text);
  }

  /// 判断本次播放是否自带中文字幕。
  ///
  /// 只要命中任意一个条件就视为有字幕：
  /// - ASMR.one / 离线作品的 `hasSubtitle == true`；
  /// - 作品标题带“简体中文版 / 繁體中文版”等标记；
  /// - 音轨标题带中文字幕提示，或已有本地字幕目录/字幕文件路径。
  static bool hasBuiltInSubtitle({
    Work? work,
    List<AudioTrack>? tracks,
    String? title,
  }) {
    if (work?.hasSubtitle == true) return true;
    if (hasChineseSubtitleHint(work?.title)) return true;
    if (hasChineseSubtitleHint(title)) return true;
    if (tracks != null) {
      for (final track in tracks) {
        if ((track.subtitleWorkDirPath ?? '').trim().isNotEmpty) {
          return true;
        }
        if (hasChineseSubtitleHint(track.title)) return true;
      }
    }
    return false;
  }

  /// 播放一个音声作品时同步 Live Caption。
  Future<void> syncForPlayback({required bool hasBuiltInSubtitle}) {
    if (!_isDesktopPlatform) return Future<void>.value();
    return _enqueue(() async {
      if (hasBuiltInSubtitle) {
        await _stopInternal();
      } else {
        await _startInternal();
      }
    });
  }

  /// 停止播放 / 清除队列时关闭 Live Caption（仅关闭桌面端进程）。
  Future<void> stop() {
    if (!_isDesktopPlatform) return Future<void>.value();
    return _enqueue(_stopInternal);
  }

  bool get _isDesktopPlatform =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _queue.then((_) => action()).catchError((Object error) {
      _log.captureOutput('[LiveCaption] operation failed: $error');
    });
    _queue = next;
    return next;
  }

  Future<void> _startInternal() async {
    if (_active) return;

    if (Platform.isWindows) {
      final translatorRunning = await _isProcessRunning(
        'LiveCaptionsTranslator.exe',
      );
      if (translatorRunning) {
        _active = true;
        _log.captureOutput('[LiveCaption] translator already running, reuse');
        return;
      }
      final translatorFile = _resolveTranslatorExe();
      if (translatorFile != null) {
        try {
          await Process.start(
            translatorFile.path,
            const <String>[],
            workingDirectory: translatorFile.parent.path,
            mode: ProcessStartMode.detached,
          );
          _active = true;
          _log.captureOutput('[LiveCaption] started translator');
          return;
        } catch (e) {
          _log.captureOutput('[LiveCaption] failed to start translator: $e');
        }
      }

      // 兜底：至少拉起 Windows 系统 Live Captions。
      final liveCaptionsFile = File(_windowsLiveCaptionsPath);
      if (await liveCaptionsFile.exists()) {
        if (!await _isProcessRunning('LiveCaptions.exe')) {
          try {
            await Process.start(
              liveCaptionsFile.path,
              const <String>[],
              mode: ProcessStartMode.detached,
            );
          } catch (e) {
            _log.captureOutput('[LiveCaption] failed to start LiveCaptions: $e');
          }
        }
        _active = true;
      }
      return;
    }

    // macOS / Linux 目前没有接入系统级 Live Caption，保持安全空操作。
    _active = false;
  }

  Future<void> _stopInternal() async {
    if (!_active) return;
    if (Platform.isWindows) {
      await _killProcess('LiveCaptionsTranslator.exe');
      await _killProcess('LiveCaptions.exe');
      _log.captureOutput('[LiveCaption] stopped');
    }
    _active = false;
  }

  Future<bool> _isProcessRunning(String imageName) async {
    try {
      final result = await Process.run('tasklist', [
        '/FI',
        'IMAGENAME eq $imageName',
        '/NH',
      ]);
      final output = '${result.stdout}'.toLowerCase();
      return output.contains(imageName.toLowerCase());
    } catch (_) {
      return false;
    }
  }

  Future<void> _killProcess(String imageName) async {
    if (!await _isProcessRunning(imageName)) return;
    try {
      await Process.run('taskkill', ['/IM', imageName, '/F']);
    } catch (e) {
      _log.captureOutput('[LiveCaption] failed to kill $imageName: $e');
    }
  }
}
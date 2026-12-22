import 'dart:async';
import 'dart:io';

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

  static const String _translatorExePath =
      r'C:\Tools\LiveCaptionsTranslator\LiveCaptionsTranslator.exe';
  static const String _windowsLiveCaptionsPath =
      r'C:\Windows\System32\LiveCaptions.exe';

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
      final translatorFile = File(_translatorExePath);
      if (await translatorFile.exists()) {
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
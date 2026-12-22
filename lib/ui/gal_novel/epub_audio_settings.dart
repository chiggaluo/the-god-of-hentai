import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// EPUB 阅读器内嵌音频的全局播放速度设置。
///
/// 独立于音声/视频模块的倍速设置，只作用于小说阅读器里的 `<audio>` 卡片。
/// 修改后会立刻通知正在打开的阅读器，并持久化到本机偏好。
class EpubAudioSettings {
  EpubAudioSettings._();

  static const String prefsKey = 'epub_audio_playback_speed';
  static const double defaultSpeed = 1.0;
  static const List<double> speeds = [1.0, 1.25, 1.5, 1.75, 2.0];

  static final ValueNotifier<double> speed = ValueNotifier<double>(
    defaultSpeed,
  );

  static Future<void>? _loadFuture;

  static Future<void> ensureLoaded() => _loadFuture ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      speed.value = normalize(prefs.getDouble(prefsKey));
    } catch (_) {
      // 偏好读取失败时保持默认 1.0x。
    }
  }

  static double normalize(double? value) {
    if (value == null) return defaultSpeed;
    for (final option in speeds) {
      if ((option - value).abs() < 0.001) return option;
    }
    return defaultSpeed;
  }

  static Future<void> setSpeed(double value) async {
    await ensureLoaded();
    final normalized = normalize(value);
    if (speed.value != normalized) {
      speed.value = normalized;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(prefsKey, normalized);
    } catch (_) {
      // 写入失败不影响本次会话内生效。
    }
  }

  static String label(double value) {
    final normalized = normalize(value);
    if (normalized == normalized.roundToDouble()) {
      return '${normalized.toInt()}.0×';
    }
    return '${normalized.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')}×';
  }

  @visibleForTesting
  static void resetForTest() {
    _loadFuture = null;
    speed.value = defaultSpeed;
  }
}
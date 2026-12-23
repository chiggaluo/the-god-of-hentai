/// 音声板块的媒体地址分类工具。
///
/// 音声板块的媒体既可能是 MP3/WAV 等纯音频，也可能是页面直接给出的 MP4
/// 等视频。播放器分流必须以实际媒体地址的扩展名为准：纯音频一律交给音频
/// 播放器，视频及其他媒体再交给内置视频播放器。这里的判断不依赖网络请求，
/// 点击时即可完成。
class VideoUrlUtils {
  const VideoUrlUtils._();

  static const List<String> audioExtensions = [
    '.mp3',
    '.wav',
    '.flac',
    '.m4a',
    '.m4b',
    '.aac',
    '.ogg',
    '.oga',
    '.opus',
    '.wma',
    '.aiff',
    '.aif',
    '.alac',
    '.ape',
    '.amr',
    '.caf',
    '.mid',
    '.midi',
  ];

  static const List<String> videoExtensions = [
    '.mp4',
    '.mkv',
    '.avi',
    '.mov',
    '.wmv',
    '.flv',
    '.webm',
    '.m4v',
    '.3gp',
    '.mpeg',
    '.mpg',
    '.ts',
    '.m2ts',
    '.mts',
    '.rm',
    '.rmvb',
    '.vob',
    '.ogv',
  ];

  static const Set<String> _urlHintKeys = {
    'file',
    'filename',
    'name',
    'src',
    'url',
    'path',
    'download',
  };

  static bool isAudioUrl(String? raw) =>
      _matchesExtension(raw, audioExtensions);

  static bool isVideoUrl(String? raw) =>
      _matchesExtension(raw, videoExtensions);

  /// 决定是否使用内置视频播放器。
  ///
  /// 扩展名明确是音频（MP3/WAV/FLAC/M4A 等）时始终返回 false，即使上游
  /// 元数据把作品误标成了视频；扩展名明确是视频时返回 true；无扩展名的
  /// 流媒体地址再回退到上游判断。
  static bool shouldUseVideoPlayer(
    String? raw, {
    required bool fallbackIsVideo,
  }) {
    if (isAudioUrl(raw)) return false;
    if (isVideoUrl(raw)) return true;
    return fallbackIsVideo;
  }

  static bool _matchesExtension(String? raw, List<String> extensions) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return false;

    final uri = Uri.tryParse(value);
    String path = uri?.path ?? value;
    if (path.isEmpty) path = value;

    if (_hasExtension(path, extensions)) return true;
    if (uri == null) return false;

    for (final entry in uri.queryParameters.entries) {
      final key = entry.key.toLowerCase();
      if (_urlHintKeys.contains(key) &&
          _hasExtension(entry.value, extensions)) {
        return true;
      }
    }
    return false;
  }

  static bool _hasExtension(String path, List<String> extensions) {
    String decoded;
    try {
      decoded = Uri.decodeComponent(path).toLowerCase();
    } catch (_) {
      decoded = path.toLowerCase();
    }
    final trimmed = decoded.endsWith('/')
        ? decoded.substring(0, decoded.length - 1)
        : decoded;
    return extensions.any(trimmed.endsWith);
  }
}

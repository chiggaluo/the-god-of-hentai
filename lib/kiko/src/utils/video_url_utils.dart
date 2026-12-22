/// 根据媒体地址判断是否应交给视频内置播放器。
///
/// 音声板块的大多数资源是音频直链，但部分作品页直接给出 `<video>` 视频地址，
/// 或 CDN 地址本身以视频扩展名结尾。这里的判断不依赖网络请求，点击时即可完成。
class VideoUrlUtils {
  const VideoUrlUtils._();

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
  ];

  static bool isVideoUrl(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return false;

    final uri = Uri.tryParse(value);
    String path = uri?.path ?? value;
    if (path.isEmpty) path = value;

    if (_hasVideoExtension(path)) return true;
    if (uri == null) return false;

    for (final entry in uri.queryParameters.entries) {
      final key = entry.key.toLowerCase();
      if (key == 'file' ||
          key == 'filename' ||
          key == 'name' ||
          key == 'src' ||
          key == 'url' ||
          key == 'path') {
        if (_hasVideoExtension(entry.value)) return true;
      }
    }
    return false;
  }

  static bool _hasVideoExtension(String path) {
    String decoded;
    try {
      decoded = Uri.decodeComponent(path).toLowerCase();
    } catch (_) {
      decoded = path.toLowerCase();
    }
    final trimmed = decoded.endsWith('/')
        ? decoded.substring(0, decoded.length - 1)
        : decoded;
    return videoExtensions.any(trimmed.endsWith);
  }
}
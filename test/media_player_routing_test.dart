import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/kiko/src/services/file_explorer_tap_resolver.dart';
import 'package:duanju_app/kiko/src/utils/file_icon_utils.dart';
import 'package:duanju_app/kiko/src/utils/video_url_utils.dart';

void main() {
  group('VideoUrlUtils 音频/视频扩展名分流', () {
    test('MP3、WAV 等纯音频地址始终走音频播放器', () {
      const audioUrls = [
        'https://cdn.example.com/track.mp3',
        'https://cdn.example.com/track.wav?token=abc',
        'https://cdn.example.com/TRACK.FLAC',
        'https://cdn.example.com/track.m4a',
        'https://cdn.example.com/track.aac',
        'https://cdn.example.com/track.ogg',
        'https://cdn.example.com/track.opus',
        'https://cdn.example.com/download?filename=voice.wav',
        'file:///storage/emulated/0/Download/%E9%9F%B3%E5%A3%B0.mp3',
      ];

      for (final url in audioUrls) {
        expect(VideoUrlUtils.isAudioUrl(url), isTrue, reason: url);
        expect(VideoUrlUtils.isVideoUrl(url), isFalse, reason: url);
        expect(
          VideoUrlUtils.shouldUseVideoPlayer(url, fallbackIsVideo: true),
          isFalse,
          reason: url,
        );
      }
    });

    test('MP4 等视频地址走视频播放器', () {
      const videoUrls = [
        'https://cdn.example.com/movie.mp4',
        'https://cdn.example.com/movie.MKV?token=abc',
        'https://cdn.example.com/movie.webm',
        'https://cdn.example.com/download?file=pv.mp4',
        'file:///storage/emulated/0/Download/pv.mp4',
      ];

      for (final url in videoUrls) {
        expect(VideoUrlUtils.isVideoUrl(url), isTrue, reason: url);
        expect(VideoUrlUtils.isAudioUrl(url), isFalse, reason: url);
        expect(
          VideoUrlUtils.shouldUseVideoPlayer(url, fallbackIsVideo: false),
          isTrue,
          reason: url,
        );
      }
    });

    test('无法从扩展名判断的流媒体地址回退到作品标记', () {
      const stream = 'https://cdn.example.com/stream?id=123';

      expect(VideoUrlUtils.isAudioUrl(stream), isFalse);
      expect(VideoUrlUtils.isVideoUrl(stream), isFalse);
      expect(
        VideoUrlUtils.shouldUseVideoPlayer(stream, fallbackIsVideo: true),
        isTrue,
      );
      expect(
        VideoUrlUtils.shouldUseVideoPlayer(stream, fallbackIsVideo: false),
        isFalse,
      );
    });
  });

  group('FileIconUtils 扩展名优先于接口 type', () {
    test('MP3 被误标为 video 时仍按音频处理', () {
      final file = <String, dynamic>{'title': 'voice.mp3', 'type': 'video'};

      expect(FileIconUtils.isAudioFile(file), isTrue);
      expect(FileIconUtils.isVideoFile(file), isFalse);
      expect(
        const FileExplorerTapResolver().resolve(file),
        FileExplorerTapAction.audio,
      );
    });

    test('WAV 被误标为 video 时仍按音频处理', () {
      final file = <String, dynamic>{'name': 'voice.WAV', 'type': 'video'};

      expect(FileIconUtils.isAudioFile(file), isTrue);
      expect(FileIconUtils.isVideoFile(file), isFalse);
    });

    test('MP4 被误标为 audio 时仍按视频处理', () {
      final file = <String, dynamic>{'title': 'movie.mp4', 'type': 'audio'};

      expect(FileIconUtils.isAudioFile(file), isFalse);
      expect(FileIconUtils.isVideoFile(file), isTrue);
      expect(
        const FileExplorerTapResolver().resolve(file),
        FileExplorerTapAction.video,
      );
    });

    test('没有扩展名时继续使用接口 type', () {
      expect(
        FileIconUtils.isAudioFile({'title': 'track', 'type': 'audio'}),
        isTrue,
      );
      expect(
        FileIconUtils.isVideoFile({'title': 'track', 'type': 'video'}),
        isTrue,
      );
    });
  });
}

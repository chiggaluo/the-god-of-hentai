import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:duanju_app/kiko/src/services/jasmr_api_service.dart';

void main() {
  group('extractJasmrAudioUrl', () {
    test('prefers audio player source over video preview source', () {
      final html = '''
<html><body>
  <video controls poster="https://pic.weeabo0.xyz/cover.jpg">
    <source src="https://v.weeab0o.xyz/RJ123456.m3u8" type="application/x-mpegURL">
  </video>
  <audio controls>
    <source src="https://v.weeab0o.xyz/RJ123456.mp3" type="audio/mpeg">
  </audio>
</body></html>
''';
      final doc = html_parser.parse(html);
      expect(
        extractJasmrAudioUrl(doc, html, rjCode: 'RJ123456'),
        'https://v.weeab0o.xyz/RJ123456.mp3',
      );
    });

    test('reads audio source from data-src attribute', () {
      final html = '''
<html><body>
  <video src="https://v.weeab0o.xyz/RJ123456.m3u8"></video>
  <audio data-src="//v.weeab0o.xyz/RJ123456.mp3"></audio>
</body></html>
''';
      final doc = html_parser.parse(html);
      expect(
        extractJasmrAudioUrl(doc, html, rjCode: 'RJ123456'),
        'https://v.weeab0o.xyz/RJ123456.mp3',
      );
    });

    test('reads audio URL from clean audio player widget attributes', () {
      final html = '''
<html><body>
  <video src="https://v.weeab0o.xyz/RJ123456.mp4"></video>
  <div id="clean-audio-player"
       data-audio-url="https://v.weeab0o.xyz/RJ123456.mp3"></div>
</body></html>
''';
      final doc = html_parser.parse(html);
      expect(
        extractJasmrAudioUrl(doc, html, rjCode: 'RJ123456'),
        'https://v.weeab0o.xyz/RJ123456.mp3',
      );
    });

    test(
      'finds escaped audio URL in inline script when no audio tag exists',
      () {
        final html = r'''
<html><body>
  <video src="https://v.weeab0o.xyz/RJ123456.m3u8"></video>
  <script>
    var playerConfig = {
      video: "https:\/\/v.weeab0o.xyz\/RJ123456.m3u8",
      audio_url: "https:\/\/v.weeab0o.xyz\/RJ123456.mp3"
    };
  </script>
</body></html>
''';
        final doc = html_parser.parse(html);
        expect(
          extractJasmrAudioUrl(doc, html, rjCode: 'RJ123456'),
          'https://v.weeab0o.xyz/RJ123456.mp3',
        );
      },
    );

    test('skips preview sample and picks full audio from page config', () {
      final html = '''
<html><body>
  <audio src="https://v.weeab0o.xyz/RJ123456_sample.mp3"></audio>
  <script>
    window.playerConfig = {
      "audioSrc": "https://v.weeab0o.xyz/RJ123456.mp3"
    };
  </script>
</body></html>
''';
      final doc = html_parser.parse(html);
      expect(
        extractJasmrAudioUrl(doc, html, rjCode: 'RJ123456'),
        'https://v.weeab0o.xyz/RJ123456.mp3',
      );
    });

    test('returns null when page only contains video resources', () {
      final html = '''
<html><body>
  <video controls>
    <source src="https://v.weeab0o.xyz/RJ123456.m3u8" type="application/x-mpegURL">
  </video>
</body></html>
''';
      final doc = html_parser.parse(html);
      expect(extractJasmrAudioUrl(doc, html, rjCode: 'RJ123456'), isNull);
    });
  });
}

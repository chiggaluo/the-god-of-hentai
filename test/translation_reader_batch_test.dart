import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:duanju_app/kiko/src/services/translation_service.dart';

void main() {
  group('EPUB 阅读器批量翻译', () {
    test('短段落合并成一次请求并按行拆分回每段', () async {
      SharedPreferences.setMockInitialValues({
        'translation_source': 'readest_google',
      });
      final requests = <String>[];
      final service = TranslationService.forTesting((text) async {
        requests.add(text);
        return text.split('\n').map((line) => '译:$line').join('\n');
      });

      final results = await service.translateReaderBatch([
        'Hello world.',
        'Second line.',
        'Third line.',
      ]);

      expect(requests.length, 1);
      expect(requests.single, 'Hello world.\nSecond line.\nThird line.');
      expect(results.map((item) => item.text).toList(), [
        '译:Hello world.',
        '译:Second line.',
        '译:Third line.',
      ]);
      expect(results.every((item) => item.error == null), isTrue);
    });

    test('译文分段数量不匹配时安全回退为逐段翻译', () async {
      SharedPreferences.setMockInitialValues({
        'translation_source': 'readest_yandex',
      });
      final requests = <String>[];
      final service = TranslationService.forTesting((text) async {
        requests.add(text);
        if (text.contains('\n')) return 'merged translation';
        return '译:$text';
      });

      final results = await service.translateReaderBatch([
        'Hello world.',
        'Second line.',
      ]);

      expect(requests.length, 3);
      expect(requests.first, 'Hello world.\nSecond line.');
      expect(results.map((item) => item.text).toList(), [
        '译:Hello world.',
        '译:Second line.',
      ]);
    });

    test('合并请求失败时逐段返回成功或错误', () async {
      SharedPreferences.setMockInitialValues({
        'translation_source': 'readest_azure',
      });
      final requests = <String>[];
      final service = TranslationService.forTesting((text) async {
        requests.add(text);
        if (text.contains('\n') || text.contains('bad')) {
          throw Exception('network failed');
        }
        return '译:$text';
      });

      final results = await service.translateReaderBatch([
        'Good line.',
        'bad line.',
      ]);

      expect(requests.length, 3);
      expect(results[0].text, '译:Good line.');
      expect(results[0].error, isNull);
      expect(results[1].text, isNull);
      expect(results[1].error, isNotNull);
    });
  });
}

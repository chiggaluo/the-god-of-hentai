import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/kiko/src/providers/settings_provider.dart';
import 'package:duanju_app/kiko/src/services/readest_translators.dart';

void main() {
  group('Readest 翻译分块', () {
    test('短文本不拆分', () {
      const text = 'Hello world.';
      expect(
        splitForReadest(text, maxChars: 100, maxSentenceChars: 60),
        [text],
      );
    });

    test('长段落按上限拆分且内容完整', () {
      final sentence = 'This is a long sentence used to test chunk splitting. ';
      final text = List.filled(50, sentence).join();
      final chunks = splitForReadest(
        text,
        maxChars: 240,
        maxSentenceChars: 120,
      );
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(240));
      }
      expect(chunks.join(), text);
    });

    test('超长单句会硬切', () {
      final text = 'あ' * 1500;
      final chunks = splitForReadest(
        text,
        maxChars: 600,
        maxSentenceChars: 250,
      );
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(600));
      }
      expect(chunks.join(), text);
    });
  });

  test('翻译源枚举包含 Readest 三个免费接口', () {
    final values = TranslationSource.values.map((e) => e.value).toSet();
    expect(values, containsAll(['readest_google', 'readest_azure', 'readest_yandex']));
    expect(TranslationSource.fromValue('readest_yandex'), TranslationSource.readestYandex);
    expect(TranslationSource.defaultSource, TranslationSource.readestGoogle);
  });
}
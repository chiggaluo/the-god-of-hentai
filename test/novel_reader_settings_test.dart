import 'package:duanju_app/ui/gal_novel/novel_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('译文颜色与字体默认值及序列化', () {
    const defaults = NovelReaderSettings();
    expect(defaults.translationColor, '#2B6CB0');
    expect(defaults.translationFont, NovelTranslationFonts.inheritKey);

    final next = defaults.copyWith(
      translationColor: '#7C3AED',
      translationFont: 'kai',
    );
    final restored = NovelReaderSettings.fromJson(next.toJson());
    expect(restored.translationColor, '#7C3AED');
    expect(restored.translationFont, 'kai');
    expect(restored.translationEnabled, isFalse);
  });

  test('旧版设置 JSON 缺少译文样式字段时回落到默认值', () {
    final restored = NovelReaderSettings.fromJson({
      'backgroundColor': '#FFFFFF',
      'textColor': '#222222',
      'fontSize': 21.0,
      'lineHeight': 1.7,
      'translationEnabled': true,
    });
    expect(restored.translationEnabled, isTrue);
    expect(restored.translationColor, '#2B6CB0');
    expect(restored.translationFont, NovelTranslationFonts.inheritKey);
  });

  test('译文字体 key 映射到 CSS font-family', () {
    expect(NovelTranslationFonts.cssFamily('inherit'), 'inherit');
    expect(NovelTranslationFonts.cssFamily('serif'), contains('Songti'));
    expect(NovelTranslationFonts.cssFamily('sans'), contains('Microsoft YaHei'));
    expect(NovelTranslationFonts.cssFamily('kai'), contains('KaiTi'));
    expect(
      NovelTranslationFonts.labels.keys,
      containsAll(['inherit', 'serif', 'sans', 'kai', 'yuan', 'mono']),
    );
  });
}
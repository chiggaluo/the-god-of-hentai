import 'package:duanju_app/manga/manga_block_rules.dart';
import 'package:duanju_app/manga/manga_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const gallery = MangaGallery(
    gid: 1,
    token: 'abc',
    title: 'Test Gallery',
    category: 'doujinshi',
    tags: [
      MangaTag(namespace: 'language', key: 'translated'),
      MangaTag(namespace: 'female', key: 'glasses'),
    ],
  );

  test('tag 规则使用 attribute=10 命中 namespace:key / key', () {
    expect(
      MangaBlockRules.isBlocked(gallery, const [
        {
          'target': 0,
          'attribute': 10,
          'pattern': 0,
          'expression': 'language:translated',
        },
      ]),
      isTrue,
    );
    expect(
      MangaBlockRules.isBlocked(gallery, const [
        {
          'target': 0,
          'attribute': 10,
          'pattern': 0,
          'expression': 'translated',
        },
      ]),
      isTrue,
    );
  });

  test('tag 包含匹配忽略大小写', () {
    expect(
      MangaBlockRules.isBlocked(gallery, const [
        {
          'target': 0,
          'attribute': 10,
          'pattern': 50,
          'expression': 'Translated',
        },
      ]),
      isTrue,
    );
    expect(
      MangaBlockRules.isBlocked(gallery, const [
        {'target': 0, 'attribute': 10, 'pattern': 50, 'expression': 'chinese'},
      ]),
      isFalse,
    );
  });

  test('旧版标题规则不会误命中 tag', () {
    expect(
      MangaBlockRules.isBlocked(gallery, const [
        {
          'target': 0,
          'attribute': 0,
          'pattern': 50,
          'expression': 'translated',
        },
      ]),
      isFalse,
    );
  });
}

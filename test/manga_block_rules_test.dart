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

  group('上传者屏蔽', () {
    const uploaderGallery = MangaGallery(
      gid: 2,
      token: 'def',
      title: 'Uploader Gallery',
      uploader: 'Alice',
      tags: [MangaTag(namespace: 'female', key: 'glasses')],
    );

    test('JHenTai 的 attribute=20 上传者规则可以命中且忽略大小写', () {
      expect(
        MangaBlockRules.isBlocked(uploaderGallery, const [
          {
            'target': 0,
            'attribute': 20,
            'pattern': 0,
            'expression': 'alice',
          },
        ]),
        isTrue,
      );
      expect(
        MangaBlockRules.isBlocked(uploaderGallery, const [
          {
            'target': 0,
            'attribute': 20,
            'pattern': 0,
            'expression': 'uploader:Alice',
          },
        ]),
        isTrue,
      );
    });

    test('uploader:名称 作为 tag 规则（attribute=10）可以命中', () {
      expect(
        MangaBlockRules.isBlocked(uploaderGallery, const [
          {
            'target': 0,
            'attribute': 10,
            'pattern': 0,
            'expression': 'uploader:Alice',
          },
        ]),
        isTrue,
      );
      expect(
        MangaBlockRules.isBlocked(uploaderGallery, const [
          {
            'target': 0,
            'attribute': 10,
            'pattern': 50,
            'expression': 'uploader:ali',
          },
        ]),
        isTrue,
      );
    });

    test('列表未解析 uploader 字段时可以从 uploader tag 兜底', () {
      const tagOnlyGallery = MangaGallery(
        gid: 3,
        token: 'ghi',
        title: 'Tag Only Uploader',
        tags: [MangaTag(namespace: 'uploader', key: 'Bob')],
      );
      expect(
        MangaBlockRules.isBlocked(tagOnlyGallery, const [
          {
            'target': 0,
            'attribute': 20,
            'pattern': 0,
            'expression': 'Bob',
          },
        ]),
        isTrue,
      );
      expect(
        MangaBlockRules.isBlocked(tagOnlyGallery, const [
          {
            'target': 0,
            'attribute': 10,
            'pattern': 0,
            'expression': 'uploader:Bob',
          },
        ]),
        isTrue,
      );
    });

    test('未知上传者不会被“上传者不包含”规则整页屏蔽', () {
      const unknownGallery = MangaGallery(
        gid: 4,
        token: 'jkl',
        title: 'Unknown Uploader',
      );
      expect(
        MangaBlockRules.isBlocked(unknownGallery, const [
          {
            'target': 0,
            'attribute': 20,
            'pattern': 60,
            'expression': 'Alice',
          },
        ]),
        isFalse,
      );
    });
  });
}

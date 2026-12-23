import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/manga/manga_models.dart';

void main() {
  const gallery = MangaGallery(gid: 1, token: 'abc', title: 'demo');

  test('copyWithFavorite adds favorite and updates count', () {
    const detail = MangaDetail(gallery: gallery, favoriteCount: 10);
    final added = detail.copyWithFavorite(
      categoryIndex: 7,
      categoryName: '默认收藏夹',
    );
    expect(added.favoriteTagIndex, 7);
    expect(added.favoriteTagName, '默认收藏夹');
    expect(added.gallery.favoriteTagIndex, 7);
    expect(added.gallery.favoriteTagName, '默认收藏夹');
    expect(added.gallery.isFavorite, isTrue);
    expect(added.favoriteCount, 11);
  });

  test('copyWithFavorite moves category without changing count', () {
    const detail = MangaDetail(
      gallery: MangaGallery(
        gid: 1,
        token: 'abc',
        title: 'demo',
        favoriteTagIndex: 2,
        favoriteTagName: '旧分类',
      ),
      favoriteTagIndex: 2,
      favoriteTagName: '旧分类',
      favoriteCount: 5,
    );
    final moved = detail.copyWithFavorite(
      categoryIndex: 4,
      categoryName: '新分类',
    );
    expect(moved.favoriteTagIndex, 4);
    expect(moved.favoriteTagName, '新分类');
    expect(moved.favoriteCount, 5);
  });

  test('copyWithFavorite removes favorite and updates count', () {
    const detail = MangaDetail(
      gallery: MangaGallery(
        gid: 1,
        token: 'abc',
        title: 'demo',
        favoriteTagIndex: 2,
        favoriteTagName: '旧分类',
      ),
      favoriteTagIndex: 2,
      favoriteTagName: '旧分类',
      favoriteCount: 5,
    );
    final removed = detail.copyWithFavorite();
    expect(removed.favoriteTagIndex, isNull);
    expect(removed.favoriteTagName, isNull);
    expect(removed.gallery.isFavorite, isFalse);
    expect(removed.favoriteCount, 4);
  });
}

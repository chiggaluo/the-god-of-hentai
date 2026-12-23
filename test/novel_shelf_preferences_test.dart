import 'package:duanju_app/ui/gal_novel/novel_models.dart';
import 'package:duanju_app/ui/gal_novel/novel_shelf_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

NovelBook _book({
  required String id,
  required String title,
  required String author,
  required String path,
  DateTime? lastReadAt,
  required DateTime addedAt,
  double progress = 0,
}) {
  return NovelBook(
    id: id,
    title: title,
    author: author,
    filePath: path,
    addedAt: addedAt,
    lastReadAt: lastReadAt,
    progress: progress,
  );
}

void main() {
  final books = [
    _book(
      id: 'a',
      title: 'B书',
      author: 'Beta',
      path: r'F:\books\a.epub',
      addedAt: DateTime(2026, 1, 1),
      progress: 0.1,
    ),
    _book(
      id: 'b',
      title: 'A书',
      author: 'Alpha',
      path: r'F:\books\b.EPUB',
      lastReadAt: DateTime(2026, 12, 1),
      addedAt: DateTime(2026, 3, 1),
      progress: 0.9,
    ),
    _book(
      id: 'c',
      title: 'C书',
      author: '',
      path: r'F:\books\c.txt',
      lastReadAt: DateTime(2026, 6, 1),
      addedAt: DateTime(2026, 2, 1),
      progress: 0.5,
    ),
  ];

  List<String> titlesFor(NovelShelfSort sort, {bool ascending = true}) {
    return sortNovelBooks(
      books,
      NovelShelfSettings(sort: sort, ascending: ascending),
    ).map((e) => e.id).toList();
  }

  test('settings JSON roundtrip and fallback', () {
    const settings = NovelShelfSettings(
      layout: NovelShelfLayout.list,
      sort: NovelShelfSort.author,
      ascending: false,
    );
    final restored = NovelShelfSettings.fromJson(settings.toJson());
    expect(restored.layout, NovelShelfLayout.list);
    expect(restored.sort, NovelShelfSort.author);
    expect(restored.ascending, isFalse);

    final fallback = NovelShelfSettings.fromJson({
      'layout': 'unknown',
      'sort': 'unknown',
    });
    expect(fallback.layout, NovelShelfLayout.grid);
    expect(fallback.sort, NovelShelfSort.lastRead);
    expect(fallback.ascending, isFalse);
  });

  test('sort by title, author, format and progress', () {
    expect(titlesFor(NovelShelfSort.title), ['b', 'a', 'c']);
    expect(titlesFor(NovelShelfSort.title, ascending: false), ['c', 'a', 'b']);

    // 空作者始终排在最后。
    expect(titlesFor(NovelShelfSort.author), ['b', 'a', 'c']);
    expect(titlesFor(NovelShelfSort.author, ascending: false), ['a', 'b', 'c']);

    expect(titlesFor(NovelShelfSort.format), ['b', 'a', 'c']);
    expect(titlesFor(NovelShelfSort.format, ascending: false), ['c', 'b', 'a']);

    expect(titlesFor(NovelShelfSort.progress, ascending: false), [
      'b',
      'c',
      'a',
    ]);
    expect(titlesFor(NovelShelfSort.progress), ['a', 'c', 'b']);
  });

  test(
    'sort by read time / added time keeps unread last, supports custom order',
    () {
      expect(titlesFor(NovelShelfSort.lastRead, ascending: false), [
        'b',
        'c',
        'a',
      ]);
      // 升序时未读的 a 仍然排在最后。
      expect(titlesFor(NovelShelfSort.lastRead), ['c', 'b', 'a']);
      expect(titlesFor(NovelShelfSort.addedAt, ascending: false), [
        'b',
        'c',
        'a',
      ]);
      expect(titlesFor(NovelShelfSort.custom), ['a', 'b', 'c']);
      expect(titlesFor(NovelShelfSort.custom, ascending: false), [
        'c',
        'b',
        'a',
      ]);
      expect(novelBookFormatLabel(books[1]), 'EPUB');
      expect(novelBookFormatLabel(books[2]), 'TXT');
    },
  );
}

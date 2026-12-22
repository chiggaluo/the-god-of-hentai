import 'package:duanju_app/manga/manga_highlight.dart';
import 'package:duanju_app/manga/manga_models.dart';
import 'package:duanju_app/manga/manga_pages.dart';
import 'package:duanju_app/manga/manga_tag_namespace.dart';
import 'package:duanju_app/manga/manga_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

MangaGallery _gallery({
  String title = 'Test Gallery',
  List<MangaTag> tags = const [],
}) {
  return MangaGallery(
    gid: 1,
    token: 'abc',
    title: title,
    category: 'doujinshi',
    tags: tags,
  );
}

void main() {
  test('收藏搜索匹配标题或 tag，多个词按 AND 组合', () {
    final g = _gallery(
      title: 'Summer Memory',
      tags: const [
        MangaTag(namespace: 'language', key: 'chinese'),
        MangaTag(namespace: 'female', key: 'glasses'),
      ],
    );

    expect(mangaFavoriteMatchesQuery(g, ''), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'summer'), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'MEMORY'), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'chinese'), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'language:chinese'), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'female:glasses'), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'summer glasses'), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'summer chinese'), isTrue);
    expect(mangaFavoriteMatchesQuery(g, 'summer horror'), isFalse);
    expect(mangaFavoriteMatchesQuery(g, 'unrelated'), isFalse);
  });

  testWidgets('“上次看到这里”标记使用粗体实心亮黄横幅与底部实心条', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: SingleChildScrollView(
                child: MangaGalleryCard(
                  gallery: _gallery(title: 'Boundary Gallery'),
                  onTap: () {},
                  showLastSeenMarker: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final label = tester.widget<Text>(find.text('上次看到这里'));
    expect(label.style?.fontSize, 15);
    expect(label.style?.fontWeight, FontWeight.w900);
    expect(label.style?.color, Colors.black);

    final amberDecorations = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((w) => w.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.color == const Color(0xFFFFC400))
        .toList();
    // 顶部实心横幅 + 卡片底部实心条
    expect(amberDecorations.length, greaterThanOrEqualTo(2));

    final cardBorders = tester
        .widgetList<Container>(find.byType(Container))
        .map((w) => w.decoration)
        .whereType<BoxDecoration>()
        .where(
          (d) =>
              d.border is Border &&
              (d.border! as Border).top.width == 4.4 &&
              (d.border! as Border).top.color == const Color(0xFFFFC400),
        );
    expect(cardBorders, isNotEmpty);
  });

  test('E-Hentai 13 个 Namespace 与别名/中文名规范化', () {
    expect(mangaTagNamespaces.length, 13);
    const expected = {
      'artist': 'artist',
      'a': 'artist',
      'character': 'character',
      'c': 'character',
      'cosplayer': 'cosplayer',
      'cos': 'cosplayer',
      'female': 'female',
      'f': 'female',
      'group': 'group',
      'g': 'group',
      'language': 'language',
      'l': 'language',
      'location': 'location',
      'loc': 'location',
      'male': 'male',
      'm': 'male',
      'mixed': 'mixed',
      'x': 'mixed',
      'other': 'other',
      'o': 'other',
      'parody': 'parody',
      'p': 'parody',
      'reclass': 'reclass',
      'r': 'reclass',
      'temp': 'temp',
      '女性': 'female',
      '原作': 'parody',
      '分类修正': 'reclass',
    };
    expected.forEach((raw, canonical) {
      expect(canonicalMangaTagNamespace(raw), canonical, reason: raw);
    });
  });

  test('快速搜索标签匹配：namespace + tag key 精确命中（忽略符号/大小写）', () {
    updateMangaQuickSearchKeywords({
      '我的最爱': {
        'keyword': '',
        'tags': [
          {'namespace': 'female', '_key': 'Big Breasts'},
          'parody:Blue Archive',
          'language:chinese',
        ],
      },
    });
    final gallery = _gallery(
      title: 'Unrelated Title',
      tags: const [
        MangaTag(namespace: 'female', key: 'big-breasts'),
        MangaTag(namespace: 'parody', key: 'blue archive'),
      ],
    );
    expect(
      hasQuickSearchTagMatch(gallery, mangaQuickSearchTagMatchers),
      isTrue,
    );
    expect(
      hasQuickSearchTitleMatch(gallery.title, mangaQuickSearchKeywords),
      isFalse,
    );

    final noMatch = _gallery(
      tags: const [MangaTag(namespace: 'male', key: 'big breasts')],
    );
    expect(
      hasQuickSearchTagMatch(noMatch, mangaQuickSearchTagMatchers),
      isFalse,
    );

    updateMangaQuickSearchKeywords(const {});
  });

  testWidgets('快速搜索 tag 命中显示亮绿粗框，标题命中显示亮红粗框', (tester) async {
    updateMangaQuickSearchKeywords({
      '我的最爱': {
        'keyword': 'Summer',
        'tags': [
          {'namespace': 'female', '_key': 'big breasts'},
        ],
      },
    });

    Future<void> pumpGallery(MangaGallery gallery) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: SingleChildScrollView(
                  child: MangaGalleryCard(gallery: gallery, onTap: () {}),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pumpGallery(
      _gallery(
        title: 'Some Other Name',
        tags: const [MangaTag(namespace: 'female', key: 'big breasts')],
      ),
    );
    expect(
      tester
          .widgetList<Container>(find.byType(Container))
          .map((w) => w.decoration)
          .whereType<BoxDecoration>()
          .where(
            (d) =>
                d.border is Border &&
                (d.border! as Border).top.color == const Color(0xFF39FF88) &&
                (d.border! as Border).top.width == 4.4,
          ),
      isNotEmpty,
    );

    await pumpGallery(_gallery(title: 'Summer Memory'));
    expect(
      tester
          .widgetList<Container>(find.byType(Container))
          .map((w) => w.decoration)
          .whereType<BoxDecoration>()
          .where(
            (d) =>
                d.border is Border &&
                (d.border! as Border).top.color == const Color(0xFFFF3347) &&
                (d.border! as Border).top.width == 4.4,
          ),
      isNotEmpty,
    );

    updateMangaQuickSearchKeywords(const {});
  });
}

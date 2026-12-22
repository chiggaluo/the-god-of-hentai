import 'package:duanju_app/ui/irm/irmlab_api.dart';
import 'package:duanju_app/ui/irm/irmlab_view.dart';
import 'package:duanju_app/ui/western/western_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IRMLAB releasedate.php parser', () {
    const listHtml = '''
<html><body>
<div id="sort-counter">
  <div><i class="fa-solid fa-compact-disc"></i>5,928タイトル</div>
  <div>ページ <strong>1</strong> / 99
    <a href="/releasedate_2.php" rel="next" class="btn">次へ</a>
  </div>
</div>
<div class="entries thumb_list" id="sort-app">
  <article>
    <div id="20681" class="thumb_link">
      <a href="/archives/2026/12/20681.php" title="ギャル喉奥鬼調教 菜畑やよい">
        <div class="thumb_link_img mb-1">
          <img src="https://pics.dmm.co.jp/digital/video/ndwq00016/ndwq00016ps.jpg" alt="ギャル喉奥鬼調教 菜畑やよい">
          <span class="thumb_link_kitai" title="期待度 大"></span>
        </div>
        <span class="thumb_link_ttl line1">ギャル喉奥鬼調教 菜畑やよい</span>
      </a>
      <div class="thumb_link_person"><a href="/archives/cat380.php">豊彦</a></div>
      <div class="thumb_link_date"><i class="fas fa-shopping-cart"></i>2027.01.26</div>
    </div>
  </article>
  <article>
    <div id="20680" class="thumb_link">
      <a href="/archives/2026/12/20680.php" title="限界までバチボコされたいっ肉便器志願女子大生みれい">
        <div class="thumb_link_img mb-1">
          <img src="//pics.dmm.co.jp/digital/video/enki00103/enki00103ps.jpg" alt="">
        </div>
      </a>
      <div class="thumb_link_person"><a href="/archives/a1110216.php">風谷みれい</a></div>
      <div class="thumb_link_date"><i class="fas fa-shopping-cart"></i>2027.01.26</div>
    </div>
  </article>
</div>
</body></html>
''';

    test('解析作品、封面、厂牌/人物、发售日与分页', () {
      final result = IrmlabApiService.parseReleasedPage(
        listHtml,
        IrmlabApiService.releaseUrl,
      );
      expect(result.works, hasLength(2));
      expect(result.currentPage, 1);
      expect(result.totalPages, 99);
      expect(result.totalCount, 5928);
      expect(result.nextPageUrl, 'https://irm.avlabo.com/releasedate_2.php');

      final first = result.works.first;
      expect(first.id, 'irm:20681');
      expect(first.source, 'irm');
      expect(first.site, 'irm');
      expect(first.siteName, 'IRMLAB');
      expect(first.title, 'ギャル喉奥鬼調教 菜畑やよい');
      expect(
        first.cover,
        'https://pics.dmm.co.jp/digital/video/ndwq00016/ndwq00016ps.jpg',
      );
      expect(
        first.pageUrl,
        'https://irm.avlabo.com/archives/2026/12/20681.php',
      );
      expect(first.maker, '豊彦');
      expect(first.date, '2027.01.26');
      expect(first.tags, contains('期待度 大'));

      final second = result.works[1];
      expect(second.id, 'irm:20680');
      expect(
        second.cover,
        'https://pics.dmm.co.jp/digital/video/enki00103/enki00103ps.jpg',
      );
      expect(second.title, '限界までバチボコされたいっ肉便器志願女子大生みれい');
      expect(second.maker, '風谷みれい');
    });

    test('从封面提取番号', () {
      expect(
        irmCodeFromCover(
          'https://pics.dmm.co.jp/digital/video/ndwq00016/ndwq00016ps.jpg',
        ),
        'ndwq00016',
      );
      expect(irmCodeFromCover('https://example.com/no-code.jpg'), '');
    });
  });

  group('IRMLAB detail parser', () {
    const detailHtml = '''
<html><head>
  <meta property="og:image" content="https://pics.dmm.co.jp/digital/video/ndwq00016/ndwq00016pl.jpg">
  <link rel="canonical" href="https://irm.avlabo.com/archives/2026/12/20681.php">
</head><body>
<article class="entry">
  <header>
    <h1 id="20681"><span class="irm-reserve-slot"></span>ギャル喉奥鬼調教 菜畑やよい</h1>
    <div><i class="fas fa-folder-open"></i><a href="/archives/cat380.php">豊彦</a></div>
    <div class="genre-line"><a href="/genre/2023.php">日焼け</a> / <a href="/genre/5023.php">顔射</a></div>
  </header>
  <div class="entry_body">
    <div class="entryleft"><img src="https://pics.dmm.co.jp/digital/video/ndwq00016/ndwq00016ps.jpg"></div>
    <div class="entryright">
      <blockquote><p>一行目<br><br>二行目<br>三行目</p></blockquote>
      <div class="date_release">2027.01.26</div>
    </div>
  </div>
</article>
</body></html>
''';

    test('合并详情：标题、大图封面、发售日、厂牌、标签、保留换行的简介', () {
      const fallback = WesternWork(
        id: 'irm:20681',
        source: 'irm',
        site: 'irm',
        siteName: 'IRMLAB',
        title: '旧标题',
        cover: 'https://pics.dmm.co.jp/digital/video/ndwq00016/ndwq00016ps.jpg',
        pageUrl: 'https://irm.avlabo.com/archives/2026/12/20681.php',
      );
      final work = IrmlabApiService.parseDetailPage(
        detailHtml,
        fallback.pageUrl,
        fallback,
      );
      expect(work.title, 'ギャル喉奥鬼調教 菜畑やよい');
      expect(
        work.cover,
        'https://pics.dmm.co.jp/digital/video/ndwq00016/ndwq00016pl.jpg',
      );
      expect(work.maker, '豊彦');
      expect(work.tags, ['日焼け', '顔射']);
      expect(work.date, '2027.01.26');
      expect(work.description, '一行目\n二行目\n三行目');
      expect(work.id, 'irm:20681');
    });
  });
}

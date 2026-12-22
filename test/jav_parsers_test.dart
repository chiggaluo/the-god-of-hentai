import 'package:duanju_app/ui/jav/jav_api.dart';
import 'package:duanju_app/ui/jav/jav_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('JavDB 解析', () {
    test('列表解析', () {
      const html = '''
<div class="movie-list h cols-4 vcols-8">
  <div class="item">
    <a href="/v/GZ63KD" class="box" title="标题一">
      <div class="cover"><img loading="lazy" src="https://c0.jdbstatic.com/covers/gz/GZ63KD.jpg" /></div>
      <div class="video-title"><strong>JKSR-768</strong> 标题一</div>
      <div class="score"><span class="value">4.5分, 由10人評價</span></div>
      <div class="meta">2027-01-23</div>
      <div class="tags has-addons"><span class="tag is-warning">含中字</span></div>
    </a>
  </div>
</div>
<a class="pagination-next" href="?vft=0&page=2">下一页</a>
''';
      final result = JavApiService.parseJavDbList(html, 'https://javdb.com/?vft=0');
      expect(result.works, hasLength(1));
      final w = result.works.first;
      expect(w.id, 'javdb:GZ63KD');
      expect(w.code, 'JKSR-768');
      expect(w.title, '标题一');
      expect(w.cover, 'https://c0.jdbstatic.com/covers/gz/GZ63KD.jpg');
      expect(w.score, '4.5');
      expect(w.date, '2027-01-23');
      expect(w.pageUrl, 'https://javdb.com/v/GZ63KD');
      expect(result.nextPageUrl, 'https://javdb.com/?vft=0&page=2');
    });

    test('番号归一化', () {
      expect(normalizeJavCode('ssis-001'), 'SSIS-001');
      expect(normalizeJavCode('SSIS001'), 'SSIS001');
      expect(normalizeJavCode('SSIS-001 中文标题'), 'SSIS-001');
    });
  });

  group('MissAV 解析', () {
    test('列表解析', () {
      const html = '''
<div class="thumbnail group">
  <div class="relative">
    <a href="https://missav123.com/dm44/cn/ssis-001" alt="ssis-001">
      <img data-src="https://d.surrit.com/ssis-001/cover-t.jpg" src="data:image/png;base64,xxx" alt="SSIS-001 女友不在的三天" />
    </a>
    <a href="https://missav123.com/dm44/cn/ssis-001"><span>2:27:01</span></a>
  </div>
  <div class="my-2 text-sm"><a href="https://missav123.com/dm44/cn/ssis-001">SSIS-001 女友不在的三天</a></div>
</div>
<a rel="next" href="https://missav123.com/dm540/cn/new?page=2">Next</a>
''';
      final result = JavApiService.parseMissavList(
        html,
        'https://missav123.com/dm540/cn/new',
      );
      expect(result.works, hasLength(1));
      final w = result.works.first;
      expect(w.id, 'missav:SSIS-001');
      expect(w.code, 'SSIS-001');
      expect(w.title, '女友不在的三天');
      expect(w.cover, 'https://d.surrit.com/ssis-001/cover-t.jpg');
      expect(w.duration, '2:27:01');
      expect(result.nextPageUrl, 'https://missav123.com/dm540/cn/new?page=2');
    });

    test('解码 packed 脚本并提取 HLS', () {
      const html = r'''
<script>
eval(function(p,a,c,k,e,d){e=function(c){return c.toString(36)};if(!''.replace(/^/,String)){while(c--){d[c.toString(a)]=k[c]||c.toString(a)}k=[function(e){return d[e]}];e=function(){return'\\w+'};c=1};while(c--){if(k[c]){p=p.replace(new RegExp('\\b'+e(c)+'\\b','g'),k[c])}}return p}('g=\'8://c.7.6/5-4-3-2-1/f.0\';e=\'8://c.7.6/5-4-3-2-1/d/9.0\';b=\'8://c.7.6/5-4-3-2-1/a/9.0\';',17,17,'m3u8|d20308920041|9c38|411c|45a1|0c73d32d|com|surrit|https|video|1280x720|source1280||842x480|source842|playlist|source'.split('|'),0,{}))
</script>
''';
      final info = JavApiService.extractMissavPlaylist(
        html,
        'https://missav123.com/dm44/cn/SSIS-001',
      );
      expect(info, isNotNull);
      expect(
        info!.playlistUrl,
        'https://c.surrit.com/0c73d32d-45a1-411c-9c38-d20308920041/playlist.m3u8',
      );
      expect(
        info.sourceMap['source842'],
        'https://c.surrit.com/0c73d32d-45a1-411c-9c38-d20308920041/842x480/video.m3u8',
      );
      expect(
        info.sourceMap['source1280'],
        'https://c.surrit.com/0c73d32d-45a1-411c-9c38-d20308920041/1280x720/video.m3u8',
      );
    });

    test('master playlist 清晰度解析', () {
      const m3u8 = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
640x360/video.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=842x480
842x480/video.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720
1280x720/video.m3u8
''';
      final variants = JavApiService.parseHlsVariants(
        m3u8,
        'https://c.surrit.com/abc/playlist.m3u8',
      );
      expect(variants.map((e) => e.label).toList(), ['360P', '480P', '720P']);
      expect(
        variants.last.url,
        'https://c.surrit.com/abc/1280x720/video.m3u8',
      );
    });

    test('JavLib 列表与详情结构', () {
      const listHtml = '''
<div class="video">
  <a href="?v=javli123abc" title="测试标题"><img src="//pics.example/cover.jpg" /></a>
  <div class="id">SSIS-001</div>
  <div class="title">测试标题</div>
</div>
<a class="page next" href="?page=2">2</a>
''';
      final parsed = JavApiService.parseJavLibList(
        listHtml,
        'https://www.javlibrary.com/cn/vl_newrelease.php',
      );
      expect(parsed.works, hasLength(1));
      expect(parsed.works.first.id, 'javlib:javli123abc');
      expect(parsed.works.first.cover, 'https://pics.example/cover.jpg');
      expect(parsed.works.first.code, 'SSIS-001');
      expect(
        parsed.nextPageUrl,
        'https://www.javlibrary.com/cn/vl_newrelease.php?page=2',
      );

      const detailHtml = '''
<div id="video_title"><h3><a href="?v=javli123abc">测试标题</a></h3></div>
<img id="video_jacket_img" src="//pics.example/cover.jpg" />
<div id="video_id"><span class="text">SSIS-001</span></div>
<div id="video_date"><span class="text">2021-02-19</span></div>
<div id="video_length"><span class="text">150</span></div>
<div id="video_maker"><span class="text"><a>测试片商</a></span></div>
<div id="video_actor"><span class="text"><a>演员A</a></span></div>
<div id="video_genres"><span class="text"><a>剧情</a><a>中文字幕</a></span></div>
''';
      final detail = JavApiService.parseJavLibDetailWithFallback(
        detailHtml,
        'https://www.javlibrary.com/cn/?v=javli123abc',
        parsed.works.first,
      );
      expect(detail.code, 'SSIS-001');
      expect(detail.title, '测试标题');
      expect(detail.date, '2021-02-19');
      expect(detail.maker, '测试片商');
      expect(detail.actresses, contains('演员A'));
      expect(detail.tags, containsAll(['剧情', '中文字幕']));
    });

    test('自定义源列表解析与番号前缀', () {
      const html = '''
<html><body>
  <a href="/v/abc"><img data-src="/img/a.jpg" alt="SSIS-001 Title" /></a>
  <a href="/v/def"><img src="https://x.test/b.jpg" alt="ABC-123 Other" /></a>
  <a rel="next" href="/page/2">下一页</a>
</body></html>
''';
      final result = JavApiService.parseCustomList(
        html,
        'https://example.com/videos',
        sourceId: 'custom_1',
        baseUrl: 'https://example.com/videos',
      );
      expect(result.works, hasLength(2));
      expect(result.works.first.id, 'custom_1:abc');
      expect(result.works.first.code, 'SSIS-001');
      expect(result.works.first.cover, 'https://example.com/img/a.jpg');
      expect(result.nextPageUrl, 'https://example.com/page/2');
      expect(result.works.first.codePrefix, 'SSIS-');
      expect(result.works.last.codePrefix, 'ABC-');
    });

    test('JavWork 新字段序列化兼容旧数据', () {
      const work = JavWork(
        id: 'javdb:ZY5eq',
        source: 'javdb',
        code: 'SSIS-001',
        title: '标题',
        date: '2021-02-19',
        director: '苺原',
        ratingCount: '2302',
        wantCount: '7898',
        watchedCount: '2302',
        stills: ['https://x.test/s1.jpg'],
        magnets: [JavMagnet(name: '4K', url: 'magnet:?xt=urn:btih:abc')],
        reviews: [JavReview(author: 'A', content: '不错', score: '5')],
      );
      final json = work.toJson();
      final back = JavWork.fromJson(json);
      expect(back.director, '苺原');
      expect(back.ratingCount, '2302');
      expect(back.wantCount, '7898');
      expect(back.watchedCount, '2302');
      expect(back.stills, hasLength(1));
      expect(back.magnets.single.name, '4K');
      expect(back.reviews.single.content, '不错');
      expect(back.javdbVideoId, 'ZY5eq');
      expect(back.codePrefix, 'SSIS-');
      // 旧版本 JSON 没有新字段时仍然能读取。
      final legacy = JavWork.fromJson({
        'id': 'javlib:javli1',
        'source': 'javlib',
        'code': 'ABC-123',
        'title': '旧数据',
      });
      expect(legacy.title, '旧数据');
      expect(legacy.director, '');
      expect(legacy.magnets, isEmpty);
    });
  });
}
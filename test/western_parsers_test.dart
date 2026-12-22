import 'package:duanju_app/ui/western/western_api.dart';
import 'package:duanju_app/ui/western/western_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final xvHost = ['www.xv', 'ideos.com'].join();
  final sbHost = ['spank', 'bang.com'].join();

  test('Pornhub 列表解析：视频卡片与下一页', () {
    const html = '''
    <ul>
      <li class="pcVideoListItem" data-video-vkey="abc123">
        <a href="/view_video.php?viewkey=abc123" title="Test PH Video">
          <img src="https://cdn.example/thumb.jpg" alt="Fallback">
          <var class="duration">12:34</var>
          <div class="videoDetailBlock"><a class="username">MakerOne</a></div>
        </a>
      </li>
    </ul>
    <a class="pagination-next" href="/recommended?page=2">Next</a>
    ''';
    final result = WesternApiService.parsePornhubList(
      html,
      'https://site.example/recommended',
    );
    expect(result.works.length, 1);
    final work = result.works.first;
    expect(work.id, 'pornhub:abc123');
    expect(work.source, 'pornhub');
    expect(work.title, 'Test PH Video');
    expect(work.pageUrl, 'https://site.example/view_video.php?viewkey=abc123');
    expect(work.cover, 'https://cdn.example/thumb.jpg');
    expect(work.duration, '12:34');
    expect(work.maker, 'MakerOne');
    expect(result.nextPageUrl, 'https://site.example/recommended?page=2');
  });

  test('Pornhub 详情解析：mediaDefinitions 清晰度与 headers', () {
    const html = r'''
    <html><head>
      <meta property="og:title" content="Test Title - Pornhub">
      <meta property="og:image" content="https://cdn.example/cover.jpg">
      <meta name="description" content="A description">
      <meta name="video:duration" content="754">
    </head><body>
      <a href="/video?search=tag1">Tag One</a>
      <a href="/pornstar/name1">Name One</a>
      <script>
        var flashvars = {
          "mediaDefinitions": [
            {"format":"hls","videoUrl":"https:\/\/cdn.example\/master.m3u8","quality":"1080","height":1080},
            {"format":"hls","videoUrl":"https:\/\/cdn.example\/720.m3u8","quality":"720","height":720},
            {"format":"mp4","videoUrl":"https:\/\/cdn.example\/get_media?token=1","quality":"720"}
          ]
        };
      </script>
    </body></html>
    ''';
    final fallback = const WesternWork(
      id: 'pornhub:abc123',
      source: 'pornhub',
      site: 'pornhub',
      siteName: 'Pornhub',
      title: 'Fallback',
      pageUrl: 'https://site.example/view_video.php?viewkey=abc123',
    );
    final detail = WesternApiService.parsePornhubDetailHtml(
      html,
      fallback.pageUrl,
      fallback,
      cookie: 'sid=1',
    );
    expect(detail.work.title, 'Test Title');
    expect(detail.work.duration, '12:34');
    expect(detail.work.tags, contains('Tag One'));
    expect(detail.work.actresses, contains('Name One'));
    final media = detail.media!;
    expect(media.variants.length, 3);
    expect(media.variants.first.height, 1080);
    expect(media.variants.first.format, 'hls');
    expect(media.headers['Referer'], fallback.pageUrl);
    expect(media.headers['Cookie'], 'sid=1');

    final selected720 = WesternApiService.selectStream(
      media,
      quality: '720p',
    );
    expect(selected720.variant.height, 720);
    expect(selected720.variant.format, 'hls');
    final selectedAuto = WesternApiService.selectStream(media, quality: 'auto');
    expect(selectedAuto.variant.height, 1080);
  });

  test('XVideos 列表解析：三列卡片数据与下一页', () {
    final html = '''
    <div class="thumb-block">
      <div class="thumb-inside">
        <a href="/video.olhahim9f43/some-slug" title="XV Test Title">
          <img data-src="https://cdn.example/xv_thumb.jpg" src="placeholder.jpg">
        </a>
      </div>
      <div class="thumb-under">
        <p class="title"><a href="/video.olhahim9f43/some-slug">XV Test Title</a></p>
        <span class="duration">08:21</span>
        <span class="metadata"><a href="/uploader"><span class="name">UploaderX</span></a></span>
      </div>
    </div>
    <div class="pagination"><a rel="next" href="/?p=2">Next</a></div>
    ''';
    final result = WesternApiService.parseAggregatorList(
      html,
      'https://$xvHost/',
    );
    expect(result.works.length, 1);
    final work = result.works.first;
    expect(work.id, 'xvideos:olhahim9f43');
    expect(work.siteName, 'XVideos');
    expect(work.duration, '08:21');
    expect(work.cover, 'https://cdn.example/xv_thumb.jpg');
    expect(result.nextPageUrl, 'https://$xvHost/?p=2');
  });

  test('XVideos getvideo JSON 解析与清晰度选择', () {
    const jsonBody = '''
    {
      "hls": "https://cdn.example/hls.m3u8",
      "mp4_high": "https://cdn.example/high.mp4",
      "mp4_low": "https://cdn.example/low.mp4"
    }
    ''';
    final pageUrl = 'https://$xvHost/video.olhahim9f43/slug';
    final media = WesternApiService.parseXvideosGetVideoJson(jsonBody, pageUrl);
    expect(media.variants.length, 3);
    expect(media.variants.first.format, 'hls');
    final low = WesternApiService.selectStream(media, quality: '480p');
    expect(low.variant.url, 'https://cdn.example/low.mp4');
  });

  test('SpankBang 列表解析', () {
    final html = '''
    <div class="video-item">
      <a href="/ab12cd/video/test-video" title="SB Test">
        <img data-src="https://cdn.example/sb.jpg" src="data:image/gif;base64,R0lGOD">
      </a>
      <h2><a href="/ab12cd/video/test-video">SB Test</a></h2>
      <span class="duration">10:00</span>
    </div>
    ''';
    final result = WesternApiService.parseAggregatorList(
      html,
      'https://$sbHost/',
    );
    expect(result.works.length, 1);
    expect(result.works.first.id, 'spankbang:ab12cd');
    expect(result.works.first.siteName, 'SpankBang');
    expect(result.works.first.cover, 'https://cdn.example/sb.jpg');
  });

  test('DickDrainers 导览页解析：section-video 与 src0_* 懒加载封面', () {
    const html = '''
    <html><head><base href="https://site.example/tour/" /></head><body>
      <div class="section-video">
        <div class="inner-area clear">
          <div class="videoDetails clear">
            <h3><a href="https://site.example/tour/trailers/SampleScene.html">Sample Scene Title</a></h3>
            <p>Some description text.</p>
            <p><span>Date Added:</span> December 19, 2026</p>
            <p>55&nbsp;min&nbsp;of video</p>
            <div class="featuring clear"><ul>
              <li class="label">Featuring:</li>
              <li class="update_models"><a href="https://site.example/tour/models/model-one.html">Model One</a></li>
            </ul></div>
          </div>
          <div class="episode_thumbs">
            <div class="left"><a href="https://site.example/tour/trailers/SampleScene.html">
              <img alt="" class="mainThumb" src0_1x="/tour/content/contentthumbs/06/71/10671-1x.jpg" src0_2x="/tour/content/contentthumbs/06/71/10671-2x.jpg" />
            </a></div>
          </div>
        </div>
      </div>
    </body></html>
    ''';
    final result = WesternApiService.parseDickDrainersPage(
      html,
      'https://site.example/tour/categories/movies/1/latest/',
    );
    expect(result.works.length, 1);
    final work = result.works.first;
    expect(work.id, 'dickdrainers:SampleScene');
    expect(work.title, 'Sample Scene Title');
    expect(work.cover, 'https://site.example/tour/content/contentthumbs/06/71/10671-2x.jpg');
    expect(work.pageUrl, 'https://site.example/tour/trailers/SampleScene.html');
    expect(work.date, 'December 19, 2026');
    expect(work.duration, '55 min');
    expect(work.actresses, contains('Model One'));
    expect(work.previewOnly, isTrue);
  });

  test('通用聚合列表与流地址提取（m3u8/mp4/iframe）', () {
    const listHtml = '''
    <main>
      <article class="post-item">
        <a href="/watch/12345" title="Generic Video">
          <img data-src="https://cdn.example/generic.jpg" src="https://cdn.example/blank.gif">
        </a>
        <div class="duration">05:30</div>
      </article>
    </main>
    <a class="next page-numbers" href="/page/2/">Next</a>
    ''';
    final list = WesternApiService.parseAggregatorList(
      listHtml,
      'https://agg.example/producers/test',
    );
    expect(list.works.length, 1);
    expect(list.works.first.title, 'Generic Video');
    expect(list.works.first.pageUrl, 'https://agg.example/watch/12345');
    expect(list.nextPageUrl, 'https://agg.example/page/2/');

    const detailHtml = r'''
    <html><head>
      <meta property="og:title" content="Generic Detail">
      <meta property="og:image" content="https://cdn.example/cover.jpg">
    </head><body>
      <video>
        <source src="https://cdn.example/720p/video.mp4">
      </video>
      <script>
        var stream_data = {"hls":"https:\/\/cdn.example\/playlist.m3u8"};
      </script>
      <iframe src="https://player.example/embed/123"></iframe>
    </body></html>
    ''';
    final variants = WesternApiService.extractMediaVariants(
      detailHtml,
      'https://agg.example/watch/12345',
    );
    expect(variants.length, 2);
    expect(variants.first.format, 'hls');
    expect(variants.first.url, 'https://cdn.example/playlist.m3u8');
    expect(variants.any((v) => v.height == 720 && v.format == 'mp4'), isTrue);
  });
}
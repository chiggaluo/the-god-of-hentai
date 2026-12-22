import 'package:duanju_app/kiko/src/models/dlsite_work.dart';
import 'package:duanju_app/kiko/src/services/dlsite_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('DLsite 游戏搜索限定在游戏分类内，分页地址正确', () {
    final api = DlsiteApiService(catalog: DlsiteCatalog.game);
    expect(
      api.searchUrl('夏色 社团', page: 1),
      'https://www.dlsite.com/maniax/fsr/=/'
      'work_type_category%5B0%5D/game/'
      'keyword/%E5%A4%8F%E8%89%B2%20%E7%A4%BE%E5%9B%A2/',
    );
    expect(api.searchUrl('夏色 社团', page: 3), endsWith('/page/3/'));
  });

  test('纯 RJ/RE 编号按编号搜索，不附加分类过滤', () {
    final api = DlsiteApiService(catalog: DlsiteCatalog.game);
    final url = api.searchUrl('rj01234567', page: 1);
    expect(
      url,
      'https://www.dlsite.com/maniax/fsr/=/'
      'keyword/RJ01234567/',
    );
    expect(url, isNot(contains('work_type')));
  });

  test('DLsite 音声搜索保留音声分类过滤', () {
    final api = DlsiteApiService(catalog: DlsiteCatalog.voice);
    expect(api.searchUrl('测试', page: 1), contains('work_type%5B0%5D/SOU/'));
  });

  test('DLsite 游戏列表与音声一样显式带 page/1 且分页只替换页码', () {
    final game = DlsiteApiService(catalog: DlsiteCatalog.game);
    final voice = DlsiteApiService(catalog: DlsiteCatalog.voice);
    final gameFirst = game.listUrl(1);
    final voiceFirst = voice.listUrl(1);
    expect(gameFirst, contains('/work_type_category%5B0%5D/game/'));
    expect(gameFirst, contains('/per_page/100/'));
    expect(gameFirst, contains('/page/1/'));
    expect(
      gameFirst,
      endsWith('/lang_options%5B1%5D/%E8%A8%80%E8%AA%9E%E4%B8%8D%E8%A6%81'),
    );
    expect(game.listUrl(3), gameFirst.replaceFirst('/page/1/', '/page/3/'));
    expect(voice.listUrl(3), voiceFirst.replaceFirst('/page/1/', '/page/3/'));
  });

  test('音声与游戏详情地址统一为标准作品页并保留 maniax/pro/aix 分区', () {
    expect(
      DlsiteApiService.normalizeWorkUrl(
        'https://www.dlsite.com/pro/work/=/product_id/VJ01007222.html?locale=ja_JP',
      ),
      'https://www.dlsite.com/pro/work/=/product_id/VJ01007222.html',
    );
    expect(
      DlsiteApiService.normalizeWorkUrl(
        'https://www.dlsite.com/aix/work/=/product_id/RJ01721789.html',
      ),
      'https://www.dlsite.com/aix/work/=/product_id/RJ01721789.html',
    );
    expect(
      DlsiteApiService.normalizeWorkUrl(
        'https://www.dlsite.com/maniax/work/=/product_id/rj01721789.html',
      ),
      'https://www.dlsite.com/maniax/work/=/product_id/RJ01721789.html',
    );
    expect(
      DlsiteApiService.normalizeWorkUrl('RJ01804245'),
      'https://www.dlsite.com/maniax/work/=/product_id/RJ01804245.html',
    );
    expect(
      DlsiteApiService.normalizeWorkUrl('VJ01007222'),
      'https://www.dlsite.com/pro/work/=/product_id/VJ01007222.html',
    );
  });

  test('列表卡片信息可生成详情页兜底数据', () {
    const work = DlsiteWork(
      id: 'VJ01007222',
      title: '测试游戏',
      url: 'https://www.dlsite.com/maniax/work/=/product_id/VJ01007222.html',
      imageUrl: 'https://img.example/cover.jpg',
      circle: '测试社团',
      author: '',
      priceText: '1,980円',
      salesText: '123',
      sales: 123,
      rating: 4.5,
      reviewCount: 10,
    );
    final detail = DlsiteWorkDetail.fromWork(work, isPartial: true);
    expect(detail.id, 'VJ01007222');
    expect(detail.title, '测试游戏');
    expect(detail.circle, '测试社团');
    expect(detail.images, ['https://img.example/cover.jpg']);
    expect(detail.priceText, '1,980円');
    expect(detail.isPartial, isTrue);
  });
}

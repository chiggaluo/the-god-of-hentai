import 'package:duanju_app/kiko/src/services/dlsite_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('DLsite 游戏搜索限定在游戏分类内，分页地址正确', () {
    final api = DlsiteApiService(catalog: DlsiteCatalog.game);
    expect(
      api.searchUrl('夏色 社团', page: 1),
      'https://www.dlsite.com/maniax/fsr/=/' 'work_type_category%5B0%5D/game/' 'keyword/%E5%A4%8F%E8%89%B2%20%E7%A4%BE%E5%9B%A2/',
    );
    expect(
      api.searchUrl('夏色 社团', page: 3),
      endsWith('/page/3/'),
    );
  });

  test('纯 RJ/RE 编号按编号搜索，不附加分类过滤', () {
    final api = DlsiteApiService(catalog: DlsiteCatalog.game);
    final url = api.searchUrl('rj01234567', page: 1);
    expect(url, 'https://www.dlsite.com/maniax/fsr/=/' 'keyword/RJ01234567/');
    expect(url, isNot(contains('work_type')));
  });

  test('DLsite 音声搜索保留音声分类过滤', () {
    final api = DlsiteApiService(catalog: DlsiteCatalog.voice);
    expect(
      api.searchUrl('测试', page: 1),
      contains('work_type%5B0%5D/SOU/'),
    );
  });
}
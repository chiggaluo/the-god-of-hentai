import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/kiko/src/models/dlsite_work.dart';
import 'package:duanju_app/kiko/src/utils/dlsite_saved_lookup.dart';

DlsiteWork _work(String id, {String url = '', String title = '作品'}) {
  return DlsiteWork(
    id: id,
    title: title,
    url: url,
    imageUrl: '',
    circle: '',
    author: '',
    priceText: '',
    salesText: '',
    sales: null,
    rating: null,
    reviewCount: null,
  );
}

void main() {
  group('findDlsiteSavedWork', () {
    test('matches normalized RJ code regardless of case and separators', () {
      final saved = [_work('RJ01804480', title: '已收藏作品')];
      expect(findDlsiteSavedWork(saved, 'rj-01804480')?.title, '已收藏作品');
      expect(findDlsiteSavedWork(saved, ' RJ 01804480 ')?.id, 'RJ01804480');
    });

    test('matches pure numeric input and URL fallback', () {
      final saved = [
        _work(
          '',
          url:
              'https://www.dlsite.com/maniax/work/=/product_id/RJ01804480.html',
        ),
      ];
      expect(findDlsiteSavedWork(saved, '01804480')?.id, '');
    });

    test('returns null for missing or unidentifiable code', () {
      final saved = [_work('RJ01804480')];
      expect(findDlsiteSavedWork(saved, 'RJ00000001'), isNull);
      expect(findDlsiteSavedWork(saved, ''), isNull);
      expect(findDlsiteSavedWork(saved, null), isNull);
    });
  });
}

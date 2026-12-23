import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/manga/eh_parser.dart';
import 'package:duanju_app/manga/manga_models.dart';

void main() {
  test('compact gallery list keeps cover width and height from img style', () {
    const html = '''
<html><body>
<table class="itg gltc"><tbody>
<tr>
  <td class="gl1c"><div class="cn">Doujinshi</div></td>
  <td class="gl2c">
    <div class="glthumb"><div><img src="https://ehgt.org/cover.jpg" style="height:350px;width:250px"></div></div>
    <div><div id="posted_123" style="border-color:#f00;" title="Favorites"></div></div>
  </td>
  <td class="gl3c glname"><a href="https://exhentai.org/g/123/abc/"><div class="glink">Demo title</div></a></td>
  <td class="gl4c glhide"><div>1</div><div>12 pages</div></td>
</tr>
</tbody></table>
</body></html>
''';

    final result = EhParser.parseGalleryPage(html);
    expect(result.galleries, hasLength(1));
    final g = result.galleries.first;
    expect(g.coverUrl, 'https://ehgt.org/cover.jpg');
    expect(g.coverWidth, 250);
    expect(g.coverHeight, 350);
  });

  test('detail page parses cover dimensions and keeps them on gallery', () {
    const html = '''
<html><body>
<div id="gd1"><div style="width:250px; height:355px; background:transparent url(https://ehgt.org/cover.jpg) -0px -0px no-repeat"></div></div>
<h1 id="gn">Detail title</h1>
<h1 id="gj">詳細タイトル</h1>
<div id="gdc"><div class="cs">Manga</div></div>
<table id="gdd"><tbody>
  <tr><td class="gdt1">Language:</td><td class="gdt2">english</td></tr>
  <tr><td class="gdt1">File Size:</td><td class="gdt2">12.3 MiB</td></tr>
  <tr><td class="gdt1">Length:</td><td class="gdt2">12 pages</td></tr>
  <tr><td class="gdt1">Posted:</td><td class="gdt2">2026-12-23 12:00</td></tr>
</tbody></table>
</body></html>
''';

    const base = MangaGallery(gid: 123, token: 'abc', title: 'Demo');
    final detail = EhParser.parseDetailPage(html, base: base, baseUrl: 'https://exhentai.org');
    expect(detail.gallery.coverWidth, 250);
    expect(detail.gallery.coverHeight, 355);
    expect(detail.gallery.title, 'Detail title');
  });

  test('favorite copy preserves cover metadata', () {
    const gallery = MangaGallery(
      gid: 1,
      token: 'abc',
      title: 'demo',
      coverWidth: 250,
      coverHeight: 350,
    );
    final moved = gallery.copyWithFavorite(
      categoryIndex: 2,
      categoryName: 'Favorites',
    );
    expect(moved.coverWidth, 250);
    expect(moved.coverHeight, 350);
    final copied = gallery.copyWith(title: 'new title');
    expect(copied.coverWidth, 250);
    expect(copied.coverHeight, 350);
  });
}
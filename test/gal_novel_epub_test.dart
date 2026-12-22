import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:duanju_app/ui/gal_novel/epub_service.dart';
import 'package:duanju_app/ui/gal_novel/novel_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('epub prepare extracts chapters, images and cover', () async {
    final tmp = Directory.systemTemp.createTempSync('novel_epub_test_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    final archive = Archive();
    void add(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('mimetype', 'application/epub+zip');
    add(
      'META-INF/container.xml',
      '<?xml version="1.0"?><container><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
    );
    add('OEBPS/content.opf', '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>测试书籍</dc:title><dc:creator>作者甲</dc:creator>
<meta name="cover" content="cover-img"/>
</metadata>
<manifest>
<item id="cover-img" href="Images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
<item id="pic" href="Images/pic.png" media-type="image/png"/>
<item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
<item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
</manifest>
<spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''');
    add('OEBPS/Images/cover.jpg', 'fake-cover-bytes');
    add('OEBPS/Images/pic.png', 'fake-pic-bytes');
    add('OEBPS/Images/char.png', 'fake-char-bytes');
    add('OEBPS/Images/scene-bg.png', 'fake-scene-bg-bytes');
    add('OEBPS/audio/voice.ogg', 'fake-audio-bytes');
    add('OEBPS/audio/bgm.mp3', 'fake-mp3-bytes');
    add(
      'OEBPS/Text/ch1.xhtml',
      '''<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head><body>
<h1>第一章</h1>
<p>Hello world, this is an English line.</p>
<p>这是中文翻译行。</p>
<img src="../Images/pic.png" alt="pic"/>
<svg xmlns:xlink="http://www.w3.org/1999/xlink"><image xlink:href="../Images/char.png" width="120" height="240"/></svg>
<div style="background-image: url('../Images/scene-bg.png'); width: 200px; height: 120px;"></div>
<p>日本語のテストです。</p>
<audio controls="controls" autoplay="autoplay" src="../audio/voice.ogg"></audio>
<p><audio controls="controls"><source src="../audio/bgm.mp3" type="audio/mpeg"/></audio></p>
</body></html>''',
    );
    add(
      'OEBPS/Text/ch2.xhtml',
      '''<html><head><title>第二章</title></head><body><p>Second chapter.</p></body></html>''',
    );

    final epubFile = File(p.join(tmp.path, 'sample.epub'));
    final zipBytes = ZipEncoder().encode(archive)!;
    await epubFile.writeAsBytes(zipBytes);

    final result = await EpubService.prepareBook(
      bookId: 'book1',
      epubPath: epubFile.path,
    );
    expect(result.title, '测试书籍');
    expect(result.author, '作者甲');
    expect(result.coverPath, isNotNull);
    expect(File(result.coverPath!).existsSync(), isTrue);

    final html = await File(result.htmlPath).readAsString();
    expect(html, contains('Hello world, this is an English line.'));
    expect(html, contains('这是中文翻译行。'));
    expect(html, contains('OEBPS/Images/pic.png'));
    expect(html, contains('OEBPS/Images/char.png'));
    expect(html, contains('OEBPS/Images/scene-bg.png'));
    expect(html, isNot(contains('../Images/scene-bg.png')));
    expect(html, isNot(contains('../Images/char.png')));
    expect(html, isNot(contains('../Images/pic.png')));
    expect(html, contains('height: 25vh'));
    expect(
      html,
      contains("querySelectorAll('img, image, use, object, embed, [style]')"),
    );
    expect(html, contains('sticky-prev-stack'));
    expect(html, contains('data-chapter-index="2"'));
    expect(html, contains('sticky-prev'));
    expect(html, contains('shouldTranslate'));
    expect(html, contains('readerApplySettings'));
    expect(html, contains('readerScrollToProgress'));
    expect(
      File(
        p.join(File(result.htmlPath).parent.path, 'OEBPS', 'Images', 'pic.png'),
      ).existsSync(),
      isTrue,
    );
    // 内嵌音频需要解包到缓存目录，并替换为手动播放的卡片（禁止 autoplay）。
    final cacheRoot = File(result.htmlPath).parent.path;
    expect(
      File(p.join(cacheRoot, 'OEBPS', 'audio', 'voice.ogg')).existsSync(),
      isTrue,
    );
    expect(
      File(p.join(cacheRoot, 'OEBPS', 'audio', 'bgm.mp3')).existsSync(),
      isTrue,
    );
    expect(html, contains('epub-audio-card'));
    expect(html, contains('data-audio-src="OEBPS/audio/voice.ogg"'));
    expect(html, contains('data-audio-src="OEBPS/audio/bgm.mp3"'));
    expect(html, isNot(contains('autoplay')));
    expect(html, isNot(contains('readerAudioUpdate')));
    expect(html, isNot(contains('audioToggle')));
    expect(html, contains('new Audio'));
    expect(html, contains('readerSetAudioSpeed'));
    expect(html, contains('pumpVisibleTranslations'));
    expect(html, contains('--translation-color'));
    expect(html, contains('--translation-font'));
    expect(html, isNot(contains('../audio/voice.ogg')));
  });

  test('cleanupNovelBookFiles removes failed import artifacts', () async {
    final tmp = Directory.systemTemp.createTempSync('novel_cleanup_test_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    final root = p.join(tmp.path, 'gal_novels');
    final epub = File(p.join(root, 'books', 'novel_failed.epub'));
    final cache = File(p.join(root, 'cache', 'novel_failed', 'index.html'));
    final cover = File(p.join(root, 'covers', 'novel_failed.jpg'));
    for (final file in [epub, cache, cover]) {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('partial');
    }
    final other = File(p.join(root, 'books', 'novel_other.epub'))
      ..writeAsStringSync('keep');

    await cleanupNovelBookFiles('novel_failed');

    expect(epub.existsSync(), isFalse);
    expect(cache.parent.existsSync(), isFalse);
    expect(cover.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });
}

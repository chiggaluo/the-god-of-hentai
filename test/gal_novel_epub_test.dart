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
<item id="css" href="Styles/book.css" media-type="text/css"/>
<item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
<item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
</manifest>
<spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''');
    add('OEBPS/Styles/book.css', '''@import url("fonts.css");
body { font-family: "JPEmb", serif; font-size: 12pt; line-height: 1.4; }
p.jp-note { font-family: "JPEmb"; font-size: 1.1em; }
div.bg { background-image: url("../Images/scene-bg.png"); }
''');
    add(
      'OEBPS/Styles/fonts.css',
      '@font-face { font-family: "JPEmb"; src: url("/OEBPS/Fonts/jp.otf") format("opentype"); }',
    );
    add('OEBPS/Fonts/jp.otf', 'fake-font-bytes');
    add('OEBPS/Images/cover.jpg', 'fake-cover-bytes');
    add('OEBPS/Images/pic.png', 'fake-pic-bytes');
    add('OEBPS/Images/char.png', 'fake-char-bytes');
    add('OEBPS/Images/scene-bg.png', 'fake-scene-bg-bytes');
    add('OEBPS/audio/voice.ogg', 'fake-audio-bytes');
    add('OEBPS/audio/bgm.mp3', 'fake-mp3-bytes');
    add(
      'OEBPS/Text/ch1.xhtml',
      '''<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title>
<style>.chapter-font { font-family: "JPEmb"; font-size: 14px; line-height: 1.2; }</style>
</head><body>
<h1>第一章</h1>
<p class="chapter-font">Hello world, this is an English line.</p>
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
    // EPUB 原书 @font-face / 字体族需要进入 index.html，且字体路径改写到缓存根目录。
    final cssStart = html.indexOf('<style id="epub-book-css">');
    final cssEnd = html.indexOf('</style>', cssStart);
    expect(cssStart, greaterThanOrEqualTo(0));
    final bookCss = html.substring(cssStart, cssEnd);
    expect(bookCss, contains('@font-face'));
    expect(bookCss, contains('OEBPS/Fonts/jp.otf'));
    expect(bookCss, contains('font-family: "JPEmb", serif'));
    expect(bookCss, contains('.chapter-font'));
    // 原书绝对字号和固定行高被剔除，交给阅读器字号/行距设置控制。
    expect(bookCss, isNot(contains('font-size: 12pt')));
    expect(bookCss, isNot(contains('line-height: 1.4')));
    expect(bookCss, isNot(contains('font-size: 14px')));
    expect(bookCss, contains('font-size: 1.1em'));
    expect(html, contains('reader-override-css'));
    expect(html, contains('--reader-line-height'));
    expect(html, contains('pumpVisibleTranslations'));
    expect(html, contains('var translationPrefetchPages = 2;'));
    expect(html, contains('var translationMaxConcurrent = 10;'));
    expect(html, contains('var translationPrefetchMaxConcurrent = 2;'));
    expect(html, contains('function ensureTranslationPlaceholder'));
    expect(html, contains('data-translation-placeholder'));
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

  test('prepareBook reuses cached index.html instead of re-extracting', () async {
    final tmp = Directory.systemTemp.createTempSync('novel_cache_test_');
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
    add(
      'OEBPS/content.opf',
      '''<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>缓存书</dc:title><dc:creator>作者乙</dc:creator></metadata>
<manifest><item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="c1"/></spine></package>''',
    );
    add('OEBPS/Text/ch1.xhtml', '<html><body><p>Cache me.</p></body></html>');
    final epubFile = File(p.join(tmp.path, 'cache.epub'));
    await epubFile.writeAsBytes(ZipEncoder().encode(archive)!);

    final first = await EpubService.prepareBook(
      bookId: 'book_cache',
      epubPath: epubFile.path,
    );
    final indexFile = File(first.htmlPath);
    final marker = File(p.join(indexFile.parent.path, '.prepared.json'));
    expect(marker.existsSync(), isTrue);
    expect(indexFile.readAsStringSync(), contains('Cache me.'));

    // 若第二次调用重新解包，会把 index.html 覆盖掉。
    indexFile.writeAsStringSync('<!-- sentinel -->');
    final stamp = indexFile.statSync().modified;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final second = await EpubService.prepareBook(
      bookId: 'book_cache',
      epubPath: epubFile.path,
    );
    expect(second.htmlPath, first.htmlPath);
    expect(second.title, '缓存书');
    expect(second.author, '作者乙');
    expect(indexFile.readAsStringSync(), '<!-- sentinel -->');
    expect(indexFile.statSync().modified, stamp);
  });

  test('prepareBook rebuilds stale schema-3 cache with old sticky image CSS', () async {
    final tmp = Directory.systemTemp.createTempSync('novel_legacy_test_');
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
    add(
      'OEBPS/content.opf',
      '''<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>旧缓存书</dc:title></metadata>
<manifest><item id="css" href="Styles/book.css" media-type="text/css"/>
<item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="c1"/></spine></package>''',
    );
    add(
      'OEBPS/Styles/book.css',
      '@font-face { font-family: "BookFont"; src: url("../Fonts/f.otf"); } body { font-family: "BookFont"; }',
    );
    add('OEBPS/Fonts/f.otf', 'font-bytes');
    add(
      'OEBPS/Text/ch1.xhtml',
      '<html><body><p>Rebuilt content.</p></body></html>',
    );
    final epubFile = File(p.join(tmp.path, 'legacy.epub'));
    await epubFile.writeAsBytes(ZipEncoder().encode(archive)!);

    final cacheDir = Directory(
      p.join(tmp.path, 'gal_novels', 'cache', 'book_legacy'),
    )..createSync(recursive: true);
    final index = File(p.join(cacheDir.path, 'index.html'))
      ..writeAsStringSync(
        '<!DOCTYPE html><html><head><title>旧版缓存</title></head><body>old</body></html>',
      );
    final stat = epubFile.statSync();
    File(p.join(cacheDir.path, '.prepared.json')).writeAsStringSync(
      jsonEncode({
        'schema': 3,
        'sourceLength': stat.size,
        'sourceModifiedMs': stat.modified.millisecondsSinceEpoch,
        'title': '旧缓存书',
        'author': '',
        'coverFile': null,
      }),
    );

    final result = await EpubService.prepareBook(
      bookId: 'book_legacy',
      epubPath: epubFile.path,
    );
    expect(result.title, '旧缓存书');
    expect(result.htmlPath, index.path);
    final rebuilt = index.readAsStringSync();
    expect(rebuilt, contains('Rebuilt content.'));
    expect(rebuilt, contains('@font-face'));
    expect(rebuilt, contains('OEBPS/Fonts/f.otf'));
    // 新生成的阅读页必须让顶部悬浮图位于刘海安全区下方，且图片完整缩放进 1/4 区域。
    expect(rebuilt, contains('--reader-safe-top: 0px;'));
    expect(rebuilt, contains('padding: calc(16px + var(--reader-safe-top, 0px))'));
    expect(rebuilt, contains('top: var(--reader-safe-top, 0px);'));
    expect(rebuilt, contains('height: 25vh;'));
    expect(rebuilt, contains('max-height: calc(25vh - 12px);'));
    final marker =
        jsonDecode(
              File(p.join(cacheDir.path, '.prepared.json')).readAsStringSync(),
            )
            as Map;
    expect(marker['schema'], 4);
    expect(marker['readerAssets'], isNotEmpty);
  });

  test('prepareBook rebuilds cache when only reader assets change', () async {
    final tmp = Directory.systemTemp.createTempSync('novel_assets_test_');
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
    add(
      'OEBPS/content.opf',
      '''<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>资源更新书</dc:title></metadata>
<manifest><item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="c1"/></spine></package>''',
    );
    add('OEBPS/Text/ch1.xhtml', '<html><body><p>Fresh assets.</p></body></html>');
    final epubFile = File(p.join(tmp.path, 'assets.epub'));
    await epubFile.writeAsBytes(ZipEncoder().encode(archive)!);

    final first = await EpubService.prepareBook(
      bookId: 'book_assets',
      epubPath: epubFile.path,
    );
    final index = File(first.htmlPath);
    final markerFile = File(p.join(index.parent.path, '.prepared.json'));
    final marker = jsonDecode(markerFile.readAsStringSync()) as Map;
    marker['readerAssets'] = 'outdated-fingerprint';
    markerFile.writeAsStringSync(jsonEncode(marker));
    index.writeAsStringSync('<!-- stale index -->');

    final rebuilt = await EpubService.prepareBook(
      bookId: 'book_assets',
      epubPath: epubFile.path,
    );
    expect(rebuilt.htmlPath, first.htmlPath);
    expect(index.readAsStringSync(), contains('Fresh assets.'));
    expect(index.readAsStringSync(), contains('--reader-safe-top: 0px;'));
  });

  test('importFromPath copies file and only reads metadata/cover', () async {
    final tmp = Directory.systemTemp.createTempSync('novel_import_test_');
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
    add(
      'OEBPS/content.opf',
      '''<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>导入书</dc:title><dc:creator>作者丙</dc:creator>
<meta name="cover" content="cover-img"/></metadata>
<manifest><item id="cover-img" href="Images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
<item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="c1"/></spine></package>''',
    );
    add('OEBPS/Images/cover.jpg', 'cover-bytes');
    add('OEBPS/Images/scene.png', 'huge-unused-scene');
    add('OEBPS/Text/ch1.xhtml', '<html><body><p>Hello.</p></body></html>');
    final source = File(p.join(tmp.path, '导入源文件.epub'));
    await source.writeAsBytes(ZipEncoder().encode(archive)!);

    final result = await EpubService.importFromPath(
      bookId: 'novel_import_1',
      sourcePath: source.path,
      fallbackTitle: '导入源文件.epub',
    );
    expect(result.title, '导入书');
    expect(result.author, '作者丙');
    expect(result.coverPath, isNotNull);
    expect(File(result.coverPath!).existsSync(), isTrue);

    final copied = File(
      p.join(tmp.path, 'gal_novels', 'books', 'novel_import_1.epub'),
    );
    expect(copied.existsSync(), isTrue);
    expect(copied.lengthSync(), source.lengthSync());

    // 导入阶段不建正文缓存（不解包整本书）。
    final cacheDir = Directory(
      p.join(tmp.path, 'gal_novels', 'cache', 'novel_import_1'),
    );
    expect(cacheDir.existsSync(), isFalse);

    // 真正的解包发生在第一次 prepareBook。
    final prepared = await EpubService.prepareBook(
      bookId: 'novel_import_1',
      epubPath: copied.path,
    );
    expect(File(prepared.htmlPath).existsSync(), isTrue);
    expect(
      File(p.join(cacheDir.path, 'OEBPS', 'Images', 'scene.png')).existsSync(),
      isTrue,
    );
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:duanju_app/ui/gal_novel/novel_folder_library.dart';
import 'package:duanju_app/ui/gal_novel/novel_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

Future<File> _writeEpub(String path, {required String title}) async {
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
<dc:title>$title</dc:title><dc:creator>文件夹作者</dc:creator>
</metadata>
<manifest><item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="c1"/></spine>
</package>''');
  add(
    'OEBPS/Text/ch1.xhtml',
    '<html><head><title>第一章</title></head><body><p>正文 $title</p></body></html>',
  );
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(ZipEncoder().encode(archive)!);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('NovelLibrary JSON roundtrip keeps bookmark, mode and hidden keys', () {
    final library = NovelLibrary(
      id: 'lib1',
      name: '我的书库',
      path: r'F:\Books',
      addedAt: DateTime(2026, 12, 23, 10, 30),
      inPlace: false,
      bookmark: 'Ym9va21hcms=',
      hiddenSourceKeys: {'f:\\books\\hidden.epub'},
    );
    final restored = NovelLibrary.fromJson(library.toJson());
    expect(restored.id, 'lib1');
    expect(restored.name, '我的书库');
    expect(restored.path, r'F:\Books');
    expect(restored.inPlace, isFalse);
    expect(restored.bookmark, 'Ym9va21hcms=');
    expect(restored.hiddenSourceKeys, {'f:\\books\\hidden.epub'});

    final book = NovelBook(
      id: 'b1',
      title: '书名',
      author: '作者',
      filePath: r'F:\Books\b1.epub',
      sourcePath: r'F:\Books\b1.epub',
      relativePath: 'sub/b1.epub',
      addedAt: DateTime(2026, 12, 23),
      groupId: 'lib1',
      inPlace: true,
    );
    final restoredBook = NovelBook.fromJson(book.toJson());
    expect(restoredBook.groupId, 'lib1');
    expect(restoredBook.sourcePath, r'F:\Books\b1.epub');
    expect(restoredBook.relativePath, 'sub/b1.epub');
    expect(restoredBook.inPlace, isTrue);
    // 旧数据没有 groupId/inPlace 时仍按普通书库书籍加载。
    final legacy = NovelBook.fromJson({
      'id': 'legacy',
      'title': '旧书',
      'author': '',
      'filePath': '/tmp/legacy.epub',
      'addedAt': '2025-01-01T00:00:00.000',
    });
    expect(legacy.groupId, isNull);
    expect(legacy.inPlace, isFalse);
  });

  test(
    'in-place folder scan reads external EPUB without copying and detects new files',
    () async {
      final tmp = Directory.systemTemp.createTempSync('novel_folder_test_');
      PathProviderPlatform.instance = _FakePathProvider(
        p.join(tmp.path, 'app'),
      );
      final external = Directory(p.join(tmp.path, 'library'))..createSync();
      final epubA = await _writeEpub(
        p.join(external.path, 'a.epub'),
        title: '外部甲',
      );

      final library = NovelLibrary(
        id: 'lib-inplace',
        name: '外部书库',
        path: external.path,
        addedAt: DateTime(2026, 12, 23),
      );
      final first = await NovelFolderLibraryService.scanFolder(
        library: library,
        existingBooks: const [],
      );
      expect(first.errors, isEmpty);
      expect(first.added, hasLength(1));
      expect(first.added.single.title, '外部甲');
      expect(first.added.single.inPlace, isTrue);
      expect(first.added.single.groupId, library.id);
      expect(
        NovelFolderLibraryService.pathKey(first.added.single.filePath),
        NovelFolderLibraryService.pathKey(epubA.path),
      );
      // 原位读取不能复制 EPUB 到应用书库目录。
      final copied = File(
        p.join(
          tmp.path,
          'app',
          'gal_novels',
          'books',
          '${first.added.single.id}.epub',
        ),
      );
      expect(copied.existsSync(), isFalse);

      // 再次扫描不会重复加入同一本书。
      final second = await NovelFolderLibraryService.scanFolder(
        library: library,
        existingBooks: first.added,
      );
      expect(second.added, isEmpty);
      expect(second.errors, isEmpty);

      // 文件夹里新增 EPUB 后，下一次扫描自动识别。
      await _writeEpub(p.join(external.path, 'deep', 'b.epub'), title: '外部乙');
      final third = await NovelFolderLibraryService.scanFolder(
        library: library,
        existingBooks: first.added,
      );
      expect(third.added, hasLength(1));
      expect(third.added.single.title, '外部乙');
      expect(third.added.single.inPlace, isTrue);

      // 用户主动删除的原始文件记录在 hiddenSourceKeys 后不再自动加回。
      final hiddenLibrary = library.copyWith(
        hiddenSourceKeys: {NovelFolderLibraryService.pathKey(epubA.path)},
      );
      final fourth = await NovelFolderLibraryService.scanFolder(
        library: hiddenLibrary,
        existingBooks: third.added.isEmpty
            ? first.added
            : [...first.added, ...third.added.where((e) => e.title == '外部乙')],
      );
      expect(fourth.added, isEmpty);
    },
  );

  test(
    'copyGroupToLibrary migrates in-place books and preserves progress',
    () async {
      final tmp = Directory.systemTemp.createTempSync(
        'novel_folder_copy_test_',
      );
      PathProviderPlatform.instance = _FakePathProvider(
        p.join(tmp.path, 'app'),
      );
      final external = Directory(p.join(tmp.path, 'library'))..createSync();
      final epub = await _writeEpub(
        p.join(external.path, 'a.epub'),
        title: '甲',
      );
      final library = NovelLibrary(
        id: 'lib-copy',
        name: '书库',
        path: external.path,
        addedAt: DateTime(2026, 12, 23),
        inPlace: false,
      );

      final scan = await NovelFolderLibraryService.scanFolder(
        library: library,
        existingBooks: const [],
      );
      expect(scan.added, hasLength(1));
      final original = scan.added.single;
      expect(original.inPlace, isFalse);
      expect(original.sourcePath, isNotNull);
      expect(
        Directory(p.join(tmp.path, 'app', 'gal_novels', 'books')).listSync(),
        hasLength(1),
      );
      expect(File(original.filePath).existsSync(), isTrue);
      expect(epub.existsSync(), isTrue);
      expect(
        NovelFolderLibraryService.pathKey(original.filePath) ==
            NovelFolderLibraryService.pathKey(epub.path),
        isFalse,
      );

      // 模拟原位读取的书带阅读进度，取消原位读取后进度与 id 原样保留。
      final inPlaceBook = NovelBook(
        id: original.id,
        title: original.title,
        author: original.author,
        filePath: p.join(external.path, 'a.epub'),
        sourcePath: p.join(external.path, 'a.epub'),
        coverPath: original.coverPath,
        addedAt: original.addedAt,
        progress: 0.42,
        favorite: true,
        groupId: library.id,
        inPlace: true,
      );
      final copy = await NovelFolderLibraryService.copyGroupToLibrary(
        library: library,
        books: [inPlaceBook],
      );
      expect(copy.errors, isEmpty);
      expect(copy.updated, hasLength(1));
      final updated = copy.updated.single;
      expect(updated.id, inPlaceBook.id);
      expect(updated.progress, 0.42);
      expect(updated.favorite, isTrue);
      expect(updated.inPlace, isFalse);
      expect(updated.filePath, isNot(inPlaceBook.filePath));
      expect(File(updated.filePath).existsSync(), isTrue);
      expect(epub.existsSync(), isTrue);

      // 重新开启原位读取后，有原始文件的书会改回读取外部文件。
      final back = await NovelFolderLibraryService.convertGroupToInPlace(
        library: library.copyWith(inPlace: true),
        books: [updated],
      );
      expect(back.errors, isEmpty);
      expect(back.updated, hasLength(1));
      expect(back.updated.single.inPlace, isTrue);
      expect(back.updated.single.progress, 0.42);
      expect(
        NovelFolderLibraryService.pathKey(back.updated.single.filePath),
        NovelFolderLibraryService.pathKey(epub.path),
      );
    },
  );

  test(
    'non-in-place scan copies only new source files and does not duplicate',
    () async {
      final tmp = Directory.systemTemp.createTempSync(
        'novel_folder_plain_test_',
      );
      PathProviderPlatform.instance = _FakePathProvider(
        p.join(tmp.path, 'app'),
      );
      final external = Directory(p.join(tmp.path, 'library'))..createSync();
      await _writeEpub(p.join(external.path, 'one.epub'), title: '第一本');
      final library = NovelLibrary(
        id: 'lib-plain',
        name: '复制书库',
        path: external.path,
        addedAt: DateTime(2026, 12, 23),
        inPlace: false,
      );
      final first = await NovelFolderLibraryService.scanFolder(
        library: library,
        existingBooks: const [],
      );
      expect(first.added, hasLength(1));
      expect(first.added.single.inPlace, isFalse);

      await _writeEpub(p.join(external.path, 'two.epub'), title: '第二本');
      final second = await NovelFolderLibraryService.scanFolder(
        library: library,
        existingBooks: first.added,
        copyNew: true,
      );
      expect(second.added, hasLength(1));
      expect(second.added.single.inPlace, isFalse);

      final third = await NovelFolderLibraryService.scanFolder(
        library: library,
        existingBooks: [...first.added, ...second.added],
        copyNew: true,
      );
      expect(third.added, isEmpty);
    },
  );

  test(
    'folder path changes after resume keep books reachable via relativePath',
    () async {
      final tmp = Directory.systemTemp.createTempSync(
        'novel_folder_rebase_test_',
      );
      PathProviderPlatform.instance = _FakePathProvider(
        p.join(tmp.path, 'app'),
      );
      final oldRoot = Directory(p.join(tmp.path, 'old', 'library'))
        ..createSync(recursive: true);
      final epub = await _writeEpub(
        p.join(oldRoot.path, 'sub', 'book.epub'),
        title: '路径迁移',
      );
      final oldLibrary = NovelLibrary(
        id: 'lib-rebase',
        name: '书库',
        path: oldRoot.path,
        addedAt: DateTime(2026, 12, 23),
      );
      final first = await NovelFolderLibraryService.scanFolder(
        library: oldLibrary,
        existingBooks: const [],
      );
      expect(first.added, hasLength(1));
      final book = first.added.single;
      expect(book.relativePath, 'sub/book.epub');
      expect(
        NovelFolderLibraryService.pathKey(book.filePath),
        NovelFolderLibraryService.pathKey(epub.path),
      );

      // iOS 书签解析出新路径（类似容器 UUID 变化）。
      final newRoot = Directory(p.join(tmp.path, 'new', 'library'));
      newRoot.parent.createSync(recursive: true);
      oldRoot.renameSync(newRoot.path);
      final rebased = NovelFolderLibraryService.rebaseBooksToFolder(
        library: oldLibrary,
        books: [book],
        nextFolderPath: newRoot.path,
      );
      expect(rebased, hasLength(1));
      final movedBook = rebased.single;
      expect(movedBook.relativePath, 'sub/book.epub');
      expect(
        NovelFolderLibraryService.pathKey(movedBook.filePath),
        NovelFolderLibraryService.pathKey(p.join(newRoot.path, 'sub', 'book.epub')),
      );
      expect(File(movedBook.filePath).existsSync(), isTrue);

      final newLibrary = oldLibrary.copyWith(path: newRoot.path);
      final second = await NovelFolderLibraryService.scanFolder(
        library: newLibrary,
        existingBooks: [movedBook],
      );
      expect(second.added, isEmpty);
      expect(second.errors, isEmpty);

      // 旧数据只有旧绝对路径、没有 relativePath，也能按相对路径/文件名认回来。
      final legacyOldPathBook = NovelBook(
        id: book.id,
        title: book.title,
        author: book.author,
        filePath: p.join(oldRoot.path, 'sub', 'book.epub'),
        sourcePath: p.join(oldRoot.path, 'sub', 'book.epub'),
        addedAt: book.addedAt,
        groupId: oldLibrary.id,
        inPlace: true,
      );
      final legacyScan = await NovelFolderLibraryService.scanFolder(
        library: newLibrary,
        existingBooks: [legacyOldPathBook],
      );
      expect(legacyScan.added, isEmpty);
      expect(legacyScan.updated, hasLength(1));
      expect(legacyScan.updated.single.relativePath, 'sub/book.epub');
      expect(
        NovelFolderLibraryService.pathKey(legacyScan.updated.single.filePath),
        NovelFolderLibraryService.pathKey(p.join(newRoot.path, 'sub', 'book.epub')),
      );

      // 隐藏规则同时支持相对路径键，路径改变后也不会重新加回。
      final hiddenLibrary = newLibrary.copyWith(
        hiddenSourceKeys: {
          'rel:${NovelFolderLibraryService.relativeKey('sub/book.epub')}',
        },
      );
      final hiddenScan = await NovelFolderLibraryService.scanFolder(
        library: hiddenLibrary,
        existingBooks: const [],
      );
      expect(hiddenScan.added, isEmpty);
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/hanime/hanime_library.dart';
import 'package:duanju_app/hanime/hanime_library_page.dart';
import 'package:duanju_app/local_store.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/widgets/drama_tile.dart';

import 'support/fakes.dart';

Widget _libraryApp({
  required LocalStore store,
  required HanimeLibraryStore library,
  FormFactor formFactor = FormFactor.window,
}) => AppScope(
  repository: FakeRepository(),
  formFactor: formFactor,
  child: MaterialApp(
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.orange),
    home: HanimeLibraryPage(store: store, library: library),
  ),
);

void main() {
  testWidgets('我的喜爱页支持新建、重命名、长按加入/移出播放列表', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = await openStore();
    final library = await HanimeLibraryStore.open(store.files);
    const favorite = Drama(
      id: 'hongguo:local-1',
      source: 'hongguo',
      title: '本地喜爱作品',
      episodes: 1,
      tags: ['测试标签'],
    );
    await store.toggleFavorite(favorite);
    expect(store.favorites.map((drama) => drama.id), contains(favorite.id));

    await tester.pumpWidget(_libraryApp(store: store, library: library));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('我的喜爱'), findsWidgets);
    expect(find.text('2D'), findsOneWidget);
    expect(find.text('3D'), findsOneWidget);
    expect(find.text('本地喜爱作品'), findsOneWidget);

    // 新建播放列表并自动切换到新列表。
    await tester.tap(find.widgetWithText(FilledButton, '新建播放列表'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'MMD');
    await tester.tap(find.widgetWithText(FilledButton, '创建'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(library.playlists.map((playlist) => playlist.name), contains('MMD'));
    expect(find.text('「MMD」还是空的'), findsOneWidget);

    // 管理 -> 重命名。
    await tester.tap(find.widgetWithText(TextButton, '管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名播放列表'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'MMD 精选');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(
      library.playlists.map((playlist) => playlist.name),
      contains('MMD 精选'),
    );

    // 回到我的喜爱，长按作品 -> 添加到播放列表 -> 点击 2D。
    await tester.tap(
      find.byKey(const ValueKey('hanime-library-chip-favorites')),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(DramaTile));
    await tester.pumpAndSettle();
    expect(find.text('添加到播放列表…'), findsOneWidget);
    await tester.tap(find.text('添加到播放列表…'));
    await tester.pumpAndSettle();
    expect(find.text('添加到播放列表'), findsOneWidget);
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    await tester.tap(find.descendant(of: sheet, matching: find.text('2D')));
    await tester.pumpAndSettle();
    expect(library.contains('default_2d', favorite.id), isTrue);

    // 关闭面板，进入 2D 列表确认作品出现，再长按移出。
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('hanime-library-chip-default_2d')),
    );
    await tester.pumpAndSettle();
    expect(find.text('本地喜爱作品'), findsOneWidget);
    await tester.longPress(find.byType(DramaTile));
    await tester.pumpAndSettle();
    expect(find.text('从「2D」移除'), findsOneWidget);
    await tester.tap(find.text('从「2D」移除'));
    await tester.pumpAndSettle();
    expect(library.contains('default_2d', favorite.id), isFalse);
    expect(find.text('「2D」还是空的'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 260));
  });

  testWidgets('手机宽度下我的喜爱页无布局溢出', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = await openStore();
    final library = await HanimeLibraryStore.open(store.files);
    const favorite = Drama(
      id: 'hongguo:local-phone',
      source: 'hongguo',
      title: '手机端本地喜爱作品，标题比较长用于检查换行和省略效果',
      episodes: 1,
    );
    await store.toggleFavorite(favorite);

    await tester.pumpWidget(
      _libraryApp(store: store, library: library, formFactor: FormFactor.phone),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('我的喜爱'), findsWidgets);
    expect(find.text('新建'), findsOneWidget);
    expect(find.text('2D'), findsOneWidget);
    expect(find.text('3D'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 260));
  });
}

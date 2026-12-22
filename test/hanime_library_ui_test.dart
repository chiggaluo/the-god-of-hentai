import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/hanime/hanime_library.dart';
import 'package:duanju_app/hanime/hanime_playlist_ui.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/widgets/follow_button.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('Hanime 模块内 FollowPill 显示为本地「我的喜爱」并写入本地收藏', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = await openStore();
    final library = await HanimeLibraryStore.open(store.files);
    const drama = Drama(
      id: 'hongguo:fav-1',
      source: 'hongguo',
      title: '喜爱按钮测试',
      episodes: 1,
    );

    await tester.pumpWidget(
      AppScope(
        repository: FakeRepository(),
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: HanimeLibraryScope(
              library: library,
              child: Center(
                child: FollowPill(store: store, drama: drama, height: 40),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('我的喜爱'), findsOneWidget);
    expect(store.isFavorite(drama.id), isFalse);

    await tester.tap(find.byKey(const ValueKey('follow-toggle')));
    await tester.pumpAndSettle();
    expect(store.isFavorite(drama.id), isTrue);
    expect(find.text('已喜爱'), findsWidgets);
  });

  testWidgets('详情页播放列表面板可勾选 2D 并新建列表自动加入', (tester) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = await openStore();
    final library = await HanimeLibraryStore.open(store.files);
    const drama = Drama(
      id: 'hongguo:sheet-1',
      source: 'hongguo',
      title: '播放列表面板测试作品',
      episodes: 1,
    );

    await tester.pumpWidget(
      AppScope(
        repository: FakeRepository(),
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showHanimePlaylistSheet(
                    context,
                    library: library,
                    drama: drama,
                  ),
                  child: const Text('打开面板'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();
    expect(find.text('添加到播放列表'), findsOneWidget);
    expect(find.text('2D'), findsOneWidget);
    expect(find.text('3D'), findsOneWidget);

    final sheet = find.byType(BottomSheet);
    await tester.tap(find.descendant(of: sheet, matching: find.text('2D')));
    await tester.pumpAndSettle();
    expect(library.contains('default_2d', drama.id), isTrue);

    await tester.tap(find.widgetWithText(FilledButton, '新建播放列表'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'MMD');
    await tester.tap(find.widgetWithText(FilledButton, '创建'));
    await tester.pumpAndSettle();
    final created = library.playlists.firstWhere(
      (playlist) => playlist.name == 'MMD',
    );
    expect(created.items.containsKey(drama.id), isTrue);
    expect(find.text('MMD'), findsOneWidget);
  });
}

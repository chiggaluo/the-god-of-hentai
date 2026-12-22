import 'package:duanju_app/models.dart';
import 'package:duanju_app/safe_mode.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/widgets/drama_grid.dart';
import 'package:duanju_app/ui/widgets/drama_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  tearDown(() => safeModeEnabled.value = true);

  testWidgets('natural cover mode lays out five columns without fixed 2:3 box', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final items = [
      for (var i = 0; i < 10; i++)
        drama('hanime-$i', title: '作品$i', source: 'hanime1'),
    ];

    await tester.pumpWidget(
      SafeModeScope(
        enabled: safeModeEnabled,
        child: AppScope(
          repository: FakeRepository(),
          formFactor: FormFactor.window,
          child: MaterialApp(
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  DramaSliverGrid(
                    items: items,
                    naturalCoverAspect: true,
                    fixedColumns: 5,
                    onOpen: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(DramaTile), findsNWidgets(10));
    final tiles = tester.widgetList<DramaTile>(find.byType(DramaTile));
    expect(tiles.every((tile) => tile.naturalCoverAspect), isTrue);

    final xs = [
      for (var i = 0; i < 5; i++)
        tester.getTopLeft(find.byType(DramaTile).at(i)).dx.round(),
    ];
    expect(xs.toSet().length, 5, reason: '前五个封面应各占一列，共五列');
    for (var i = 0; i < 5; i++) {
      expect(
        tester.getTopLeft(find.byType(DramaTile).at(i + 5)).dx.round(),
        xs[i],
        reason: '下一行应继续对齐同一列',
      );
    }

    // 自然比例模式下不应再包一层固定 2:3 的 AspectRatio。
    expect(
      find.descendant(
        of: find.byType(DramaTile).first,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is AspectRatio &&
              (widget.aspectRatio - 2 / 3).abs() < 0.001,
        ),
      ),
      findsNothing,
    );

    // 排空真实封面加载队列中的节流定时器。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  });
}
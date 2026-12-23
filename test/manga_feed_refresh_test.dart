import 'package:duanju_app/manga/manga_models.dart';
import 'package:duanju_app/manga/manga_pages.dart';
import 'package:duanju_app/manga/manga_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('漫画列表首次打开时强制刷新，不使用旧页面缓存', (tester) async {
    String? firstNextGid;
    bool? firstForceRefresh;
    var calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MangaFeedPage(
            title: '漫画主页',
            subtitle: '测试',
            loader: (nextGid, {bool forceRefresh = false}) async {
              calls++;
              firstNextGid = nextGid;
              firstForceRefresh = forceRefresh;
              return const MangaPageResult(galleries: []);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(calls, 1);
    expect(firstNextGid, isNull);
    expect(firstForceRefresh, isTrue);
  });

  testWidgets('漫画主页刷新成功后立即整页替换为新画廊卡片', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MangaFeedPage(
            title: '漫画主页',
            subtitle: '测试',
            loader: (nextGid, {bool forceRefresh = false}) async {
              calls++;
              return MangaPageResult(
                galleries: calls == 1
                    ? const [
                        MangaGallery(
                          gid: 1,
                          token: 'aaa',
                          title: '旧画廊标题',
                        ),
                      ]
                    : const [
                        MangaGallery(
                          gid: 2,
                          token: 'bbb',
                          title: '刷新后的新画廊标题',
                        ),
                      ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('旧画廊标题'), findsOneWidget);
    final oldCardElement = tester.element(find.byType(MangaGalleryCard));

    await tester.tap(find.byTooltip('刷新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(calls, 2);
    expect(find.text('刷新后的新画廊标题'), findsOneWidget);
    expect(find.text('旧画廊标题'), findsNothing);
    final newCardElement = tester.element(find.byType(MangaGalleryCard));
    expect(
      identical(oldCardElement, newCardElement),
      isFalse,
      reason: '刷新成功后应重建卡片，不能复用旧封面状态',
    );
  });
}
import 'package:duanju_app/manga/manga_models.dart';
import 'package:duanju_app/manga/manga_pages.dart';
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
}
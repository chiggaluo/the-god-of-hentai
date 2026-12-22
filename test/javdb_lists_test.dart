import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/ui/jav/jav_api.dart';
import 'package:duanju_app/ui/jav/jav_models.dart';
import 'package:duanju_app/ui/jav/jav_widgets.dart';

void main() {
  test('parseJavDbListsHtml reads /users/list_detail?id= lists with names and counts', () {
    const body = '''
    <div id="lists" class="common-list is-hoverable">
      <ul>
        <li class="list-item columns" id="list-KyYQ">
          <div class="column is-10">
            <a href="/users/list_detail?id=KyYQ">
              <strong class="list-name">預設清單</strong>
            </a>
            <br />
            <span class="meta"> 0 部影片, 只對自己可見 </span>
          </div>
          <div class="column is-2"></div>
        </li>
        <li class="list-item columns" id="list-yYzrW">
          <div class="column is-10">
            <a href="/users/list_detail?id=yYzrW">
              <strong class="list-name">没资源的</strong>
            </a>
            <br />
            <span class="meta"> 164 部影片, 被點擊了 506 次 </span>
          </div>
          <div class="column is-2">
            <a class="button is-danger is-small" href="/users/remove_list?id=yYzrW">刪除</a>
          </div>
        </li>
        <li class="list-item columns" id="list-QGkA7">
          <div class="column is-10">
            <a href="/users/list_detail?id=QGkA7">
              <strong class="list-name"> 豊彦经典系列 </strong>
            </a>
            <br />
            <span class="meta"> 139 部影片, 被點擊了 347 次 </span>
          </div>
        </li>
      </ul>
    </div>
    <nav class="pagination">
      <a rel="next" class="pagination-next" href="/users/lists?page=2">下一頁</a>
    </nav>
    ''';
    final lists = JavApiService.parseJavDbListsHtml(body);
    expect(lists.map((e) => e.id).toList(), ['KyYQ', 'yYzrW', 'QGkA7']);
    expect(lists.map((e) => e.title).toList(), ['預設清單', '没资源的', '豊彦经典系列']);
    expect(lists.map((e) => e.count).toList(), ['0', '164', '139']);
    expect(
      lists[1].url,
      'https://javdb.com/users/list_detail?id=yYzrW',
    );
    expect(lists.any((e) => e.url.contains('remove_list')), isFalse);
  });

  test('parseJavDbListsHtml supports query-only ?id=xxx links on /users/lists', () {
    const body = '''
    <div id="lists" class="common-list is-hoverable">
      <ul>
        <li id="list-AbC12" class="list-item columns">
          <div class="column is-10">
            <a href="?id=AbC12"><strong class="list-name">女教师</strong></a>
            <br />
            <span class="meta"> 37 部影片, 被點擊了 12 次 </span>
          </div>
        </li>
        <li id="list-XyZ9" class="list-item columns">
          <div class="column is-10">
            <a href="?id=XyZ9&amp;page=1">旧格式 (7)</a>
            <span class="meta">7 部影片</span>
          </div>
        </li>
      </ul>
    </div>
    <nav class="pagination">
      <a class="pagination-next" href="?page=2">下一頁</a>
    </nav>
    ''';
    final lists = JavApiService.parseJavDbListsHtml(body);
    expect(lists.map((e) => e.id).toList(), ['AbC12', 'XyZ9']);
    expect(lists.map((e) => e.title).toList(), ['女教师', '旧格式']);
    expect(lists.map((e) => e.count).toList(), ['37', '7']);
    expect(
      lists.first.url,
      'https://javdb.com/users/list_detail?id=AbC12',
    );
  });

  test('JavListItem.id supports query-only and /users/lists?id= urls', () {
    expect(
      const JavListItem(title: '', url: '?id=AbC12').id,
      'AbC12',
    );
    expect(
      const JavListItem(
        title: '',
        url: 'https://javdb.com/users/lists?id=AbC12&page=2',
      ).id,
      'AbC12',
    );
  });

  test('JavListItem.id supports list_detail query, lists/{id} and list/{id}', () {
    expect(
      const JavListItem(
        title: '',
        url: 'https://javdb.com/users/list_detail?id=yYzrW',
      ).id,
      'yYzrW',
    );
    expect(
      const JavListItem(
        title: '',
        url: 'https://javdb.com/users/list_detail?theme=auto&id=QGkA7',
      ).id,
      'QGkA7',
    );
    expect(
      const JavListItem(
        title: '',
        url: 'https://javdb.com/users/lists/abc123',
      ).id,
      'abc123',
    );
    expect(
      const JavListItem(
        title: '',
        url: 'https://javdb.com/list/xyz789',
      ).id,
      'xyz789',
    );
  });

  testWidgets('JavCoverGrid dynamicCoverRatio builds masonry cards without layout errors', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 700,
            child: JavCoverGrid(
              works: const [
                JavWork(
                  id: 'javdb:9D4pDg',
                  source: 'javdb',
                  code: 'BDH-004',
                  title: '测试标题',
                  date: '2022-10-16',
                ),
                JavWork(
                  id: 'javdb:56gXY',
                  source: 'javdb',
                  code: 'KOB-050',
                  title: '测试标题二',
                  date: '2022-05-12',
                ),
                JavWork(
                  id: 'javdb:E9J2x',
                  source: 'javdb',
                  code: 'JKW-024',
                  title: '测试标题三',
                  date: '2022-05-01',
                ),
              ],
              blur: false,
              dynamicCoverRatio: true,
              showDate: true,
              crossAxisCount: 3,
              onTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(JavCoverCard), findsNWidgets(3));
    expect(find.text('BDH-004'), findsOneWidget);
  });
}
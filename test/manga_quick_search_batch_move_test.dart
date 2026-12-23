import 'package:duanju_app/manga/manga_quick_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('批量移动快速搜索条目到指定分类并保持顺序与其他配置', () {
    final current = <String, dynamic>{
      '画师A': {'keyword': 'artist:a\$', 'tags': <String>[], 'category': '画师'},
      '标签B': {'keyword': 'language:chinese', 'category': '题材'},
      '画师C': {'keyword': 'artist:c\$', 'category': '画师'},
    };
    final result = buildQuickSearchBatchMove(
      current: current,
      names: const ['画师A', '标签B', '不存在的条目'],
      categories: const ['画师', '题材', '未分类'],
      targetCategory: '收藏夹',
    );

    expect(result.matchedCount, 2);
    expect(result.movedCount, 2);
    expect(result.categories, ['画师', '题材', '未分类', '收藏夹']);
    expect(result.entries.keys.toList(), ['画师A', '标签B', '画师C']);
    expect((result.entries['画师A'] as Map)['category'], '收藏夹');
    expect((result.entries['标签B'] as Map)['category'], '收藏夹');
    expect((result.entries['画师C'] as Map)['category'], '画师');
    expect((result.entries['画师A'] as Map)['keyword'], 'artist:a\$');
    expect((result.entries['画师A'] as Map)['tags'], <String>[]);
    // 原始数据不应被批量移动修改。
    expect((current['画师A'] as Map)['category'], '画师');
  });

  test('批量移动到已在其中的分类时不会重复增加分类且 movedCount 为 0', () {
    final result = buildQuickSearchBatchMove(
      current: <String, dynamic>{
        '条目一': {'keyword': 'foo', 'category': '已存在'},
        '条目二': {'keyword': 'bar', 'category': '未分类'},
      },
      names: const ['条目一'],
      categories: const ['已存在', '未分类'],
      targetCategory: '已存在',
    );

    expect(result.categories, ['已存在', '未分类']);
    expect(result.matchedCount, 1);
    expect(result.movedCount, 0);
    expect((result.entries['条目一'] as Map)['category'], '已存在');
    expect((result.entries['条目二'] as Map)['category'], '未分类');
  });

  test('空选择或空目标分类时保持原样', () {
    final current = <String, dynamic>{
      '条目一': {'keyword': 'foo', 'category': '未分类'},
    };
    final emptySelection = buildQuickSearchBatchMove(
      current: current,
      names: const [],
      categories: const ['未分类'],
      targetCategory: '新分类',
    );
    expect(emptySelection.movedCount, 0);
    expect(emptySelection.categories, ['未分类']);

    final emptyTarget = buildQuickSearchBatchMove(
      current: current,
      names: const ['条目一'],
      categories: const ['未分类'],
      targetCategory: '   ',
    );
    expect(emptyTarget.matchedCount, 0);
    expect(emptyTarget.movedCount, 0);
  });
}

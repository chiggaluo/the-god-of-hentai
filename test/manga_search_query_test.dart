import 'package:duanju_app/manga/manga_models.dart';
import 'package:duanju_app/manga/manga_search_query.dart';
import 'package:flutter_test/flutter_test.dart';

MangaGallery _gallery({
  int gid = 1234567,
  String title = 'Summer Memory',
  String category = 'doujinshi',
  String? uploader = 'alice',
  String? favoriteTagName = 'My Favorites',
  List<MangaTag> tags = const [],
}) {
  return MangaGallery(
    gid: gid,
    token: 'abc',
    title: title,
    category: category,
    uploader: uploader,
    favoriteTagName: favoriteTagName,
    tags: tags,
  );
}

void main() {
  final gallery = _gallery(
    title: 'Summer Memory',
    tags: const [
      MangaTag(namespace: 'language', key: 'chinese'),
      MangaTag(namespace: 'female', key: 'big breasts'),
      MangaTag(namespace: 'female', key: 'glasses'),
      MangaTag(namespace: 'male', key: 'sole male'),
      MangaTag(namespace: 'artist', key: 'alice'),
      MangaTag(namespace: 'other', key: 'strawberry'),
    ],
  );

  bool match(String q) => MangaSearchQuery.parse(q).matches(gallery);

  test('普通词同时匹配标题和标签，多个词按 AND', () {
    expect(match(''), isTrue);
    expect(match('   '), isTrue);
    expect(match('summer'), isTrue); // 标题
    expect(match('MEMORY'), isTrue);
    expect(match('chinese'), isTrue); // 语言标签
    expect(match('breasts'), isTrue); // 标签中的单词开头
    expect(match('big breasts'), isTrue); // 两个词分别命中同一标签
    expect(match('summer glasses'), isTrue);
    expect(match('summer horror'), isFalse);
    expect(match('unrelated'), isFalse);
  });

  test('标题为子串匹配，标签从标签或单词开头匹配', () {
    expect(match('ummer'), isTrue); // 标题子串
    expect(match('berry'), isFalse); // 不匹配 strawberry 的中间部分
    expect(match('straw'), isTrue); // 标签单词开头
    expect(match(r'glasses$'), isTrue); // 精确标签
    expect(match(r'glass$'), isFalse);
  });

  test('title: 与 tag: 限定符', () {
    expect(match('title:summer'), isTrue);
    expect(match('title:breasts'), isFalse);
    expect(match('title:chinese'), isFalse);
    expect(match('tag:summer'), isFalse);
    expect(match('tag:big breasts'), isTrue);
    expect(match('tag:chinese'), isTrue);
    expect(match('weak:glasses'), isTrue);
  });

  test('命名空间与全称 / 缩写 / 别名', () {
    expect(match('language:chinese'), isTrue);
    expect(match('l:chinese'), isTrue);
    expect(match('lang:chinese'), isTrue);
    expect(match('female:big breasts'), isTrue);
    expect(match('f:big breasts'), isTrue);
    expect(match(r'f:glasses$'), isTrue);
    expect(match('f:chinese'), isFalse);
    expect(match('male:big breasts'), isFalse);
    expect(match('m:sole male'), isTrue);
    expect(match('artist:alice'), isTrue);
    expect(match('a:alice'), isTrue);
    expect(match('女性:眼镜'), isFalse);
    expect(match('女性:glasses'), isTrue);
  });

  test('引号、下划线、逗号与通配符', () {
    expect(match('"big breasts"'), isTrue);
    expect(match('"big bre"'), isTrue); // 从标签单词开头匹配（EHWiki 规则）
    expect(match('big_breasts'), isTrue);
    expect(match('"summer memory"'), isTrue);
    expect(match('big*'), isTrue);
    expect(match('bre*'), isTrue);
    expect(match('gla%'), isTrue);
    expect(match('zzz*'), isFalse);
    expect(match('summer, memory'), isTrue);
  });

  test('- 排除与 ~ OR 分组', () {
    expect(match('chinese -male:sole male'), isFalse);
    expect(match('chinese -male:big breasts'), isTrue);
    expect(match('chinese -horror'), isTrue);
    expect(match('~horror summer'), isFalse); // ~ 在开头没有可 OR 的词，仍按 AND
    expect(match('horror ~summer'), isTrue); // (horror OR summer)
    expect(match('glasses ~horror'), isTrue);
    expect(
      match('chinese horror ~summer'),
      isTrue,
    ); // chinese AND (horror OR summer)
    expect(match('chinese horror ~sad'), isFalse);
  });

  test('uploader / gid / favnote 限定符', () {
    expect(match('uploader:alice'), isTrue);
    expect(match('uploader:bob'), isFalse);
    expect(match('gid:1234567'), isTrue);
    expect(match('gid:0001234567'), isTrue);
    expect(match('gid:7654321'), isFalse);
    expect(match('favnote:"my favorites"'), isTrue);
    expect(match('favnote:other'), isFalse);
    expect(match('comment:hello'), isFalse);
  });
}

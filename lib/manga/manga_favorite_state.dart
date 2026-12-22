import 'package:flutter/foundation.dart';

import 'manga_models.dart';

/// 收藏状态会话级覆盖：详情页/批量收藏修改后，列表卡片无需重新请求整页即可
/// 立即显示新的桃心与桃红边框；同时保留服务端列表里解析出的收藏标记作为默认值。
final ValueNotifier<int> mangaFavoriteRevision = ValueNotifier<int>(0);

class MangaFavoriteMark {
  const MangaFavoriteMark({this.index, this.name});

  final int? index;
  final String? name;

  bool get isFavorite => index != null || name != null;
}

final Map<int, MangaFavoriteMark> _favoriteMarks = <int, MangaFavoriteMark>{};

void setMangaFavoriteMark(
  int gid, {
  int? categoryIndex,
  String? categoryName,
}) {
  if (gid <= 0) return;
  _favoriteMarks[gid] = MangaFavoriteMark(
    index: categoryIndex,
    name: categoryIndex == null && categoryName == null ? null : categoryName,
  );
  mangaFavoriteRevision.value++;
}

MangaFavoriteMark? mangaFavoriteMarkFor(int gid) => _favoriteMarks[gid];

({bool favorite, int? index, String? name}) effectiveMangaFavorite(
  MangaGallery gallery,
) {
  final mark = _favoriteMarks[gallery.gid];
  if (mark != null) {
    return (favorite: mark.isFavorite, index: mark.index, name: mark.name);
  }
  return (
    favorite: gallery.isFavorite,
    index: gallery.favoriteTagIndex,
    name: gallery.favoriteTagName,
  );
}
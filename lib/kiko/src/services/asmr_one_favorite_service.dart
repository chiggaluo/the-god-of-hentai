import '../models/playlist.dart';
import '../models/work.dart';
import 'kikoeru_api_service.dart';

/// 将一部 ASMR.one 作品转存到 ASMR.one 的「我喜欢的」系统播放列表。
///
/// 优先把作品加入 `__SYS_PLAYLIST_LIKED`；如果当前服务器没有这个系统
/// 播放列表，则退回旧版收藏接口 `/api/favourites/:workId`。
class AsmrOneFavoriteResult {
  final bool added;
  final bool alreadyExists;
  final String message;

  const AsmrOneFavoriteResult({
    required this.added,
    this.alreadyExists = false,
    required this.message,
  });
}

Future<AsmrOneFavoriteResult> addAsmrOneWorkToFavorites(
  KikoeruApiService api,
  Work work,
) async {
  Playlist? likedPlaylist;
  const pageSize = 96;
  const maxPages = 10;
  for (var page = 1; page <= maxPages; page++) {
    final result = await api.getUserPlaylists(
      page: page,
      pageSize: pageSize,
      filterBy: 'all',
    );
    final raw = (result['playlists'] as List?) ?? const [];
    final playlists = raw
        .whereType<Map>()
        .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    for (final playlist in playlists) {
      if (playlist.name == '__SYS_PLAYLIST_LIKED') {
        likedPlaylist = playlist;
        break;
      }
    }
    if (likedPlaylist != null || playlists.length < pageSize) break;
  }

  if (likedPlaylist == null) {
    await api.addToFavorites(work.id);
    return const AsmrOneFavoriteResult(
      added: true,
      message: '已转存到 ASMR.one 收藏',
    );
  }

  // 先检查是否已经在该播放列表里，避免重复添加触发服务端报错。
  final playlistId = likedPlaylist.id;
  for (var page = 1; page <= 50; page++) {
    final response = await api.getPlaylistWorks(
      playlistId: playlistId,
      page: page,
      pageSize: pageSize,
    );
    final works = (response['works'] as List?) ?? const [];
    final exists = works.any(
      (item) => item is Map && item['id'] == work.id,
    );
    if (exists) {
      return const AsmrOneFavoriteResult(
        added: false,
        alreadyExists: true,
        message: '这部作品已经在 ASMR.one「我喜欢的」中',
      );
    }
    if (works.length < pageSize) break;
  }

  await api.addWorksToPlaylist(
    playlistId: playlistId,
    works: ['RJ${work.id}'],
  );
  return const AsmrOneFavoriteResult(
    added: true,
    message: '已转存到 ASMR.one「我喜欢的」',
  );
}
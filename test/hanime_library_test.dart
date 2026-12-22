import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/hanime/hanime_library.dart';
import 'package:duanju_app/local_files.dart';
import 'package:duanju_app/models.dart';

void main() {
  test('HanimeLibraryStore 默认 2D / 3D 并持久化播放列表操作', () async {
    final dir = await Directory.systemTemp.createTemp('hanime_library_test_');
    addTearDown(() => dir.delete(recursive: true));
    final files = LocalFiles(dir);

    final store = await HanimeLibraryStore.open(files);
    expect(store.playlists.map((playlist) => playlist.name).toList(), [
      '2D',
      '3D',
    ]);

    final created = await store.createPlaylist('  MMD  ');
    expect(created.name, 'MMD');
    await expectLater(store.createPlaylist('2d'), throwsA(isA<StateError>()));

    const drama = Drama(
      id: 'hanime1:409901',
      source: 'hanime1',
      sourceId: '409901',
      title: '测试作品',
      cover: 'https://example.com/cover.jpg',
      episodes: 1,
      tags: ['原神', '4K'],
    );
    await store.setDramaIncluded(created.id, drama, included: true);
    expect(store.contains(created.id, drama.id), isTrue);
    expect(store.playlistIdsFor(drama.id), [created.id]);

    await store.renamePlaylist(created.id, 'MMD 精选');
    final reloaded = await HanimeLibraryStore.open(files);
    expect(reloaded.playlists.map((playlist) => playlist.name).toList(), [
      '2D',
      '3D',
      'MMD 精选',
    ]);
    final restored = reloaded.byId(created.id)!;
    expect(restored.items[drama.id]?.title, '测试作品');
    expect(restored.items[drama.id]?.tags, ['原神', '4K']);

    await reloaded.removeDramaFromPlaylist(created.id, drama.id);
    expect(reloaded.contains(created.id, drama.id), isFalse);
    await reloaded.deletePlaylist(created.id);
    final again = await HanimeLibraryStore.open(files);
    expect(again.playlists.map((playlist) => playlist.name).toList(), [
      '2D',
      '3D',
    ]);
  });

  test('删除全部播放列表后重新打开不会自动重建默认列表', () async {
    final dir = await Directory.systemTemp.createTemp('hanime_library_empty_');
    addTearDown(() => dir.delete(recursive: true));
    final files = LocalFiles(dir);

    final store = await HanimeLibraryStore.open(files);
    for (final playlist in store.playlists) {
      await store.deletePlaylist(playlist.id);
    }
    final reloaded = await HanimeLibraryStore.open(files);
    expect(reloaded.playlists, isEmpty);
  });
}

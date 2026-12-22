import 'package:duanju_app/models.dart';
import 'package:duanju_app/playback_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_player.dart';
import 'support/fakes.dart';

class _NoResolveRepository extends FakeRepository {
  var resolveCalls = 0;

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    resolveCalls++;
    throw StateError('直链播放不应请求站源解析');
  }
}

Future<(PlaybackSession, FakePlayer, _NoResolveRepository)> _openDirect({
  required String url,
  bool local = false,
  Map<String, String> headers = const {},
}) async {
  final store = await openStore();
  final repository = _NoResolveRepository();
  final player = FakePlayer();
  final id = 'builtin:test-${DateTime.now().microsecondsSinceEpoch}';
  final show = Drama(
    id: id,
    source: 'hanime1',
    title: '音声作品 MP4',
    episodes: 1,
  );
  final session = PlaybackSession(
    repository: repository,
    store: store,
    detail: DramaDetail(show, [
      Episode(const {'id': '0', 'currentEpisode': 1}, 1),
    ]),
    player: player,
    index: 0,
    directSource: DirectPlaybackSource(
      url: url,
      local: local,
      headers: headers,
    ),
  );
  addTearDown(session.dispose);
  await pumpEventQueue();
  return (session, player, repository);
}

void main() {
  test('直链视频直接交给播放器打开且不经过站源解析、不写入观看历史', () async {
    final (session, player, repository) = await _openDirect(
      url: 'https://kiko.test/api/media/stream/hash?token=abc',
      headers: const {'Referer': 'https://kiko.test/'},
    );

    expect(session.direct, isTrue);
    expect(session.local, isFalse);
    expect(session.loading, isFalse);
    expect(session.error, isNull);
    expect(repository.resolveCalls, 0);
    expect(player.opened, hasLength(1));
    expect(
      player.opened.single.uri,
      'https://kiko.test/api/media/stream/hash?token=abc',
    );
    expect(player.opened.single.httpHeaders, {
      'Referer': 'https://kiko.test/',
    });

    await session.saveProgress();
    expect(session.store.watched(session.detail.drama.id), isNull);
  });

  test('本地 MP4 直链以本地路径打开且重试仍走直链', () async {
    const path = r'C:\Media\Sample\作品\特典.mp4';
    const mediaUri = 'C:/Media/Sample/作品/特典.mp4';
    final (session, player, repository) = await _openDirect(
      url: path,
      local: true,
    );

    expect(session.direct, isTrue);
    expect(session.local, isTrue);
    expect(repository.resolveCalls, 0);
    expect(player.opened.single.uri, mediaUri);

    await session.retry();
    await pumpEventQueue();
    expect(repository.resolveCalls, 0);
    expect(player.opened, hasLength(2));
    expect(player.opened.last.uri, mediaUri);
  });
}
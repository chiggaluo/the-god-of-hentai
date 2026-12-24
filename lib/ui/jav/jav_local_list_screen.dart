import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'jav_detail_screen.dart';
import 'jav_missav_library_sync.dart';
import 'jav_models.dart';
import 'jav_store.dart';
import 'jav_widgets.dart';

enum JavLocalListKind { favorites, marks, localWant, allLocal }

/// 本地收藏清单页（JavLib / JavDB / MissAV 的本地收藏、标记、想看），支持随机播放。
class JavLocalListScreen extends ConsumerStatefulWidget {
  const JavLocalListScreen({super.key, required this.kind, this.title = ''});

  final JavLocalListKind kind;
  final String title;

  @override
  ConsumerState<JavLocalListScreen> createState() => _JavLocalListScreenState();
}

class _JavLocalListScreenState extends ConsumerState<JavLocalListScreen> {
  bool _randomizing = false;
  int _columns = 3;

  List<JavWork> _filter(
    List<JavWork> favorites,
    List<JavWork> marks,
    List<JavWork> localWant,
  ) {
    switch (widget.kind) {
      case JavLocalListKind.favorites:
        return favorites;
      case JavLocalListKind.marks:
        return marks;
      case JavLocalListKind.localWant:
        return localWant;
      case JavLocalListKind.allLocal:
        final map = <String, JavWork>{};
        for (final w in [...favorites, ...marks]) {
          map[w.id] = w;
        }
        return map.values.toList(growable: false);
    }
  }

  String get _title {
    if (widget.title.isNotEmpty) return widget.title;
    switch (widget.kind) {
      case JavLocalListKind.favorites:
        return '本地收藏';
      case JavLocalListKind.marks:
        return '本地标记';
      case JavLocalListKind.localWant:
        return '我想看的';
      case JavLocalListKind.allLocal:
        return '全部本地收藏';
    }
  }

  String get _emptyHint {
    switch (widget.kind) {
      case JavLocalListKind.localWant:
        return '在卡片右键 / 长按或详情页点「想看」，可离线加入本地清单。';
      default:
        return '在卡片右键 / 长按或详情页加入本地收藏或标记后，会出现在这里。';
    }
  }

  Future<void> _randomPlay(List<JavWork> works) async {
    if (_randomizing) return;
    if (works.isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('这个清单暂无可播放的作品')));
      return;
    }
    setState(() => _randomizing = true);
    try {
      final work = works[math.Random().nextInt(works.length)];
      // 视频板块随机播放只打开详情页，不直接开始播放；音频模块保持直接播放。
      final synced = await JavMissavLibrarySync.lookupSyncedWork(work.id);
      if (!mounted) return;
      _openDetail(synced ?? work);
    } finally {
      if (mounted) setState(() => _randomizing = false);
    }
  }

  void _openDetail(JavWork work) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (_) => JavDetailScreen(work: work)));
  }

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(javFavoritesProvider);
    final marks = ref.watch(javMarksProvider);
    final localWant = ref.watch(javLocalWantProvider);
    final settings = ref.watch(javSettingsProvider);
    final works = _filter(favorites, marks, localWant);
    return Scaffold(
      backgroundColor: const Color(0xFF11121A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF12131C),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          '$_title（${works.length}）',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              onPressed: _randomizing ? null : () => _randomPlay(works),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFFB454),
                foregroundColor: const Color(0xFF1C160D),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: _randomizing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.shuffle_rounded, size: 18),
              label: const Text('随机播放'),
            ),
          ),
        ],
      ),
      body: works.isEmpty
          ? JavEmptyView(
              icon: Icons.video_library_outlined,
              title: '这里还没有作品',
              subtitle: _emptyHint,
            )
          : Stack(
              children: [
                RefreshIndicator(
                  onRefresh: () async => setState(() {}),
                  child: JavCoverGrid(
                    works: works,
                    blur: settings.coverBlur,
                    favorites: favorites,
                    marks: marks,
                    crossAxisCount: _columns,
                    onTap: _openDetail,
                    onOpenMenu: (work) => showJavWorkMenu(
                      context,
                      ref,
                      work,
                      onOpenDetail: () => _openDetail(work),
                    ),
                  ),
                ),
                Positioned(
                  right: 14,
                  bottom: 18,
                  child: JavZoomControls(
                    columns: _columns,
                    onMinus: () => setState(() {
                      if (_columns < JavZoomControls.maxColumns) _columns++;
                    }),
                    onPlus: () => setState(() {
                      if (_columns > JavZoomControls.minColumns) _columns--;
                    }),
                  ),
                ),
              ],
            ),
    );
  }
}

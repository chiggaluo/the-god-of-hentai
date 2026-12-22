import 'package:flutter/material.dart';

import '../models/jasmr_work.dart';
import '../models/work.dart';
import '../providers/content_favorites_provider.dart';
import '../providers/local_marks_provider.dart';

/// 与漫画模块收藏样式保持一致：红色描边 + 居中大红心 + 光晕。
const Color kikoFavoritePink = Color(0xFFFF3D71);
const Color kikoFavoriteBorder = Color(0xFFFF3B4E);
const BorderSide kikoFavoriteBorderSide = BorderSide(
  color: kikoFavoriteBorder,
  width: 2.4,
);

/// 单条本地标记是否非空（进度状态或评分）。
bool _hasMarkValues(String? state, int? rating) =>
    (state ?? '').trim().isNotEmpty || (rating ?? 0) > 0;

/// 音声 ASMR.one 作品：命中内容收藏（社团/CV/Tag）或本地标记/评分/收藏状态，
/// 或服务端返回的 progress 非空，都算「已收藏 / 已标记」。
bool workIsMarkedOrFavorite(
  Work work, {
  required ContentFavoritesState favorites,
  required LocalMarksState marks,
}) {
  if (favorites.matchesWork(work)) return true;
  if (_hasMarkValues(work.progress, work.userRating)) return true;
  final id = '${work.id}';
  for (final entry in marks.entries) {
    if (entry.isAsmr &&
        entry.refId == id &&
        _hasMarkValues(entry.state, entry.rating)) {
      return true;
    }
  }
  return false;
}

/// Japanese ASMR 作品：命中内容收藏或本地库进度/评分。
bool jasmrIsMarkedOrFavorite(
  JasmrWork work, {
  required ContentFavoritesState favorites,
  required LocalMarksState marks,
  String? progress,
  int? rating,
  bool matchedContentFavorite = false,
}) {
  if (matchedContentFavorite) return true;
  if (favorites.matchesJasmr(work)) return true;
  if (_hasMarkValues(progress, rating)) return true;
  for (final entry in marks.entries) {
    if (!entry.isAsmr &&
        entry.refId == work.id &&
        _hasMarkValues(entry.state, entry.rating)) {
      return true;
    }
  }
  return false;
}

/// 居中大红心覆盖层；放在 Stack 的 `Positioned.fill` 或 `StackFit.expand` 里。
class KikoFavoriteHeart extends StatelessWidget {
  const KikoFavoriteHeart({super.key, this.compact = false});

  /// 列表卡片的小封面上适当缩小一点，避免挡住标题等周边信息。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: FractionallySizedBox(
          widthFactor: compact ? 0.42 : 0.30,
          child: AspectRatio(
            aspectRatio: 1,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Icon(
                Icons.favorite_rounded,
                color: kikoFavoritePink.withValues(alpha: 0.95),
                shadows: const [
                  Shadow(
                    color: Color(0xAA000000),
                    blurRadius: 14,
                    offset: Offset(0, 4),
                  ),
                  Shadow(
                    color: Color(0x88FF2D6F),
                    blurRadius: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片外侧红色标记徽标（用于标记/收藏状态额外提示）。
class KikoFavoriteBadge extends StatelessWidget {
  const KikoFavoriteBadge({super.key, this.label = '已收藏'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: kikoFavoriteBorder,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(
            color: Color(0x80FF3B4E),
            blurRadius: 10,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite_rounded, size: 11, color: Colors.white),
          const SizedBox(width: 3),
          Text(
            label,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}
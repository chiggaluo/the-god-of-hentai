import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../providers/local_marks_provider.dart';
import '../../providers/work_selection_provider.dart';

/// 作品详情页标签下方、音声资源上方的醒目状态区：
/// 「是否评分」「是否添加到播放列表」两个大按钮。
class WorkSelectionStatusPanel extends ConsumerStatefulWidget {
  const WorkSelectionStatusPanel({
    super.key,
    required this.title,
    this.asmrWorkId,
    this.sourceId,
    this.rating,
    this.progress,
    this.extraAsmrIds = const [],
    this.extraSourceIds = const [],
    required this.onEditMark,
    required this.onAddToPlaylist,
  });

  final String title;
  final int? asmrWorkId;
  final String? sourceId;
  final int? rating;
  final String? progress;
  final List<int> extraAsmrIds;
  final List<String> extraSourceIds;
  final VoidCallback onEditMark;
  final VoidCallback onAddToPlaylist;

  @override
  ConsumerState<WorkSelectionStatusPanel> createState() =>
      _WorkSelectionStatusPanelState();
}

class _WorkSelectionStatusPanelState
    extends ConsumerState<WorkSelectionStatusPanel> {
  @override
  Widget build(BuildContext context) {
    final marks = ref.watch(localMarksProvider);
    final selection = ref.watch(workSelectionProvider);
    final auth = ref.watch(authProvider);
    if ((auth.host ?? '').isNotEmpty &&
        (auth.token ?? '').isNotEmpty &&
        !selection.remoteLoaded &&
        !selection.remoteLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(workSelectionProvider.notifier).ensureLoaded();
      });
    }

    // 本地标记里如果有该作品的评分，也作为评分状态兜底。
    int? effectiveRating = widget.rating;
    if ((effectiveRating ?? 0) <= 0) {
      for (final entry in marks.entries) {
        if ((entry.rating ?? 0) <= 0) continue;
        if (widget.asmrWorkId != null &&
            entry.isAsmr &&
            entry.refId == '${widget.asmrWorkId}') {
          effectiveRating = entry.rating;
          break;
        }
        final sid =
            WorkSelectionNotifier.normalizeSourceId(widget.sourceId);
        if (sid.isNotEmpty &&
            WorkSelectionNotifier.normalizeSourceId(entry.refId) == sid) {
          effectiveRating = entry.rating;
          break;
        }
      }
    }

    final inPlaylist = WorkSelectionNotifier.isInPlaylist(
      selection,
      workId: widget.asmrWorkId,
      sourceId: widget.sourceId,
      extraIds: widget.extraAsmrIds,
      extraSourceIds: [
        if ((widget.sourceId ?? '').trim().isNotEmpty) widget.sourceId!,
        ...widget.extraSourceIds,
      ],
      title: widget.title,
    );
    final playlistLabels = ref
        .read(workSelectionProvider.notifier)
        .playlistLabelsFor(
          workId: widget.asmrWorkId,
          sourceId: widget.sourceId,
          extraIds: widget.extraAsmrIds,
          extraSourceIds: [
            if ((widget.sourceId ?? '').trim().isNotEmpty) widget.sourceId!,
            ...widget.extraSourceIds,
          ],
        );

    final rated = (effectiveRating ?? 0) > 0;
    final hasProgress = (widget.progress ?? '').trim().isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _StatusTile(
                  icon: rated ? Icons.star_rounded : Icons.star_border_rounded,
                  title: rated ? '已评分' : '未评分',
                  subtitle: rated
                      ? '$effectiveRating 星 · 点击修改'
                      : '点击为作品评分',
                  active: rated,
                  activeColor: const Color(0xFFFFC107),
                  onTap: widget.onEditMark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StatusTile(
                  icon: inPlaylist
                      ? Icons.check_circle_rounded
                      : Icons.playlist_add_circle_outlined,
                  title: inPlaylist ? '已加入播放列表' : '未加入播放列表',
                  subtitle: inPlaylist
                      ? (playlistLabels.isNotEmpty
                            ? '${playlistLabels.length} 个播放列表 · 点击管理'
                            : '点击管理播放列表')
                      : '点击添加到播放列表',
                  active: inPlaylist,
                  activeColor: const Color(0xFF16A36A),
                  onTap: widget.onAddToPlaylist,
                ),
              ),
            ],
          ),
          if (hasProgress) ...[
            const SizedBox(height: 8),
            Text(
              '标记状态：${widget.progress!.trim()}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.72),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusTile extends StatelessWidget {
  const _StatusTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = active ? activeColor : const Color(0xFFD32F2F);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: active ? 0.18 : 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: accent.withValues(alpha: active ? 0.85 : 0.55),
              width: 1.4,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: accent),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color.lerp(accent, Colors.white, 0.45),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.white.withValues(alpha: 0.68),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶栏「添加到播放列表」按钮：已加入任意播放列表时显示勾。
class WorkPlaylistActionButton extends ConsumerWidget {
  const WorkPlaylistActionButton({
    super.key,
    required this.title,
    required this.onPressed,
    this.asmrWorkId,
    this.sourceId,
    this.extraAsmrIds = const [],
    this.extraSourceIds = const [],
  });

  final String title;
  final VoidCallback onPressed;
  final int? asmrWorkId;
  final String? sourceId;
  final List<int> extraAsmrIds;
  final List<String> extraSourceIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(workSelectionProvider);
    final auth = ref.watch(authProvider);
    if ((auth.host ?? '').isNotEmpty &&
        (auth.token ?? '').isNotEmpty &&
        !selection.remoteLoaded &&
        !selection.remoteLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(workSelectionProvider.notifier).ensureLoaded();
      });
    }
    final inPlaylist = WorkSelectionNotifier.isInPlaylist(
      selection,
      workId: asmrWorkId,
      sourceId: sourceId,
      extraIds: extraAsmrIds,
      extraSourceIds: [
        if ((sourceId ?? '').trim().isNotEmpty) sourceId!,
        ...extraSourceIds,
      ],
      title: title,
    );
    return IconButton(
      tooltip: inPlaylist ? '已在播放列表中' : '添加到播放列表',
      onPressed: onPressed,
      icon: Icon(
        inPlaylist ? Icons.check_circle_rounded : Icons.playlist_add_rounded,
        color: inPlaylist ? const Color(0xFF16A36A) : null,
      ),
    );
  }
}
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../providers/dlsite_game_reviews_provider.dart';

/// 打开本地游戏收藏的「评价与编辑」弹窗（桌面右键 / 手机长按触发）。
Future<void> showDlsiteGameReviewEditor(
  BuildContext context,
  WidgetRef ref,
  DlsiteWork work,
) async {
  final existing = ref.read(dlsiteGameReviewsProvider)[work.id];
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _DlsiteGameReviewDialog(work: work, existing: existing),
  );
  if (!context.mounted || result == null) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(result == 'cleared' ? '已清除评分与评价' : '已保存评分与评价'),
        duration: const Duration(seconds: 2),
      ),
    );
}

class _DlsiteGameReviewDialog extends ConsumerStatefulWidget {
  const _DlsiteGameReviewDialog({required this.work, this.existing});

  final DlsiteWork work;
  final DlsiteGameReview? existing;

  @override
  ConsumerState<_DlsiteGameReviewDialog> createState() =>
      _DlsiteGameReviewDialogState();
}

class _DlsiteGameReviewDialogState
    extends ConsumerState<_DlsiteGameReviewDialog> {
  late int _rating;
  late final TextEditingController _noteController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _rating = widget.existing?.rating ?? 0;
    _noteController = TextEditingController(text: widget.existing?.note ?? '');
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final note = _noteController.text.trim();
    final rating = _rating;
    await ref
        .read(dlsiteGameReviewsProvider.notifier)
        .save(widget.work, rating: rating, note: note);
    if (!mounted) return;
    Navigator.of(
      context,
    ).pop(rating == 0 && note.isEmpty ? 'cleared' : 'saved');
  }

  @override
  Widget build(BuildContext context) {
    final work = widget.work;
    const accent = Color(0xFFFFD54F);
    return AlertDialog(
      backgroundColor: const Color(0xFF121821),
      surfaceTintColor: Colors.transparent,
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      title: Row(
        children: [
          const Icon(Icons.rate_review_rounded, color: accent, size: 22),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              '评价与编辑',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              work.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              [
                if (work.circle.trim().isNotEmpty) work.circle.trim(),
                if (work.id.trim().isNotEmpty) work.id.trim(),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '个人评分',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  _rating > 0 ? '$_rating 星' : '未评分',
                  style: const TextStyle(color: accent, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var star = 1; star <= 5; star++)
                  IconButton(
                    tooltip: '$star 星',
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 44,
                    ),
                    onPressed: _saving
                        ? null
                        : () => setState(() => _rating = star),
                    icon: Icon(
                      star <= _rating
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      color: star <= _rating
                          ? accent
                          : Colors.white.withValues(alpha: 0.35),
                      size: 31,
                    ),
                  ),
              ],
            ),
            if (_rating > 0)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _saving ? null : () => setState(() => _rating = 0),
                  child: const Text(
                    '清除评分',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
              )
            else
              const SizedBox(height: 10),
            const SizedBox(height: 4),
            const Text(
              '个人评价 / 备注',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _noteController,
              enabled: !_saving,
              maxLines: 5,
              minLines: 3,
              maxLength: 600,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                height: 1.5,
              ),
              decoration: InputDecoration(
                hintText: '写点感想、推荐理由或避坑提示，之后还可以回来修改…',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.06),
                counterStyle: const TextStyle(
                  color: Colors.white24,
                  fontSize: 10,
                ),
                contentPadding: const EdgeInsets.all(12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: accent, width: 1.2),
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              '评分和评价只保存在本地，可在「我的喜欢」里随时右键或长按重新编辑。',
              style: TextStyle(
                color: Colors.white38,
                fontSize: 10.8,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消', style: TextStyle(color: Colors.white60)),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFB9C6FF),
            foregroundColor: const Color(0xFF101624),
          ),
          child: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('保存'),
        ),
      ],
    );
  }
}

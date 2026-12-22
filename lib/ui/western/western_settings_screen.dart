import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'western_detail_screen.dart';
import 'western_models.dart';
import 'western_store.dart';
import 'western_widgets.dart';

class WesternMineScreen extends ConsumerWidget {
  const WesternMineScreen({super.key});

  Future<void> _openDetail(BuildContext context, WesternWork work) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => WesternDetailScreen(work: work)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(westernSettingsProvider);
    final favorites = ref.watch(westernFavoritesProvider);
    final marks = ref.watch(westernMarksProvider);
    final history = ref.watch(westernHistoryProvider);

    return Scaffold(
      backgroundColor: kWesternBg,
      appBar: AppBar(
        backgroundColor: kWesternBg,
        foregroundColor: kWesternText,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          '视频 · Dick Drainer 设置与我的',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle('播放与外观'),
                  _card(
                    child: Column(
                      children: [
                        ListTile(
                          title: const Text(
                            '默认清晰度',
                            style: TextStyle(
                              color: kWesternText,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: const Text(
                            '电脑端自动优先最高清晰度；手机端默认 720P，可手动切换',
                            style: TextStyle(
                              color: kWesternMuted,
                              fontSize: 11.5,
                            ),
                          ),
                          trailing: Text(
                            westernQualityLabel(settings.defaultQuality),
                            style: const TextStyle(
                              color: kWesternAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onTap: () async {
                            final picked = await showWesternQualityPicker(
                              context,
                              settings.defaultQuality,
                            );
                            if (picked != null) {
                              await ref
                                  .read(westernSettingsProvider.notifier)
                                  .setDefaultQuality(picked);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  _sectionTitle('我的视频'),
                  Row(
                    children: [
                      Expanded(
                        child: _stat('喜欢', favorites.length, const Color(0xFFFF7A94)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _stat('标记', marks.length, const Color(0xFFFFC857)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _stat('历史', history.length, kWesternAccent),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _workSection(
                    context,
                    title: '我的喜欢',
                    works: favorites,
                    emptyText: '还没有喜欢的视频；在详情页或右键/长按卡片即可加入喜欢。',
                  ),
                  const SizedBox(height: 10),
                  _workSection(
                    context,
                    title: '我的标记',
                    works: marks,
                    emptyText: '还没有标记的视频。',
                  ),
                  const SizedBox(height: 10),
                  _workSection(
                    context,
                    title: '最近历史',
                    works: history,
                    emptyText: '还没有播放历史。',
                    onClear: history.isEmpty
                        ? null
                        : () async {
                            await ref
                                .read(westernHistoryProvider.notifier)
                                .clear();
                            if (context.mounted) {
                              showWesternSnack(context, '已清空观看历史');
                            }
                          },
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '视频板块的 Dick Drainer 页面保留官方导览（逐条展示全部预览图与信息）、'
                    '详情与内置播放；我的喜欢、标记和播放历史在这里统一汇总。',
                    style: TextStyle(
                      color: kWesternMuted,
                      fontSize: 11.5,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          color: kWesternText,
          fontSize: 14,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: kWesternPanel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF262A36)),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  Widget _stat(String label, int count, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
      decoration: BoxDecoration(
        color: kWesternPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Column(
        children: [
          Text(
            '$count',
            style: TextStyle(
              color: color,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: kWesternMuted, fontSize: 11.5),
          ),
        ],
      ),
    );
  }

  Widget _workSection(
    BuildContext context, {
    required String title,
    required List<WesternWork> works,
    required String emptyText,
    VoidCallback? onClear,
  }) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
            child: Row(
              children: [
                Text(
                  '$title（${works.length}）',
                  style: const TextStyle(
                    color: kWesternText,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (onClear != null)
                  TextButton(
                    onPressed: onClear,
                    child: const Text('清空', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ),
          if (works.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
              child: Text(
                emptyText,
                style: const TextStyle(
                  color: kWesternMuted,
                  fontSize: 11.5,
                  height: 1.5,
                ),
              ),
            )
          else
            for (final work in works.take(6))
              ListTile(
                dense: true,
                title: Text(
                  work.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: kWesternText,
                    fontSize: 12.8,
                  ),
                ),
                subtitle: Text(
                  work.siteName,
                  style: const TextStyle(
                    color: kWesternMuted,
                    fontSize: 10.8,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: kWesternMuted,
                ),
                onTap: () => _openDetail(context, work),
              ),
          if (works.length > 6)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Text(
                '还有 ${works.length - 6} 条未显示',
                style: const TextStyle(color: kWesternMuted, fontSize: 10.8),
              ),
            ),
        ],
      ),
    );
  }
}
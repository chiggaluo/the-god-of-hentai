import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dlsite_work.dart';
import '../providers/dlsite_provider.dart';
import '../providers/dlsite_saved_provider.dart';
import '../providers/dlsite_source_search_provider.dart';
import '../providers/work_card_display_provider.dart';
import '../widgets/dlsite_image_gallery.dart';
import '../widgets/entity_favorite_sheet.dart';
import 'dlsite_detail_screen.dart';
import 'dlsite_source_search_screen.dart';

/// DLsite 本地收藏夹：保存尚未同步到其他两个在线音源的作品，
/// 并实时显示它们在 ASMR.one / Japanese ASMR 是否能搜到。
class DlsiteSavedScreen extends ConsumerWidget {
  const DlsiteSavedScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/dlsite-saved'),
      builder: (_) => const DlsiteSavedScreen(),
    );
  }

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(dlsiteSourceSearchProvider);
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final saved = ref.watch(dlsiteSavedWorksProvider);
    final gridColumns = ref.watch(
      workCardDisplayProvider.select((settings) => settings.gridColumns),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text('DLsite 本地收藏夹 (${saved.length})'),
        actions: [
          IconButton(
            tooltip: '重新检测两个来源',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.invalidate(dlsiteSourceSearchProvider);
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(ref),
        child: saved.isEmpty
            ? LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: SizedBox(
                    height: constraints.maxHeight,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bookmarks_outlined,
                              size: 58,
                              color: theme.colorScheme.outline,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              '还没有本地收藏的 DLsite 作品',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '在 DLsite 列表点进作品详情，点上方书签图标或「收藏到 DLsite 本地收藏夹」即可保存到这里。',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final crossCount = gridColumns;
                  const spacing = 8.0;
                  const horizontal = 12.0;
                  final width =
                      (constraints.maxWidth -
                          horizontal * 2 -
                          spacing * (crossCount - 1)) /
                      crossCount;
                  final tileExtent = width * 3 / 4 + 142;
                  return GridView.builder(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: const EdgeInsets.fromLTRB(
                      horizontal,
                      12,
                      horizontal,
                      32,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossCount,
                      crossAxisSpacing: spacing,
                      mainAxisSpacing: 10,
                      mainAxisExtent: tileExtent,
                    ),
                    itemCount: saved.length,
                    itemBuilder: (context, index) =>
                        _SavedWorkCard(work: saved[index]),
                  );
                },
              ),
      ),
    );
  }
}

class _SavedWorkCard extends ConsumerWidget {
  final DlsiteWork work;

  const _SavedWorkCard({required this.work});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final asmrQuery = DlsiteSourceSearchQuery(
      rjCode: work.id,
      source: DlsiteCrossSource.asmrOne,
    );
    final jasmrQuery = DlsiteSourceSearchQuery(
      rjCode: work.id,
      source: DlsiteCrossSource.jasmr,
    );
    final asmrAsync = ref.watch(dlsiteSourceSearchProvider(asmrQuery));
    final jasmrAsync = ref.watch(dlsiteSourceSearchProvider(jasmrQuery));

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              GestureDetector(
                onTap: () =>
                    Navigator.of(context).push(DlsiteDetailScreen.route(work)),
                child: AspectRatio(
                  aspectRatio: 4 / 3,
                  child: SafeModeBlur(
                    child: CachedNetworkImage(
                      imageUrl: work.imageUrl,
                      httpHeaders: DlsiteDetailImage.networkHeaders,
                      fit: BoxFit.contain,
                      placeholder: (_, __) => Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
                      errorWidget: (_, __, ___) => Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 2,
                top: 2,
                child: Material(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: '从本地收藏夹移除',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                    onPressed: () => ref
                        .read(dlsiteSavedWorksProvider.notifier)
                        .remove(work.id),
                  ),
                ),
              ),
            ],
          ),
          Expanded(
            child: InkWell(
              onTap: () =>
                  Navigator.of(context).push(DlsiteDetailScreen.route(work)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 5, 6, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      work.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    if (work.circle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        work.circle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (work.author.isNotEmpty)
                      Text(
                        'CV: ${work.author}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9.5,
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    const Spacer(),
                    _SourceStatusBar(
                      source: DlsiteCrossSource.asmrOne,
                      async: asmrAsync,
                      onTap: () => Navigator.of(context).push(
                        DlsiteSourceSearchScreen.route(
                          source: DlsiteCrossSource.asmrOne,
                          rjCode: work.id,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    _SourceStatusBar(
                      source: DlsiteCrossSource.jasmr,
                      async: jasmrAsync,
                      onTap: () => Navigator.of(context).push(
                        DlsiteSourceSearchScreen.route(
                          source: DlsiteCrossSource.jasmr,
                          rjCode: work.id,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceStatusBar extends StatelessWidget {
  final DlsiteCrossSource source;
  final AsyncValue<DlsiteSourceSearchResult> async;
  final VoidCallback onTap;

  const _SourceStatusBar({
    required this.source,
    required this.async,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final result = async.valueOrNull;
    final loading = async.isLoading && result == null;
    final error = async.hasError
        ? (async.error?.toString() ?? '')
        : (result?.error ?? '');
    const green = Color(0xFF2E7D32);
    const red = Color(0xFFC62828);
    const grey = Color(0xFF757575);
    final color = loading
        ? grey
        : (error.isNotEmpty ? red : (result?.found == true ? green : red));
    final status = loading
        ? '检测中'
        : (error.isNotEmpty
              ? '不可用'
              : (result?.found == true ? '有 ${result!.count}' : '无'));
    final label = source == DlsiteCrossSource.asmrOne ? 'ASMR.one' : 'JASMR';
    return Tooltip(
      message: error.isNotEmpty ? '$label: $error' : '点击查看 $label 搜索结果',
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                loading
                    ? Icons.hourglass_top_rounded
                    : (result?.found == true && error.isEmpty
                          ? Icons.check_circle_rounded
                          : Icons.cancel_rounded),
                size: 11,
                color: color,
              ),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  '$label $status',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/jasmr_work.dart';
import '../providers/work_card_display_provider.dart';
import '../services/jasmr_api_service.dart';
import '../services/jasmr_session.dart';
import '../screens/jasmr_verify_screen.dart';
import '../../l10n/app_localizations.dart';
import '../../../ui/shell/floating_section_nav.dart';
import 'jasmr_work_card.dart';

/// Japanese ASMR 列表视图：下拉刷新、触底加载更多，以及加载/错误/空状态。
class JasmrWorksListView extends ConsumerWidget {
  final List<JasmrWork> works;
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;
  final bool hasMore;
  final bool hasSearched;
  final String? emptyMessage;
  final Future<void> Function() onRefresh;
  final VoidCallback onLoadMore;
  final EdgeInsetsGeometry padding;

  const JasmrWorksListView({
    super.key,
    required this.works,
    required this.isLoading,
    required this.isLoadingMore,
    required this.error,
    required this.hasMore,
    required this.onRefresh,
    required this.onLoadMore,
    this.hasSearched = false,
    this.emptyMessage,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final s = S.of(context);
    final gridColumns = ref.watch(
      workCardDisplayProvider.select((settings) => settings.gridColumns),
    );

    if (works.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: padding,
          children: [
            SizedBox(height: MediaQuery.sizeOf(context).height * 0.16),
            if (isLoading)
              const Center(child: CircularProgressIndicator())
            else if (error != null)
              _buildError(context, error!, retry: onRefresh, theme: theme)
            else
              _buildEmpty(context, theme, hasSearched),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (hasMore && !isLoadingMore && !isLoading) {
            final metrics = notification.metrics;
            if (metrics.axis == Axis.vertical &&
                metrics.pixels >= metrics.maxScrollExtent - 320) {
              onLoadMore();
            }
          }
          return false;
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            const spacing = 8.0;
            final resolvedPadding = padding.resolve(Directionality.of(context));
            final availableWidth =
                (constraints.maxWidth - resolvedPadding.horizontal).clamp(
                  0.0,
                  double.infinity,
                );
            final tileWidth =
                ((availableWidth - spacing * (gridColumns - 1)) / gridColumns)
                    .clamp(72.0, 420.0)
                    .toDouble();
            // 封面为站点原图 4:3；下方留给标题/社团/声优约 104px。
            final tileExtent = tileWidth * 3 / 4 + 104.0;
            return CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: resolvedPadding,
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: gridColumns,
                      crossAxisSpacing: spacing,
                      mainAxisSpacing: spacing,
                      mainAxisExtent: tileExtent,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => JasmrWorkCard(
                        key: ValueKey(works[index].id),
                        work: works[index],
                        gridMode: true,
                      ),
                      childCount: works.length,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: resolvedPadding.left,
                      right: resolvedPadding.right,
                      bottom: floatingSectionBottomInset(
                        context,
                        minimum: resolvedPadding.bottom + 12,
                      ),
                    ),
                    child: _buildFooter(context, theme, s),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildFooter(BuildContext context, ThemeData theme, S s) {
    if (isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: [
            Text(
              error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onLoadMore,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(s.retry),
            ),
          ],
        ),
      );
    }
    if (hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: OutlinedButton(
            onPressed: onLoadMore,
            child: Text(s.jasmrLoadMore),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: Text(
          s.reachedEnd,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildError(
    BuildContext context,
    String message, {
    required Future<void> Function() retry,
    required ThemeData theme,
  }) {
    final s = S.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          Icon(
            Icons.cloud_off_outlined,
            size: 56,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 12),
          Text(s.loadFailed, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () {
              retry();
            },
            icon: const Icon(Icons.refresh),
            label: Text(s.retry),
          ),
          if (message == JasmrApiService.challengeRequiredMessage) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final before = JasmrSession.revision.value;
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const JasmrVerifyScreen()),
                );
                // Windows 上导出 Cookie 看不到 HttpOnly 的 cf_clearance，
                // 不能靠 hasClearance 判断；只要会话被保存/刷新过就重试。
                if (JasmrSession.revision.value != before) {
                  retry();
                }
              },
              icon: const Icon(Icons.verified_user_outlined),
              label: Text(s.jasmrVerify),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context, ThemeData theme, bool hasSearched) {
    final s = S.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          Icon(
            Icons.headphones_outlined,
            size: 56,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 12),
          Text(
            emptyMessage ?? (hasSearched ? s.jasmrNoResults : s.noWorks),
            style: theme.textTheme.titleMedium,
          ),
        ],
      ),
    );
  }
}

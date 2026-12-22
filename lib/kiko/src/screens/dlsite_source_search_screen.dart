import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/dlsite_source_search_provider.dart';
import '../utils/rj_code_utils.dart';
import '../widgets/enhanced_work_card.dart';
import '../widgets/jasmr_work_card.dart';

/// DLsite 详情页点击 ASMR.one / Japanese ASMR 按钮后进入的站内搜索结果页。
class DlsiteSourceSearchScreen extends ConsumerWidget {
  final DlsiteCrossSource source;
  final String rjCode;

  const DlsiteSourceSearchScreen({
    super.key,
    required this.source,
    required this.rjCode,
  });

  static Route<void> route({
    required DlsiteCrossSource source,
    required String rjCode,
  }) {
    return MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/dlsite-source-search'),
      builder: (_) => DlsiteSourceSearchScreen(source: source, rjCode: rjCode),
    );
  }

  Future<void> _refresh(WidgetRef ref, DlsiteSourceSearchQuery query) async {
    ref.invalidate(dlsiteSourceSearchProvider(query));
    try {
      await ref.read(dlsiteSourceSearchProvider(query).future);
    } catch (_) {}
  }

  Widget _refreshableFill(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: SizedBox(height: constraints.maxHeight, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final normalized = RjCodeUtils.normalizeInput(rjCode) ?? rjCode.trim();
    final query = DlsiteSourceSearchQuery(rjCode: normalized, source: source);
    final async = ref.watch(dlsiteSourceSearchProvider(query));
    final isAsmrOne = source == DlsiteCrossSource.asmrOne;

    return Scaffold(
      appBar: AppBar(
        title: Text('${source.shortLabel} · $normalized'),
        actions: [
          IconButton(
            tooltip: '重新搜索',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(dlsiteSourceSearchProvider(query)),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(ref, query),
        child: async.when(
          loading: () => _refreshableFill(
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 14),
                  Text('正在 ${source.shortLabel} 搜索 $normalized…'),
                ],
              ),
            ),
          ),
          error: (error, _) => _refreshableFill(
            _MessageView(
              icon: Icons.error_outline,
              title: '搜索失败',
              message: error.toString(),
              onRetry: () => ref.invalidate(dlsiteSourceSearchProvider(query)),
            ),
          ),
          data: (result) {
            if (result.error != null) {
              return _refreshableFill(
                _MessageView(
                  icon: Icons.cloud_off_outlined,
                  title: '无法在 ${source.shortLabel} 搜索',
                  message: result.error!,
                  onRetry: () =>
                      ref.invalidate(dlsiteSourceSearchProvider(query)),
                ),
              );
            }
            if (!result.found) {
              return _refreshableFill(
                _MessageView(
                  icon: Icons.search_off_rounded,
                  title: '${source.shortLabel} 没有找到 $normalized',
                  message: '该来源当前没有收录这个 RJ 号的作品。',
                  onRetry: () =>
                      ref.invalidate(dlsiteSourceSearchProvider(query)),
                ),
              );
            }

            final list = isAsmrOne ? result.asmrWorks : result.jasmrWorks;
            return Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  color: const Color(0xFF2E7D32).withValues(alpha: 0.12),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle,
                        color: Color(0xFF2E7D32),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${source.shortLabel} 找到 ${result.count} 个结果',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: const Color(0xFF2E7D32),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      if (isAsmrOne) {
                        final work = result.asmrWorks[index];
                        return EnhancedWorkCard(
                          key: ValueKey('dlsite-src-asmr-${work.id}'),
                          work: work,
                          isListLayout: true,
                        );
                      }
                      final work = result.jasmrWorks[index];
                      return JasmrWorkCard(
                        key: ValueKey('dlsite-src-jasmr-${work.id}'),
                        work: work,
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MessageView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final VoidCallback onRetry;

  const _MessageView({
    required this.icon,
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 54, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

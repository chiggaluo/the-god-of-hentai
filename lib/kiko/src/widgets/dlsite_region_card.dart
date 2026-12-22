import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/dlsite_region_provider.dart';
import '../services/dlsite_jp_proxy_service.dart';
import 'settings_section.dart';

/// 「我的 → 音声设置」里的 DLsite 日本线路解锁卡片。
class DlsiteRegionCard extends ConsumerWidget {
  const DlsiteRegionCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final service = ref.watch(dlsiteJpProxyProvider);
    final status = service.status;
    final ready = status == DlsiteProxyStatus.ready && service.isReady;
    final failed = status == DlsiteProxyStatus.failed;
    final working = status == DlsiteProxyStatus.initializing;
    final tagText = ready
        ? '已连接'
        : working
        ? '连接中'
        : failed
        ? '未连接'
        : '未启用';
    final tagColor = ready
        ? const Color(0xFF6DF2B8)
        : working
        ? const Color(0xFFFFD166)
        : failed
        ? const Color(0xFFFF8A8A)
        : cs.onSurfaceVariant;
    final String detailText;
    if (!service.enabled) {
      detailText = '已关闭。开启后会使用日本东京节点访问 DLsite，以显示受地区限制的作品。';
    } else if (status == DlsiteProxyStatus.unsupported) {
      detailText = '仅 Windows 桌面端支持内置日本线路自动切换。';
    } else if (status == DlsiteProxyStatus.initializing) {
      detailText = service.message ?? '正在检测本机 Clash Verge 的日本东京节点…';
    } else if (ready) {
      final node = service.nodeName;
      detailText = service.message != null
          ? service.message!
          : '当前出口：${node ?? '日本东京节点'}。搜索、详情页和封面统一走该线路，不影响其它软件。';
    } else if (failed) {
      detailText = service.message ?? '日本线路启动失败，请确认 Clash Verge 正在运行后重试。';
    } else {
      detailText = '开启后自动复用本机 Clash Verge 的日本东京节点访问 DLsite，可显示被地区屏蔽的全部作品。';
    }

    return SettingsSectionCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    color: const Color(0xFF8B7CFF).withValues(alpha: 0.18),
                  ),
                  child: const Icon(
                    Icons.public_rounded,
                    size: 21,
                    color: Color(0xFFB9AEFF),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Flexible(
                            child: Text(
                              'DLsite 日本线路解锁',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: tagColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: tagColor.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              tagText,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: tagColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '自动选择可用的日本东京出口访问 DLsite，让搜索、详情和封面显示全部作品；只作用于 DLsite，不改动其它软件的网络。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          height: 1.45,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: service.enabled,
                  activeThumbColor: const Color(0xFF0B1118),
                  activeTrackColor: const Color(0xFF6DF2D2),
                  onChanged: service.setEnabled,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.onSurface.withValues(alpha: 0.045),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.18),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          ready
                              ? Icons.check_circle_rounded
                              : failed
                              ? Icons.error_outline_rounded
                              : Icons.info_outline_rounded,
                          size: 16,
                          color: tagColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          detailText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.4,
                            color: tagColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (service.enabled &&
                      service.isSupported &&
                      status != DlsiteProxyStatus.initializing) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: service.retry,
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: const Text('重新检测'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
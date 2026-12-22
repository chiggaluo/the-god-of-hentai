import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'jav_detail_screen.dart';
import 'jav_models.dart';
import 'jav_store.dart';
import 'jav_web.dart';
import 'jav_widgets.dart';
import 'missav_web_bridge.dart';

/// 全局「我的」里的 JAV / 二次元设置区。
///
/// 汇总了「亨泰之神」式设置（外观、播放、站源、历史、关于/诊断）
/// 以及 MissAV 的「追剧」「历史」，无需进入第五板块也能管理。
class JavMineScreen extends ConsumerStatefulWidget {
  const JavMineScreen({super.key});

  @override
  ConsumerState<JavMineScreen> createState() => _JavMineScreenState();
}

class _JavMineScreenState extends ConsumerState<JavMineScreen> {
  bool _busy = false;

  Future<void> _loginJavDb() async {
    setState(() => _busy = true);
    try {
      final result = await Navigator.of(context, rootNavigator: true)
          .push<JavWebLoginResult>(
            MaterialPageRoute(builder: (_) => const JavLoginWebScreen()),
          );
      if (result == null || !mounted) return;
      await ref
          .read(javDbAuthProvider.notifier)
          .save(cookie: result.cookie, userAgent: result.userAgent);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('JavDB 登录成功，Cookie 已保存')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyJavLib() async {
    final result = await Navigator.of(context, rootNavigator: true)
        .push<JavLibWebResult>(
          MaterialPageRoute(builder: (_) => const JavLibVerifyScreen()),
        );
    if (result == null || !mounted) return;
    await JavLibBridge.instance.reset();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('JavLib 验证完成，Cookie 已保存')));
  }

  Future<void> _verifyMissAv() async {
    final result = await Navigator.of(context, rootNavigator: true)
        .push<MissAvWebResult>(
          MaterialPageRoute(builder: (_) => const MissAvVerifyScreen()),
        );
    if (result == null || !mounted) return;
    await MissAvBridge.instance.reset();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('MissAV 验证完成，Cookie 已保存')));
  }

  Future<void> _selectQuality(String current) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1D1F2A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        const options = [
          ('auto', '自动', '电脑选最高清晰度，手机默认 720P'),
          ('1080p', '1080P', '优先 1080P，没有则选最接近的清晰度'),
          ('720p', '720P', '手机推荐，节省流量'),
          ('480p', '480P', '流量更省'),
          ('360p', '360P', '最低清晰度'),
        ];
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '默认清晰度',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              for (final o in options)
                ListTile(
                  dense: true,
                  leading: Icon(
                    current == o.$1
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    size: 20,
                    color: current == o.$1 ? javAccent : Colors.white38,
                  ),
                  title: Text(
                    o.$2,
                    style: const TextStyle(color: Colors.white),
                  ),
                  subtitle: Text(
                    o.$3,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.42),
                      fontSize: 11.5,
                    ),
                  ),
                  onTap: () => Navigator.of(ctx).pop(o.$1),
                ),
            ],
          ),
        );
      },
    );
    if (selected == null || !mounted) return;
    await ref.read(javSettingsProvider.notifier).setDefaultQuality(selected);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(javSettingsProvider);
    final auth = ref.watch(javDbAuthProvider);
    final favorites = ref.watch(javFavoritesProvider);
    final history = ref.watch(javHistoryProvider);
    final missavFavorites = favorites
        .where((e) => e.source == 'missav')
        .toList(growable: false);
    final missavHistory = history
        .where((e) => e.source == 'missav')
        .toList(growable: false);
    final qualityLabel = switch (settings.defaultQuality) {
      'auto' => '自动（电脑最高 / 手机 720P）',
      '1080p' => '1080P',
      '720p' => '720P',
      '480p' => '480P',
      '360p' => '360P',
      _ => settings.defaultQuality,
    };

    return Scaffold(
      backgroundColor: const Color(0xFF0E1018),
      appBar: AppBar(
        backgroundColor: const Color(0xFF12131C),
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('视频 · JAVDB / JavLib 设置与我的'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          _sectionTitle('站源与会话'),
          _card(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.storage_rounded,
                  color: Color(0xFFFFB454),
                ),
                title: const Text(
                  'JavDB 账号',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  auth.isLoggedIn
                      ? '已登录（Cookie 已保存在本地，可访问「我想看的」和「我的清单」）'
                      : '未登录；登录后才能同步「我想看的」和「我的清单」',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    if (!auth.isLoggedIn)
                      TextButton(
                        onPressed: _busy ? null : _loginJavDb,
                        child: const Text('登录'),
                      )
                    else
                      TextButton(
                        onPressed: () async {
                          await ref.read(javDbAuthProvider.notifier).clear();
                          if (mounted) setState(() {});
                        },
                        child: const Text('退出'),
                      ),
                  ],
                ),
              ),
              const Divider(color: Colors.white10, height: 1),
              ListTile(
                leading: const Icon(
                  Icons.shield_rounded,
                  color: Color(0xFF7CC4FF),
                ),
                title: const Text(
                  'JavLib 会话验证',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  'JavLib 无需登录；如遇 Cloudflare 人机验证，可在这里或 JavLib 页完成一次，之后自动记住 Cookie。',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white38,
                ),
                onTap: _verifyJavLib,
              ),
              const Divider(color: Colors.white10, height: 1),
              ListTile(
                leading: const Icon(
                  Icons.verified_user_rounded,
                  color: Color(0xFF7CC4FF),
                ),
                title: const Text(
                  'MissAV 会话验证',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  'MissAV 遇到 Cloudflare 人机验证时，可在这里或 MissAV 页完成一次，之后自动复用已保存的 Cookie。',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white38,
                ),
                onTap: _verifyMissAv,
              ),
              const Divider(color: Colors.white10, height: 1),
              ListTile(
                leading: const Icon(
                  Icons.dns_rounded,
                  color: Color(0xFFFF7A8A),
                ),
                title: const Text(
                  '在线站源',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  'MissAV 在线播放（自动跟随线路）；可在 MissAV 页右上角「站源」切换 MissAV 或添加自定义网站源（保存为 JSON 源文件）。',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
              ),
              const Divider(color: Colors.white10, height: 1),
              ListTile(
                leading: const Icon(
                  Icons.language_rounded,
                  color: Color(0xFFFF7A8A),
                ),
                title: Text(
                  '自定义站源（${ref.watch(javCustomSourcesProvider).length}）',
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  ref.watch(javCustomSourcesProvider).isEmpty
                      ? '还没有自定义源；在 MissAV 站源菜单点「添加自定义源」，输入网址即可自动生成 JSON 源文件。'
                      : ref
                            .watch(javCustomSourcesProvider)
                            .map((e) => e.name)
                            .join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _sectionTitle('外观与播放'),
          _card(
            children: [
              SwitchListTile(
                secondary: const Icon(
                  Icons.visibility_off_rounded,
                  color: Colors.white70,
                ),
                title: const Text(
                  '封面模糊',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  'JavDB / JavLib / 片源子页与详情页同步生效',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
                value: settings.coverBlur,
                activeThumbColor: javAccent,
                onChanged: (v) {
                  ref.read(javSettingsProvider.notifier).setCoverBlur(v);
                },
              ),
              const Divider(color: Colors.white10, height: 1),
              ListTile(
                leading: const Icon(
                  Icons.high_quality_rounded,
                  color: Colors.white70,
                ),
                title: const Text(
                  '默认清晰度',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  '$qualityLabel；播放页可手动调整',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white38,
                ),
                onTap: () => _selectQuality(settings.defaultQuality),
              ),
              const Divider(color: Colors.white10, height: 1),
              const ListTile(
                leading: Icon(
                  Icons.smart_display_rounded,
                  color: Colors.white70,
                ),
                title: Text('播放器', style: TextStyle(color: Colors.white)),
                subtitle: Text(
                  '全软件统一内置视频播放器（PlaybackPage），Windows 与 iOS 共用',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _sectionTitle('我的 MissAV'),
          _card(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.favorite_rounded,
                  color: Color(0xFFFF6B8B),
                ),
                title: Text(
                  '本地收藏（${missavFavorites.length}）',
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  missavFavorites.isEmpty
                      ? '还没有本地收藏作品'
                      : missavFavorites
                            .take(3)
                            .map((e) => e.displayCode)
                            .where((e) => e.isNotEmpty)
                            .join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
              ),
              if (missavFavorites.isNotEmpty) ...[
                const Divider(color: Colors.white10, height: 1),
                _WorkListSection(works: missavFavorites),
              ],
              const Divider(color: Colors.white10, height: 1),
              ListTile(
                leading: const Icon(
                  Icons.history_rounded,
                  color: Color(0xFF9EC5FF),
                ),
                title: Text(
                  '播放历史（${missavHistory.length}）',
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  missavHistory.isEmpty
                      ? '还没有播放历史'
                      : '最近：${missavHistory.first.displayCode}',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 11.5,
                  ),
                ),
                trailing: missavHistory.isEmpty
                    ? null
                    : TextButton(
                        onPressed: () async {
                          await ref.read(javHistoryProvider.notifier).clear();
                          if (mounted) setState(() {});
                        },
                        child: const Text('清空'),
                      ),
              ),
              if (missavHistory.isNotEmpty) ...[
                const Divider(color: Colors.white10, height: 1),
                _WorkListSection(works: missavHistory.take(12).toList()),
              ],
            ],
          ),
          const SizedBox(height: 18),
          _sectionTitle('关于与诊断'),
          _card(
            children: const [
              ListTile(
                leading: Icon(
                  Icons.info_outline_rounded,
                  color: Colors.white70,
                ),
                title: Text(
                  '视频 · JAVDB / JavLib',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  'JavDB：最新 / 搜索优先走 JavDB 只读源（公开列表），我想看的 / 我的清单依赖登录 Cookie；详情页可同步想看与存入清单\n'
                  'JavLib：最新上架 / 最近更新 / 高评分 / 最想要，站内搜索，本地收藏与标记，可存入 JavDB 清单\n'
                  '两者统一放在「视频」大板块的顶部子页中，与片源、Dick Drainer 同级。',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 11.5,
                    height: 1.5,
                  ),
                ),
              ),
              Divider(color: Colors.white10, height: 1),
              ListTile(
                leading: Icon(Icons.analytics_outlined, color: Colors.white70),
                title: Text('诊断', style: TextStyle(color: Colors.white)),
                subtitle: Text(
                  'JavDB 会话：内置 WebView 登录后保存 Cookie；JavLib 会话：Cloudflare 验证后保存 Cookie 与 UA，隐藏 WebView 启动时自动恢复；'
                  '播放：以「片源」中开启的站点为准，按番号（优先）或标题并行识别，解析后交给内置播放器。',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 11.5,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
          color: Colors.white.withValues(alpha: 0.55),
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  Widget _card({required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _WorkListSection extends StatelessWidget {
  const _WorkListSection({required this.works});

  final List<JavWork> works;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final w in works.take(8))
          ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            leading: SizedBox(
              width: 34,
              height: 46,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: w.cover.trim().isEmpty
                    ? ColoredBox(
                        color: Colors.white10,
                        child: const Icon(
                          Icons.movie_creation_outlined,
                          size: 16,
                          color: Colors.white30,
                        ),
                      )
                    : Image.network(
                        w.cover,
                        headers: javCoverHeaders(w),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const ColoredBox(
                          color: Colors.white10,
                          child: Icon(
                            Icons.movie_creation_outlined,
                            size: 16,
                            color: Colors.white30,
                          ),
                        ),
                      ),
              ),
            ),
            title: Text(
              '${w.displayCode}  ${w.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            trailing: const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white24,
              size: 18,
            ),
            onTap: () {
              Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute(builder: (_) => JavDetailScreen(work: w)),
              );
            },
          ),
      ],
    );
  }
}

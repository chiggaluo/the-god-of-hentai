import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'l10n/app_localizations.dart';
import 'src/models/work.dart';
import 'src/providers/audio_provider.dart';
import 'src/providers/auth_provider.dart';
import 'src/providers/mini_player_position_provider.dart';
import 'src/screens/login_screen.dart';
import 'src/screens/my_screen.dart';
import 'src/screens/search_screen.dart';
import 'src/screens/settings_screen.dart';
import 'src/screens/works_screen.dart';
import 'src/services/audio_player_service.dart';
import 'src/services/log_service.dart';
import 'src/services/playback_history_service.dart';
import 'src/services/jasmr_web_bridge.dart';
import '../ui/theme/global_glass_theme.dart';
import 'src/widgets/liquid_glass.dart';
import 'src/widgets/mini_player.dart';
import '../ui/unified/custom_background.dart';


/// 音频模块的全局运行时启动：恢复登录态，并初始化播放器（否则播放会抛
/// LateInitializationError）。
class KikoRuntimeBootstrap extends ConsumerStatefulWidget {
  const KikoRuntimeBootstrap({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<KikoRuntimeBootstrap> createState() =>
      _KikoRuntimeBootstrapState();
}

class _KikoRuntimeBootstrapState extends ConsumerState<KikoRuntimeBootstrap> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 提前触发登录态恢复，保证 WorksScreen 挂载时 API 已初始化。
      ref.read(authProvider);
      unawaited(
        ref
            .read(audioPlayerControllerProvider.notifier)
            .initialize()
            .catchError((Object e, StackTrace st) {
          LogService.instance.error(
            '初始化音频播放器失败: $e\n$st',
            tag: 'Audio',
          );
        }),
      );
      try {
        final history = PlaybackHistoryService.instance;
        history.onFetchWork = (workId) async {
          final api = ref.read(kikoeruApiServiceProvider);
          final json = await api.getWork(workId);
          return Work.fromJson(json);
        };
        history.attachPlayer(AudioPlayerService.instance);
      } catch (e) {
        LogService.instance.captureOutput('[Audio] 播放历史绑定失败: $e');
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 把原版深色主题的半实心容器改成透明/半透明玻璃色，让底下的壳体氛围
/// 与模糊透出来，按钮、卡片、工具栏都呈现液态玻璃质感。
ThemeData buildKikoGlassTheme() => buildGlobalGlassTheme();

Widget _kikoTheme(Widget child) => Theme(
      data: buildKikoGlassTheme(),
      child: child,
    );

/// 音频板块：复刻原版 KikoFlu 的横屏布局——左侧是主页/搜索/我喜欢导航栏，
/// 右侧是当前页面；原来的「设置」已挪到统一软件的「我的 → 音声设置」。
class KikoAudioModule extends ConsumerStatefulWidget {
  const KikoAudioModule({super.key});

  @override
  ConsumerState<KikoAudioModule> createState() => _KikoAudioModuleState();
}

class _KikoAudioModuleState extends ConsumerState<KikoAudioModule> {
  int _index = 0;
  final PageStorageBucket _bucket = PageStorageBucket();

  @override
  void dispose() {
    unawaited(JasmrWebBridge.instance.reset());
    super.dispose();
  }

  void _select(int index) {
    if (_index == index) return;
    setState(() => _index = index);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final s = S.of(context);

    return _kikoTheme(
      auth.currentUser == null
          ? const LoginScreen()
          : Scaffold(
              body: Stack(
                children: [
                  Row(
                    children: [
                      SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 18, 10, 118),
                          child: SizedBox(
                            width: 82,
                            child: KikoGlassSurface(
                              borderRadius: BorderRadius.circular(30),
                              padding: const EdgeInsets.symmetric(
                                vertical: 12,
                                horizontal: 8,
                              ),
                              tintAlpha: 0.08,
                              borderAlpha: 0.30,
                              child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  _AudioRailItem(
                                    icon: Icons.home_outlined,
                                    selectedIcon: Icons.home_rounded,
                                    label: s.navHome,
                                    selected: _index == 0,
                                    onTap: () => _select(0),
                                  ),
                                  _AudioRailItem(
                                    icon: Icons.search_outlined,
                                    selectedIcon: Icons.search_rounded,
                                    label: s.navSearch,
                                    selected: _index == 1,
                                    onTap: () => _select(1),
                                  ),
                                  _AudioRailItem(
                                    icon: Icons.favorite_border_rounded,
                                    selectedIcon: Icons.favorite_rounded,
                                    label: s.navMy,
                                    selected: _index == 2,
                                    onTap: () => _select(2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: PageStorage(
                          bucket: _bucket,
                          child: IndexedStack(
                            index: _index,
                            children: [
                              WorksScreen(onSearchTap: () => _select(1)),
                              const SearchScreen(),
                              const MyScreen(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

class _AudioRailItem extends StatelessWidget {
  const _AudioRailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  static const _accent = Color(0xFF7DE8D4);

  @override
  Widget build(BuildContext context) {
    // 单层玻璃：外层已由 KikoGlassSurface 提供模糊和折射质感，这里只做
    // 和底部胶囊导航一致的选中高亮块，避免“两层玻璃”叠在一起。
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: selected
              ? Colors.white.withValues(alpha: 0.15)
              : Colors.transparent,
          border: Border.all(
            color: selected
                ? Colors.white.withValues(alpha: 0.30)
                : Colors.transparent,
            width: 0.8,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: _accent.withValues(alpha: 0.18),
                    blurRadius: 16,
                    spreadRadius: -4,
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: SizedBox(
              height: 64,
              width: 62,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    selected ? selectedIcon : icon,
                    size: 22,
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.66),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.62),
                    ),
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

/// 全局悬浮迷你播放器：挂在 MaterialApp.builder 最外层，因此切换 6 个内容
/// 板块、进入“我的”、打开设置/搜索/详情等任何路由时都保持显示。
class KikoGlobalMiniPlayerOverlay extends ConsumerWidget {
  const KikoGlobalMiniPlayerOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider);
    final hasTrack = track.valueOrNull != null;
    final screenSize = MediaQuery.sizeOf(context);
    final stored = ref.watch(miniPlayerPositionProvider);
    final playerWidth = (screenSize.width - 132).clamp(
      220.0,
      (screenSize.width - 16).clamp(220.0, double.infinity),
    );
    final defaultPos = MiniPlayerPositionNotifier.defaultPositionFor(
      screenSize,
      height: 100,
    );
    final raw = stored ?? defaultPos;
    final left = raw.dx.clamp(
      MiniPlayerPositionNotifier.edgeMargin,
      (screenSize.width - playerWidth - MiniPlayerPositionNotifier.edgeMargin)
          .clamp(MiniPlayerPositionNotifier.edgeMargin, double.infinity),
    );
    final top = raw.dy.clamp(
      MiniPlayerPositionNotifier.edgeMargin,
      (screenSize.height - 104 - MiniPlayerPositionNotifier.edgeMargin).clamp(
        MiniPlayerPositionNotifier.edgeMargin,
        double.infinity,
      ),
    );
    return Positioned(
      left: left,
      top: top,
      width: playerWidth,
      child: hasTrack
          ? _kikoTheme(
              const Material(
                type: MaterialType.transparency,
                child: MiniPlayer(),
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}
/// 打开 KikoFlu 原版设置页（统一软件「我的 → 音声设置」）。
Future<void> openKikoAudioSettings(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => _kikoTheme(
        const KikoGlassBackdrop(child: SettingsScreen()),
      ),
    ),
  );
}

/// 打开音频搜索页（保留给需要直接跳转搜索的入口）。
Future<void> openKikoAudioSearch(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => _kikoTheme(
        const KikoGlassBackdrop(child: SearchScreen()),
      ),
    ),
  );
}

/// 全局玻璃背景：透明 Scaffold 的子页面会透出这层背景，避免路由
/// 背景变成纯黑，让半透明卡片/按钮看起来始终是同一套液态玻璃。
/// 用户自定义背景图后，这里也会同步显示同一张图。
class KikoGlassBackdrop extends ConsumerWidget {
  const KikoGlassBackdrop({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customBg = ref.watch(customBackgroundProvider);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (customBg != null) ...[
          Image.memory(
            customBg,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.high,
          ),
          const ColoredBox(color: Color(0x66070C18)),
        ] else ...[
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF070C18),
                  Color(0xFF0D1C34),
                  Color(0xFF1B1638),
                  Color(0xFF081321),
                ],
                stops: [0.0, 0.36, 0.72, 1.0],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-0.72, -0.78),
                radius: 1.05,
                colors: [Color(0x3646D8C8), Colors.transparent],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.82, 0.72),
                radius: 1.15,
                colors: [Color(0x335D6BFF), Colors.transparent],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.15, 0.15),
                radius: 0.9,
                colors: [Color(0x24FF8FB8), Colors.transparent],
              ),
            ),
          ),
        ],
        if (child != null) child!,
      ],
    );
  }
}

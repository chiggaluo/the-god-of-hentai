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
import '../ui/shell/floating_section_nav.dart';
import '../ui/theme/global_glass_theme.dart';
import 'src/widgets/liquid_glass.dart';
import 'src/widgets/mini_player.dart';
import '../ui/unified/capsule_refresh.dart';
import '../ui/unified/custom_background.dart';
import '../ui/unified/unified_chrome.dart';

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
              LogService.instance.error('初始化音频播放器失败: $e\n$st', tag: 'Audio');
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

Widget _kikoTheme(Widget child) =>
    Theme(data: buildKikoGlassTheme(), child: child);

/// 音频板块：主页 / 搜索 / 我的 三个入口以浮动子导航胶囊显示在全局
/// 底部大胶囊正上方，内容区域占满整屏宽度；原来的「设置」已挪到统一软件
/// 的「我的 → 音声设置」。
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

    final navItems = <FloatingSectionNavItem>[
      FloatingSectionNavItem(
        icon: Icons.home_outlined,
        selectedIcon: Icons.home_rounded,
        label: s.navHome,
        selected: _index == 0,
        onTap: () => _select(0),
      ),
      FloatingSectionNavItem(
        icon: Icons.search_outlined,
        selectedIcon: Icons.search_rounded,
        label: s.navSearch,
        selected: _index == 1,
        onTap: () => _select(1),
      ),
      FloatingSectionNavItem(
        icon: Icons.favorite_border_rounded,
        selectedIcon: Icons.favorite_rounded,
        label: s.navMy,
        selected: _index == 2,
        onTap: () => _select(2),
      ),
    ];

    return _kikoTheme(
      auth.currentUser == null
          ? const LoginScreen()
          : Scaffold(
              backgroundColor: Colors.transparent,
              body: FloatingSectionNav(
                accent: const Color(0xFF7DE8D4),
                items: navItems,
                child: PageStorage(
                  bucket: _bucket,
                  child: IndexedStack(
                    index: _index,
                    children: [
                      UnifiedCapsuleRefreshScope(
                        active: _index == 0,
                        child: WorksScreen(onSearchTap: () => _select(1)),
                      ),
                      UnifiedCapsuleRefreshScope(
                        active: _index == 1,
                        child: const SearchScreen(),
                      ),
                      UnifiedCapsuleRefreshScope(
                        active: _index == 2,
                        child: const MyScreen(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// 小播放器贴边收纳方向。
enum _MiniPlayerDockSide { left, right }

/// 全局悬浮迷你播放器：挂在 MaterialApp.builder 最外层，因此切换 6 个内容
/// 板块、进入“我的”、打开设置/搜索/详情等路由时都保持显示；
/// 进入音频播放详情页（全屏播放页）时隐藏，返回后恢复，避免小窗叠在详情页上。
/// 支持左右滑动收起到屏幕边缘，收边后只保留一个可点击展开的箭头把手。
class KikoGlobalMiniPlayerOverlay extends ConsumerStatefulWidget {
  const KikoGlobalMiniPlayerOverlay({super.key});

  @override
  ConsumerState<KikoGlobalMiniPlayerOverlay> createState() =>
      _KikoGlobalMiniPlayerOverlayState();
}

class _KikoGlobalMiniPlayerOverlayState
    extends ConsumerState<KikoGlobalMiniPlayerOverlay> {
  static const double _dockHandleHeight = 68;
  static const double _dockThreshold = 48;
  static const double _dockVelocityThreshold = 350;

  _MiniPlayerDockSide? _dockedSide;
  double _dockedTop = 0;
  bool _swiping = false;
  double _swipeDeltaX = 0;
  double _lastTop = 0;
  double _lastPlayerWidth = 240;
  double _lastBottomClearance = 100;
  Size _lastScreenSize = Size.zero;

  void _handleDockDragStart(DragStartDetails details) {
    setState(() {
      _swiping = true;
      _swipeDeltaX = 0;
    });
  }

  void _handleDockDragUpdate(DragUpdateDetails details) {
    if (!_swiping) return;
    setState(() {
      _swipeDeltaX += details.delta.dx;
    });
  }

  void _handleDockDragCancel() {
    if (!_swiping && _swipeDeltaX == 0) return;
    setState(() {
      _swiping = false;
      _swipeDeltaX = 0;
    });
  }

  void _handleDockDragEnd(DragEndDetails details) {
    final dx = _swipeDeltaX;
    final vx = details.velocity.pixelsPerSecond.dx;
    _MiniPlayerDockSide? side;
    if (vx <= -_dockVelocityThreshold ||
        (vx.abs() < _dockVelocityThreshold && dx <= -_dockThreshold)) {
      side = _MiniPlayerDockSide.left;
    } else if (vx >= _dockVelocityThreshold ||
        (vx.abs() < _dockVelocityThreshold && dx >= _dockThreshold)) {
      side = _MiniPlayerDockSide.right;
    }
    if (side == null) {
      _handleDockDragCancel();
      return;
    }
    setState(() {
      _dockedSide = side;
      _dockedTop = _lastTop;
      _swiping = false;
      _swipeDeltaX = 0;
    });
  }

  void _restoreFromDock() {
    final side = _dockedSide;
    if (side == null) return;
    final screen = _lastScreenSize;
    if (screen.isEmpty) {
      setState(() => _dockedSide = null);
      return;
    }
    final maxTop =
        (screen.height -
                _lastBottomClearance -
                MiniPlayerPositionNotifier.defaultPlayerHeight)
            .clamp(MiniPlayerPositionNotifier.edgeMargin, double.infinity)
            .toDouble();
    final restoredTop = _dockedTop
        .clamp(MiniPlayerPositionNotifier.edgeMargin, maxTop)
        .toDouble();
    final maxLeft =
        (screen.width -
                _lastPlayerWidth -
                MiniPlayerPositionNotifier.edgeMargin)
            .clamp(MiniPlayerPositionNotifier.edgeMargin, double.infinity)
            .toDouble();
    final targetLeft = side == _MiniPlayerDockSide.left
        ? MiniPlayerPositionNotifier.edgeMargin
        : maxLeft;
    ref
        .read(miniPlayerPositionProvider.notifier)
        .setPosition(Offset(targetLeft, restoredTop));
    setState(() {
      _dockedSide = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: unifiedCapsuleRouteObserver.hideFloatingMiniPlayer,
      builder: (context, hideMiniPlayer, _) {
        if (hideMiniPlayer) return const SizedBox.shrink();

        final track = ref.watch(currentTrackProvider);
        final hasTrack = track.valueOrNull != null;
        final screenSize = MediaQuery.sizeOf(context);
        final stored = ref.watch(miniPlayerPositionProvider);
        final playerWidth = (screenSize.width - 132).clamp(
          220.0,
          (screenSize.width - 16).clamp(220.0, double.infinity),
        );
        final safeBottom = MediaQuery.paddingOf(context).bottom;
        final bottomClearance = MiniPlayerPositionNotifier.bottomClearanceFor(
          safeBottom,
        );
        final defaultPos = MiniPlayerPositionNotifier.defaultPositionFor(
          screenSize,
          height: MiniPlayerPositionNotifier.defaultPlayerHeight,
          bottomClearance: bottomClearance,
        );
        final raw = stored ?? defaultPos;
        final left = raw.dx.clamp(
          MiniPlayerPositionNotifier.edgeMargin,
          (screenSize.width -
                  playerWidth -
                  MiniPlayerPositionNotifier.edgeMargin)
              .clamp(MiniPlayerPositionNotifier.edgeMargin, double.infinity),
        );
        final top = raw.dy.clamp(
          MiniPlayerPositionNotifier.edgeMargin,
          (screenSize.height -
                  bottomClearance -
                  MiniPlayerPositionNotifier.defaultPlayerHeight)
              .clamp(MiniPlayerPositionNotifier.edgeMargin, double.infinity),
        );
        _lastScreenSize = screenSize;
        _lastTop = top.toDouble();
        _lastPlayerWidth = playerWidth.toDouble();
        _lastBottomClearance = bottomClearance;

        final dockedSide = _dockedSide;
        if (dockedSide != null) {
          if (!hasTrack) return const SizedBox.shrink();
          final maxTabTop =
              (screenSize.height - bottomClearance - _dockHandleHeight)
                  .clamp(MiniPlayerPositionNotifier.edgeMargin, double.infinity)
                  .toDouble();
          final centeredTop =
              top.toDouble() +
              (MiniPlayerPositionNotifier.defaultPlayerHeight -
                      _dockHandleHeight) /
                  2;
          final tabTop = centeredTop
              .clamp(MiniPlayerPositionNotifier.edgeMargin, maxTabTop)
              .toDouble();
          final isLeft = dockedSide == _MiniPlayerDockSide.left;
          return Positioned(
            left: isLeft ? 0 : null,
            right: isLeft ? null : 0,
            top: tabTop,
            child: _kikoTheme(
              Material(
                type: MaterialType.transparency,
                child: _MiniPlayerDockHandle(
                  side: dockedSide,
                  onTap: _restoreFromDock,
                ),
              ),
            ),
          );
        }

        final baseLeft = left.toDouble();
        final displayLeft = _swiping
            ? (baseLeft + _swipeDeltaX)
                  .clamp(-playerWidth + 48.0, screenSize.width - 48.0)
                  .toDouble()
            : baseLeft;
        return Positioned(
          left: displayLeft,
          top: top,
          width: playerWidth,
          child: hasTrack
              ? _kikoTheme(
                  Material(
                    type: MaterialType.transparency,
                    child: MiniPlayer(
                      onDockDragStart: _handleDockDragStart,
                      onDockDragUpdate: _handleDockDragUpdate,
                      onDockDragEnd: _handleDockDragEnd,
                      onDockDragCancel: _handleDockDragCancel,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        );
      },
    );
  }
}

/// 小播放器贴在屏幕左右边缘时显示的窄条箭头，点击恢复成正常小播放器。
class _MiniPlayerDockHandle extends StatelessWidget {
  const _MiniPlayerDockHandle({required this.side, required this.onTap});

  final _MiniPlayerDockSide side;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isLeft = side == _MiniPlayerDockSide.left;
    final radius = BorderRadius.horizontal(
      left: isLeft ? Radius.zero : const Radius.circular(20),
      right: isLeft ? const Radius.circular(20) : Radius.zero,
    );
    return Semantics(
      button: true,
      label: '展开音频小播放器',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: KikoGlassSurface(
          borderRadius: radius,
          blur: 20,
          tintAlpha: 0.18,
          borderAlpha: 0.36,
          elevation: 12,
          child: SizedBox(
            width: 32,
            height: _KikoGlobalMiniPlayerOverlayState._dockHandleHeight,
            child: Icon(
              isLeft ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开 KikoFlu 原版设置页（统一软件「我的 → 音声设置」）。
Future<void> openKikoAudioSettings(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _kikoTheme(const KikoGlassBackdrop(child: SettingsScreen())),
    ),
  );
}

/// 打开音频搜索页（保留给需要直接跳转搜索的入口）。
Future<void> openKikoAudioSearch(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _kikoTheme(const KikoGlassBackdrop(child: SearchScreen())),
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

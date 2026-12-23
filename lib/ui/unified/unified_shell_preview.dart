import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as ui_image;

import '../../hanime/hanime_module.dart';
import '../../kiko/kiko_audio_pages.dart';
import '../../kiko/src/providers/asmr_online_collection_provider.dart';
import '../../kiko/src/providers/content_favorites_provider.dart';
import '../../kiko/src/providers/dlsite_game_favorites_provider.dart';
import '../../kiko/src/providers/dlsite_game_reviews_provider.dart';
import '../../kiko/src/providers/dlsite_provider.dart';
import '../../kiko/src/providers/dlsite_liked_provider.dart';
import '../../kiko/src/providers/dlsite_saved_provider.dart';
import '../../kiko/src/providers/local_marks_provider.dart';
import '../../kiko/src/utils/app_navigator.dart';
import '../../manga/manga_module.dart';
import '../../manga/manga_settings_screen.dart';
import '../../safe_mode.dart';
import '../../dock_preferences.dart';
import '../gal_novel/epub_audio_settings.dart';
import '../gal_novel/gal_novel_module.dart';
import '../gal_novel/novel_store.dart';
import '../jav/jav_settings_screen.dart';
import '../jav/jav_store.dart';
import '../settings/favorites_transfer_service.dart';
import '../video/video_module.dart';
import '../western/western_settings_screen.dart';
import '../western/western_store.dart';
import '../shell/dock_glass.dart';
import 'app_identity.dart';
import 'custom_background.dart';
import 'unified_chrome.dart';
import 'capsule_refresh.dart';

/// 统一客户端的第一阶段外观原型。
///
/// 这一层只负责统一外壳：全屏氛围背景、顶部玻璃栏、底部液态玻璃胶囊导航，
/// 以及六个一级板块的预览占位页。后续接入真实模块时，只需要替换各模块的 body。
class UnifiedShellPreview extends StatefulWidget {
  const UnifiedShellPreview({super.key});

  @override
  State<UnifiedShellPreview> createState() => _UnifiedShellPreviewState();
}

class _ModuleSpec {
  const _ModuleSpec({
    required this.label,
    required this.en,
    required this.index,
    required this.icon,
    required this.selectedIcon,
    required this.accent,
    required this.accentSoft,
    required this.headline,
    required this.subline,
  });

  final String label;
  final String en;
  final String index;
  final IconData icon;
  final IconData selectedIcon;
  final Color accent;
  final Color accentSoft;
  final String headline;
  final String subline;
}

const _modules = <_ModuleSpec>[
  _ModuleSpec(
    label: '音频',
    en: 'AUDIO',
    index: '01',
    icon: Icons.headphones_outlined,
    selectedIcon: Icons.headphones_rounded,
    accent: Color(0xFF6DF2D2),
    accentSoft: Color(0xFF1D7A75),
    headline: '声音，正在发生',
    subline: 'ASMR.one、Japanese ASMR 在线播放；DLsite 音声与游戏仅收录，先收藏再等上线。',
  ),
  _ModuleSpec(
    label: '漫画',
    en: 'MANGA',
    index: '02',
    icon: Icons.auto_stories_outlined,
    selectedIcon: Icons.auto_stories_rounded,
    accent: Color(0xFFD1A2FF),
    accentSoft: Color(0xFF573B8F),
    headline: '翻页之间，世界展开',
    subline: 'JHenTai 漫画源，主页、搜索、收藏、关注、历史与随机抽统一接入。',
  ),
  _ModuleSpec(
    label: '视频',
    en: 'VIDEO',
    index: '03',
    icon: Icons.movie_outlined,
    selectedIcon: Icons.movie_rounded,
    accent: Color(0xFFFF8A7A),
    accentSoft: Color(0xFF8A3A3A),
    headline: '所有画面，一个入口',
    subline: '片源（里番与 3D）、Dick Drainer、JAVDB、JAVLib 统一整合，保留片源管理、收藏、搜索与内置播放。',
  ),
  _ModuleSpec(
    label: 'gal和小说',
    en: 'GALGAME',
    index: '04',
    icon: Icons.sports_esports_outlined,
    selectedIcon: Icons.sports_esports_rounded,
    accent: Color(0xFFFFC46B),
    accentSoft: Color(0xFF8A5A1F),
    headline: '剧情与选择的乐园',
    subline: 'DLsite 游戏资讯与 EPUB 小说：喜欢/标记、自动翻译与阅读批注，书评和摘录汇总到「我的喜欢」。',
  ),
  _ModuleSpec(
    label: '我的',
    en: 'LIBRARY',
    index: '05',
    icon: Icons.person_outline_rounded,
    selectedIcon: Icons.person_rounded,
    accent: Color(0xFFD8DEEA),
    accentSoft: Color(0xFF586274),
    headline: '你的私人媒体库',
    subline: '账号收藏、本地收藏、待上线清单与播放列表，在一个入口里汇总。',
  ),
];

class _UnifiedShellPreviewState extends State<UnifiedShellPreview>
    with WidgetsBindingObserver {
  late int _index;
  late final Set<int> _visitedModules = {_index};
  static const _lastModuleIndex = 4;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _index =
        (int.tryParse(Platform.environment['UNIFIED_INITIAL_TAB'] ?? '') ?? 0)
            .clamp(0, _lastModuleIndex);
    unifiedSelectedModuleIndex.value = _index;
    unifiedSelectedModuleIndex.addListener(_onSelectedModuleChanged);
    // 启动后在后台预热两个 DLsite 列表（音声 / 游戏），并提前触发日本线路
    // 检查与首屏缓存写入；用户点进对应页面时直接显示内容，不再等整页转圈。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        final container = ProviderScope.containerOf(context, listen: false);
        unawaited(container.read(dlsiteBrowseProvider.notifier).refresh());
        unawaited(container.read(dlsiteGameBrowseProvider.notifier).refresh());
      } catch (_) {
        // ProviderScope 尚未挂载时忽略，页面自身仍会按需加载。
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unifiedSelectedModuleIndex.removeListener(_onSelectedModuleChanged);
    super.dispose();
  }

  void _trimImageCache() {
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // iOS 进入后台后的内存上限更紧，及时释放已离屏的封面/插画解码缓存，
    // 避免保留全部板块状态时因内存压力被系统直接回收。
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _trimImageCache();
    }
  }

  @override
  void didHaveMemoryPressure() => _trimImageCache();

  void _onSelectedModuleChanged() {
    final next = unifiedSelectedModuleIndex.value.clamp(0, _lastModuleIndex);
    if (!mounted || next == _index) return;
    setState(() {
      _index = next;
      _visitedModules.add(next);
    });
  }

  void _select(int index) {
    index = index.clamp(0, _lastModuleIndex);
    if (index == _index) return;
    _visitedModules.add(index);
    unifiedSelectedModuleIndex.value = index;
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _unifiedPreviewTheme(Theme.of(context)),
      child: Scaffold(
        extendBody: true,
        backgroundColor: const Color(0xFF070B14),
        body: Stack(
          children: [
            Positioned.fill(
              child: Consumer(
                builder: (context, ref, _) {
                  final customBg = ref.watch(customBackgroundProvider);
                  return _BackgroundLayer(customBackgroundBytes: customBg);
                },
              ),
            ),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: _PersistentModuleStack(
                  index: _index,
                  visited: _visitedModules,
                  modules: _modules,
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: ValueListenableBuilder<bool>(
          valueListenable: unifiedVideoFullscreenActive,
          builder: (context, fullscreen, _) {
            // 全屏视频（即使是在片源模块的嵌套 Navigator 内打开）只保留视频画面，
            // 一级板块的底部大胶囊也一并让出空间。
            if (fullscreen) return const SizedBox.shrink();
            return _UnifiedBottomBar(
              selectedIndex: _index,
              onSelected: _select,
              onItemDoubleTap: UnifiedCapsuleRefreshBus.trigger,
            );
          },
        ),
      ),
    );
  }
}

/// 保留各一级板块的 State：切到音声/其他板块后，漫画等模块仍留在后台，
/// 列表数据、内部子板块和滚动位置都不会销毁，切回来即可继续浏览。
class _PersistentModuleStack extends StatelessWidget {
  const _PersistentModuleStack({
    required this.index,
    required this.visited,
    required this.modules,
  });

  final int index;
  final Set<int> visited;
  final List<_ModuleSpec> modules;

  @override
  Widget build(BuildContext context) {
    final order = visited.toList()..sort();
    final active = order.indexOf(index);
    return IndexedStack(
      index: active < 0 ? 0 : active,
      sizing: StackFit.expand,
      children: [
        for (final i in order)
          KeyedSubtree(
            key: ValueKey('unified-module-$i'),
            child: TickerMode(
              enabled: i == index,
              child: _ModuleBody(
                index: i,
                spec: modules[i],
                active: i == index,
              ),
            ),
          ),
      ],
    );
  }
}

ThemeData _unifiedPreviewTheme(ThemeData base) {
  final text = base.textTheme.apply(
    fontFamilyFallback: const [
      'Microsoft YaHei',
      'PingFang SC',
      'Noto Sans CJK SC',
      'sans-serif',
    ],
    bodyColor: const Color(0xFFF4F7FB),
    displayColor: const Color(0xFFF4F7FB),
  );
  return base.copyWith(
    scaffoldBackgroundColor: const Color(0xFF070B14),
    colorScheme: base.colorScheme.copyWith(
      surface: const Color(0xFF070B14),
      onSurface: const Color(0xFFF4F7FB),
      onSurfaceVariant: const Color(0xFF9AA8BA),
      primary: const Color(0xFFB9C6FF),
      surfaceContainer: const Color(0xFF111827),
      surfaceContainerLowest: const Color(0xFF0B111C),
    ),
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
  );
}

// ---------------------------------------------------------------------------
// 底部导航：音频 / 漫画 / 视频 / Gal / 我的 / 清晰·模糊 合并为同一个胶囊
// ---------------------------------------------------------------------------

class _UnifiedBottomBar extends StatelessWidget {
  const _UnifiedBottomBar({
    required this.selectedIndex,
    required this.onSelected,
    this.onItemDoubleTap,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback? onItemDoubleTap;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(8, 0, 8, bottom + 10),
      child: Center(
        heightFactor: 1,
        child: _UnifiedDockCapsule(
          selectedIndex: selectedIndex,
          onSelected: onSelected,
          onItemDoubleTap: onItemDoubleTap,
        ),
      ),
    );
  }
}

/// 6 个按键共用同一块液态玻璃胶囊，固定在屏幕底部（二级页面由
/// [UnifiedFloatingCapsuleOverlay] 复用同一组件）。
class _UnifiedDockCapsule extends StatelessWidget {
  const _UnifiedDockCapsule({
    required this.selectedIndex,
    required this.onSelected,
    this.onItemDoubleTap,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback? onItemDoubleTap;

  static const _height = 64.0;
  static const _inset = 4.0;
  static const _count = 6;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final itemWidth = screenWidth >= 720 ? 68.0 : 58.0;
    final totalWidth = _count * itemWidth + _inset * 2;
    final safe = SafeModeScope.enabledOf(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: totalWidth,
        height: _height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final pitch = (constraints.maxWidth - _inset * 2) / _count;
            final hasSelection = selectedIndex >= 0 && selectedIndex < 5;
            final selection = hasSelection
                ? Rect.fromLTWH(
                    _inset + selectedIndex * pitch + 2,
                    _inset,
                    pitch - 4,
                    _height - _inset * 2,
                  )
                : const Rect.fromLTWH(-100, -100, 1, 1);
            return DockGlass(
              selection: selection,
              focusOffset: Offset.zero,
              lens: selection,
              lift: 0,
              touch: Offset.zero,
              leftEdge: _inset,
              material: DockMaterial.liquidGlass,
              opacity: 0.18,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: _inset),
                child: Row(
                  children: [
                    for (var i = 0; i < 4; i++)
                      Expanded(
                        child: _UnifiedDockItem(
                          key: ValueKey('unified-nav-${_modules[i].en}'),
                          icon: _modules[i].icon,
                          selectedIcon: _modules[i].selectedIcon,
                          label: i == 3 ? 'Gal' : _modules[i].label,
                          selected: selectedIndex == i,
                          accent: _modules[i].accent,
                          onTap: () => onSelected(i),
                          onDoubleTap: onItemDoubleTap,
                        ),
                      ),
                    Expanded(
                      child: _UnifiedDockItem(
                        key: const ValueKey('unified-nav-MY'),
                        icon: Icons.person_outline_rounded,
                        selectedIcon: Icons.person_rounded,
                        label: '我的',
                        selected: selectedIndex == 4,
                        accent: _modules.last.accent,
                        showDot: true,
                        tooltip: '我的 · 账号与本地收藏',
                        onTap: () => onSelected(4),
                        onDoubleTap: onItemDoubleTap,
                      ),
                    ),
                    Expanded(
                      child: _UnifiedSafeModeDockItem(
                        safe: safe,
                        onTap: SafeModeScope.toggle,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _UnifiedDockItem extends StatefulWidget {
  const _UnifiedDockItem({
    super.key,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.onDoubleTap,
    this.tooltip,
    this.showDot = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final String? tooltip;
  final bool showDot;

  @override
  State<_UnifiedDockItem> createState() => _UnifiedDockItemState();
}

class _UnifiedDockItemState extends State<_UnifiedDockItem> {
  bool _hover = false;
  bool _focus = false;
  DateTime? _lastTapAt;

  void _handleTap() {
    widget.onTap();
    final onDoubleTap = widget.onDoubleTap;
    if (onDoubleTap == null) return;
    final now = DateTime.now();
    final last = _lastTapAt;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 360)) {
      _lastTapAt = null;
      // 连续点击两下底部大胶囊：回到当前页面顶部并刷新。
      onDoubleTap();
    } else {
      _lastTapAt = now;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = widget.selected
        ? widget.accent
        : Colors.white.withValues(alpha: 0.68);
    final content = Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (value) => setState(() => _hover = value),
        onShowFocusHighlight: (value) => setState(() => _focus = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _handleTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _handleTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: _hover && !widget.selected
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.transparent,
              border: _focus
                  ? Border.all(color: colors.primary, width: 2)
                  : null,
            ),
            child: _DockItemVisual(
              icon: widget.selected ? widget.selectedIcon : widget.icon,
              label: widget.label,
              color: color,
              selected: widget.selected,
              showDot: widget.showDot,
            ),
          ),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    return tooltip == null
        ? content
        : Tooltip(message: tooltip, child: content);
  }
}

class _UnifiedSafeModeDockItem extends StatelessWidget {
  const _UnifiedSafeModeDockItem({required this.safe, required this.onTap});

  final bool safe;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = safe ? const Color(0xFFFF5C5C) : const Color(0xFF6DF2B8);
    final label = safe ? '模糊' : '清晰';
    return Tooltip(
      message: safe ? '当前：模糊（点击切换为清晰）' : '当前：清晰（点击切换为模糊）',
      child: Semantics(
        button: true,
        toggled: safe,
        label: safe ? '模糊模式' : '清晰模式',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: _DockItemVisual(
              icon: safe
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_rounded,
              label: label,
              color: color,
              selected: true,
              showDot: false,
            ),
          ),
        ),
      ),
    );
  }
}

class _DockItemVisual extends StatelessWidget {
  const _DockItemVisual({
    required this.icon,
    required this.label,
    required this.color,
    required this.selected,
    required this.showDot,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool selected;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final iconWidget = Icon(icon, size: 21, color: color);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 2,
      children: [
        if (showDot)
          Stack(
            clipBehavior: Clip.none,
            children: [
              iconWidget,
              Positioned(
                right: -5,
                top: -1,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF6DF2B8),
                    border: Border.all(
                      color: const Color(0xFF111827),
                      width: 1.2,
                    ),
                  ),
                ),
              ),
            ],
          )
        else
          iconWidget,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
              child: Text(label, maxLines: 1),
            ),
          ),
        ),
      ],
    );
  }
}

/// 根 Navigator 进入二级/子页面时显示在所有路由之上的底部胶囊导航。
/// 音频播放详情页为沉浸式全屏页，此时隐藏，返回后由路由观察器恢复。
/// 点击任意一级板块会先回到统一外壳根路由，再切换到对应板块。
class UnifiedFloatingCapsuleOverlay extends StatelessWidget {
  const UnifiedFloatingCapsuleOverlay({super.key});

  @override
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: unifiedVideoFullscreenActive,
      builder: (context, fullscreen, _) => ValueListenableBuilder<bool>(
        valueListenable: unifiedCapsuleRouteObserver.showFloatingCapsule,
        builder: (context, show, _) {
          final visible = show && !fullscreen;
          return Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: visible
                ? ValueListenableBuilder<int>(
                    valueListenable: unifiedSelectedModuleIndex,
                    builder: (context, selected, _) {
                      return Theme(
                        data: _unifiedPreviewTheme(Theme.of(context)),
                        child: Material(
                          type: MaterialType.transparency,
                          child: _UnifiedBottomBar(
                            selectedIndex: selected.clamp(
                              0,
                              _modules.length - 1,
                            ),
                            onSelected: _handleSelected,
                          ),
                        ),
                      );
                    },
                  )
                : const SizedBox.shrink(),
          );
        },
      ),
    );
  }

  void _handleSelected(int index) {
    final next = index.clamp(0, _modules.length - 1);
    final nav = rootNavigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
    unifiedSelectedModuleIndex.value = next;
  }
}

// ---------------------------------------------------------------------------
// 顶部玻璃栏
// ---------------------------------------------------------------------------

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.spec, this.onSearch});

  final _ModuleSpec spec;
  final VoidCallback? onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 900;
    final identity = ref.watch(customAppIdentityProvider);
    return SizedBox(
      height: 74,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.30),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: spec.accent.withValues(alpha: 0.36),
                    blurRadius: 22,
                    spreadRadius: 1,
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.30),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12.5),
                child: Image.asset(
                  'assets/icon/hentai_god.png',
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? 126 : 220),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    identity.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 19,
                      height: 1.08,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.4,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    identity.hasCustomName
                        ? 'CUSTOM BRAND  ·  MEDIA LIBRARY'
                        : 'HENTAI GOD  ·  MEDIA LIBRARY',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 8.8,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.35,
                      color: Color(0x80FFFFFF),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: compact ? 12 : 24),
            if (!compact) ...[
              _HeaderCrumb(spec: spec),
              const Spacer(),
              _HeaderSearch(onTap: onSearch),
              const SizedBox(width: 12),
              _StatusPill(),
              const SizedBox(width: 12),
              const _Avatar(),
            ] else ...[
              const Spacer(),
              _StatusPill(),
              const SizedBox(width: 10),
              const _Avatar(),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeaderCrumb extends StatelessWidget {
  const _HeaderCrumb({required this.spec});

  final _ModuleSpec spec;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: spec.accent,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: spec.accent.withValues(alpha: 0.8),
                blurRadius: 10,
              ),
            ],
          ),
        ),
        const SizedBox(width: 9),
        Text(
          '${spec.label}空间',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white.withValues(alpha: 0.74),
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          Icons.chevron_right_rounded,
          size: 16,
          color: Colors.white.withValues(alpha: 0.30),
        ),
        const SizedBox(width: 8),
        Text(
          spec.en,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
            color: spec.accent.withValues(alpha: 0.90),
          ),
        ),
      ],
    );
  }
}

class _HeaderSearch extends StatelessWidget {
  const _HeaderSearch({this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 242,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.075),
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          child: Row(
            children: [
              Icon(
                Icons.search_rounded,
                size: 17,
                color: Colors.white.withValues(alpha: 0.56),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '搜索作品 / RJ / 社团 / CV',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.42),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: Text(
                  'Ctrl K',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.42),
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

class _StatusPill extends StatelessWidget {
  const _StatusPill();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF6DF2B8),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            '6 个板块在线',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.70),
            ),
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2B3550), Color(0xFF151B2C)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      alignment: Alignment.center,
      child: const Text(
        'L',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 页面骨架
// ---------------------------------------------------------------------------

class _ModuleBody extends StatelessWidget {
  const _ModuleBody({
    required this.index,
    required this.spec,
    required this.active,
  });

  final int index;
  final _ModuleSpec spec;
  final bool active;

  @override
  Widget build(BuildContext context) {
    // 音频、漫画、视频、gal和小说直接使用真实页面；「我的」是二级设置入口。
    final Widget content = switch (index) {
      0 => const KikoAudioModule(),
      1 => const MangaModule(),
      2 => const VideoModule(),
      3 => const GalNovelModule(),
      4 => const _GlobalMineHub(),
      _ => LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          final h = width >= 1180
              ? (width - 1160) / 2 + 36
              : width >= 760
              ? 36.0
              : 22.0;
          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            padding: EdgeInsets.fromLTRB(h, 98, h, 140),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1160),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PageIntro(spec: spec),
                    const SizedBox(height: 26),
                    switch (index) {
                      1 => const _MangaPage(),
                      2 => const _NijigenPage(),
                      3 => const _GalGamePage(),
                      4 => const _JavPage(),
                      5 => const _WesternPage(),
                      _ => const SizedBox.shrink(),
                    },
                  ],
                ),
              ),
            ),
          );
        },
      ),
    };
    return UnifiedCapsuleRefreshActive(active: active, child: content);
  }
}

class _PageIntro extends StatelessWidget {
  const _PageIntro({required this.spec});

  final _ModuleSpec spec;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 760;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: spec.accent.withValues(alpha: 0.13),
                      border: Border.all(
                        color: spec.accent.withValues(alpha: 0.30),
                      ),
                    ),
                    child: Text(
                      '${spec.en}  /  ${spec.index}',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.6,
                        color: spec.accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (!narrow)
                    Text(
                      'UNIFIED SHELL PREVIEW',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.8,
                        color: Colors.white.withValues(alpha: 0.28),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                spec.headline,
                style: TextStyle(
                  fontSize: narrow ? 30 : 40,
                  height: 1.12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 690),
                child: Text(
                  spec.subline,
                  style: TextStyle(
                    fontSize: narrow ? 13 : 14.5,
                    height: 1.6,
                    color: Colors.white.withValues(alpha: 0.56),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!narrow) ...[
          const SizedBox(width: 28),
          _ModuleMonogram(spec: spec),
        ],
      ],
    );
  }
}

class _ModuleMonogram extends StatelessWidget {
  const _ModuleMonogram({required this.spec});

  final _ModuleSpec spec;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 128,
      height: 70,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Icon(spec.selectedIcon, size: 28, color: spec.accent),
          const SizedBox(width: 12),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '0${spec.index}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                  color: spec.accent.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                spec.label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 01 音频
// ---------------------------------------------------------------------------

class _AudioPage extends StatelessWidget {
  const _AudioPage();

  static const _accent = Color(0xFF6DF2D2);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 980;
    final hero = const _AudioHero();
    final queue = const _AudioQueue();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(flex: 17, child: _AudioHero()),
              const SizedBox(width: 18),
              const Expanded(flex: 9, child: _AudioQueue()),
            ],
          )
        else ...[
          hero,
          const SizedBox(height: 18),
          queue,
        ],
        const SizedBox(height: 20),
        const _SourceStrip(),
        const SizedBox(height: 22),
        const _SectionLabel(title: '最近在听', trailing: '查看全部', accent: _accent),
        const SizedBox(height: 14),
        const _AudioRecentRow(),
        const SizedBox(height: 26),
        const _SectionLabel(
          title: '已发售 · 仅收录',
          trailing: 'DLsite 元数据',
          accent: _accent,
        ),
        const SizedBox(height: 14),
        const _MetaGrid(
          cards: [
            _MetaCardData(
              code: 'RJ01803277',
              title: '戦うヒロイン人生 全年齢版',
              subtitle: '社团 ラム酒で乾杯  ·  已发售',
              source: 'DLsite · 游戏',
              storage: '本地',
              glyph: '遊',
              accent: _accent,
              palette: [
                Color(0xFF123E4A),
                Color(0xFF3BC1B4),
                Color(0xFF172848),
              ],
            ),
            _MetaCardData(
              code: 'RJ01804480',
              title: '雨夜书房：耳语与翻页声',
              subtitle: 'CV 柚木つばめ  ·  已发售',
              source: 'DLsite · 音声',
              storage: '本地',
              glyph: '声',
              accent: _accent,
              palette: [
                Color(0xFF253E68),
                Color(0xFF7FD6FF),
                Color(0xFF191B38),
              ],
              collected: true,
            ),
            _MetaCardData(
              code: 'RJ01797527',
              title: '凌晨两点的电台',
              subtitle: '社团 月灯  ·  已发售',
              source: 'DLsite · 音声',
              storage: '本地',
              glyph: '夜',
              accent: _accent,
              palette: [
                Color(0xFF3D255E),
                Color(0xFFC59CFF),
                Color(0xFF1C162E),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _AudioHero extends StatelessWidget {
  const _AudioHero();

  @override
  Widget build(BuildContext context) {
    return _GlassPanel(
      padding: const EdgeInsets.all(22),
      child: Row(
        children: [
          const _CoverArt(
            width: 168,
            height: 168,
            palette: [Color(0xFF0F5B61), Color(0xFF59CFC0), Color(0xFF172848)],
            glyph: '雨',
            label: 'ASMR',
          ),
          const SizedBox(width: 24),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _MiniTag(
                      text: '继续聆听',
                      color: _AudioPage._accent,
                      filled: true,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '28:14 / 42:06',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.46),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  '雨夜书房：耳语与翻页声',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 23,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'CV 柚木つばめ  ·  社团 白昼梦  ·  RJ01804480',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.54),
                  ),
                ),
                const SizedBox(height: 18),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: 0.67,
                    minHeight: 4,
                    backgroundColor: Colors.white.withValues(alpha: 0.10),
                    valueColor: const AlwaysStoppedAnimation(Color(0xFF6DF2D2)),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    _RoundControl(
                      icon: Icons.replay_10_rounded,
                      tooltip: '后退 10 秒',
                    ),
                    const SizedBox(width: 10),
                    _PlayButton(color: _AudioPage._accent),
                    const SizedBox(width: 10),
                    _RoundControl(
                      icon: Icons.forward_10_rounded,
                      tooltip: '前进 10 秒',
                    ),
                    const Spacer(),
                    _RoundControl(
                      icon: Icons.favorite_rounded,
                      color: const Color(0xFFFF7D9A),
                      tooltip: '收藏',
                    ),
                    const SizedBox(width: 8),
                    _RoundControl(
                      icon: Icons.more_horiz_rounded,
                      tooltip: '更多',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AudioQueue extends StatelessWidget {
  const _AudioQueue();

  @override
  Widget build(BuildContext context) {
    const items = [
      ('图书馆的午后', 'CV 小宵こなん', '18:40', Color(0xFF7A5CFF)),
      ('凌晨两点的电台', '社团 月灯', '31:05', Color(0xFF2AB8A6)),
      ('海边民宿的雨声', 'CV 一之瀬りと', '25:16', Color(0xFFFF8C61)),
    ];
    return _GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '今晚的队列',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
              const Spacer(),
              Text(
                '3 项',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.38),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(color: Colors.white.withValues(alpha: 0.07), height: 22),
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        items[i].$4.withValues(alpha: 0.95),
                        items[i].$4.withValues(alpha: 0.35),
                      ],
                    ),
                  ),
                  child: Icon(
                    i == 0
                        ? Icons.graphic_eq_rounded
                        : Icons.audiotrack_rounded,
                    size: 18,
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        items[i].$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(
                            alpha: i == 0 ? 0.95 : 0.76,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        items[i].$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.40),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  items[i].$3,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.42),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AudioRecentRow extends StatelessWidget {
  const _AudioRecentRow();

  @override
  Widget build(BuildContext context) {
    const data = [
      (
        '海边的白噪音',
        'Japanese ASMR',
        '已听 62%',
        [Color(0xFF15466D), Color(0xFF66D4E8)],
        Icons.waves_rounded,
      ),
      (
        '深夜杂谈 #128',
        'ASMR.one',
        '已听 24%',
        [Color(0xFF42256B), Color(0xFFCB9BFF)],
        Icons.podcasts_rounded,
      ),
      (
        '咖啡店靠窗座位',
        'DLsite 音声',
        '已听 88%',
        [Color(0xFF6D3B23), Color(0xFFFFBC7A)],
        Icons.local_cafe_rounded,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final columns = width >= 900
            ? 3
            : width >= 560
            ? 2
            : 1;
        final gap = 14.0;
        final cardWidth = (width - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final item in data)
              SizedBox(
                width: cardWidth,
                child: _GlassPanel(
                  padding: const EdgeInsets.all(14),
                  radius: 20,
                  child: Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: item.$4,
                          ),
                        ),
                        child: Icon(
                          item.$5,
                          size: 24,
                          color: Colors.white.withValues(alpha: 0.86),
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              item.$2,
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.white.withValues(alpha: 0.42),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              item.$3,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF6DF2D2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SourceStrip extends StatelessWidget {
  const _SourceStrip();

  @override
  Widget build(BuildContext context) {
    const sources = [
      ('ASMR.one', Color(0xFFFF6F7D)),
      ('Japanese ASMR', Color(0xFF59E08F)),
      ('DLsite 音声', Color(0xFF49A8FF)),
      ('DLsite 游戏', Color(0xFFFFC14D)),
      ('我的播放列表', Color(0xFFB69CFF)),
    ];
    return Wrap(
      spacing: 9,
      runSpacing: 9,
      children: [
        for (final source in sources)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.055),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: source.$2,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  source.$1,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 02 视频
// ---------------------------------------------------------------------------

class _NijigenPage extends StatelessWidget {
  const _NijigenPage();

  static const _accent = Color(0xFFFF8FB8);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 960;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 17, child: _NijigenHero()),
              SizedBox(width: 18),
              Expanded(flex: 9, child: _NijigenSideList()),
            ],
          )
        else ...[
          const _NijigenHero(),
          const SizedBox(height: 18),
          const _NijigenSideList(),
        ],
        const SizedBox(height: 22),
        const _SectionLabel(title: '最近收录', trailing: '全部企划', accent: _accent),
        const SizedBox(height: 14),
        const _NijigenPosterRow(),
      ],
    );
  }
}

class _NijigenHero extends StatelessWidget {
  const _NijigenHero();

  @override
  Widget build(BuildContext context) {
    return _GlassPanel(
      padding: EdgeInsets.zero,
      radius: 28,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 16 / 8.4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF3A204F),
                          Color(0xFF5B2A66),
                          Color(0xFF9A3F67),
                          Color(0xFFE7799D),
                        ],
                        stops: [0.0, 0.38, 0.74, 1.0],
                      ),
                    ),
                  ),
                  CustomPaint(painter: _PosterPainter(seed: 7)),
                  Positioned(
                    left: 24,
                    top: 22,
                    child: _MiniTag(
                      text: '在线  ·  动画  ·  EP.03',
                      color: _NijigenPage._accent,
                      filled: true,
                    ),
                  ),
                  Positioned(
                    right: 24,
                    top: 22,
                    child: _RoundControl(
                      icon: Icons.more_horiz_rounded,
                      tooltip: '更多',
                      size: 36,
                    ),
                  ),
                  Center(
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.16),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.42),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.26),
                            blurRadius: 30,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        size: 40,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 20,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '星轨物语',
                          style: TextStyle(
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            shadows: [
                              Shadow(color: Colors.black54, blurRadius: 16),
                            ],
                          ),
                        ),
                        const SizedBox(height: 7),
                        Row(
                          children: [
                            Text(
                              '第 3 话 · 月面广播站',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.white.withValues(alpha: 0.78),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '08:12 / 24:30',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.white.withValues(alpha: 0.70),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 9),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: 0.33,
                            minHeight: 4,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.22,
                            ),
                            valueColor: const AlwaysStoppedAnimation(
                              Color(0xFFFF8FB8),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: const [
                        _MiniTag(text: '在线动画', color: Color(0xFFFF8FB8)),
                        _MiniTag(text: '游戏企划', color: Color(0xFFD1A2FF)),
                        _MiniTag(text: '仅收录', color: Color(0xFF9FB0C8)),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.cast_rounded,
                    size: 19,
                    color: Colors.white.withValues(alpha: 0.58),
                  ),
                  const SizedBox(width: 16),
                  Icon(
                    Icons.closed_caption_rounded,
                    size: 19,
                    color: Colors.white.withValues(alpha: 0.58),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NijigenSideList extends StatelessWidget {
  const _NijigenSideList();

  @override
  Widget build(BuildContext context) {
    const shows = [
      ('星轨物语', '动画 · 更新至 03 话', '在线', Color(0xFFB44A73)),
      ('月面便利店', '游戏 · 已发售', '仅收录', Color(0xFF6B4BA3)),
      ('玻璃海岸线', '剧场版 · 预告', '周五', Color(0xFF2E7484)),
    ];
    return _GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '企划动态',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
              const Spacer(),
              Icon(
                Icons.tune_rounded,
                size: 17,
                color: Colors.white.withValues(alpha: 0.46),
              ),
            ],
          ),
          const SizedBox(height: 15),
          for (var i = 0; i < shows.length; i++) ...[
            if (i > 0)
              Divider(height: 24, color: Colors.white.withValues(alpha: 0.07)),
            Row(
              children: [
                Container(
                  width: 76,
                  height: 52,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        shows[i].$4.withValues(alpha: 0.98),
                        shows[i].$4.withValues(alpha: 0.34),
                      ],
                    ),
                  ),
                  child: Icon(
                    Icons.play_circle_outline_rounded,
                    size: 22,
                    color: Colors.white.withValues(alpha: 0.80),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shows[i].$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        shows[i].$2,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.44),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  shows[i].$3,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.36),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _NijigenPosterRow extends StatelessWidget {
  const _NijigenPosterRow();

  @override
  Widget build(BuildContext context) {
    const items = [
      (
        '星轨物语',
        '动画 · 在线',
        [Color(0xFF8A355F), Color(0xFFFFA8C7)],
        Icons.auto_awesome_rounded,
      ),
      (
        '机械心脏',
        '游戏 · 仅收录',
        [Color(0xFF4C2B73), Color(0xFFC28DFF)],
        Icons.sports_esports_rounded,
      ),
      (
        '春分之前',
        '剧场版 · 预告',
        [Color(0xFF245A68), Color(0xFF8CE6E0)],
        Icons.theaters_rounded,
      ),
      (
        '云端放映室',
        '同人企划 · 收录',
        [Color(0xFF7A4A20), Color(0xFFFFC078)],
        Icons.auto_awesome_motion_rounded,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final columns = width >= 880
            ? 4
            : width >= 560
            ? 2
            : 1;
        final gap = 14.0;
        final itemWidth = (width - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final item in items)
              SizedBox(
                width: itemWidth,
                child: _GlassPanel(
                  padding: const EdgeInsets.all(10),
                  radius: 19,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: item.$3,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            item.$4,
                            size: 30,
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                      ),
                      const SizedBox(height: 11),
                      Text(
                        item.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.$2,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: Colors.white.withValues(alpha: 0.42),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 03 漫画
// ---------------------------------------------------------------------------

class _MangaPage extends StatelessWidget {
  const _MangaPage();

  static const _accent = Color(0xFFD1A2FF);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _MangaSpotlight(),
        const SizedBox(height: 22),
        const _SectionLabel(title: '书库新收录', trailing: '浏览全部', accent: _accent),
        const SizedBox(height: 14),
        _MangaShelfGrid(columns: wide ? 4 : 2, dense: true),
      ],
    );
  }
}

class _MangaSpotlight extends StatelessWidget {
  const _MangaSpotlight();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760;
        return _GlassPanel(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              const _CoverArt(
                width: 142,
                height: 198,
                palette: [
                  Color(0xFF2E1A50),
                  Color(0xFF9A68E8),
                  Color(0xFFF0C8FF),
                ],
                glyph: '夜',
                label: 'JHenTai',
                tall: true,
              ),
              const SizedBox(width: 20),
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _MiniTag(
                      text: '本周精选',
                      color: _MangaPage._accent,
                      filled: true,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '夜航漫游指南',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      '幻想 / 冒险  ·  连载中  ·  已读 3 / 12 话',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.48),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '在会发光的海面上，一艘旧船载着失落的星图缓缓靠岸。',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.65,
                        color: Colors.white.withValues(alpha: 0.66),
                      ),
                    ),
                    const SizedBox(height: 17),
                    Row(
                      children: [
                        _SmallActionButton(
                          label: '继续阅读',
                          icon: Icons.auto_stories_rounded,
                          color: _MangaPage._accent,
                        ),
                        const SizedBox(width: 10),
                        _RoundControl(
                          icon: Icons.bookmark_border_rounded,
                          tooltip: '加入收藏',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (wide) ...[
                const SizedBox(width: 28),
                Container(
                  width: 1,
                  height: 128,
                  color: Colors.white.withValues(alpha: 0.09),
                ),
                const SizedBox(width: 26),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Text(
                            '本卷阅读进度',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.56),
                            ),
                          ),
                          const Spacer(),
                          const Text(
                            '25%',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: _MangaPage._accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: 0.25,
                          minHeight: 5,
                          backgroundColor: Colors.white.withValues(alpha: 0.10),
                          valueColor: const AlwaysStoppedAnimation(
                            _MangaPage._accent,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: const [
                          _MiniTag(text: '幻想', color: _MangaPage._accent),
                          _MiniTag(text: '冒险', color: _MangaPage._accent),
                          _MiniTag(text: '航海', color: _MangaPage._accent),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MangaShelfGrid extends StatelessWidget {
  const _MangaShelfGrid({required this.columns, this.dense = false});

  final int columns;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    const books = [
      (
        '星屑邮差',
        '短篇 · 全 1 卷',
        [Color(0xFF233F6E), Color(0xFF86BFFF)],
        Icons.mark_email_unread_rounded,
      ),
      (
        '风从旧站来',
        '日常 · 连载',
        [Color(0xFF4E3D2F), Color(0xFFE9BE8B)],
        Icons.train_rounded,
      ),
      (
        '月面便利店',
        '治愈 · 连载',
        [Color(0xFF2D2756), Color(0xFFB39BFF)],
        Icons.storefront_rounded,
      ),
      (
        '玻璃海岸线',
        '青春 · 短篇',
        [Color(0xFF1C5660), Color(0xFF8BE5DB)],
        Icons.sailing_rounded,
      ),
      (
        '云端放映室',
        '奇幻 · 连载',
        [Color(0xFF5A2949), Color(0xFFF199C4)],
        Icons.theaters_rounded,
      ),
      (
        '第七码头',
        '悬疑 · 连载',
        [Color(0xFF263A52), Color(0xFF7FACCF)],
        Icons.anchor_rounded,
      ),
      (
        '春分之前',
        '校园 · 完结',
        [Color(0xFF3C594B), Color(0xFFC5E7A8)],
        Icons.local_florist_rounded,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final gap = 12.0;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final book in books)
              SizedBox(
                width: width,
                child: _GlassPanel(
                  padding: const EdgeInsets.all(9),
                  radius: 17,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AspectRatio(
                        aspectRatio: dense ? 3 / 4.1 : 3 / 4.25,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(11),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: book.$3,
                            ),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                painter: _PosterPainter(seed: book.$1.hashCode),
                              ),
                              Center(
                                child: Icon(
                                  book.$4,
                                  size: dense ? 27 : 31,
                                  color: Colors.white.withValues(alpha: 0.86),
                                ),
                              ),
                              Positioned(
                                right: 8,
                                bottom: 7,
                                child: Text(
                                  book.$1.characters.first,
                                  style: TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white.withValues(alpha: 0.34),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 9),
                      Text(
                        book.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        book.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.white.withValues(alpha: 0.42),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
// ---------------------------------------------------------------------------
// 04 JAV
// ---------------------------------------------------------------------------

class _GalGamePage extends StatelessWidget {
  const _GalGamePage();

  static const _accent = Color(0xFFFFC46B);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GlassPanel(
          padding: const EdgeInsets.all(26),
          radius: 28,
          borderColor: _accent.withValues(alpha: 0.24),
          child: Row(
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF5B3B16),
                      Color(0xFFD9963C),
                      Color(0xFFFFD79A),
                    ],
                  ),
                ),
                child: const Icon(
                  Icons.sports_esports_rounded,
                  size: 36,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'gal游戏',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Galgame / 视觉小说的独立板块：作品目录、社团索引、预收藏与待上线清单。',
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: Colors.white.withValues(alpha: 0.58),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const _SectionLabel(
          title: '作品概览',
          trailing: '目录 / 预收藏',
          accent: _accent,
        ),
        const SizedBox(height: 14),
        const _MetaGrid(
          cards: [
            _MetaCardData(
              code: 'GAL-001',
              title: '白昼梦迴廊',
              subtitle: '月光社  ·  2026  ·  视觉小说',
              source: '目录收录',
              storage: '本地',
              glyph: '白',
              accent: _accent,
              palette: [
                Color(0xFF4A3218),
                Color(0xFFD89A45),
                Color(0xFF1E1710),
              ],
              collected: true,
            ),
            _MetaCardData(
              code: 'GAL-014',
              title: '星屑アトリエ',
              subtitle: 'Stellar Note  ·  已发行  ·  仅收录',
              source: '目录收录',
              storage: '本地',
              glyph: '星',
              accent: _accent,
              palette: [
                Color(0xFF3F2A57),
                Color(0xFFC394E6),
                Color(0xFF171126),
              ],
            ),
            _MetaCardData(
              code: 'GAL-027',
              title: '夏末セカイ',
              subtitle: 'Bluefin  ·  2026  ·  预收藏',
              source: '目录收录',
              storage: '本地',
              glyph: '夏',
              accent: _accent,
              palette: [
                Color(0xFF1F4655),
                Color(0xFF77C8D8),
                Color(0xFF11202B),
              ],
              collected: true,
            ),
          ],
        ),
      ],
    );
  }
}

class _JavPage extends StatelessWidget {
  const _JavPage();

  static const _accent = Color(0xFFFF6B6B);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _CollectionBanners(),
        const SizedBox(height: 20),
        const _SectionLabel(
          title: '仅收录 · 待上线',
          trailing: '按发行日新 → 旧',
          accent: _accent,
        ),
        const SizedBox(height: 12),
        const _MetaGrid(
          cards: [
            _MetaCardData(
              code: 'JAVDB-1024',
              title: '雨夜档案 01',
              subtitle: 'JavDB 清单  ·  已发行  ·  等待在线源',
              source: 'JavDB',
              storage: '账号',
              glyph: '夜',
              accent: _accent,
              palette: [
                Color(0xFF4A1E2A),
                Color(0xFFB6485D),
                Color(0xFF1F1626),
              ],
              collected: true,
            ),
            _MetaCardData(
              code: 'JAVLIB-0847',
              title: '夜行列车 02',
              subtitle: 'JavLib 收藏  ·  已发行  ·  仅本地可见',
              source: 'JavLib',
              storage: '本地',
              glyph: '行',
              accent: _accent,
              palette: [
                Color(0xFF352041),
                Color(0xFF8A578F),
                Color(0xFF181322),
              ],
            ),
            _MetaCardData(
              code: 'JAVDB-0931',
              title: '霓虹之后',
              subtitle: 'JavDB 待看  ·  已发行  ·  等待在线源',
              source: 'JavDB',
              storage: '账号',
              glyph: '霓',
              accent: _accent,
              palette: [
                Color(0xFF3E1D35),
                Color(0xFFD05A7B),
                Color(0xFF1C1425),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _CollectionBanners extends StatelessWidget {
  const _CollectionBanners();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final cards = const [
          _CollectionCard(
            icon: Icons.link_rounded,
            title: 'JavDB 账号收藏',
            subtitle: '登录后同步账号清单；缺少在线源的条目自动进入「待上线」。',
            value: '3 个清单  ·  84 部',
            status: '已连接',
            statusColor: Color(0xFF6DF2B8),
            color: Color(0xFFFFB067),
          ),
          _CollectionCard(
            icon: Icons.smartphone_rounded,
            title: 'JavLib 本地收藏',
            subtitle: '不绑定 JavDB 账号，只写入本地数据库，可离线浏览与预收藏。',
            value: '18 条独立收藏',
            status: '仅保存在本机',
            statusColor: Color(0xFFFFD37A),
            color: Color(0xFF8AB9FF),
          ),
        ];
        if (box.maxWidth >= 820) {
          return const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _CollectionCard(
                  icon: Icons.link_rounded,
                  title: 'JavDB 账号收藏',
                  subtitle: '登录后同步账号清单；缺少在线源的条目自动进入「待上线」。',
                  value: '3 个清单  ·  84 部',
                  status: '已连接',
                  statusColor: Color(0xFF6DF2B8),
                  color: Color(0xFFFFB067),
                ),
              ),
              SizedBox(width: 18),
              Expanded(
                child: _CollectionCard(
                  icon: Icons.smartphone_rounded,
                  title: 'JavLib 本地收藏',
                  subtitle: '不绑定 JavDB 账号，只写入本地数据库，可离线浏览与预收藏。',
                  value: '18 条独立收藏',
                  status: '仅保存在本机',
                  statusColor: Color(0xFFFFD37A),
                  color: Color(0xFF8AB9FF),
                ),
              ),
            ],
          );
        }
        return Column(
          children: [cards[0], const SizedBox(height: 14), cards[1]],
        );
      },
    );
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.status,
    required this.statusColor,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String value;
  final String status;
  final Color statusColor;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return _GlassPanel(
      padding: const EdgeInsets.all(18),
      radius: 22,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: color.withValues(alpha: 0.15),
              border: Border.all(color: color.withValues(alpha: 0.25)),
            ),
            child: Icon(icon, size: 22, color: color),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: statusColor.withValues(alpha: 0.12),
                        border: Border.all(
                          color: statusColor.withValues(alpha: 0.32),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: statusColor,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            status,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: statusColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: color.withValues(alpha: 0.95),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.55,
                    color: Colors.white.withValues(alpha: 0.48),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 05 欧美
// ---------------------------------------------------------------------------

class _WesternPage extends StatelessWidget {
  const _WesternPage();

  static const _accent = Color(0xFF6CB8FF);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _WesternHero(),
        const SizedBox(height: 24),
        const _SectionLabel(
          title: '精选与收录',
          trailing: '在线 / 仅收录',
          accent: _accent,
        ),
        const SizedBox(height: 14),
        const _MetaGrid(
          cards: [
            _MetaCardData(
              code: 'WEST-001',
              title: 'Midnight Harbor',
              subtitle: 'Studio Aurora  ·  Season 01  ·  可在线播放',
              source: '在线源',
              storage: '账号',
              mode: '可在线',
              glyph: 'M',
              accent: _accent,
              palette: [
                Color(0xFF17345F),
                Color(0xFF5AA7EC),
                Color(0xFF111B35),
              ],
            ),
            _MetaCardData(
              code: 'WEST-014',
              title: 'Velvet Horizon',
              subtitle: 'Nightline Films  ·  2026  ·  已发行',
              source: '目录收录',
              storage: '本地',
              glyph: 'V',
              accent: _accent,
              palette: [
                Color(0xFF3A255B),
                Color(0xFFB38CF2),
                Color(0xFF171328),
              ],
              collected: true,
            ),
            _MetaCardData(
              code: 'WEST-027',
              title: 'Coastal Echo',
              subtitle: 'Bluewave Studio  ·  已发行  ·  仅收录',
              source: '目录收录',
              storage: '本地',
              glyph: 'C',
              accent: _accent,
              palette: [
                Color(0xFF1E4A58),
                Color(0xFF78D6D2),
                Color(0xFF12202A),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _WesternHero extends StatelessWidget {
  const _WesternHero();

  @override
  Widget build(BuildContext context) {
    return _GlassPanel(
      padding: EdgeInsets.zero,
      radius: 28,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: AspectRatio(
          aspectRatio: 16 / 5.2,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF12203D),
                      Color(0xFF1E426B),
                      Color(0xFF2A6A9B),
                      Color(0xFF7AB9EB),
                    ],
                    stops: [0.0, 0.4, 0.76, 1.0],
                  ),
                ),
              ),
              CustomPaint(painter: _PosterPainter(seed: 21)),
              Positioned(
                left: 24,
                top: 22,
                child: _MiniTag(
                  text: '在线  ·  欧美精选',
                  color: _WesternPage._accent,
                  filled: true,
                ),
              ),
              Positioned(
                left: 24,
                bottom: 22,
                right: 130,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Midnight Harbor',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 27,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        shadows: [
                          Shadow(color: Colors.black45, blurRadius: 18),
                        ],
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      'Season 01  ·  Studio Aurora  ·  英语原声 / 中文字幕',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.74),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                right: 28,
                bottom: 24,
                child: Row(
                  children: [
                    _SmallActionButton(
                      label: '播放第 1 集',
                      icon: Icons.play_arrow_rounded,
                      color: _WesternPage._accent,
                    ),
                    const SizedBox(width: 10),
                    _RoundControl(
                      icon: Icons.bookmark_border_rounded,
                      tooltip: '收藏',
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

// ---------------------------------------------------------------------------
// 仅收录 / 可在线 作品卡片（音频、二次元、JAV、欧美共用）
// ---------------------------------------------------------------------------

class _MetaCardData {
  const _MetaCardData({
    required this.code,
    required this.title,
    required this.subtitle,
    required this.source,
    required this.storage,
    required this.glyph,
    required this.accent,
    required this.palette,
    this.mode = '仅收录',
    this.collected = false,
  });

  final String code;
  final String title;
  final String subtitle;
  final String source;
  final String storage;
  final String glyph;
  final Color accent;
  final List<Color> palette;
  final String mode;
  final bool collected;
}

class _MetaGrid extends StatelessWidget {
  const _MetaGrid({required this.cards});

  final List<_MetaCardData> cards;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final columns = width >= 900
            ? 3
            : width >= 580
            ? 2
            : 1;
        const gap = 14.0;
        final itemWidth = (width - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final card in cards)
              SizedBox(
                width: itemWidth,
                child: _MetaCard(data: card),
              ),
          ],
        );
      },
    );
  }
}

class _MetaCard extends StatelessWidget {
  const _MetaCard({required this.data});

  final _MetaCardData data;

  @override
  Widget build(BuildContext context) {
    final online = data.mode == '可在线';
    return _GlassPanel(
      padding: const EdgeInsets.all(11),
      radius: 20,
      borderColor: data.collected ? data.accent.withValues(alpha: 0.72) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 8.4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: data.palette,
                        stops: const [0.0, 0.58, 1.0],
                      ),
                    ),
                  ),
                  CustomPaint(
                    painter: _PosterPainter(seed: data.code.hashCode),
                  ),
                  Center(
                    child: Text(
                      data.glyph,
                      style: TextStyle(
                        fontSize: 38,
                        fontWeight: FontWeight.w900,
                        color: Colors.white.withValues(alpha: 0.9),
                        shadows: const [
                          Shadow(color: Colors.black26, blurRadius: 16),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    top: 10,
                    child: _MetaModeChip(
                      text: online ? '可在线' : '仅收录 · 已发售',
                      color: online ? data.accent : const Color(0xFFB7C3D4),
                      filled: online,
                    ),
                  ),
                  if (data.collected)
                    Positioned(
                      right: 10,
                      top: 10,
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: data.accent.withValues(alpha: 0.94),
                        ),
                        child: const Icon(
                          Icons.bookmark_rounded,
                          size: 15,
                          color: Color(0xFF141018),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 10,
                    bottom: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        color: Colors.black.withValues(alpha: 0.34),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Text(
                        data.code,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: Colors.white.withValues(alpha: 0.82),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            data.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            data.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: Colors.white.withValues(alpha: 0.44),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Flexible(
                child: _InfoTag(
                  icon: data.storage == '本地'
                      ? Icons.smartphone_rounded
                      : data.storage == '在线'
                      ? Icons.public_rounded
                      : Icons.link_rounded,
                  text: '${data.source} · ${data.storage}',
                  color: data.storage == '本地'
                      ? const Color(0xFFFFD37A)
                      : data.accent,
                ),
              ),
              const SizedBox(width: 8),
              _SmallActionButton(
                label: online
                    ? '播放'
                    : data.collected
                    ? '已预收藏'
                    : '＋ 预收藏',
                icon: online
                    ? Icons.play_arrow_rounded
                    : data.collected
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_add_outlined,
                color: online || !data.collected
                    ? data.accent
                    : const Color(0xFFFFD37A),
                subtle: data.collected && !online,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaModeChip extends StatelessWidget {
  const _MetaModeChip({
    required this.text,
    required this.color,
    required this.filled,
  });

  final String text;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: filled
            ? color.withValues(alpha: 0.20)
            : const Color(0xFF0D1420).withValues(alpha: 0.62),
        border: Border.all(
          color: color.withValues(alpha: filled ? 0.52 : 0.34),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _InfoTag extends StatelessWidget {
  const _InfoTag({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: Colors.white.withValues(alpha: 0.045),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.66),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 06 我的
// ---------------------------------------------------------------------------

class _MinePage extends StatelessWidget {
  const _MinePage();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StatsRow(),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 900;
            if (!wide) {
              return const Column(
                children: [
                  _AccountCollectionsPanel(),
                  SizedBox(height: 18),
                  _LocalCollectionsPanel(),
                ],
              );
            }
            return const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _AccountCollectionsPanel()),
                SizedBox(width: 18),
                Expanded(child: _LocalCollectionsPanel()),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        const _PlaylistPanel(),
        const SizedBox(height: 22),
        const _SectionLabel(
          title: '我的设置',
          trailing: '仅保存在本机',
          accent: Color(0xFFD8DEEA),
        ),
        const SizedBox(height: 12),
        const _AppIdentitySettingCard(),
        const SizedBox(height: 12),
        const _BackgroundSettingCard(),
      ],
    );
  }
}

class _GlobalMineHub extends ConsumerStatefulWidget {
  const _GlobalMineHub();

  @override
  ConsumerState<_GlobalMineHub> createState() => _GlobalMineHubState();
}

class _GlobalMineHubState extends ConsumerState<_GlobalMineHub> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    setState(() {});
    await Future<void>.delayed(const Duration(milliseconds: 180));
  }

  @override
  Widget build(BuildContext context) {
    final identity = ref.watch(customAppIdentityProvider);
    return UnifiedCapsuleRefreshScope(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: SingleChildScrollView(
          controller: _scrollController,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(28, 34, 28, 148),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.26),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(
                                0xFF8B7CFF,
                              ).withValues(alpha: 0.28),
                              blurRadius: 18,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Image.asset(
                          'assets/icon/hentai_god.png',
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '我的',
                              style: TextStyle(
                                fontSize: 28,
                                height: 1.08,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${identity.displayName} · 二级入口：音声设置、漫画设置、视频设置与软件本身的设置都在这里。',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.white.withValues(alpha: 0.55),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  _MineSectionLabel(label: '音声模块', accent: Color(0xFF6DF2D2)),
                  const SizedBox(height: 10),
                  _MineEntryCard(
                    icon: Icons.headphones_rounded,
                    accent: const Color(0xFF6DF2D2),
                    title: '音声设置',
                    subtitle: '账户、下载目录、播放器、音质、代理、主题、隐私模式、我的标签页等 KikoFlu 原版设置',
                    onTap: () => openKikoAudioSettings(context),
                  ),
                  const SizedBox(height: 26),
                  const _MineSectionLabel(
                    label: '漫画模块',
                    accent: Color(0xFFD1A2FF),
                  ),
                  const SizedBox(height: 10),
                  _MineEntryCard(
                    icon: Icons.auto_stories_rounded,
                    accent: const Color(0xFFD1A2FF),
                    title: '漫画设置',
                    subtitle:
                        '独立数据库与完整原版设置：账户 / EH / 样式 / 阅读 / 网络代理与缓存 / 偏好与屏蔽 / 导入导出（兼容 JHenTai）',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const MangaSettingsScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  const _MineSectionLabel(
                    label: '视频模块',
                    accent: Color(0xFFFF8A7A),
                  ),
                  const SizedBox(height: 10),
                  _MineEntryCard(
                    icon: Icons.video_library_rounded,
                    accent: const Color(0xFFB79CFF),
                    title: '片源（里番与 3D）设置',
                    subtitle: '站源管理、界面模式、历史记录、下载管理、播放、弹幕、存储、备份与网络设置',
                    onTap: () => openHanimeSettings(context),
                  ),
                  const SizedBox(height: 10),
                  _MineEntryCard(
                    icon: Icons.storage_rounded,
                    accent: const Color(0xFFFFB454),
                    title: 'JAVDB / JAVLib 设置与我的',
                    subtitle:
                        'JavDB 登录与 Cookie 会话 / JavLib 验证 / 本地收藏与播放历史 / 诊断',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const JavMineScreen()),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _MineEntryCard(
                    icon: Icons.public_rounded,
                    accent: const Color(0xFF6CB8FF),
                    title: 'Dick Drainer 设置与我的',
                    subtitle: '默认清晰度、封面模糊 / 我的喜欢、标记与历史',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const WesternMineScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  const _MineSectionLabel(
                    label: 'gal和小说模块',
                    accent: Color(0xFFFFC46B),
                  ),
                  const SizedBox(height: 10),
                  const _EpubAudioSpeedSettingCard(),
                  const SizedBox(height: 26),
                  const _MineSectionLabel(
                    label: '软件设置',
                    accent: Color(0xFF8B7CFF),
                  ),
                  const SizedBox(height: 10),
                  const _AppIdentitySettingCard(),
                  const SizedBox(height: 14),
                  const _FavoritesTransferCard(),
                  const SizedBox(height: 14),
                  const _BackgroundSettingCard(),
                  const SizedBox(height: 14),
                  _GlassPanel(
                    padding: const EdgeInsets.all(18),
                    radius: 22,
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: Colors.white.withValues(alpha: 0.06),
                          ),
                          child: Icon(
                            Icons.tune_rounded,
                            color: Colors.white.withValues(alpha: 0.62),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '原软件设置',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '视频、二次元等模块的设置，接入对应模块后会陆续出现在这里。',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '待接入',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.40),
                          ),
                        ),
                      ],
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

class _MineSectionLabel extends StatelessWidget {
  const _MineSectionLabel({required this.label, required this.accent});

  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: BoxDecoration(
            color: accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 9),
        Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
          ),
        ),
      ],
    );
  }
}

class _MineEntryCard extends StatelessWidget {
  const _MineEntryCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: _GlassPanel(
          padding: const EdgeInsets.all(20),
          radius: 22,
          borderColor: accent.withValues(alpha: 0.28),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: accent.withValues(alpha: 0.14),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Icon(icon, color: accent, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: Colors.white.withValues(alpha: 0.52),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(
                Icons.chevron_right_rounded,
                color: Colors.white.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EpubAudioSpeedSettingCard extends StatefulWidget {
  const _EpubAudioSpeedSettingCard();

  @override
  State<_EpubAudioSpeedSettingCard> createState() =>
      _EpubAudioSpeedSettingCardState();
}

class _EpubAudioSpeedSettingCardState
    extends State<_EpubAudioSpeedSettingCard> {
  static const _accent = Color(0xFFFFC46B);

  @override
  void initState() {
    super.initState();
    unawaited(EpubAudioSettings.ensureLoaded());
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: EpubAudioSettings.speed,
      builder: (context, current, _) {
        return _GlassPanel(
          padding: const EdgeInsets.all(20),
          radius: 22,
          borderColor: _accent.withValues(alpha: 0.28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: _accent.withValues(alpha: 0.14),
                      border: Border.all(
                        color: _accent.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Icon(
                      Icons.speed_rounded,
                      color: _accent,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'EPUB 音频播放速度',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '全局控制小说阅读器内嵌音频的播放速度，正在播放时切换会立即生效；设置会保存到本机。',
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: Colors.white.withValues(alpha: 0.52),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: _accent.withValues(alpha: 0.18),
                      border: Border.all(
                        color: _accent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      EpubAudioSettings.label(current),
                      style: const TextStyle(
                        color: _accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final speed in EpubAudioSettings.speeds)
                    ChoiceChip(
                      label: Text(EpubAudioSettings.label(speed)),
                      selected: (speed - current).abs() < 0.001,
                      onSelected: (_) =>
                          unawaited(EpubAudioSettings.setSpeed(speed)),
                      showCheckmark: false,
                      labelStyle: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: (speed - current).abs() < 0.001
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.72),
                      ),
                      backgroundColor: Colors.white.withValues(alpha: 0.06),
                      selectedColor: _accent.withValues(alpha: 0.24),
                      side: BorderSide(
                        color: (speed - current).abs() < 0.001
                            ? _accent.withValues(alpha: 0.78)
                            : Colors.white.withValues(alpha: 0.14),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FavoritesTransferCard extends ConsumerStatefulWidget {
  const _FavoritesTransferCard();

  @override
  ConsumerState<_FavoritesTransferCard> createState() =>
      _FavoritesTransferCardState();
}

class _FavoritesTransferCardState
    extends ConsumerState<_FavoritesTransferCard> {
  bool _busy = false;
  String _status = '';

  Future<void> _exportFavorites() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '正在整理收藏、列表与设置并生成文件…';
    });
    try {
      final result = await FavoritesTransferService.exportAll();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '';
      });
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('导出完成'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(FavoritesTransferService.describeStats(result.stats)),
                const SizedBox(height: 12),
                Text(
                  result.shared
                      ? '已生成文件并打开系统分享面板，可保存到「文件」、iCloud 或发送到其他设备。'
                      : '文件已保存到：\n${result.file.path}',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '';
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('导出失败：$error')));
    }
  }

  void _refreshProviders() {
    ref.invalidate(localMarksProvider);
    ref.invalidate(asmrOnlineCollectionProvider);
    ref.invalidate(contentFavoritesProvider);
    ref.invalidate(dlsiteLikedWorksProvider);
    ref.invalidate(dlsiteSavedWorksProvider);
    ref.invalidate(dlsiteGameLikedWorksProvider);
    ref.invalidate(dlsiteGameSavedWorksProvider);
    ref.invalidate(dlsiteGameReviewsProvider);
    ref.invalidate(javFavoritesProvider);
    ref.invalidate(javMarksProvider);
    ref.invalidate(javLocalWantProvider);
    ref.invalidate(westernFavoritesProvider);
    ref.invalidate(westernMarksProvider);
    ref.invalidate(novelBooksProvider);
    ref.invalidate(novelAnnotationsProvider);
    ref.invalidate(novelReviewsProvider);
    ref.invalidate(customBackgroundProvider);
    ref.invalidate(customAppIdentityProvider);
  }

  Future<void> _importFavorites() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '正在读取并合并导入文件（收藏、列表、进度与设置）…';
    });
    try {
      final result = await FavoritesTransferService.pickAndImport();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '';
      });
      if (result.cancelled) return;
      _refreshProviders();
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('导入完成'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(FavoritesTransferService.describeStats(result.stats)),
                if (result.warnings.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    result.warnings.join('\n'),
                    style: const TextStyle(color: Color(0xFFFFB454)),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  '已按条目合并去重，本机原有收藏不会被删除；设置与按钮开关已写入，重启应用后全部生效。若个别板块未立即刷新，切回该板块即可。',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '';
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('导入失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return _GlassPanel(
      padding: const EdgeInsets.all(18),
      radius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: const Color(0xFF8B7CFF).withValues(alpha: 0.16),
                ),
                child: const Icon(
                  Icons.swap_horiz_rounded,
                  color: Color(0xFF8B7CFF),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '数据导入导出',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _MiniTag(text: '统一文件', color: const Color(0xFF6DF2B8)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '把软件整体设置/开关、音频（在线收藏、播放列表、本地屏蔽标签/声优/社团）、漫画（随机池、阅读进度、快速搜索、本地屏蔽规则、设置）、视频（我的喜爱、2D/3D 列表、历史）和 Gal（本地标签/社团/CV 喜爱、游戏收藏、小说）打包成一个 zip 文件，在电脑和手机之间互相迁移；导入按条目合并去重，不删除本机已有内容。',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: Colors.white.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF8B7CFF),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _status,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.64),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _SmallActionButton(
                label: _busy ? '处理中…' : '导出文件',
                icon: Icons.upload_file_rounded,
                color: const Color(0xFF8B7CFF),
                onTap: _busy ? null : _exportFavorites,
              ),
              _SmallActionButton(
                label: '导入文件',
                icon: Icons.file_download_outlined,
                color: const Color(0xFFD8DEEA),
                subtle: true,
                onTap: _busy ? null : _importFavorites,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AppIdentitySettingCard extends ConsumerStatefulWidget {
  const _AppIdentitySettingCard();

  @override
  ConsumerState<_AppIdentitySettingCard> createState() =>
      _AppIdentitySettingCardState();
}

class _AppIdentitySettingCardState
    extends ConsumerState<_AppIdentitySettingCard> {
  Future<void> _editName() async {
    final identity = ref.read(customAppIdentityProvider);
    final nextName = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => _AppNameDialog(
        initialName: identity.displayName,
        defaultName: defaultAppName,
      ),
    );
    if (nextName == null || !mounted) return;
    await ref.read(customAppIdentityProvider.notifier).setName(nextName);
  }

  Future<void> _reset() async {
    await ref.read(customAppIdentityProvider.notifier).reset();
  }

  @override
  Widget build(BuildContext context) {
    final identity = ref.watch(customAppIdentityProvider);
    final hasCustom = identity.hasCustomName;
    final preview = Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.24),
          width: 1.2,
        ),
        color: const Color(0xFF0D1626),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF6DF2B8).withValues(alpha: 0.14),
            blurRadius: 20,
            spreadRadius: 1,
          ),
        ],
      ),
      alignment: Alignment.center,
      child: const Icon(
        Icons.badge_outlined,
        size: 28,
        color: Color(0xFF6DF2B8),
      ),
    );
    final info = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        preview,
        const SizedBox(width: 15),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      identity.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _MiniTag(
                    text: hasCustom ? '已自定义' : '默认名称',
                    color: hasCustom
                        ? const Color(0xFF6DF2B8)
                        : const Color(0xFFB7C3D4),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '自定义软件名称，修改后立即应用到软件标识、窗口标题与切换器并保存在本机；手机桌面的应用名由安装包决定，无法在运行时直接修改。',
                softWrap: true,
                style: TextStyle(
                  fontSize: 11.2,
                  height: 1.5,
                  color: Colors.white.withValues(alpha: 0.46),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      children: [
        if (hasCustom)
          _SmallActionButton(
            label: '恢复默认',
            icon: Icons.restart_alt_rounded,
            color: const Color(0xFFD8DEEA),
            subtle: true,
            onTap: _reset,
          ),
        _SmallActionButton(
          label: '改名称',
          icon: Icons.edit_rounded,
          color: const Color(0xFFD8DEEA),
          onTap: _editName,
        ),
      ],
    );
    return _GlassPanel(
      padding: const EdgeInsets.all(18),
      radius: 22,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 620;
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _AppNameDialog extends StatefulWidget {
  const _AppNameDialog({required this.initialName, required this.defaultName});

  final String initialName;
  final String defaultName;

  @override
  State<_AppNameDialog> createState() => _AppNameDialogState();
}

class _AppNameDialogState extends State<_AppNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1A2338), Color(0xFF0C1220)],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 42,
                offset: const Offset(0, 20),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      color: const Color(0xFF6DF2B8).withValues(alpha: 0.14),
                    ),
                    child: const Icon(
                      Icons.badge_outlined,
                      size: 19,
                      color: Color(0xFF6DF2B8),
                    ),
                  ),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Text(
                      '自定义软件名称',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: Colors.white70,
                    tooltip: '取消',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _controller,
                autofocus: true,
                maxLength: 20,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
                decoration: InputDecoration(
                  hintText: widget.defaultName,
                  hintStyle: TextStyle(
                    color: Colors.white.withValues(alpha: 0.34),
                  ),
                  helperText: '最多 20 个字符；留空并保存可恢复默认名称',
                  helperStyle: const TextStyle(
                    fontSize: 10.5,
                    color: Color(0x80FFFFFF),
                  ),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.07),
                  counterStyle: const TextStyle(
                    fontSize: 10.5,
                    color: Color(0x80FFFFFF),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: BorderSide(
                      color: Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: const BorderSide(
                      color: Color(0xFF6DF2B8),
                      width: 1.4,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: const Text(
                          '取消',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: FilledButton(
                        onPressed: _submit,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF6DF2B8),
                          foregroundColor: const Color(0xFF0A1118),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: const Text(
                          '保存',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BackgroundSettingCard extends ConsumerStatefulWidget {
  const _BackgroundSettingCard();

  @override
  ConsumerState<_BackgroundSettingCard> createState() =>
      _BackgroundSettingCardState();
}

class _BackgroundSettingCardState
    extends ConsumerState<_BackgroundSettingCard> {
  bool _picking = false;

  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<void> _pickAndCropBackground() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.image,
        dialogTitle: '选择背景图片',
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty || !mounted) return;

      final screen = MediaQuery.sizeOf(context);
      final double aspectRatio = _isDesktop
          ? 16 / 9
          : (screen.width > 0 && screen.height > 0
                ? screen.width / screen.height
                : 9 / 16);
      final int outputWidth = _isDesktop ? 1920 : 1080;
      final int outputHeight = _isDesktop
          ? 1080
          : (1080 / aspectRatio).round().clamp(720, 3200);

      final cropped = await showDialog<Uint8List>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.62),
        builder: (_) => _BackgroundCropDialog(
          imageBytes: bytes,
          aspectRatio: aspectRatio,
          outputWidth: outputWidth,
          outputHeight: outputHeight,
        ),
      );
      if (cropped == null || !mounted) return;
      await ref.read(customBackgroundProvider.notifier).setBytes(cropped);
    } catch (_) {
      // 选择失败或取消时保持原背景。
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final customBg = ref.watch(customBackgroundProvider);
    final hasCustom = customBg != null;
    final ratioText = _isDesktop
        ? '16:9'
        : '${(MediaQuery.sizeOf(context).width / MediaQuery.sizeOf(context).height).toStringAsFixed(2)} : 1';
    final preview = Container(
      width: 82,
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.24),
          width: 1.2,
        ),
        color: const Color(0xFF0D1626),
      ),
      clipBehavior: Clip.antiAlias,
      child: hasCustom
          ? Image.memory(
              customBg,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.high,
            )
          : const Icon(
              Icons.wallpaper_rounded,
              color: Color(0xFF8FA3C4),
              size: 26,
            ),
    );
    final info = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        preview,
        const SizedBox(width: 15),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  const Text(
                    '自定义界面背景',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  _MiniTag(
                    text: _picking ? '处理中' : (hasCustom ? '已自定义' : '默认背景'),
                    color: hasCustom
                        ? const Color(0xFF6DF2B8)
                        : const Color(0xFFB7C3D4),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _isDesktop
                    ? '从本机相册选择图片，按 16:9 裁剪；应用于整个软件界面并保存在本机。'
                    : '从相册选择图片，按当前手机屏幕比例 $ratioText 裁剪；应用于整个软件界面并保存在本机。',
                softWrap: true,
                style: TextStyle(
                  fontSize: 11.2,
                  height: 1.5,
                  color: Colors.white.withValues(alpha: 0.46),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      children: [
        if (hasCustom)
          _SmallActionButton(
            label: '恢复默认',
            icon: Icons.restart_alt_rounded,
            color: const Color(0xFFD8DEEA),
            subtle: true,
            onTap: () => ref.read(customBackgroundProvider.notifier).reset(),
          ),
        _SmallActionButton(
          label: '选择图片',
          icon: Icons.photo_library_outlined,
          color: const Color(0xFFD8DEEA),
          onTap: _pickAndCropBackground,
        ),
      ],
    );
    return _GlassPanel(
      padding: const EdgeInsets.all(18),
      radius: 22,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 手机/窄窗口下，选择图片后多出的「恢复默认」按钮会把说明文字
          // 挤成极窄的一列；改为按钮换到说明下方，宽屏仍保持横向布局。
          final compact = constraints.maxWidth < 620;
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _BackgroundCropDialog extends StatefulWidget {
  const _BackgroundCropDialog({
    required this.imageBytes,
    required this.aspectRatio,
    required this.outputWidth,
    required this.outputHeight,
  });

  final Uint8List imageBytes;
  final double aspectRatio;
  final int outputWidth;
  final int outputHeight;

  @override
  State<_BackgroundCropDialog> createState() => _BackgroundCropDialogState();
}

class _BackgroundCropDialogState extends State<_BackgroundCropDialog> {
  ui.Image? _image;
  Object? _error;
  double _zoom = 1.0;
  Offset _pan = Offset.zero;
  double _startZoom = 1.0;
  Offset _startPan = Offset.zero;
  Offset _startFocal = Offset.zero;
  bool _exporting = false;
  Size _viewport = const Size(440, 247.5);

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final screen = MediaQuery.sizeOf(context);
    final ratio = widget.aspectRatio > 0 ? widget.aspectRatio : 16 / 9;
    if (ratio >= 1) {
      var w = math.min(460.0, math.max(240.0, screen.width - 120));
      var h = w / ratio;
      final maxH = math.max(180.0, screen.height - 320);
      if (h > maxH) {
        h = maxH;
        w = h * ratio;
      }
      _viewport = Size(w, h);
    } else {
      var h = math.min(390.0, math.max(220.0, screen.height - 320));
      var w = h * ratio;
      if (w > 440) {
        w = 440;
        h = w / ratio;
      }
      _viewport = Size(w, h);
    }
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.imageBytes);
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  double get _baseCover {
    final img = _image;
    if (img == null) return 1;
    return math.max(_viewport.width / img.width, _viewport.height / img.height);
  }

  Offset _clampPan(Offset pan, double zoom) {
    final img = _image;
    if (img == null) return Offset.zero;
    final drawW = img.width * _baseCover * zoom;
    final drawH = img.height * _baseCover * zoom;
    final maxX = math.max(0.0, (drawW - _viewport.width) / 2);
    final maxY = math.max(0.0, (drawH - _viewport.height) / 2);
    return Offset(
      pan.dx.clamp(-maxX, maxX).toDouble(),
      pan.dy.clamp(-maxY, maxY).toDouble(),
    );
  }

  void _onScaleStart(ScaleStartDetails details) {
    _startZoom = _zoom;
    _startPan = _pan;
    _startFocal = details.focalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final zoom = (_startZoom * details.scale).clamp(1.0, 4.0).toDouble();
    final delta = details.focalPoint - _startFocal;
    setState(() {
      _zoom = zoom;
      _pan = _clampPan(_startPan + delta, zoom);
    });
  }

  void _onWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final factor = event.scrollDelta.dy > 0 ? 0.92 : 1.08;
    final zoom = (_zoom * factor).clamp(1.0, 4.0).toDouble();
    setState(() {
      _zoom = zoom;
      _pan = _clampPan(_pan, zoom);
    });
  }

  Future<Uint8List?> _export() async {
    final img = _image;
    if (img == null) return null;
    final scale = _baseCover * _zoom;
    final srcW = math.min(img.width.toDouble(), _viewport.width / scale);
    final srcH = math.min(img.height.toDouble(), _viewport.height / scale);
    final left = (img.width / 2 - (_viewport.width / 2 + _pan.dx) / scale)
        .clamp(0.0, math.max(0.0, img.width - srcW))
        .toDouble();
    final top = (img.height / 2 - (_viewport.height / 2 + _pan.dy) / scale)
        .clamp(0.0, math.max(0.0, img.height - srcH))
        .toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final outW = widget.outputWidth;
    final outH = widget.outputHeight;
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(left, top, srcW, srcH),
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      Paint()
        ..filterQuality = FilterQuality.high
        ..isAntiAlias = true,
    );
    final picture = recorder.endRecording();
    final output = await picture.toImage(outW, outH);
    final data = await output.toByteData(format: ui.ImageByteFormat.rawRgba);
    Uint8List? pngBytes;
    if (data != null) {
      try {
        final decoded = ui_image.Image.fromBytes(
          width: outW,
          height: outH,
          bytes: data.buffer,
          bytesOffset: data.offsetInBytes,
          numChannels: 4,
          order: ui_image.ChannelOrder.rgba,
        );
        final jpg = Uint8List.fromList(
          ui_image.encodeJpg(decoded, quality: 90),
        );
        if (jpg.isNotEmpty) {
          output.dispose();
          picture.dispose();
          return jpg;
        }
      } catch (_) {
        // 解码/编码失败时回退 PNG。
      }
    }
    final png = await output.toByteData(format: ui.ImageByteFormat.png);
    pngBytes = png?.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    output.dispose();
    picture.dispose();
    return pngBytes;
  }

  Future<void> _confirm() async {
    if (_exporting || _image == null) return;
    setState(() => _exporting = true);
    final bytes = await _export();
    if (!mounted) return;
    if (bytes == null) {
      setState(() => _exporting = false);
      return;
    }
    Navigator.of(context).pop(bytes);
  }

  Widget _buildViewport() {
    final img = _image;
    final viewW = _viewport.width;
    final viewH = _viewport.height;
    if (img == null) {
      return Container(
        width: viewW,
        height: viewH,
        decoration: BoxDecoration(
          color: const Color(0xFF080C15),
          borderRadius: BorderRadius.circular(18),
        ),
        alignment: Alignment.center,
        child: _error != null
            ? const Text(
                '图片加载失败，请换一张图片重试',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              )
            : const CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Color(0xFF6DF2D2),
              ),
      );
    }
    final baseW = img.width * _baseCover;
    final baseH = img.height * _baseCover;
    return Listener(
      onPointerSignal: _onWheel,
      child: GestureDetector(
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onDoubleTap: () {
          final zoom = _zoom > 1.05 ? 1.0 : 2.0;
          setState(() {
            _zoom = zoom;
            _pan = _clampPan(_pan, zoom);
          });
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: SizedBox(
            width: viewW,
            height: viewH,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0xFF080C15)),
                Center(
                  child: Transform.translate(
                    offset: _pan,
                    child: Transform.scale(
                      scale: _zoom,
                      child: SizedBox(
                        width: baseW,
                        height: baseH,
                        child: RawImage(
                          image: img,
                          fit: BoxFit.fill,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                    ),
                  ),
                ),
                const IgnorePointer(
                  child: CustomPaint(painter: _CropOverlayPainter()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ratio = widget.aspectRatio > 0 ? widget.aspectRatio : 16 / 9;
    final ratioLabel = ratio >= 1
        ? '${ratio.toStringAsFixed(2)} : 1'
        : '1 : ${(1 / ratio).toStringAsFixed(2)}';
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.max(300, _viewport.width + 48),
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1A2338), Color(0xFF0C1220)],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 42,
                offset: const Offset(0, 20),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      color: const Color(0xFF6DF2D2).withValues(alpha: 0.14),
                    ),
                    child: const Icon(
                      Icons.wallpaper_rounded,
                      size: 19,
                      color: Color(0xFF6DF2D2),
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '裁剪界面背景',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '裁剪比例 $ratioLabel · 输出 ${widget.outputWidth} × ${widget.outputHeight}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: Color(0x80FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: Colors.white70,
                    tooltip: '取消',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Center(child: _buildViewport()),
              const SizedBox(height: 12),
              const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _CropHint(icon: Icons.open_with_rounded, text: '拖动调整位置'),
                  SizedBox(width: 14),
                  _CropHint(icon: Icons.zoom_in_rounded, text: '滚轮 / 双指缩放'),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: const Text(
                          '取消',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: FilledButton(
                        onPressed: _image == null || _exporting
                            ? null
                            : _confirm,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF6DF2D2),
                          foregroundColor: const Color(0xFF0A1118),
                          disabledBackgroundColor: Colors.white.withValues(
                            alpha: 0.12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: Text(
                          _exporting ? '处理中…' : '使用此背景',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CropHint extends StatelessWidget {
  const _CropHint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.white.withValues(alpha: 0.46)),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            fontSize: 10.5,
            color: Colors.white.withValues(alpha: 0.46),
          ),
        ),
      ],
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.30)
      ..strokeWidth = 0.8;
    for (var i = 1; i <= 2; i++) {
      final x = size.width * i / 3;
      final y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final corner = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const inset = 7.0;
    const len = 17.0;
    final w = size.width;
    final h = size.height;
    // 左上
    canvas.drawLine(
      const Offset(inset, inset + len),
      const Offset(inset, inset),
      corner,
    );
    canvas.drawLine(
      const Offset(inset, inset),
      const Offset(inset + len, inset),
      corner,
    );
    // 右上
    canvas.drawLine(
      Offset(w - inset - len, inset),
      Offset(w - inset, inset),
      corner,
    );
    canvas.drawLine(
      Offset(w - inset, inset),
      Offset(w - inset, inset + len),
      corner,
    );
    // 左下
    canvas.drawLine(
      Offset(inset, h - inset - len),
      Offset(inset, h - inset),
      corner,
    );
    canvas.drawLine(
      Offset(inset, h - inset),
      Offset(inset + len, h - inset),
      corner,
    );
    // 右下
    canvas.drawLine(
      Offset(w - inset - len, h - inset),
      Offset(w - inset, h - inset),
      corner,
    );
    canvas.drawLine(
      Offset(w - inset, h - inset - len),
      Offset(w - inset, h - inset),
      corner,
    );
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) => false;
}

class _StatsRow extends StatelessWidget {
  const _StatsRow();

  @override
  Widget build(BuildContext context) {
    const stats = [
      ('音频收藏', '128', Icons.graphic_eq_rounded, Color(0xFF6DF2D2)),
      ('漫画书签', '36', Icons.auto_stories_rounded, Color(0xFFD1A2FF)),
      ('JAV 收藏', '24', Icons.movie_filter_rounded, Color(0xFFFF6B6B)),
      ('待上线', '27', Icons.schedule_rounded, Color(0xFFFFD37A)),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 760 ? 4 : 2;
        const gap = 14.0;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final stat in stats)
              SizedBox(
                width: width,
                child: _GlassPanel(
                  padding: const EdgeInsets.all(18),
                  radius: 22,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: stat.$4.withValues(alpha: 0.14),
                        ),
                        child: Icon(stat.$3, size: 20, color: stat.$4),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        stat.$2,
                        style: const TextStyle(
                          fontSize: 27,
                          height: 1,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        stat.$1,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.white.withValues(alpha: 0.46),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AccountCollectionsPanel extends StatelessWidget {
  const _AccountCollectionsPanel();

  @override
  Widget build(BuildContext context) {
    return _GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '账号收藏',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
              const SizedBox(width: 8),
              const _MiniTag(text: '可同步', color: Color(0xFF6DF2B8)),
              const Spacer(),
              Icon(
                Icons.cloud_done_outlined,
                size: 17,
                color: Colors.white.withValues(alpha: 0.42),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const _CollectionRow(
            icon: Icons.headphones_rounded,
            title: 'ASMR.one',
            subtitle: '已连接  ·  128 个收藏',
            status: '账号',
            statusColor: Color(0xFF6DF2B8),
            color: Color(0xFFFF6F7D),
          ),
          const _CollectionRow(
            icon: Icons.storefront_rounded,
            title: 'DLsite',
            subtitle: '已连接  ·  76 条元数据收藏',
            status: '账号',
            statusColor: Color(0xFF6DF2B8),
            color: Color(0xFF49A8FF),
          ),
          const _CollectionRow(
            icon: Icons.link_rounded,
            title: 'JavDB',
            subtitle: '已连接  ·  3 个清单 / 84 部',
            status: '账号',
            statusColor: Color(0xFF6DF2B8),
            color: Color(0xFFFFB067),
          ),
        ],
      ),
    );
  }
}

class _LocalCollectionsPanel extends StatelessWidget {
  const _LocalCollectionsPanel();

  @override
  Widget build(BuildContext context) {
    return _GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '本地收藏',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
              const SizedBox(width: 8),
              const _MiniTag(text: '仅保存在本机', color: Color(0xFFFFD37A)),
              const Spacer(),
              Icon(
                Icons.smartphone_rounded,
                size: 17,
                color: Colors.white.withValues(alpha: 0.42),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const _CollectionRow(
            icon: Icons.bookmarks_rounded,
            title: 'JavLib 收藏',
            subtitle: '18 条独立收藏  ·  不绑定账号',
            status: '本地',
            statusColor: Color(0xFFFFD37A),
            color: Color(0xFF8AB9FF),
          ),
          const _CollectionRow(
            icon: Icons.schedule_rounded,
            title: '预收藏 · 待上线',
            subtitle: '27 条  ·  等在线源上线后可播放',
            status: '本地',
            statusColor: Color(0xFFFFD37A),
            color: Color(0xFFFFD37A),
          ),
          const _CollectionRow(
            icon: Icons.queue_music_rounded,
            title: '本地播放列表',
            subtitle: '6 个  ·  仅此设备可见',
            status: '本地',
            statusColor: Color(0xFFFFD37A),
            color: Color(0xFFD8DEEA),
          ),
        ],
      ),
    );
  }
}

class _CollectionRow extends StatelessWidget {
  const _CollectionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.status,
    required this.statusColor,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String status;
  final Color statusColor;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              color: color.withValues(alpha: 0.14),
              border: Border.all(color: color.withValues(alpha: 0.20)),
            ),
            child: Icon(icon, size: 19, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.8,
                    color: Colors.white.withValues(alpha: 0.42),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: statusColor.withValues(alpha: 0.11),
              border: Border.all(color: statusColor.withValues(alpha: 0.28)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  status,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistPanel extends StatelessWidget {
  const _PlaylistPanel();

  @override
  Widget build(BuildContext context) {
    const lists = [
      (
        '睡前常听',
        '42 个作品  ·  音频 / 二次元 / 预收藏',
        Color(0xFF6DF2D2),
        Icons.nightlight_round,
      ),
      (
        '周末补番',
        '18 个作品  ·  漫画 / 欧美 / 在线',
        Color(0xFFFF8FB8),
        Icons.weekend_rounded,
      ),
      (
        '待上线清单',
        '27 个作品  ·  DLsite / JavDB / JavLib',
        Color(0xFFFFD37A),
        Icons.schedule_rounded,
      ),
    ];
    return _GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '跨模块播放列表',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
              const Spacer(),
              const _MiniTag(text: '统一数据层', color: Color(0xFF8AB9FF)),
            ],
          ),
          const SizedBox(height: 8),
          for (final list in lists)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(13),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          list.$3.withValues(alpha: 0.34),
                          list.$3.withValues(alpha: 0.10),
                        ],
                      ),
                      border: Border.all(
                        color: list.$3.withValues(alpha: 0.24),
                      ),
                    ),
                    child: Icon(list.$4, size: 19, color: list.$3),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          list.$1,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          list.$2,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.42),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: Colors.white.withValues(alpha: 0.28),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 通用组件与背景
// ---------------------------------------------------------------------------

class _BackgroundLayer extends StatelessWidget {
  const _BackgroundLayer({this.customBackgroundBytes});

  final Uint8List? customBackgroundBytes;

  @override
  Widget build(BuildContext context) {
    final customBg = customBackgroundBytes;
    if (customBg == null) {
      return const ColoredBox(color: Color(0xFF070B14));
    }
    return Image.memory(
      customBg,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.high,
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 24,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.115),
                Colors.white.withValues(alpha: 0.055),
              ],
            ),
            border: Border.all(
              color: borderColor ?? Colors.white.withValues(alpha: 0.115),
              width: borderColor == null ? 1 : 1.3,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 28,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class _PosterPainter extends CustomPainter {
  const _PosterPainter({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    final w = size.width;
    final h = size.height;
    final paint = Paint()..style = PaintingStyle.stroke;

    for (var i = 0; i < 3; i++) {
      paint
        ..color = Colors.white.withValues(alpha: 0.08 + i * 0.025)
        ..strokeWidth = 1.0 + i * 0.4
        ..maskFilter = i == 0
            ? const ui.MaskFilter.blur(ui.BlurStyle.normal, 8)
            : null;
      final path = Path();
      final start = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h);
      path.moveTo(start.dx, start.dy);
      path.cubicTo(
        rnd.nextDouble() * w,
        rnd.nextDouble() * h,
        rnd.nextDouble() * w,
        rnd.nextDouble() * h,
        rnd.nextDouble() * w,
        rnd.nextDouble() * h,
      );
      canvas.drawPath(path, paint);
    }

    final glow = Paint()
      ..shader =
          RadialGradient(
            colors: [Colors.white.withValues(alpha: 0.26), Colors.transparent],
          ).createShader(
            Rect.fromCircle(
              center: Offset(w * (0.22 + rnd.nextDouble() * 0.56), h * 0.28),
              radius: w * 0.42,
            ),
          );
    canvas.drawRect(Offset.zero & size, glow);
  }

  @override
  bool shouldRepaint(covariant _PosterPainter oldDelegate) =>
      oldDelegate.seed != seed;
}

class _CoverArt extends StatelessWidget {
  const _CoverArt({
    required this.width,
    required this.height,
    required this.palette,
    required this.glyph,
    required this.label,
    this.tall = false,
  });

  final double width;
  final double height;
  final List<Color> palette;
  final String glyph;
  final String label;
  final bool tall;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(tall ? 15 : 22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
          stops: const [0.0, 0.55, 1.0],
        ),
        boxShadow: [
          BoxShadow(
            color: palette.last.withValues(alpha: 0.24),
            blurRadius: 26,
            offset: const Offset(0, 13),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tall ? 15 : 22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _PosterPainter(seed: glyph.codeUnitAt(0))),
            Positioned(
              left: tall ? 13 : 16,
              top: tall ? 13 : 16,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.6,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ),
            Center(
              child: Text(
                glyph,
                style: TextStyle(
                  fontSize: tall ? 42 : 52,
                  fontWeight: FontWeight.w900,
                  color: Colors.white.withValues(alpha: 0.94),
                  shadows: const [
                    Shadow(color: Colors.black26, blurRadius: 18),
                  ],
                ),
              ),
            ),
            Positioned(
              left: tall ? 13 : 16,
              right: tall ? 13 : 16,
              bottom: tall ? 13 : 16,
              child: Row(
                children: [
                  Container(
                    width: 5,
                    height: 5,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Container(
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.34),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({
    required this.text,
    required this.color,
    this.filled = false,
  });

  final String text;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: filled
            ? color.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: filled
              ? color.withValues(alpha: 0.42)
              : Colors.white.withValues(alpha: 0.09),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: filled ? color : Colors.white.withValues(alpha: 0.62),
        ),
      ),
    );
  }
}

class _RoundControl extends StatelessWidget {
  const _RoundControl({
    required this.icon,
    required this.tooltip,
    this.color,
    this.size = 40,
  });

  final IconData icon;
  final String tooltip;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.075),
          border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
        ),
        child: Icon(
          icon,
          size: size * 0.46,
          color: color ?? Colors.white.withValues(alpha: 0.80),
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.46),
            blurRadius: 22,
            spreadRadius: 1,
          ),
        ],
      ),
      child: const Icon(
        Icons.play_arrow_rounded,
        size: 30,
        color: Color(0xFF07141A),
      ),
    );
  }
}

class _SmallActionButton extends StatelessWidget {
  const _SmallActionButton({
    required this.label,
    required this.icon,
    required this.color,
    this.subtle = false,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool subtle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          decoration: BoxDecoration(
            color: subtle
                ? Colors.white.withValues(alpha: 0.07)
                : color.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(13),
            border: subtle
                ? Border.all(color: Colors.white.withValues(alpha: 0.10))
                : null,
            boxShadow: subtle
                ? null
                : [
                    BoxShadow(
                      color: color.withValues(alpha: 0.26),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: subtle ? color : const Color(0xFF15110A),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: subtle
                      ? Colors.white.withValues(alpha: 0.82)
                      : const Color(0xFF15110A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.title,
    required this.trailing,
    required this.accent,
  });

  final String title;
  final String trailing;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 17,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            color: accent,
            boxShadow: [
              BoxShadow(color: accent.withValues(alpha: 0.5), blurRadius: 10),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          title,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const Spacer(),
        Text(
          trailing,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Colors.white.withValues(alpha: 0.42),
          ),
        ),
        const SizedBox(width: 3),
        Icon(
          Icons.arrow_forward_rounded,
          size: 15,
          color: Colors.white.withValues(alpha: 0.36),
        ),
      ],
    );
  }
}

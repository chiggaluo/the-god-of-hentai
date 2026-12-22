import 'package:flutter/material.dart';

import '../../kiko/src/utils/theme.dart';

/// 全局透明玻璃主题：统一音声、里番3D、漫画等模块的深色半透明容器与弹出层。
///
/// 页面骨架与底部胶囊导航由 unified shell 提供；模块只需使用透明 Scaffold，
/// 不要再用不透明底色覆盖壳体背景，也不要在底部额外预留导航高度。
ThemeData buildGlobalGlassTheme() {
  final base = AppTheme.darkTheme(null);
  final cs = base.colorScheme;
  final scheme = cs.copyWith(
    surface: const Color(0x4D101826),
    surfaceContainerLowest: const Color(0x2E0C1320),
    surfaceContainerLow: const Color(0x3D101927),
    surfaceContainer: const Color(0x4D141F30),
    surfaceContainerHigh: const Color(0x5C19263B),
    surfaceContainerHighest: const Color(0x6E202F48),
    surfaceTint: Colors.transparent,
    primaryContainer: cs.primary.withValues(alpha: 0.24),
    secondaryContainer: cs.secondary.withValues(alpha: 0.20),
    outlineVariant: Colors.white.withValues(alpha: 0.24),
    outline: Colors.white.withValues(alpha: 0.42),
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: Colors.transparent,
    // 列表卡片、弹层、下拉菜单必须有不透明度，否则滚动内容透出来会与
    // 列表文字重叠。玻璃感只放在导航/工具条等固定控件上。
    cardColor: const Color(0xC7161F31),
    cardTheme: CardThemeData(
      color: const Color(0xC7161F31),
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
    ),
    dividerColor: Colors.white.withValues(alpha: 0.14),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    navigationRailTheme: base.navigationRailTheme.copyWith(
      backgroundColor: Colors.transparent,
      elevation: 0,
      indicatorColor: cs.primary.withValues(alpha: 0.20),
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: const Color(0xF71A2334),
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: const Color(0xF2182132),
      modalBackgroundColor: const Color(0xF2182132),
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: Color(0xFF1A2334),
      surfaceTintColor: Colors.transparent,
      elevation: 12,
    ),
    dropdownMenuTheme: const DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Color(0xFF1A2334)),
        surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    menuTheme: const MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Color(0xFF1A2334)),
        surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.08),
    ),
  );
}
import 'package:flutter/material.dart';

import '../../kiko/src/utils/theme.dart';

/// 全局主文字色：比纯白略柔和，但比原来的灰白更亮，叠加在自适应深色
/// 背景遮罩上仍有足够的对比度。
const Color kReadableTextColor = Color(0xFFF8FAFF);

/// 全局次级文字色：用于提示、日期、说明等，避免过暗在背景图上消失。
const Color kReadableSecondaryTextColor = Color(0xFFD6DFEC);

/// 轻量文字阴影：即使文字直接叠在复杂的背景图上，也不容易被相近颜色吞掉。
/// 放在全局 TextTheme 里，页面里只覆写颜色的 TextStyle 也会自动继承。
const List<Shadow> kReadableTextShadows = [
  Shadow(color: Color(0xD9000000), offset: Offset(0, 1), blurRadius: 2.2),
  Shadow(color: Color(0x99000000), offset: Offset(0, 0), blurRadius: 7),
];

TextTheme applyReadableTextTheme(TextTheme theme) {
  final colored = theme.apply(
    bodyColor: kReadableTextColor,
    displayColor: kReadableTextColor,
  );
  TextStyle withShadow(TextStyle? style) =>
      (style ?? const TextStyle()).copyWith(shadows: kReadableTextShadows);
  return colored.copyWith(
    displayLarge: withShadow(colored.displayLarge),
    displayMedium: withShadow(colored.displayMedium),
    displaySmall: withShadow(colored.displaySmall),
    headlineLarge: withShadow(colored.headlineLarge),
    headlineMedium: withShadow(colored.headlineMedium),
    headlineSmall: withShadow(colored.headlineSmall),
    titleLarge: withShadow(colored.titleLarge),
    titleMedium: withShadow(colored.titleMedium),
    titleSmall: withShadow(colored.titleSmall),
    bodyLarge: withShadow(colored.bodyLarge),
    bodyMedium: withShadow(colored.bodyMedium),
    bodySmall: withShadow(colored.bodySmall),
    labelLarge: withShadow(colored.labelLarge),
    labelMedium: withShadow(colored.labelMedium),
    labelSmall: withShadow(colored.labelSmall),
  );
}

/// 全局透明玻璃主题：统一音声、里番3D、漫画等模块的深色半透明容器与弹出层。
///
/// 页面骨架与底部胶囊导航由 unified shell 提供；模块只需使用透明 Scaffold，
/// 不要再用不透明底色覆盖壳体背景，也不要在底部额外预留导航高度。
ThemeData buildGlobalGlassTheme() {
  final base = AppTheme.darkTheme(null);
  final cs = base.colorScheme;
  final scheme = cs.copyWith(
    onSurface: kReadableTextColor,
    onSurfaceVariant: kReadableSecondaryTextColor,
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
    textTheme: applyReadableTextTheme(base.textTheme),
    iconTheme: base.iconTheme.copyWith(color: kReadableTextColor),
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
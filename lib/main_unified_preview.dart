import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'kiko/kiko_audio_pages.dart';
import 'kiko/kiko_bootstrap.dart';
import 'kiko/l10n/app_localizations.dart';
import 'kiko/src/utils/app_navigator.dart';
import 'safe_mode.dart';
import 'ui/gal_novel/novel_store.dart';
import 'ui/unified/app_identity.dart';
import 'ui/unified/unified_chrome.dart';
import 'ui/unified/unified_shell_preview.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await rescueStuckNovelExternalFolders();
  ErrorWidget.builder = (details) {
    debugPrint('UI render error: ${details.exceptionAsString()}');
    return const Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: Color(0xFF0B111C),
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              '页面显示遇到问题，请返回后重试',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFF4F7FB), fontSize: 14),
            ),
          ),
        ),
      ),
    );
  };

  final storedIdentity = await loadStoredAppIdentity();
  SystemChrome.setApplicationSwitcherDescription(
    ApplicationSwitcherDescription(
      label: storedIdentity.displayName,
      primaryColor: 0xFF070B14,
    ),
  );

  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await windowManager.ensureInitialized();
    final options = WindowOptions(
      size: const Size(1320, 860),
      minimumSize: const Size(1000, 680),
      center: true,
      backgroundColor: const Color(0xFF070B14),
      title: storedIdentity.displayName,
      titleBarStyle: TitleBarStyle.normal,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  try {
    await initKikoAudio();
  } catch (e, st) {
    debugPrint('Kiko 音频初始化失败: $e\n$st');
  }

  // 全局统一使用透明玻璃主题：任何从 Kiko 页面 push 出来的子页面
  // （播放列表、作品详情、设置子项等）都会继承同一套玻璃 UI。
  final theme = buildKikoGlassTheme();

  runApp(
    ProviderScope(
      overrides: [
        customAppIdentityProvider.overrideWith(
          (ref) => CustomAppIdentityNotifier(initial: storedIdentity),
        ),
      ],
      child: KikoRuntimeBootstrap(
        child: Consumer(
          builder: (context, ref, _) {
            final identity = ref.watch(customAppIdentityProvider);
            return MaterialApp(
              title: identity.displayName,
              debugShowCheckedModeBanner: false,
              navigatorKey: rootNavigatorKey,
              navigatorObservers: [unifiedCapsuleRouteObserver],
              theme: theme,
              localizationsDelegates: S.localizationsDelegates,
              supportedLocales: S.supportedLocales,
              builder: (context, child) => SafeModeScope(
                enabled: safeModeEnabled,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const Positioned.fill(child: KikoGlassBackdrop()),
                    if (child != null) Positioned.fill(child: child),
                    // 迷你播放器放在独立的 Overlay 中（有 Overlay 祖先，Tooltip /
                    // 菜单不会再报 "No overlay widget found"），同时位于 Navigator
                    // 之上，所有板块和子页面都能以小窗形式看到它；进入音频播放
                    // 详情页时由 unifiedCapsuleRouteObserver 隐藏，返回后恢复。
                    Positioned.fill(
                      child: Overlay(
                        initialEntries: [
                          OverlayEntry(
                            opaque: false,
                            builder: (_) => const KikoGlobalMiniPlayerOverlay(),
                          ),
                        ],
                      ),
                    ),
                    // 底部胶囊导航提升到所有根 Navigator 页面之上：
                    // 进入任何板块的二级/子页面后仍然保持可见、可直接切换一级板块。
                    Positioned.fill(
                      child: Overlay(
                        initialEntries: [
                          OverlayEntry(
                            opaque: false,
                            builder: (_) =>
                                const UnifiedFloatingCapsuleOverlay(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              home: const UnifiedShellPreview(),
            );
          },
        ),
      ),
    ),
  );
}

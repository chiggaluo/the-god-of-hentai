import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/kiko/src/utils/app_navigator.dart';
import 'package:duanju_app/safe_mode.dart';
import 'package:duanju_app/ui/unified/unified_chrome.dart';
import 'package:duanju_app/ui/unified/unified_shell_preview.dart';

void main() {
  testWidgets(
    'capsule hides in EPUB reader, returns on pop, and video only hides mini player',
    (tester) async {
      unifiedSelectedModuleIndex.value = 0;
      final videoOwner = Object();
      final fullscreenOwner = Object();
      addTearDown(() => setUnifiedVideoPlaybackOwner(videoOwner, false));
      addTearDown(
        () => setUnifiedVideoFullscreenOwner(fullscreenOwner, false),
      );

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavigatorKey,
          navigatorObservers: [unifiedCapsuleRouteObserver],
          builder: (context, child) => SafeModeScope(
            enabled: safeModeEnabled,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (child != null) Positioned.fill(child: child),
                Positioned.fill(
                  child: Overlay(
                    initialEntries: [
                      OverlayEntry(
                        opaque: false,
                        builder: (_) => const UnifiedFloatingCapsuleOverlay(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        body: Center(
                          child: ElevatedButton(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                settings: const RouteSettings(
                                  name: UnifiedCapsuleRouteObserver
                                      .novelReaderRouteName,
                                ),
                                builder: (_) => Scaffold(
                                  appBar: AppBar(title: const Text('阅读页')),
                                  body: Center(
                                    child: ElevatedButton(
                                      onPressed: () =>
                                          Navigator.of(context).pop(),
                                      child: const Text('退出阅读'),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            child: const Text('进入阅读页'),
                          ),
                        ),
                      ),
                    ),
                  ),
                  child: const Text('进入子页面'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unified-nav-MY')), findsNothing);

      // 进入普通二级页面：胶囊可见。
      await tester.tap(find.text('进入子页面'));
      await tester.pumpAndSettle();
      expect(find.text('进入阅读页'), findsOneWidget);
      expect(unifiedCapsuleRouteObserver.showFloatingCapsule.value, isTrue);
      expect(find.byKey(const ValueKey('unified-nav-MY')), findsOneWidget);
      expect(unifiedCapsuleRouteObserver.hideFloatingMiniPlayer.value, isFalse);

      // 进入视频播放：音频小播放器隐藏，但底部胶囊保持可见。
      setUnifiedVideoPlaybackOwner(videoOwner, true);
      await tester.pump();
      expect(unifiedCapsuleRouteObserver.hideFloatingMiniPlayer.value, isTrue);
      expect(unifiedCapsuleRouteObserver.showFloatingCapsule.value, isTrue);
      expect(find.byKey(const ValueKey('unified-nav-MY')), findsOneWidget);
      setUnifiedVideoPlaybackOwner(videoOwner, false);
      await tester.pump();
      expect(unifiedCapsuleRouteObserver.hideFloatingMiniPlayer.value, isFalse);
      expect(unifiedCapsuleRouteObserver.showFloatingCapsule.value, isTrue);

      // 视频进入全屏：全屏期间全局底部胶囊也必须隐藏，退出全屏后恢复。
      setUnifiedVideoPlaybackOwner(videoOwner, true);
      setUnifiedVideoFullscreenOwner(fullscreenOwner, true);
      await tester.pump();
      expect(unifiedVideoFullscreenActive.value, isTrue);
      expect(unifiedCapsuleRouteObserver.showFloatingCapsule.value, isFalse);
      expect(find.byKey(const ValueKey('unified-nav-MY')), findsNothing);
      setUnifiedVideoFullscreenOwner(fullscreenOwner, false);
      await tester.pump();
      expect(unifiedVideoFullscreenActive.value, isFalse);
      expect(unifiedCapsuleRouteObserver.showFloatingCapsule.value, isTrue);
      expect(find.byKey(const ValueKey('unified-nav-MY')), findsOneWidget);
      setUnifiedVideoPlaybackOwner(videoOwner, false);
      await tester.pump();

      // 进入 EPUB 阅读页：底部胶囊和音频小播放器都隐藏。
      await tester.tap(find.text('进入阅读页'));
      await tester.pumpAndSettle();
      expect(find.text('阅读页'), findsOneWidget);
      expect(find.byKey(const ValueKey('unified-nav-MY')), findsNothing);
      expect(unifiedCapsuleRouteObserver.showFloatingCapsule.value, isFalse);
      expect(unifiedCapsuleRouteObserver.hideFloatingMiniPlayer.value, isTrue);

      // 退出阅读页，回到普通二级页面后两者恢复。
      await tester.tap(find.text('退出阅读'));
      await tester.pumpAndSettle();
      expect(find.text('阅读页'), findsNothing);
      expect(find.byKey(const ValueKey('unified-nav-MY')), findsOneWidget);
      expect(unifiedCapsuleRouteObserver.showFloatingCapsule.value, isTrue);
      expect(unifiedCapsuleRouteObserver.hideFloatingMiniPlayer.value, isFalse);

      // 点击底部胶囊仍可切回一级板块。
      await tester.tap(find.byKey(const ValueKey('unified-nav-MY')));
      await tester.pumpAndSettle();
      expect(find.text('进入阅读页'), findsNothing);
      expect(unifiedSelectedModuleIndex.value, 4);
    },
  );
}

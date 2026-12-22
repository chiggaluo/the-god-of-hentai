import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/kiko/src/utils/app_navigator.dart';
import 'package:duanju_app/safe_mode.dart';
import 'package:duanju_app/ui/unified/unified_chrome.dart';
import 'package:duanju_app/ui/unified/unified_shell_preview.dart';

void main() {
  testWidgets('capsule navigation stays visible on pushed subpages and can switch module', (tester) async {
    unifiedSelectedModuleIndex.value = 0;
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
                    builder: (_) => const Scaffold(
                      body: Center(child: Text('子页面')),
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
    expect(find.byKey(const ValueKey('unified-nav-JAV')), findsNothing);

    await tester.tap(find.text('进入子页面'));
    await tester.pumpAndSettle();
    expect(find.text('子页面'), findsOneWidget);
    expect(find.byKey(const ValueKey('unified-nav-JAV')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('unified-nav-JAV')));
    await tester.pumpAndSettle();
    expect(find.text('子页面'), findsNothing);
    expect(unifiedSelectedModuleIndex.value, 4);
  });
}
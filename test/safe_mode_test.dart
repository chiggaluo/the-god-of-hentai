import 'package:duanju_app/safe_mode.dart';
import 'package:duanju_app/ui/widgets/focus_ring.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _scopeHost({required Widget child}) => SafeModeScope(
  enabled: safeModeEnabled,
  child: MaterialApp(home: Scaffold(body: child)),
);

void main() {
  tearDown(() => safeModeEnabled.value = true);

  test('safe mode starts enabled on every launch', () {
    expect(safeModeEnabled.value, isTrue);
  });

  testWidgets('toggle turns blur off and on again', (tester) async {
    await tester.pumpWidget(
      _scopeHost(
        child: SafeModeBlur(
          child: const SizedBox(width: 100, height: 100),
        ),
      ),
    );
    expect(find.byType(ImageFiltered), findsOneWidget);

    SafeModeScope.toggle();
    await tester.pump();
    expect(safeModeEnabled.value, isFalse);
    expect(find.byType(ImageFiltered), findsNothing);

    SafeModeScope.toggle();
    await tester.pump();
    expect(safeModeEnabled.value, isTrue);
    expect(find.byType(ImageFiltered), findsOneWidget);
  });

  testWidgets('shared focus widgets survive dialog without AppScope', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  content: TileFocus(
                    builder: (_) => const Text('选项'),
                  ),
                  actions: [
                    FocusRing(
                      radius: 12,
                      child: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'),
                      ),
                    ),
                  ],
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('选项'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('选项'), findsNothing);
  });
}
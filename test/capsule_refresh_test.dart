import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/ui/unified/capsule_refresh.dart';

class _TargetScrollView extends StatefulWidget {
  const _TargetScrollView({super.key});

  @override
  State<_TargetScrollView> createState() => _TargetScrollViewState();
}

class _TargetScrollViewState extends State<_TargetScrollView>
    implements UnifiedCapsuleRefreshTarget {
  final ScrollController controller = ScrollController();
  int refreshCount = 0;

  @override
  Future<void> refreshFromCapsule() async {
    refreshCount++;
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      controller: controller,
      itemCount: 30,
      itemBuilder: (context, index) =>
          SizedBox(height: 80, child: Text('item-$index')),
    );
  }
}

void main() {
  testWidgets('双击胶囊作用域：滚回顶部并调用显式刷新目标', (tester) async {
    final key = GlobalKey<_TargetScrollViewState>();
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedCapsuleRefreshScope(
          active: true,
          child: _TargetScrollView(key: key),
        ),
      ),
    );
    final state = key.currentState!;
    state.controller.jumpTo(600);
    await tester.pump();

    UnifiedCapsuleRefreshBus.trigger();
    await tester.pumpAndSettle();

    expect(state.refreshCount, 1);
    expect(state.controller.offset, 0);
  });

  testWidgets('双击胶囊作用域：后台页面不响应，激活后响应', (tester) async {
    final key = GlobalKey<_TargetScrollViewState>();
    Widget build(bool active) => MaterialApp(
      home: UnifiedCapsuleRefreshScope(
        active: active,
        child: _TargetScrollView(key: key),
      ),
    );

    await tester.pumpWidget(build(false));
    UnifiedCapsuleRefreshBus.trigger();
    await tester.pumpAndSettle();
    expect(key.currentState!.refreshCount, 0);

    await tester.pumpWidget(build(true));
    UnifiedCapsuleRefreshBus.trigger();
    await tester.pumpAndSettle();
    expect(key.currentState!.refreshCount, 1);
  });

  testWidgets('双击胶囊作用域：复用 RefreshIndicator 的下拉刷新', (tester) async {
    var refreshCount = 0;
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedCapsuleRefreshScope(
          child: RefreshIndicator(
            onRefresh: () async {
              refreshCount++;
            },
            child: ListView.builder(
              controller: controller,
              itemCount: 30,
              itemBuilder: (context, index) =>
                  SizedBox(height: 80, child: Text('item-$index')),
            ),
          ),
        ),
      ),
    );
    controller.jumpTo(500);
    await tester.pump();

    UnifiedCapsuleRefreshBus.trigger();
    await tester.pumpAndSettle();

    expect(refreshCount, 1);
    expect(controller.offset, 0);
    controller.dispose();
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/kiko/src/widgets/liquid_glass_layout.dart';
import 'package:duanju_app/ui/shell/floating_section_nav.dart';
import 'package:duanju_app/ui/unified/unified_chrome.dart';

void main() {
  testWidgets('模块子导航浮动在底部大胶囊上方，并暴露底部安全留白', (tester) async {
    var selected = 0;
    var capturedMediaBottom = 0.0;
    var capturedDockExtent = 0.0;

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            // 模拟统一外壳 Scaffold(extendBody:true) 之后的 MediaQuery：
            // padding.bottom 已叠加底部大胶囊高度，系统安全区仍在 viewPadding。
            padding: EdgeInsets.only(bottom: 108),
            viewPadding: EdgeInsets.only(bottom: 34),
          ),
          child: StatefulBuilder(
            builder: (context, setState) {
              return FloatingSectionNav(
                accent: const Color(0xFF6DF2D2),
                items: [
                  FloatingSectionNavItem(
                    icon: Icons.home_outlined,
                    selectedIcon: Icons.home_rounded,
                    label: '主页',
                    selected: selected == 0,
                    onTap: () => setState(() => selected = 0),
                  ),
                  FloatingSectionNavItem(
                    icon: Icons.search_outlined,
                    selectedIcon: Icons.search_rounded,
                    label: '搜索',
                    selected: selected == 1,
                    onTap: () => setState(() => selected = 1),
                  ),
                  FloatingSectionNavItem(
                    icon: Icons.favorite_border_rounded,
                    selectedIcon: Icons.favorite_rounded,
                    label: '我的',
                    selected: selected == 2,
                    onTap: () => setState(() => selected = 2),
                  ),
                ],
                child: Builder(
                  builder: (innerContext) {
                    capturedMediaBottom = MediaQuery.paddingOf(
                      innerContext,
                    ).bottom;
                    capturedDockExtent = LiquidGlassDockScope.extentOf(
                      innerContext,
                    );
                    return const SizedBox.expand();
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('主页'), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);

    // 底部安全区 34 + 全局胶囊 64 + 底边距 10 + 间距 16 + 子导航 52 + 顶部间距 8。
    expect(capturedDockExtent, closeTo(184, 0.01));
    expect(capturedMediaBottom, closeTo(184, 0.01));

    // 子导航中心应位于全局底部大胶囊顶部（844 - 34 - 10 - 64 = 736）之上。
    final navCenter = tester.getCenter(find.text('主页'));
    expect(navCenter.dy, lessThan(736));

    await tester.tap(find.text('搜索'));
    await tester.pump();
    expect(selected, 1);
  });

  testWidgets('全屏视频时隐藏二级胶囊并收回底部留白，退出全屏后恢复', (tester) async {
    final owner = Object();
    addTearDown(() => setUnifiedVideoFullscreenOwner(owner, false));
    var capturedDockExtent = 0.0;
    var capturedMediaBottom = 0.0;

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(bottom: 108),
            viewPadding: EdgeInsets.only(bottom: 34),
          ),
          child: FloatingSectionNav(
            accent: const Color(0xFF6DF2D2),
            items: [
              FloatingSectionNavItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
                label: '主页',
                selected: true,
                onTap: () {},
              ),
              FloatingSectionNavItem(
                icon: Icons.search_outlined,
                selectedIcon: Icons.search_rounded,
                label: '搜索',
                selected: false,
                onTap: () {},
              ),
            ],
            child: Builder(
              builder: (innerContext) {
                capturedMediaBottom = MediaQuery.paddingOf(
                  innerContext,
                ).bottom;
                capturedDockExtent = LiquidGlassDockScope.extentOf(
                  innerContext,
                );
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('主页'), findsOneWidget);
    expect(capturedDockExtent, closeTo(184, 0.01));

    setUnifiedVideoFullscreenOwner(owner, true);
    await tester.pump();
    await tester.pump();
    expect(find.text('主页'), findsNothing);
    expect(find.text('搜索'), findsNothing);
    expect(capturedDockExtent, closeTo(0, 0.01));
    // 子导航不再额外垫高底部安全区，保留外层 Scaffold 原本的 padding。
    expect(capturedMediaBottom, closeTo(108, 0.01));

    setUnifiedVideoFullscreenOwner(owner, false);
    await tester.pump();
    await tester.pump();
    expect(find.text('主页'), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);
    expect(capturedDockExtent, closeTo(184, 0.01));
    expect(capturedMediaBottom, closeTo(184, 0.01));
  });
}

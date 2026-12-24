import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../kiko/src/screens/dlsite_browse_view.dart';
import '../shell/floating_section_nav.dart';
import '../unified/capsule_refresh.dart';
import 'my_likes_view.dart';
import 'novel_library_view.dart';
import 'novel_reader_screen.dart';

/// 顶级板块「EPUB 小说」：独立书架页面。
class NovelModule extends StatelessWidget {
  const NovelModule({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 12),
      child: UnifiedCapsuleRefreshScope(
        active: true,
        child: NovelLibraryView(),
      ),
    );
  }
}

/// 顶级板块「Gal」。
///
/// 二级导航「游戏资讯 / 我的喜欢」以浮动胶囊显示在全局底部大胶囊
/// 正上方，内容区域占满整屏宽度。
class GalNovelModule extends ConsumerStatefulWidget {
  const GalNovelModule({super.key});

  @override
  ConsumerState<GalNovelModule> createState() => _GalNovelModuleState();
}

class _GalNovelModuleState extends ConsumerState<GalNovelModule> {
  int _leftIndex = 0;

  static const _items = [
    (
      icon: Icons.sports_esports_outlined,
      selectedIcon: Icons.sports_esports_rounded,
      label: '游戏资讯',
    ),
    (
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_rounded,
      label: '我的喜欢',
    ),
  ];

  void _selectLeft(int index) {
    setState(() => _leftIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    return FloatingSectionNav(
      accent: const Color(0xFFB9C6FF),
      items: [
        for (var i = 0; i < _items.length; i++)
          FloatingSectionNavItem(
            icon: _items[i].icon,
            selectedIcon: _items[i].selectedIcon,
            label: _items[i].label,
            selected: _leftIndex == i,
            onTap: () => _selectLeft(i),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: IndexedStack(
          index: _leftIndex,
          children: [
            UnifiedCapsuleRefreshScope(
              active: _leftIndex == 0,
              child: const DlsiteBrowseView(
                key: PageStorageKey('gal-dlsite-games'),
                games: true,
                padding: EdgeInsets.only(bottom: 120),
              ),
            ),
            UnifiedCapsuleRefreshScope(
              active: _leftIndex == 1,
              child: MyLikesView(
                onOpenBook: (book) => openNovelReader(context, book),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

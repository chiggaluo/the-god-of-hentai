import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../kiko/src/screens/dlsite_browse_view.dart';
import '../../kiko/src/widgets/liquid_glass.dart';
import 'my_likes_view.dart';
import 'novel_library_view.dart';
import 'novel_reader_screen.dart';

/// 第四个板块：「gal 和小说」。
///
/// 左侧栏固定为：游戏资讯 / 我的喜欢 / 小说。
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
    (
      icon: Icons.menu_book_outlined,
      selectedIcon: Icons.menu_book_rounded,
      label: '小说',
    ),
  ];

  void _selectLeft(int index) {
    setState(() => _leftIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 18, 10, 118),
            child: SizedBox(
              width: 82,
              child: KikoGlassSurface(
                borderRadius: BorderRadius.circular(30),
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 8,
                ),
                tintAlpha: 0.08,
                borderAlpha: 0.30,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (var i = 0; i < _items.length; i++)
                      _GalRailItem(
                        icon: _items[i].icon,
                        selectedIcon: _items[i].selectedIcon,
                        label: _items[i].label,
                        selected: _leftIndex == i,
                        onTap: () => _selectLeft(i),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: IndexedStack(
              index: _leftIndex,
              children: [
                const DlsiteBrowseView(
                  key: PageStorageKey('gal-dlsite-games'),
                  games: true,
                  padding: EdgeInsets.only(bottom: 120),
                ),
                MyLikesView(
                  onOpenBook: (book) => openNovelReader(context, book),
                ),
                const NovelLibraryView(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _GalRailItem extends StatelessWidget {
  const _GalRailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  static const _accent = Color(0xFFB9C6FF);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            color: selected
                ? Colors.white.withValues(alpha: 0.15)
                : Colors.transparent,
            border: Border.all(
              color: selected
                  ? Colors.white.withValues(alpha: 0.30)
                  : Colors.transparent,
              width: 0.8,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? selectedIcon : icon,
                size: 22,
                color: selected
                    ? _accent
                    : Colors.white.withValues(alpha: 0.65),
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.65),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

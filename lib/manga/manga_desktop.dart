import 'package:flutter/material.dart';

import 'manga_detail_screen.dart';
import 'manga_models.dart';

class MangaDesktopDetailController extends ChangeNotifier {
  MangaGallery? _selected;

  MangaGallery? get selected => _selected;

  void select(MangaGallery? gallery) {
    if (_selected?.gid == gallery?.gid && _selected?.token == gallery?.token) return;
    _selected = gallery;
    notifyListeners();
  }
}

/// 桌面端主从布局作用域：存在时画廊点击只更新右侧详情，不再全屏 push。
class MangaDesktopScope extends InheritedNotifier<MangaDesktopDetailController> {
  const MangaDesktopScope({
    super.key,
    required MangaDesktopDetailController controller,
    required super.child,
  }) : super(notifier: controller);

  static MangaDesktopDetailController? maybeControllerOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<MangaDesktopScope>()?.notifier;
  }
}

/// 统一打开画廊详情：桌面宽屏走右侧分栏，手机/窄屏走原来的全屏详情页。
Future<void> openMangaGallery(
  BuildContext context,
  MangaGallery gallery,
) async {
  final controller = MangaDesktopScope.maybeControllerOf(context);
  if (controller != null) {
    controller.select(gallery);
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => MangaDetailScreen(gallery: gallery)),
  );
}
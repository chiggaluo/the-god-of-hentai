import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 全局安全模式：每次启动软件默认开启，只在本次运行内有效。
/// 通过底部胶囊导航的按钮可临时解除，再次点击重新开启。
final ValueNotifier<bool> safeModeEnabled = ValueNotifier<bool>(true);

class SafeModeScope extends InheritedNotifier<ValueNotifier<bool>> {
  const SafeModeScope({
    super.key,
    required ValueNotifier<bool> enabled,
    required super.child,
  }) : super(notifier: enabled);

  static bool enabledOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SafeModeScope>()
          ?.notifier
          ?.value ??
      false;

  static void toggle() {
    safeModeEnabled.value = !safeModeEnabled.value;
  }
}

/// 安全模式下的图片模糊层：只模糊图片内容，不模糊文字与按钮。
class SafeModeBlur extends StatelessWidget {
  const SafeModeBlur({
    super.key,
    required this.child,
    this.sigma = 22,
    this.borderRadius,
  });

  final Widget child;
  final double sigma;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    if (!SafeModeScope.enabledOf(context)) return child;
    Widget result = ClipRect(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: ui.TileMode.clamp,
        ),
        child: child,
      ),
    );
    if (borderRadius != null) {
      result = ClipRRect(borderRadius: borderRadius!, child: result);
    }
    return result;
  }
}
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 统一的液态玻璃容器：低不透明度染色 + 背景模糊 + 顶部高光 + 细白边，
/// 视觉与底栏的 iOS 26 风格透明玻璃保持一致。
class KikoGlassSurface extends StatelessWidget {
  const KikoGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(22)),
    this.padding = EdgeInsets.zero,
    this.blur = 22,
    this.tintAlpha = 0.10,
    this.borderAlpha = 0.28,
    this.glowColor,
    this.glowAlpha = 0.20,
    this.elevation = 18,
    this.selected = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final double tintAlpha;
  final double borderAlpha;
  final Color? glowColor;
  final double glowAlpha;
  final double elevation;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final topAlpha = (selected ? 0.20 : 0.135) + tintAlpha * 0.5;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: topAlpha),
                Colors.white.withValues(alpha: tintAlpha * 0.35),
                Colors.white.withValues(alpha: tintAlpha * 0.9),
              ],
              stops: const [0.0, 0.48, 1.0],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: borderAlpha),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.26),
                blurRadius: elevation,
                offset: const Offset(0, 10),
              ),
              if (glowColor != null)
                BoxShadow(
                  color: glowColor!.withValues(alpha: glowAlpha),
                  blurRadius: 26,
                  spreadRadius: -4,
                ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
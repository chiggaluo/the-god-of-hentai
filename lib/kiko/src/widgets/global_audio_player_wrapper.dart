import 'package:flutter/material.dart';

/// 兼容旧的页面包裹层 API。
///
/// 迷你播放器现在由 App 根部的 [GlobalMiniPlayerShell] 统一负责，所有二级及
/// 更深页面都会在最底部显示同一个迷你播放器，不再由单个页面各自包裹一份。
class GlobalAudioPlayerWrapper extends StatelessWidget {
  final Widget child;
  final bool showMiniPlayer;

  /// 保留参数以兼容旧调用点。
  final bool suppressLiquidGlassMiniPlayer;

  const GlobalAudioPlayerWrapper({
    super.key,
    required this.child,
    this.showMiniPlayer = true,
    this.suppressLiquidGlassMiniPlayer = false,
  });

  @override
  Widget build(BuildContext context) => child;
}
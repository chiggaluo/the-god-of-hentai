import 'package:flutter/material.dart';

/// 根 Navigator 的 key：让位于 Navigator 之上的全局迷你播放器也能打开页面。
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
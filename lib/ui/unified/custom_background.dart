import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// 全局界面背景图：保存在应用支持目录，重启后自动恢复。
class CustomBackgroundNotifier extends StateNotifier<Uint8List?> {
  CustomBackgroundNotifier() : super(null) {
    _load();
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(
      '${dir.path}${Platform.pathSeparator}custom_app_background.jpg',
    );
  }

  Future<void> _load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;
      if (mounted) state = bytes;
    } catch (_) {
      // 读取失败时使用内置背景。
    }
  }

  Future<void> setBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return;
    state = bytes;
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {
      // 写入失败时本次会话仍保留新背景。
    }
  }

  Future<void> reset() async {
    state = null;
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 忽略删除失败。
    }
  }
}

final customBackgroundProvider =
    StateNotifierProvider<CustomBackgroundNotifier, Uint8List?>((ref) {
      return CustomBackgroundNotifier();
    });
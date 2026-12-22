import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

/// 内置默认软件名称；打包元数据未自定义时使用它。
const String defaultAppName = '亨泰之神';

/// 未经过 Riverpod 的全局缓存，供旧入口中的 [appName] getter 同步读取。
String currentAppDisplayName = defaultAppName;

class AppIdentityState {
  const AppIdentityState({this.customName = '', this.iconBytes});

  /// 用户自定义的名称；为空表示使用默认名称。
  final String customName;

  /// 用户自定义的应用图标 PNG 字节；为空表示使用内置品牌图标。
  final Uint8List? iconBytes;

  String get displayName {
    final trimmed = customName.trim();
    return trimmed.isEmpty ? defaultAppName : trimmed;
  }

  bool get hasCustomName => customName.trim().isNotEmpty;
  bool get hasCustomIcon => iconBytes != null && iconBytes!.isNotEmpty;
  bool get isCustomized => hasCustomName || hasCustomIcon;
}

Future<Directory> _identityDir() async {
  final dir = await getApplicationSupportDirectory();
  return dir;
}

Future<File> _metaFile() async {
  final dir = await _identityDir();
  return File('${dir.path}${Platform.pathSeparator}app_identity.json');
}

Future<File> _iconFile() async {
  final dir = await _identityDir();
  return File(
    '${dir.path}${Platform.pathSeparator}app_identity_icon.png',
  );
}

String _clipName(String raw) {
  final trimmed = raw.trim();
  if (trimmed.length <= 20) return trimmed;
  return trimmed.substring(0, 20).trim();
}

/// 读取上次保存的自定义名称与图标，供启动阶段在 runApp 之前调用。
Future<AppIdentityState> loadStoredAppIdentity() async {
  String customName = '';
  Uint8List? iconBytes;
  try {
    final meta = await _metaFile();
    if (await meta.exists()) {
      final decoded = jsonDecode(await meta.readAsString());
      if (decoded is Map) {
        customName = _clipName((decoded['name'] ?? '').toString());
      }
    }
  } catch (_) {
    // 元数据损坏时回退默认名称。
  }
  try {
    final icon = await _iconFile();
    if (await icon.exists()) {
      final bytes = await icon.readAsBytes();
      if (bytes.isNotEmpty) iconBytes = bytes;
    }
  } catch (_) {
    // 图标读取失败时回退内置图标。
  }
  final identity = AppIdentityState(
    customName: customName,
    iconBytes: iconBytes,
  );
  currentAppDisplayName = identity.displayName;
  return identity;
}

/// 将名称同步到应用切换器和桌面窗口标题。
///
/// iOS/Android 的主屏幕应用名与桌面图标由安装包元数据决定，普通应用
/// 无法在运行时改写；此处更新应用内展示、任务切换器名称和桌面标题。
Future<void> applyAppIdentityRuntime(AppIdentityState identity) async {
  currentAppDisplayName = identity.displayName;
  try {
    await SystemChrome.setApplicationSwitcherDescription(
      ApplicationSwitcherDescription(
        label: identity.displayName,
        primaryColor: 0xFF070B14,
      ),
    );
  } catch (_) {
    // 部分平台不支持应用切换器描述，忽略即可。
  }
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    try {
      await windowManager.setTitle(identity.displayName);
    } catch (_) {
      // 窗口尚未初始化或平台不支持时忽略。
    }
  }
}

class CustomAppIdentityNotifier extends StateNotifier<AppIdentityState> {
  CustomAppIdentityNotifier({AppIdentityState? initial})
    : super(initial ?? const AppIdentityState()) {
    if (initial == null) _load();
  }

  Future<void> _load() async {
    final identity = await loadStoredAppIdentity();
    if (!mounted) return;
    state = identity;
    await applyAppIdentityRuntime(identity);
  }

  Future<void> _persistName(String name) async {
    try {
      final meta = await _metaFile();
      if (name.isEmpty) {
        if (await meta.exists()) await meta.delete();
        return;
      }
      await meta.parent.create(recursive: true);
      await meta.writeAsString(jsonEncode({'name': name}), flush: true);
    } catch (_) {
      // 写入失败时本次会话仍保留新名称。
    }
  }

  Future<void> setName(String raw) async {
    final name = _clipName(raw);
    final next = AppIdentityState(customName: name, iconBytes: state.iconBytes);
    state = next;
    await applyAppIdentityRuntime(next);
    await _persistName(name);
  }

  Future<void> setIcon(Uint8List bytes) async {
    if (bytes.isEmpty) return;
    final next = AppIdentityState(
      customName: state.customName,
      iconBytes: bytes,
    );
    state = next;
    await applyAppIdentityRuntime(next);
    try {
      final icon = await _iconFile();
      await icon.parent.create(recursive: true);
      await icon.writeAsBytes(bytes, flush: true);
    } catch (_) {
      // 写入失败时本次会话仍保留新图标。
    }
  }

  Future<void> reset() async {
    final next = const AppIdentityState();
    state = next;
    await applyAppIdentityRuntime(next);
    try {
      final meta = await _metaFile();
      if (await meta.exists()) await meta.delete();
    } catch (_) {
      // 忽略删除失败。
    }
    try {
      final icon = await _iconFile();
      if (await icon.exists()) await icon.delete();
    } catch (_) {
      // 忽略删除失败。
    }
  }
}

final customAppIdentityProvider =
    StateNotifierProvider<CustomAppIdentityNotifier, AppIdentityState>((ref) {
      return CustomAppIdentityNotifier();
    });

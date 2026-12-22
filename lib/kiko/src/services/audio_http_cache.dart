import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 音声模块三站点的轻量两级缓存（内存 + 磁盘临时目录）。
///
/// 列表/详情 JSON 与 HTML 都按 URL/参数 key 缓存，Ttl 内直接命中；
/// 网络失败时允许回退到过期缓存，避免转圈或整页报错。
class AudioHttpCache {
  AudioHttpCache._();

  static final Map<String, _AudioCacheEntry> _memory = {};
  static Future<Directory>? _dirFuture;
  static bool _pruned = false;

  static Future<Directory> _dir() {
    return _dirFuture ??= () async {
      final base = await getTemporaryDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}audio_http_cache');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    }();
  }

  static String _hashKey(String key) {
    // 64 位 FNV-1a，足够避免文件名冲突且不依赖额外包。
    var hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode(key)) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return '${key.length}_${hash.toUnsigned(64).toRadixString(16)}';
  }

  static Future<File> _fileFor(String key) async {
    final dir = await _dir();
    return File('${dir.path}${Platform.pathSeparator}${_hashKey(key)}.txt');
  }

  /// 读取缓存文本。`ttl` 内视为新鲜；`allowStale` 允许回退到更旧的缓存。
  static Future<String?> readText(
    String key,
    Duration ttl, {
    bool allowStale = false,
    Duration maxStale = const Duration(days: 7),
  }) async {
    final now = DateTime.now();
    final mem = _memory[key];
    if (mem != null) {
      final age = now.difference(mem.savedAt);
      if (age <= ttl) return mem.value;
      if (allowStale && age <= maxStale) return mem.value;
    }
    try {
      final file = await _fileFor(key);
      if (!await file.exists()) return null;
      final stat = await file.stat();
      final age = now.difference(stat.modified);
      if (age > ttl && !(allowStale && age <= maxStale)) return null;
      final value = await file.readAsString();
      if (value.isEmpty) return null;
      _memory[key] = _AudioCacheEntry(value, stat.modified);
      return value;
    } catch (_) {
      return null;
    }
  }

  static Future<void> writeText(String key, String value) async {
    if (value.isEmpty || value.length > 6 * 1024 * 1024) return;
    final now = DateTime.now();
    _memory[key] = _AudioCacheEntry(value, now);
    try {
      final file = await _fileFor(key);
      await file.writeAsString(value, flush: false);
      if (!_pruned) {
        _pruned = true;
        unawaited(_prune(dir: await _dir()));
      }
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> readJson(
    String key,
    Duration ttl, {
    bool allowStale = false,
  }) async {
    final text = await readText(key, ttl, allowStale: allowStale);
    if (text == null) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  static Future<void> removeText(String key) async {
    _memory.remove(key);
    try {
      final file = await _fileFor(key);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<void> writeJson(String key, Map<String, dynamic> value) {
    return writeText(key, jsonEncode(value));
  }

  static Future<void> clear() async {
    _memory.clear();
    try {
      final dir = await _dir();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
    _dirFuture = null;
  }

  /// 目录超过约 80MB 时按修改时间清理旧文件，避免长期占用磁盘。
  static Future<void> _prune({required Directory dir}) async {
    try {
      final files = <(File, DateTime, int)>[];
      var total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        total += stat.size;
        files.add((entity, stat.modified, stat.size));
      }
      if (total < 80 * 1024 * 1024) return;
      files.sort((a, b) => a.$2.compareTo(b.$2));
      var remaining = total;
      for (final item in files) {
        if (remaining < 60 * 1024 * 1024) break;
        try {
          await item.$1.delete();
          remaining -= item.$3;
        } catch (_) {}
      }
    } catch (_) {}
  }
}

class _AudioCacheEntry {
  const _AudioCacheEntry(this.value, this.savedAt);

  final String value;
  final DateTime savedAt;
}
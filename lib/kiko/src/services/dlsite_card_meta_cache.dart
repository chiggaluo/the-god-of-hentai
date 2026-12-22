import 'dart:async';
import 'dart:convert';

import '../models/dlsite_work.dart';
import '../utils/rj_code_utils.dart';
import 'dlsite_api_service.dart';
import 'jasmr_database.dart';

/// Japanese ASMR 主页卡片用的 DLsite 元数据缓存。
///
/// 只缓存标题、社团、CV、类型标签；带本地持久化，限制并发，
/// 避免主页一次性向 DLsite 发出大量详情请求。
class DlsiteCardMetaCache {
  DlsiteCardMetaCache({this.maxConcurrent = 3});

  final int maxConcurrent;
  final Map<String, DlsiteCardMeta> _cache = {};
  final Map<String, Future<DlsiteCardMeta>> _inFlight = {};
  final List<Completer<void>> _waiters = [];
  int _active = 0;
  Future<void>? _loading;
  Timer? _saveTimer;
  bool _dirty = false;

  static const String _metaKey = 'dlsite_card_meta_cache_v1';

  static String? _key(String rawId) {
    return RjCodeUtils.extract(rawId) ?? RjCodeUtils.normalizeInput(rawId);
  }

  Future<void> _ensureLoaded() {
    if (_loading != null) return _loading!;
    final future = _load();
    _loading = future;
    return future;
  }

  Future<void> _load() async {
    try {
      final raw = await JasmrDatabase.instance.getMeta(_metaKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.value is! Map) continue;
            try {
              _cache['${entry.key}'] = DlsiteCardMeta.fromJson(
                Map<String, dynamic>.from(entry.value as Map),
              );
            } catch (_) {}
          }
        }
      }
    } catch (_) {
      // 缓存损坏时直接重新抓取。
    }
  }

  Future<void> _acquire() async {
    if (_active < maxConcurrent) {
      _active++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
  }

  void _release() {
    _active--;
    if (_waiters.isNotEmpty) {
      _active++;
      _waiters.removeAt(0).complete();
    }
  }

  void _markDirty() {
    _dirty = true;
    _saveTimer ??= Timer(const Duration(seconds: 2), _save);
  }

  Future<void> _save() async {
    _saveTimer = null;
    if (!_dirty) return;
    _dirty = false;
    try {
      await JasmrDatabase.instance.setMeta(
        _metaKey,
        jsonEncode({
          for (final entry in _cache.entries) entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {
      // 写入失败只影响下次启动的本地缓存命中。
    }
  }

  Future<DlsiteCardMeta> fetch(String rawId, DlsiteApiService api) async {
    final id = _key(rawId);
    if (id == null) {
      throw StateError('无法识别 RJ 号：$rawId');
    }
    await _ensureLoaded();
    final cached = _cache[id];
    if (cached != null) return cached;
    final existing = _inFlight[id];
    if (existing != null) return existing;

    final future = () async {
      await _acquire();
      try {
        final meta = await api.fetchCardMetaById(id);
        _cache[id] = meta;
        _markDirty();
        return meta;
      } finally {
        _release();
        _inFlight.remove(id);
      }
    }();
    _inFlight[id] = future;
    return future;
  }
}
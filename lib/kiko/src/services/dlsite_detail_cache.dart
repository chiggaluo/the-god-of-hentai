import 'dart:async';

import '../models/dlsite_work.dart';
import '../utils/rj_code_utils.dart';
import 'dlsite_api_service.dart';

/// DLsite 详情缓存：Japanese ASMR 列表和详情页会按 RJ 号抓取 DLsite 信息，
/// 同一作品只请求一次；限制并发，避免滚动列表时瞬时发出大量请求。
class DlsiteDetailCache {
  DlsiteDetailCache({this.maxConcurrent = 4});

  final int maxConcurrent;
  final Map<String, DlsiteWorkDetail> _cache = {};
  final Map<String, Future<DlsiteWorkDetail>> _inFlight = {};
  final List<Completer<void>> _waiters = [];
  int _active = 0;

  static String? _key(String rawId) {
    return RjCodeUtils.extract(rawId) ?? RjCodeUtils.normalizeInput(rawId);
  }

  DlsiteWorkDetail? getCached(String rawId) {
    final id = _key(rawId);
    if (id == null) return null;
    return _cache[id];
  }

  void invalidate(String rawId) {
    final id = _key(rawId);
    if (id == null) return;
    _cache.remove(id);
    _inFlight.remove(id);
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

  Future<DlsiteWorkDetail> fetch(String rawId, DlsiteApiService api) {
    final id = _key(rawId);
    if (id == null) {
      return Future.error(StateError('无法识别 RJ 号：$rawId'));
    }
    final cached = _cache[id];
    if (cached != null) return Future.value(cached);
    final existing = _inFlight[id];
    if (existing != null) return existing;

    final future = () async {
      await _acquire();
      try {
        final detail = await api.fetchWorkDetailById(id);
        _cache[id] = detail;
        return detail;
      } finally {
        _release();
        _inFlight.remove(id);
      }
    }();
    _inFlight[id] = future;
    return future;
  }
}
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'manga_models.dart';
import 'manga_network.dart';
import 'manga_store.dart';

/// 对齐 JHenTai 的图片加载思路：
/// 1. 缩略图统一走 `ehgt.org`（把 `s.exhentai.org` 域名替换掉，避免 EX 图片域名的额外跳转/鉴权）；
/// 2. 内存 LRU + 磁盘缓存（缓存时间读取网络设置中的“图片缓存时间”）；
/// 3. 并发度读取网络设置；
/// 4. 解码时按显示宽度缩放（`cacheWidth`），列表只解码缩略图尺寸，阅读器才解码原图。
class MangaImageLoader {
  MangaImageLoader._();

  static final MangaImageLoader instance = MangaImageLoader._();

  static const _maxMemoryEntries = 260;
  static const _maxMemoryBytes = 120 * 1024 * 1024;

  final LinkedHashMap<String, Uint8List> _memory = LinkedHashMap();
  final Map<String, Future<Uint8List>> _inflight = {};
  final LinkedHashMap<String, Future<ui.Image>> _decoded = LinkedHashMap();
  static const _maxDecodedEntries = 18;
  int _memoryBytes = 0;
  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue();
  String? _cacheDir;
  final Map<String, HttpClient> _clients = {};
  DateTime _lastProxyCacheAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _cachedProxy;

  String normalizeUrl(String raw) {
    final url = raw.trim();
    if (url.isEmpty) return url;
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    // JHenTai 对 EX 缩略图域名做同样的替换：s.exhentai.org -> ehgt.org
    final host = uri.host.toLowerCase();
    final normalized = host == 's.exhentai.org'
        ? uri.replace(host: 'ehgt.org')
        : uri;
    // 去掉 fragment 与常见缓存破坏参数，避免同一张图因为随机参数重复下载。
    final keep = <String, String>{};
    normalized.queryParameters.forEach((key, value) {
      final lower = key.toLowerCase();
      if (lower == '_' ||
          lower == 't' ||
          lower == 'ts' ||
          lower == 'rand' ||
          lower == 'cb' ||
          lower == 'v') {
        return;
      }
      keep[key] = value;
    });
    final cleaned = normalized.removeFragment();
    if (keep.isEmpty) {
      return Uri(
        scheme: cleaned.scheme,
        userInfo: cleaned.userInfo,
        host: cleaned.host,
        port: cleaned.hasPort ? cleaned.port : null,
        path: cleaned.path,
      ).toString();
    }
    return cleaned.replace(queryParameters: keep).toString();
  }

  Future<String?> _effectiveProxy(MangaSettingsSnapshot snap) async {
    final now = DateTime.now();
    if (now.difference(_lastProxyCacheAt) < const Duration(seconds: 12)) {
      return _cachedProxy;
    }
    _lastProxyCacheAt = now;
    try {
      _cachedProxy = await resolveEffectiveProxy(snap);
    } catch (_) {
      _cachedProxy = null;
    }
    return _cachedProxy;
  }

  HttpClient _pooledClient(
    MangaSettingsSnapshot snap, {
    required String? proxy,
    required bool direct,
  }) {
    final key = [
      direct ? 'direct' : 'auto',
      proxy ?? '',
      snap.perHostProxyRouting,
      snap.connectTimeoutMs,
      snap.cookiesHeader.hashCode,
    ].join('|');
    final pooled = _clients[key];
    if (pooled != null) return pooled;
    final concurrency = snap.imageConcurrency.clamp(2, 16);
    final client = HttpClient()
      ..connectionTimeout = Duration(
        milliseconds: snap.connectTimeoutMs.clamp(4000, 20000),
      )
      // 长期保留空闲连接，连续翻页/回滚时不再重复 DNS + TLS 握手。
      ..idleTimeout = const Duration(seconds: 90)
      ..maxConnectionsPerHost = concurrency
      ..autoUncompress = true;
    client.findProxy = (uri) {
      if (direct || proxy == null || proxy.isEmpty) return 'DIRECT';
      return proxyDirectiveFor(proxy, snap, uri.host);
    };
    if (_clients.length > 6) {
      final oldest = _clients.keys.first;
      _clients.remove(oldest)?.close(force: true);
    }
    _clients[key] = client;
    return client;
  }

  void resetNetworkPool() {
    for (final c in _clients.values) {
      c.close(force: true);
    }
    _clients.clear();
    _lastProxyCacheAt = DateTime.fromMillisecondsSinceEpoch(0);
    _cachedProxy = null;
  }

  void _putMemory(String key, Uint8List bytes) {
    final old = _memory.remove(key);
    if (old != null) _memoryBytes -= old.length;
    _memory[key] = bytes;
    _memoryBytes += bytes.length;
    while (_memory.length > _maxMemoryEntries ||
        _memoryBytes > _maxMemoryBytes) {
      final firstKey = _memory.keys.first;
      final removed = _memory.remove(firstKey)!;
      _memoryBytes -= removed.length;
    }
  }

  Uint8List? _getMemory(String key) {
    final v = _memory.remove(key);
    if (v == null) return null;
    _memory[key] = v;
    return v;
  }

  /// 同步读取已缓存的图片字节，供列表卡片首帧直接出图，避免先闪一下占位。
  Uint8List? peekMemory(String rawUrl) {
    final url = normalizeUrl(rawUrl);
    if (url.isEmpty) return null;
    return _getMemory(url);
  }

  int _hashUrl(String s) {
    var h = 0xcbf29ce484222325;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return h;
  }

  Future<Directory?> _getCacheDir() async {
    if (_cacheDir != null) return Directory(_cacheDir!);
    try {
      final base = await getTemporaryDirectory();
      final dir = Directory(
        '${base.path}${Platform.pathSeparator}manga_image_cache',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _cacheDir = dir.path;
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _readDisk(
    String key,
    String normalizedUrl,
    int expireMs,
  ) async {
    final dir = await _getCacheDir();
    if (dir == null) return null;
    final f = File(
      '${dir.path}${Platform.pathSeparator}${_hashUrl(key).toRadixString(16)}_${normalizedUrl.length}.img',
    );
    try {
      if (!f.existsSync()) return null;
      final stat = f.statSync();
      if (DateTime.now().difference(stat.modified).inMilliseconds > expireMs) {
        try {
          f.deleteSync();
        } catch (_) {}
        return null;
      }
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDisk(
    String key,
    String normalizedUrl,
    Uint8List bytes,
  ) async {
    final dir = await _getCacheDir();
    if (dir == null) return;
    final f = File(
      '${dir.path}${Platform.pathSeparator}${_hashUrl(key).toRadixString(16)}_${normalizedUrl.length}.img',
    );
    try {
      await f.writeAsBytes(bytes, flush: false);
    } catch (_) {}
  }

  Future<T> _limited<T>(Future<T> Function() task, int concurrency) async {
    while (_active >= concurrency) {
      final c = Completer<void>();
      _waiters.add(c);
      await c.future;
    }
    _active++;
    try {
      return await task();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      }
    }
  }

  /// 对齐 JHenTai `BasePageLogic.postHandleNewGalleries`：
  /// 列表返回后不等待，立刻把该页所有封面加入加载队列（内存 + 磁盘缓存）。
  /// 这样即使卡片还没滚进视口，图片也已经下载/解码好；真正显示时
  /// `peekMemory` 能直接取到字节，不再逐个转圈加载。
  Future<void> prefetchGalleries(Iterable<MangaGallery> galleries) async {
    final snap =
        JhentaiStore.instance.cachedSnapshot ??
        await JhentaiStore.instance.loadSnapshot();
    if (!snap.preloadGalleryCover) return;
    final urls = <String>[];
    final seen = <String>{};
    for (final gallery in galleries) {
      final url = normalizeUrl(gallery.coverUrl);
      if (url.isEmpty) continue;
      if (seen.add(url)) urls.add(url);
    }
    for (final url in urls) {
      // 与 JHenTai 相同：不 await，让所有封面并行排队（并发数由
      // MangaImageLoader 的信号量 / 网络设置控制），失败静默忽略，
      // 卡片真正显示时仍会自行重试。
      load(url).then<void>((_) {}, onError: (Object _, StackTrace __) {});
    }
  }

  Future<Uint8List> load(
    String rawUrl, {
    Map<String, String>? headers,
    bool force = false,
  }) async {
    final url = normalizeUrl(rawUrl);
    if (force) {
      await evict(url, clearInflight: true);
    }
    final cached = _getMemory(url);
    if (cached != null) return cached;
    final running = _inflight[url];
    if (running != null) return running;
    final future = _loadInternal(url, headers: headers);
    _inflight[url] = future;
    future.whenComplete(() => _inflight.remove(url)).ignore();
    return future;
  }

  /// 清理某张图片的内存缓存、进行中的请求与磁盘缓存。
  /// 阅读器点击失败刷新图标时使用，确保下一次真的是重新下载而不是复用旧结果。
  Future<void> evict(String rawUrl, {bool clearInflight = false}) async {
    final url = normalizeUrl(rawUrl);
    _memory.remove(url);
    if (clearInflight) {
      _inflight.remove(url);
    }
    try {
      final dir = await _getCacheDir();
      if (dir == null) return;
      final f = File(
        '${dir.path}${Platform.pathSeparator}${_hashUrl(url).toRadixString(16)}_${url.length}.img',
      );
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }

  Future<Uint8List> _loadInternal(
    String url, {
    Map<String, String>? headers,
  }) async {
    final snap =
        JhentaiStore.instance.cachedSnapshot ??
        await JhentaiStore.instance.loadSnapshot();
    final disk = await _readDisk(url, url, snap.imageCacheExpireMs);
    if (disk != null) {
      _putMemory(url, disk);
      return disk;
    }
    final bytes = await _limited(
      () => _download(url, headers, snap),
      snap.imageConcurrency,
    );
    _putMemory(url, bytes);
    unawaited(_writeDisk(url, url, bytes));
    return bytes;
  }

  Future<Uint8List> _download(
    String url,
    Map<String, String>? headers,
    MangaSettingsSnapshot snap,
  ) async {
    final proxy = await _effectiveProxy(snap);
    Object? proxyError;
    final attempts = (proxy != null && proxy.isNotEmpty) ? 2 : 1;
    for (var attempt = 0; attempt < attempts; attempt++) {
      final forceDirect = attempt == 1;
      final client = _pooledClient(snap, proxy: proxy, direct: forceDirect);
      try {
        final req = await client.getUrl(Uri.parse(url));
        final h =
            headers ??
            (JhentaiStore.instance.cachedSnapshot?.imageHeadersForUrl(url) ??
                const <String, String>{});
        h.forEach((k, v) => req.headers.set(k, v));
        req.headers.set(
          HttpHeaders.acceptHeader,
          'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
        );
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip, deflate');
        final resp = await req.close().timeout(const Duration(seconds: 25));
        if (resp.statusCode != HttpStatus.ok) {
          // 把响应体排空，连接才能继续复用；403/404 不重试也不回退直连。
          try {
            await resp.drain<void>();
          } catch (_) {}
          throw HttpException('HTTP ${resp.statusCode}', uri: Uri.parse(url));
        }
        final bytes = await consolidateHttpClientResponseBytes(resp);
        if (bytes.isEmpty)
          throw HttpException('empty image', uri: Uri.parse(url));
        return bytes;
      } on HttpException catch (e) {
        final status = e.message.startsWith('HTTP ')
            ? int.tryParse(e.message.substring(5))
            : null;
        if (status == 403 || status == 404 || status == 410) rethrow;
        proxyError ??= e;
      } on SocketException catch (e) {
        proxyError ??= e;
      } on HandshakeException catch (e) {
        proxyError ??= e;
      } on TimeoutException catch (e) {
        proxyError ??= e;
      } catch (e) {
        proxyError ??= e;
      }
    }
    throw proxyError ?? HttpException('download failed', uri: Uri.parse(url));
  }

  /// 解码后的 [ui.Image]，供雪碧图缩略图做局部裁剪绘制。
  /// 同一张雪碧图会被多张缩略图共享，所以这里按 URL 复用 Future，避免重复解码。
  Future<ui.Image> loadDecoded(String rawUrl) {
    final url = normalizeUrl(rawUrl);
    final existing = _decoded.remove(url);
    if (existing != null) {
      _decoded[url] = existing;
      return existing;
    }
    final future = load(url).then((bytes) async {
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        return frame.image;
      } finally {
        codec.dispose();
      }
    });
    _decoded[url] = future;
    while (_decoded.length > _maxDecodedEntries) {
      _decoded.remove(_decoded.keys.first);
    }
    future.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {
        if (identical(_decoded[url], future)) _decoded.remove(url);
      },
    );
    return future;
  }

  Future<void> clearDiskCache() async {
    final dir = await _getCacheDir();
    if (dir == null) return;
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
      _cacheDir = null;
    } catch (_) {}
  }

  int get memoryEntryCount => _memory.length;
}

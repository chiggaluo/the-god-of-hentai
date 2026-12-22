import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

/// Readest 内置的三个免登录翻译接口（均不需要 API Key）：
/// - Google Translate Web (`translate.googleapis.com/translate_a/single`)
/// - Azure Translator / Bing 免费网页后端 (`bing.com/ttranslatev3`)
/// - Yandex Translate Web (`translate.yandex.ru` + `translate.yandex.net`)
///
/// 这些接口与 Readest 的实现保持相同的请求参数和解析逻辑：
/// Google 单次约 1.2k 字符；Bing 单次上限 1000 个 UTF-16 代码单元；
/// Yandex 单次约 600 字符，会话 SID 有效期自动缓存复用到过期。

class ReadestTranslatorException implements Exception {
  const ReadestTranslatorException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 简单的并发闸门。Readest 对免费接口限制并发，避免触发 429。
class _AsyncGate {
  _AsyncGate(this.maxActive);

  final int maxActive;
  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() action) async {
    var acquired = false;
    if (_active < maxActive) {
      _active++;
      acquired = true;
    } else {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      // 槽位由释放方直接移交，醒来后不再自增 _active。
      await waiter.future;
    }
    try {
      return await action();
    } finally {
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      } else {
        _active--;
      }
      // 仅用于让静态分析知道 acquired 变量存在；不影响逻辑。
      assert(acquired || _active >= 0);
    }
  }
}

String _shortLang(String? code, {bool keepScript = false}) {
  final raw = (code ?? '').trim().toLowerCase();
  if (raw.isEmpty || raw == 'auto') return '';
  if (raw.startsWith('zh')) {
    if (!keepScript) return 'zh';
    final traditional =
        raw.contains('hant') ||
        raw.contains('tw') ||
        raw.contains('hk') ||
        raw.contains('mo') ||
        raw.contains('cht');
    return traditional ? 'zh-Hant' : 'zh-Hans';
  }
  final base = raw.split('-').first;
  return base;
}

String _googleLang(String? code) {
  final raw = (code ?? '').trim().toLowerCase();
  if (raw.isEmpty || raw == 'auto') return 'auto';
  if (raw.startsWith('zh')) {
    final traditional =
        raw.contains('hant') ||
        raw.contains('tw') ||
        raw.contains('hk') ||
        raw.contains('mo') ||
        raw.contains('cht');
    return traditional ? 'zh-TW' : 'zh-CN';
  }
  return raw.split('-').first;
}

/// 将长文本按句子边界切块，避免超过各免费接口的单次字符上限。
List<String> splitForReadest(
  String text, {
  required int maxChars,
  required int maxSentenceChars,
}) {
  if (text.isEmpty) return const <String>[];
  if (text.length <= maxChars) return <String>[text];

  final sentences = <String>[];
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    buffer.write(ch);
    if ('。！？.!?\n'.contains(ch)) {
      sentences.add(buffer.toString());
      buffer.clear();
    }
  }
  if (buffer.isNotEmpty) sentences.add(buffer.toString());

  final pieces = <String>[];
  for (final sentence in sentences) {
    if (sentence.length <= maxSentenceChars) {
      pieces.add(sentence);
      continue;
    }
    // 长句优先在逗号/分号/空格处切分；仍然超长时按硬上限切开。
    var rest = sentence;
    while (rest.length > maxSentenceChars) {
      var cut = -1;
      for (var i = maxSentenceChars; i >= maxSentenceChars ~/ 2; i--) {
        final c = rest[i - 1];
        if ('，,；;：:、 '.contains(c)) {
          cut = i;
          break;
        }
      }
      if (cut <= 0) cut = maxSentenceChars;
      pieces.add(rest.substring(0, cut));
      rest = rest.substring(cut);
    }
    if (rest.isNotEmpty) pieces.add(rest);
  }

  final chunks = <String>[];
  final current = StringBuffer();
  for (final piece in pieces) {
    if (current.isNotEmpty && current.length + piece.length > maxChars) {
      chunks.add(current.toString());
      current.clear();
    }
    current.write(piece);
  }
  if (current.isNotEmpty) chunks.add(current.toString());
  return chunks.isEmpty ? <String>[text] : chunks;
}

Dio _newDio() => Dio(
  BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 15),
    sendTimeout: const Duration(seconds: 10),
    followRedirects: true,
    maxRedirects: 6,
    validateStatus: (_) => true,
    responseType: ResponseType.plain,
  ),
);

String _decodeBody(dynamic data) {
  if (data == null) return '';
  if (data is String) return data;
  if (data is List<int>) return utf8.decode(data, allowMalformed: true);
  return data.toString();
}

dynamic _tryJsonDecode(String text) {
  try {
    return jsonDecode(text);
  } catch (_) {
    return null;
  }
}

// ============================================================================
// Readest Google Translate
// ============================================================================

class ReadestGoogleTranslator {
  ReadestGoogleTranslator({Dio? dio}) : _dio = dio ?? _newDio();

  final Dio _dio;
  final _AsyncGate _gate = _AsyncGate(4);

  /// 与 Readest 的 Google 免费接口并发上限一致。
  int get concurrency => 4;

  /// 提前完成到 translate.googleapis.com 的 TCP/TLS 握手，
  /// 避免第一轮批量翻译还要额外等待连接建立。
  Future<void> warmUp() async {
    try {
      await _dio.headUri<dynamic>(
        Uri.parse('https://translate.googleapis.com/'),
        options: Options(
          headers: {'User-Agent': _userAgent, 'Accept': '*/*'},
          followRedirects: false,
          receiveTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 5),
        ),
      );
    } catch (_) {}
  }

  static const _endpoint =
      'https://translate.googleapis.com/translate_a/single';
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  Future<String> translate(
    String text, {
    String? sourceLang,
    String targetLang = 'zh-CN',
    CancelToken? cancelToken,
  }) async {
    if (text.trim().isEmpty) return text;
    final from = _googleLang(sourceLang);
    final to = _googleLang(targetLang);
    final chunks = splitForReadest(text, maxChars: 1200, maxSentenceChars: 800);
    final out = await Future.wait([
      for (final chunk in chunks)
        chunk.trim().isEmpty
            ? Future.value(chunk)
            : _translateChunk(chunk, from, to, cancelToken: cancelToken),
    ]);
    return out.join();
  }

  Future<String> _translateChunk(
    String chunk,
    String from,
    String to, {
    CancelToken? cancelToken,
  }) {
    return _gate.run(() async {
      final uri = Uri.parse(_endpoint).replace(
        queryParameters: {
          'client': 'gtx',
          'dt': 't',
          'sl': from,
          'tl': to,
          'q': chunk,
        },
      );
      final response = await _dio.getUri<String>(
        uri,
        cancelToken: cancelToken,
        options: Options(headers: {'User-Agent': _userAgent, 'Accept': '*/*'}),
      );
      final status = response.statusCode ?? 0;
      final body = _decodeBody(response.data);
      if (status != 200) {
        throw ReadestTranslatorException('Readest Google 翻译失败：HTTP $status');
      }
      final data = _tryJsonDecode(body);
      if (data is List && data.isNotEmpty && data[0] is List) {
        final translated = (data[0] as List)
            .whereType<List>()
            .map((segment) => segment.isNotEmpty ? '${segment[0] ?? ''}' : '')
            .join();
        if (translated.trim().isNotEmpty) return translated;
        return chunk;
      }
      throw const ReadestTranslatorException('Readest Google 翻译响应格式异常');
    });
  }
}

// ============================================================================
// Readest Azure Translator (Bing Translate free web backend)
// ============================================================================

class _BingAuth {
  const _BingAuth({
    required this.ig,
    required this.iid,
    required this.key,
    required this.token,
    required this.expiresAt,
  });

  final String ig;
  final String iid;
  final String key;
  final String token;
  final DateTime expiresAt;
}

class ReadestAzureTranslator {
  ReadestAzureTranslator({Dio? dio}) : _dio = dio ?? _newDio();

  final Dio _dio;
  final _AsyncGate _gate = _AsyncGate(10);

  /// 与 Readest 原生端 Bing 免费接口并发上限一致。
  int get concurrency => 10;

  /// 提前获取 Bing 认证，避免第一段翻译额外等待认证页。
  Future<void> warmUp() async {
    await _getAuth();
  }

  static const _translatorUrl = 'https://www.bing.com/translator';
  static const _defaultTranslateUrl = 'https://www.bing.com/ttranslatev3';
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  _BingAuth? _cachedAuth;
  Future<_BingAuth>? _authInFlight;
  String _translateUrl = _defaultTranslateUrl;

  Future<_BingAuth> _getAuth({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedAuth != null &&
        _cachedAuth!.expiresAt.isAfter(DateTime.now())) {
      return _cachedAuth!;
    }
    final pending = _authInFlight;
    if (pending != null) return pending;
    final future = _fetchAuth(forceRefresh: forceRefresh);
    _authInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_authInFlight, future)) _authInFlight = null;
    }
  }

  Future<_BingAuth> _fetchAuth({required bool forceRefresh}) async {
    final response = await _gate.run(
      () => _dio.getUri<String>(
        Uri.parse(_translatorUrl),
        options: Options(
          headers: {
            'User-Agent': _userAgent,
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          },
        ),
      ),
    );
    final status = response.statusCode ?? 0;
    final html = _decodeBody(response.data);
    if (status != 200) {
      throw ReadestTranslatorException('Readest Bing 认证失败：HTTP $status');
    }
    final host = response.realUri.host;
    if (host == 'bing.com' || host.endsWith('.bing.com')) {
      _translateUrl = 'https://$host/ttranslatev3';
    } else {
      _translateUrl = _defaultTranslateUrl;
    }

    final abuse = RegExp(
      r'params_AbusePreventionHelper\s*=\s*\[\s*(\d+)\s*,\s*"([^"]+)"\s*,\s*(\d+)\s*\]',
    ).firstMatch(html);
    final ig = RegExp(r'IG\s*:\s*"([A-Fa-f0-9]+)"').firstMatch(html);
    final iid = RegExp(r'data-iid\s*=\s*"([^"]+)"').firstMatch(html);
    if (abuse == null || ig == null || iid == null) {
      throw const ReadestTranslatorException('Readest Bing 认证失败：无法解析翻译页参数');
    }
    final ttlMs = int.tryParse(abuse.group(3) ?? '') ?? 3600000;
    final expiresAt = DateTime.now().add(
      Duration(milliseconds: max(ttlMs - 60000, 0)),
    );
    final auth = _BingAuth(
      key: abuse.group(1) ?? '',
      token: abuse.group(2) ?? '',
      ig: ig.group(1) ?? '',
      iid: iid.group(1) ?? '',
      expiresAt: expiresAt,
    );
    if (auth.key.isEmpty || auth.token.isEmpty) {
      throw const ReadestTranslatorException('Readest Bing 认证失败：参数为空');
    }
    _cachedAuth = auth;
    return auth;
  }

  Future<String> translate(
    String text, {
    String? sourceLang,
    String targetLang = 'zh-Hans',
    CancelToken? cancelToken,
  }) async {
    if (text.trim().isEmpty) return text;
    final normalizedSource = _shortLang(sourceLang, keepScript: true);
    final from = normalizedSource.isEmpty ? 'auto-detect' : normalizedSource;
    final normalizedTarget = _shortLang(targetLang, keepScript: true);
    final to = normalizedTarget.isEmpty ? 'zh-Hans' : normalizedTarget;
    final chunks = splitForReadest(text, maxChars: 1000, maxSentenceChars: 700);
    final out = await Future.wait([
      for (final chunk in chunks)
        chunk.trim().isEmpty
            ? Future.value(chunk)
            : _translateChunk(chunk, from, to, cancelToken: cancelToken),
    ]);
    return out.join();
  }

  Future<String> _translateChunk(
    String chunk,
    String from,
    String to, {
    bool retryAuth = true,
    CancelToken? cancelToken,
  }) async {
    final auth = await _getAuth(
      forceRefresh: !retryAuth && _cachedAuth == null,
    );
    final query = Uri(
      queryParameters: {'isVertical': '1', 'IG': auth.ig, 'IID': auth.iid},
    ).query;
    final body = Uri(
      queryParameters: {
        'fromLang': from,
        'text': chunk,
        'to': to,
        'token': auth.token,
        'key': auth.key,
      },
    ).query;
    final response = await _gate.run(
      () => _dio.postUri<String>(
        Uri.parse('$_translateUrl?$query'),
        data: body,
        cancelToken: cancelToken,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            'User-Agent': _userAgent,
            'Referer': _translatorUrl,
            'Origin': 'https://www.bing.com',
          },
        ),
      ),
    );
    final status = response.statusCode ?? 0;
    final raw = _decodeBody(response.data);
    if (status != 200) {
      throw ReadestTranslatorException('Readest Bing 翻译失败：HTTP $status');
    }
    final data = _tryJsonDecode(raw);
    if (data is Map) {
      final statusCode = data['statusCode'];
      if (statusCode is num && statusCode != 200) {
        if (statusCode == 205 && retryAuth) {
          if (_cachedAuth?.token == auth.token) _cachedAuth = null;
          return _translateChunk(
            chunk,
            from,
            to,
            retryAuth: false,
            cancelToken: cancelToken,
          );
        }
        throw ReadestTranslatorException(
          'Readest Bing 翻译失败：statusCode $statusCode',
        );
      }
    }
    if (data is List && data.isNotEmpty && data[0] is Map) {
      final translations = (data[0] as Map)['translations'];
      if (translations is List && translations.isNotEmpty) {
        final first = translations[0];
        if (first is Map && first['text'] != null) {
          final result = '${first['text']}';
          if (result.trim().isNotEmpty) return result;
        }
      }
    }
    throw const ReadestTranslatorException('Readest Bing 翻译响应格式异常');
  }
}

// ============================================================================
// Readest Yandex Translate
// ============================================================================

class _YandexSession {
  const _YandexSession({required this.id, required this.expiresAt});
  final String id;
  final DateTime expiresAt;
}

class ReadestYandexTranslator {
  ReadestYandexTranslator({Dio? dio}) : _dio = dio ?? _newDio();

  final Dio _dio;
  final _AsyncGate _gate = _AsyncGate(3);
  final Random _random = Random();

  /// 与 Readest 的 Yandex 免费接口并发上限一致。
  int get concurrency => 3;

  /// 提前创建 Yandex 会话并预热翻译域名连接。
  ///
  /// Yandex 会话在 translate.yandex.ru、翻译请求在 translate.yandex.net，
  /// 两个域名都需要各自完成 TLS 握手；提前发一条极短预热请求可以把后续
  /// 真正翻译的等待时间明显降下来。
  Future<void> warmUp() async {
    await _getSession();
    await _translateChunk('hello', 'en', 'zh', retrySession: false);
  }

  static const _origin = 'https://translate.yandex.ru';
  static const _sessionUrl =
      'https://translate.yandex.ru/props/api/v1.0/sessions';
  static const _translateUrl =
      'https://translate.yandex.net/api/v1/tr.json/translate';
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/148.0.0.0 YaBrowser/26.6.0.0 Safari/537.36';

  _YandexSession? _cachedSession;
  Future<String>? _sessionInFlight;

  String _genYandexUid() {
    final high = 100000000 + _random.nextInt(900000000);
    final low = _random.nextInt(1000000000).toString().padLeft(9, '0');
    return '$high$low';
  }

  String _genYandexMetrikaUid() =>
      (DateTime.now().millisecondsSinceEpoch * 1000).toString();

  String _baseParams() => Uri(
    queryParameters: {
      'srv': 'tr-text',
      'yu': _genYandexUid(),
      'yum': _genYandexMetrikaUid(),
    },
  ).query;

  Map<String, String> get _headers => {
    'Content-Type': 'application/x-www-form-urlencoded',
    'User-Agent': _userAgent,
    'Origin': _origin,
    'Referer': '$_origin/',
  };

  Future<String> _createSession() async {
    final response = await _gate.run(
      () => _dio.postUri<String>(
        Uri.parse('$_sessionUrl?${_baseParams()}'),
        data: '',
        options: Options(headers: _headers),
      ),
    );
    final status = response.statusCode ?? 0;
    final raw = _decodeBody(response.data);
    if (status != 200) {
      throw ReadestTranslatorException('Readest Yandex 会话失败：HTTP $status');
    }
    final data = _tryJsonDecode(raw);
    final session = data is Map ? data['session'] : null;
    if (session is! Map) {
      throw const ReadestTranslatorException('Readest Yandex 会话响应格式异常');
    }
    final id = session['id'];
    final createdAt = session['creationTimestamp'];
    final maxAge = session['maxAge'];
    if (id is! String ||
        id.isEmpty ||
        createdAt is! num ||
        createdAt <= 0 ||
        maxAge is! num ||
        maxAge <= 0) {
      throw const ReadestTranslatorException('Readest Yandex 会话参数异常');
    }
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(
      ((createdAt + maxAge) * 1000).round(),
    );
    _cachedSession = _YandexSession(id: id, expiresAt: expiresAt);
    return id;
  }

  Future<String> _getSession() async {
    final cached = _cachedSession;
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.id;
    }
    final pending = _sessionInFlight;
    if (pending != null) return pending;
    final future = _createSession();
    _sessionInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_sessionInFlight, future)) _sessionInFlight = null;
    }
  }

  Future<String> translate(
    String text, {
    String? sourceLang,
    String targetLang = 'zh',
    CancelToken? cancelToken,
  }) async {
    if (text.trim().isEmpty) return text;
    final source = _shortLang(sourceLang);
    final target = _shortLang(targetLang);
    final to = target.isEmpty ? 'zh' : target;
    final chunks = splitForReadest(text, maxChars: 600, maxSentenceChars: 250);
    final out = await Future.wait([
      for (final chunk in chunks)
        chunk.trim().isEmpty
            ? Future.value(chunk)
            : _translateChunk(chunk, source, to, cancelToken: cancelToken),
    ]);
    return out.join();
  }

  Future<String> _translateChunk(
    String chunk,
    String source,
    String target, {
    bool retrySession = true,
    int rateLimitRetries = 2,
    CancelToken? cancelToken,
  }) async {
    final sid = await _getSession();
    final params = <String, String>{
      'srv': 'tr-text',
      'yu': _genYandexUid(),
      'yum': _genYandexMetrikaUid(),
      'sid': '$sid-5-0',
      'target_lang': target,
      'reason': 'paste',
      'format': 'text',
      'strategy': '0',
      'disable_cache': 'false',
      'ajax': '1',
    };
    if (source.isNotEmpty) params['source_lang'] = source;
    final query = Uri(queryParameters: params).query;
    final body = Uri(queryParameters: {'options': '0', 'text': chunk}).query;

    final response = await _gate.run(
      () => _dio.postUri<String>(
        Uri.parse('$_translateUrl?$query'),
        data: body,
        cancelToken: cancelToken,
        options: Options(headers: _headers),
      ),
    );
    final status = response.statusCode ?? 0;
    final raw = _decodeBody(response.data);
    final data = _tryJsonDecode(raw);
    if (status == 429 && rateLimitRetries > 0) {
      final retryAfter = int.tryParse(
        response.headers.value('retry-after') ?? '',
      );
      final waitMs = retryAfter != null && retryAfter >= 0
          ? min(retryAfter * 1000, 5000)
          : 1800;
      await Future<void>.delayed(Duration(milliseconds: waitMs));
      return _translateChunk(
        chunk,
        source,
        target,
        retrySession: retrySession,
        rateLimitRetries: rateLimitRetries - 1,
        cancelToken: cancelToken,
      );
    }
    final code = data is Map && data['code'] is num
        ? (data['code'] as num).toInt()
        : null;
    if (status != 200 || code != 200) {
      final sessionInvalid = code == 401 || code == 403;
      if (sessionInvalid && _cachedSession?.id == sid) {
        _cachedSession = null;
      }
      if (sessionInvalid && retrySession) {
        return _translateChunk(
          chunk,
          source,
          target,
          retrySession: false,
          rateLimitRetries: rateLimitRetries,
          cancelToken: cancelToken,
        );
      }
      final message = data is Map ? (data['message'] ?? data['error']) : null;
      throw ReadestTranslatorException(
        'Readest Yandex 翻译失败：HTTP $status${message == null ? '' : '（$message）'}',
      );
    }
    if (data is Map && data['text'] is List) {
      final joined = (data['text'] as List).map((e) => '$e').join();
      if (joined.trim().isNotEmpty) return joined;
      return chunk;
    }
    throw const ReadestTranslatorException('Readest Yandex 翻译响应格式异常');
  }
}

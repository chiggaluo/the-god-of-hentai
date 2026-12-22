import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'log_service.dart';

/// Google 2 翻译（translateHtml / wt_lib），与「英文书双语对照处理」工作流一致。
///
/// 相比旧版 `translate_a/single`，它对日文、长句和专有名词的处理更稳定。
class Google2Translator {
  static final _log = LogService.instance;
  static final String _endpoint =
      'https://translate-pa.googleapis.com/v1/translateHtml';
  static const String _apiKey = 'AIzaSyATBXajvzQLTDHEQbcpq0Ihe0vWDHmO520';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  final http.Client _client;
  final Duration timeout;

  Google2Translator({http.Client? client, this.timeout = const Duration(seconds: 30)})
    : _client = client ?? http.Client();

  static String normalizeSource(String? source) {
    final value = (source ?? 'auto').trim();
    if (value.isEmpty) return 'auto';
    final lower = value.toLowerCase();
    if (lower == 'zh-cn' || lower == 'zh_cn') return 'zh-CN';
    if (lower == 'zh-tw' || lower == 'zh_tw' || lower == 'zh-hant') {
      return 'zh-TW';
    }
    if (lower == 'zh' || lower == 'zh-hans' || lower == 'zh_cn') {
      return 'zh-CN';
    }
    return lower;
  }

  static String normalizeTarget(String? target) {
    final value = (target ?? 'zh-CN').trim();
    if (value.isEmpty) return 'zh-CN';
    final lower = value.toLowerCase();
    if (lower == 'zh' ||
        lower == 'zh-cn' ||
        lower == 'zh_cn' ||
        lower == 'zh-hans' ||
        lower == 'zh-hans-cn') {
      return 'zh-CN';
    }
    if (lower == 'zh-tw' ||
        lower == 'zh_tw' ||
        lower == 'zh-hk' ||
        lower == 'zh-hant') {
      return 'zh-TW';
    }
    return value;
  }

  /// 逐条翻译（用于通用 TranslationService）。
  Future<String> translate(
    String text, {
    String from = 'auto',
    String to = 'zh-CN',
  }) async {
    if (text.trim().isEmpty) return text;
    final results = await translateBatch(
      [text],
      from: from,
      to: to,
      allowPerItemFallback: false,
    );
    return results.isEmpty ? text : results.first;
  }

  /// 批量翻译，返回与输入等长的结果列表。
  Future<List<String>> translateBatch(
    List<String> texts, {
    String from = 'auto',
    String to = 'zh-CN',
    bool allowPerItemFallback = true,
  }) async {
    if (texts.isEmpty) return const [];
    final payloadTexts = [
      for (final text in texts) text.isEmpty ? ' ' : text,
    ];

    try {
      final result = await _request(payloadTexts, from: from, to: to);
      if (result.length == texts.length) {
        return [
          for (var i = 0; i < texts.length; i++)
            texts[i].trim().isEmpty ? texts[i] : result[i],
        ];
      }
      throw StateError(
        'Google2 返回数量不匹配：期望 ${texts.length}，实际 ${result.length}',
      );
    } catch (e) {
      _log.captureOutput('Google2 batch translate failed: $e');
      if (!allowPerItemFallback || texts.length == 1) {
        rethrow;
      }
      // 批量失败时逐条回退，避免一个异常条目导致整段标签全部翻译失败。
      final out = <String>[];
      for (final text in texts) {
        if (text.trim().isEmpty) {
          out.add(text);
          continue;
        }
        try {
          final single = await _request([text], from: from, to: to);
          out.add(single.isNotEmpty ? single.first : text);
        } catch (_) {
          out.add(text);
        }
      }
      return out;
    }
  }

  Future<List<String>> _request(
    List<String> texts, {
    required String from,
    required String to,
  }) async {
    final body = jsonEncode([
      [texts, normalizeSource(from), normalizeTarget(to)],
      'wt_lib',
    ]);
    final headers = {
      'Content-Type': 'application/json+protobuf',
      'X-Goog-API-Key': _apiKey,
      'User-Agent': _userAgent,
      'Origin': 'https://kiss-translator.rayjar.com',
      'Referer': 'https://kiss-translator.rayjar.com/',
    };

    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _client
            .post(
              Uri.parse(_endpoint),
              headers: headers,
              body: utf8.encode(body),
            )
            .timeout(timeout);
        if (response.statusCode != 200) {
          throw StateError(
            'Google2 HTTP ${response.statusCode}: '
            '${utf8.decode(response.bodyBytes, allowMalformed: true)}',
          );
        }
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is List && decoded.isNotEmpty && decoded.first is List) {
          return (decoded.first as List)
              .map((item) => '$item')
              .toList(growable: false);
        }
        throw StateError('Google2 响应格式异常：$decoded');
      } catch (e) {
        lastError = e;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      }
    }
    throw StateError('Google2 翻译失败：$lastError');
  }
}
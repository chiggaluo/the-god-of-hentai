import 'dart:async';
import 'dart:ui';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:translator/translator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'youdao_translator.dart';
import 'microsoft_translator.dart';
import 'llm_translator.dart';
import 'google2_translator.dart';
import 'readest_translators.dart';
import 'log_service.dart';
import '../providers/settings_provider.dart';

final _log = LogService.instance;

class TranslationService {
  static final TranslationService _instance = TranslationService._internal();
  factory TranslationService() => _instance;
  TranslationService._internal() : _customTranslate = null;

  @visibleForTesting
  TranslationService.forTesting(this._customTranslate);
  final Future<String> Function(String text)? _customTranslate;

  final GoogleTranslator _googleTranslator = GoogleTranslator();
  final Google2Translator _google2Translator = Google2Translator();
  final ReadestGoogleTranslator _readestGoogleTranslator =
      ReadestGoogleTranslator();
  final ReadestAzureTranslator _readestAzureTranslator =
      ReadestAzureTranslator();
  final ReadestYandexTranslator _readestYandexTranslator =
      ReadestYandexTranslator();
  final YoudaoTranslator _youdaoTranslator = YoudaoTranslator();
  final MicrosoftTranslator _microsoftTranslator = MicrosoftTranslator();
  final LLMTranslator _llmTranslator = LLMTranslator();
  // v3：Google 翻译已切换为 Google2（translateHtml），旧缓存不再复用。
  static const String _cachePrefix = 'translation_cache_v3_';

  Locale _getEffectiveLocaleFromPreferences(SharedPreferences prefs) {
    final language = prefs.getString('locale_language');
    if (language == null) {
      return PlatformDispatcher.instance.locale;
    }
    final script = prefs.getString('locale_script');
    return script != null
        ? Locale.fromSubtags(languageCode: language, scriptCode: script)
        : Locale(language);
  }

  _TranslationLanguageConfig _getLanguageConfig(
    SharedPreferences prefs,
    String selectedSource,
  ) {
    final appLocale = _getEffectiveLocaleFromPreferences(prefs);
    final preferences = TranslationLanguagePreferences(
      targetLanguage: TranslationTargetLanguage.fromValue(
        prefs.getString(
          TranslationLanguagePreferencesNotifier.keyTargetLanguage,
        ),
      ),
      customTargetLanguage:
          prefs.getString(
            TranslationLanguagePreferencesNotifier.keyCustomTargetLanguage,
          ) ??
          '',
    );

    return _TranslationLanguageConfig(
      preferences: preferences,
      allowCustomLanguage: selectedSource == TranslationSource.llm.value,
      targetLocale: preferences.targetLanguage.resolveLocale(appLocale),
    );
  }

  /// 判断 locale 是否是繁体中文
  bool _isTraditionalChinese(Locale locale) {
    return locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
  }

  /// 获取 Google Translate 目标语言代码
  String _googleTargetLang(Locale locale) {
    if (locale.languageCode == 'zh') {
      return _isTraditionalChinese(locale) ? 'zh-tw' : 'zh-cn';
    }
    return locale.languageCode;
  }

  /// 获取有道翻译目标语言代码
  String _youdaoTargetLang(Locale locale) {
    if (locale.languageCode == 'zh') {
      return _isTraditionalChinese(locale) ? 'zh-CHT' : 'zh-CHS';
    }
    return locale.languageCode;
  }

  /// 获取 Microsoft 翻译目标语言代码
  String _microsoftTargetLang(Locale locale) {
    if (locale.languageCode == 'zh') {
      return _isTraditionalChinese(locale) ? 'zh-Hant' : 'zh-Hans';
    }
    return locale.languageCode;
  }

  /// 获取 Yandex 翻译目标语言代码（与 Readest 一致，中文统一为 zh）。
  String _yandexTargetLang(Locale locale) {
    if (locale.languageCode == 'zh') return 'zh';
    return locale.languageCode;
  }

  String get _defaultSourceValue => TranslationSource.defaultSource.value;

  /// 获取 LLM 翻译目标语言名称
  static String llmTargetLanguageName(Locale locale) {
    final isTraditional =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    switch (locale.languageCode) {
      case 'zh':
        return isTraditional
            ? 'Traditional Chinese (zh-TW)'
            : 'Simplified Chinese (zh-CN)';
      case 'en':
        return 'English';
      case 'ja':
        return 'Japanese';
      case 'ru':
        return 'Russian';
      default:
        return locale.languageCode;
    }
  }

  /// 获取 LLM 默认 prompt（基于当前 locale）
  static String getDefaultLLMPrompt(
    Locale locale, {
    String? sourceLanguageName,
    String? targetLanguageName,
  }) {
    final langName = targetLanguageName ?? llmTargetLanguageName(locale);
    final sourceInstruction = sourceLanguageName == null
        ? ''
        : ' from $sourceLanguageName';
    return 'You are a professional translator. Translate the following text$sourceInstruction into $langName. Output ONLY the translated text without any explanations, notes, or markdown code blocks.';
  }

  static bool isGeneratedDefaultLLMPrompt(String prompt) {
    final trimmed = prompt.trim();
    return trimmed.startsWith(
          'You are a professional translator. Translate the following text',
        ) &&
        trimmed.contains(' into ') &&
        trimmed.endsWith(
          'Output ONLY the translated text without any explanations, notes, or markdown code blocks.',
        );
  }

  /// 获取当前 locale 对应的默认 LLM prompt
  Future<String> getDefaultLLMPromptForCurrentLocale() async {
    final prefs = await SharedPreferences.getInstance();
    final selectedSource =
        prefs.getString('translation_source') ?? _defaultSourceValue;
    final languageConfig = _getLanguageConfig(prefs, selectedSource);
    return getDefaultLLMPrompt(
      languageConfig.targetLocale,
      sourceLanguageName: languageConfig.llmSourceLanguageName(null),
      targetLanguageName: languageConfig.llmTargetLanguageName(),
    );
  }

  Future<Locale?> targetLocale() async {
    final prefs = await SharedPreferences.getInstance();
    final source = prefs.getString('translation_source') ?? _defaultSourceValue;
    final config = _getLanguageConfig(prefs, source);
    return config.llmTargetLanguageName() == null ? config.targetLocale : null;
  }

  /// 阅读器内嵌浏览器翻译时使用的配置（主要用于缓存键与界面显示）。
  ///
  /// Google / Azure / Yandex 统一走 Dart 原生请求，不再由 WebView 直连，
  /// 因此这里只需要把所选引擎和对应目标语言同步给阅读器 JS。
  Future<Map<String, String>> readerTranslationConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final source = prefs.getString('translation_source') ?? _defaultSourceValue;
    final config = _getLanguageConfig(prefs, source);
    final targetLang = switch (source) {
      'readest_yandex' => _yandexTargetLang(config.targetLocale),
      'readest_azure' => _microsoftTargetLang(config.targetLocale),
      _ => _googleTargetLang(config.targetLocale),
    };
    return {'provider': source, 'sourceLang': '', 'targetLang': targetLang};
  }

  final _pending = <String, Future<String>>{};

  /// 跨批翻译期间切换服务或语言时，停止后续请求，避免合并不同设置的译文。
  Future<bool Function()> captureSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final settings = _settingsIdentity(prefs);
    return () => _settingsIdentity(prefs) == settings;
  }

  String _settingsIdentity(SharedPreferences prefs, {String? sourceOverride}) {
    final source =
        sourceOverride ??
        prefs.getString('translation_source') ??
        _defaultSourceValue;
    final config = _getLanguageConfig(prefs, source);
    return jsonEncode([
      source,
      config.cacheTargetLang(),
      if (source == 'llm') ...[
        prefs.getString(LLMSettingsNotifier.apiUrlPreferenceKey),
        prefs.getString(LLMSettingsNotifier.apiProtocolPreferenceKey),
        prefs.getString(LLMSettingsNotifier.modelPreferenceKey),
        prefs.getString(LLMSettingsNotifier.promptPreferenceKey),
      ],
    ]);
  }

  /// 翻译文本到应用当前语言
  Future<String> translate(
    String text, {
    String? sourceLang,

    /// 指定翻译来源；例如简介翻译固定使用 Google，避免跟随用户全局设置切换。
    String? forceSource,
    bool Function(String)? validate,
    bool Function()? shouldCache,
    bool Function()? settingsUnchanged,

    /// EPUB 阅读器使用的快速路径：不做耗时串行回退；
    /// Azure/Yandex 慢时并行竞速最快的 Readest Google 免费接口。
    bool fastMode = false,
  }) async {
    if (text.trim().isEmpty) return text;
    final prefs = await SharedPreferences.getInstance();
    final source =
        forceSource ??
        prefs.getString('translation_source') ??
        _defaultSourceValue;
    final config = _getLanguageConfig(prefs, source);
    final identity = jsonEncode([
      _settingsIdentity(prefs, sourceOverride: source),
      config.cacheSourceLang(sourceLang),
      text,
    ]);
    final key = '${_cachePrefix}v2_${sha256.convert(utf8.encode(identity))}';
    String acceptResult(String result) {
      if (result.trim().isEmpty ||
          result.trimLeft().startsWith('Error:') ||
          (validate != null && !validate(result))) {
        throw const FormatException('翻译服务返回的内容无效');
      }
      return result;
    }

    final inFlight = _pending[key];
    if (inFlight != null) return acceptResult(await inFlight);

    final cached = await _getCachedTranslation(key);
    if (settingsUnchanged?.call() == false) {
      throw StateError('翻译设置已更改，请重试');
    }
    if (cached != null && (validate == null || validate(cached))) return cached;

    // 同一字幕可由播放页和悬浮窗重复触发加载。共享进行中的请求，
    // 每个调用方仍按自己的段落结构校验结果。
    final pending = _pending.putIfAbsent(
      key,
      () => _request(text, sourceLang, source, config, fastMode: fastMode),
    );
    try {
      final result = acceptResult(await pending);
      // 落盘缓存不阻塞译文回填：JS 端已有内存/本地缓存，先把译文显示出来。
      if (text.trim() != result.trim() && (shouldCache?.call() ?? true)) {
        unawaited(_cacheTranslation(key, result));
      }
      return result;
    } finally {
      if (identical(_pending[key], pending)) _pending.remove(key);
    }
  }

  /// EPUB 阅读器批量翻译：把同一时间到达的短段落合并成少量长请求，
  /// 显著减少 HTTP 往返次数。若合并后的换行分段数量与原文不一致，
  /// 会安全回退为逐段翻译，避免译文错位。
  Future<List<({String? text, Object? error})>> translateReaderBatch(
    List<String> texts,
  ) async {
    if (texts.isEmpty) return const [];
    final prefs = await SharedPreferences.getInstance();
    final source = prefs.getString('translation_source') ?? _defaultSourceValue;
    final limits = switch (source) {
      'readest_yandex' => (maxChars: 500, maxItems: 6),
      'readest_google' => (maxChars: 1000, maxItems: 6),
      'readest_azure' => (maxChars: 900, maxItems: 6),
      _ => null,
    };
    if (limits == null) {
      final results = <({String? text, Object? error})>[];
      for (var start = 0; start < texts.length; start += 8) {
        final end = start + 8 > texts.length ? texts.length : start + 8;
        results.addAll(
          await Future.wait(
            texts.sublist(start, end).map(_translateReaderItem),
          ),
        );
      }
      return results;
    }
    if (texts.length == 1) return [await _translateReaderItem(texts.first)];
    final maxChars = limits.maxChars;
    final maxItems = limits.maxItems;

    final normalized = texts
        .map((text) => text.replaceAll(RegExp(r'\s*\n+\s*'), ' ').trim())
        .toList(growable: false);
    final groups = <List<int>>[];
    var current = <int>[];
    var currentLength = 0;
    for (var i = 0; i < texts.length; i++) {
      final extra = normalized[i].length + (current.isEmpty ? 0 : 1);
      if (current.isNotEmpty &&
          (current.length >= maxItems || currentLength + extra > maxChars)) {
        groups.add(current);
        current = <int>[];
        currentLength = 0;
      }
      current.add(i);
      currentLength += normalized[i].length + (current.length == 1 ? 0 : 1);
    }
    if (current.isNotEmpty) groups.add(current);

    final results = List<({String? text, Object? error})?>.filled(
      texts.length,
      null,
    );
    final groupResults = await Future.wait(
      groups.map(
        (indices) => _translateReaderGroup(indices, texts, normalized),
      ),
    );
    for (var g = 0; g < groups.length; g++) {
      final indices = groups[g];
      final items = groupResults[g];
      for (var i = 0; i < indices.length; i++) {
        results[indices[i]] = items[i];
      }
    }
    return results
        .map((item) => item ?? (text: null, error: StateError('翻译结果缺失')))
        .toList(growable: false);
  }

  Future<List<({String? text, Object? error})>> _translateReaderGroup(
    List<int> indices,
    List<String> texts,
    List<String> normalized,
  ) async {
    if (indices.length == 1) {
      return [await _translateReaderItem(texts[indices.first])];
    }
    final joined = indices.map((i) => normalized[i]).join('\n');
    try {
      final translated = await translate(
        joined,
        fastMode: true,
        shouldCache: () => false,
      );
      final parts = translated
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList(growable: false);
      if (parts.length == indices.length) {
        return [for (final part in parts) (text: part, error: null)];
      }
    } catch (_) {
      // 合并请求失败或分段不可靠时，逐段回退保证每段都能独立显示/报错。
    }
    return Future.wait(indices.map((i) => _translateReaderItem(texts[i])));
  }

  Future<({String? text, Object? error})> _translateReaderItem(
    String text,
  ) async {
    if (text.trim().isEmpty) return (text: '', error: null);
    try {
      final result = await translate(text, fastMode: true);
      return (text: result, error: null);
    } catch (e) {
      return (text: null, error: e);
    }
  }

  Future<String> _request(
    String text,
    String? sourceLang,
    String source,
    _TranslationLanguageConfig config, {
    bool fastMode = false,
  }) async {
    if (_customTranslate != null) {
      return _customTranslate(text);
    }
    // 对照 Readest：只使用当前选中的翻译源，失败立即返回错误，
    // 不再串行尝试 Google2 → 有道 → Microsoft（旧接口超时会让 UI 长时间卡在“正在翻译”）。
    if (fastMode &&
        (source == 'readest_google' ||
            source == 'readest_azure' ||
            source == 'readest_yandex')) {
      return _raceReaderFast(text, sourceLang, source, config);
    }
    return _translateSingleTimed(text, sourceLang, source, config);
  }

  String _sourceLabel(String source) {
    switch (source) {
      case 'readest_google':
        return 'Readest Google';
      case 'readest_azure':
        return 'Readest Bing';
      case 'readest_yandex':
        return 'Readest Yandex';
      case 'google':
        return 'Google 2';
      case 'youdao':
        return 'Youdao';
      case 'microsoft':
        return 'Microsoft';
      case 'llm':
        return 'LLM 翻译';
      default:
        return source;
    }
  }

  Duration _timeoutForSource(String source, {bool fastMode = false}) {
    switch (source) {
      case 'llm':
        return const Duration(seconds: 90);
      case 'readest_google':
        return const Duration(seconds: 15);
      case 'readest_azure':
        return const Duration(seconds: 25);
      case 'readest_yandex':
        // Yandex 需要先后访问 .ru（会话）与 .net（翻译）两个域名；直连网络下
        // 仅两处 TLS 建连就可能超过 12 秒，阅读器快速路径给足首段握手时间，
        // 会话建立后的后续段落会复用连接，速度恢复正常。
        return Duration(seconds: fastMode ? 35 : 25);
      default:
        return const Duration(seconds: 20);
    }
  }

  Future<String> _translateSingleTimed(
    String text,
    String? sourceLang,
    String source,
    _TranslationLanguageConfig config, {
    bool fastMode = false,
    CancelToken? cancelToken,
  }) async {
    try {
      final result = await _translateSingle(
        text,
        sourceLang,
        source,
        config,
        cancelToken: cancelToken,
      ).timeout(_timeoutForSource(source, fastMode: fastMode));
      if (result.trim().isEmpty) {
        throw const FormatException('翻译服务返回空结果');
      }
      return result;
    } on TimeoutException {
      if (cancelToken != null && !cancelToken.isCancelled) {
        cancelToken.cancel('translate_timeout');
      }
      throw ReadestTranslatorException('${_sourceLabel(source)} 翻译超时');
    } catch (e) {
      _log.captureOutput('Translation source $source failed: $e');
      rethrow;
    }
  }

  static const _readerFallbackOrder = [
    'readest_yandex',
    'readest_google',
    'readest_azure',
  ];

  /// 阅读器快速模式：先请求当前选中的引擎，失败或等待过久时依次对冲其余
  /// Readest 免费引擎，谁先成功用谁。
  ///
  /// 这样即使某个引擎被当前网络阻断（例如 Bing 返回 401、Google 返回 429），
  /// 也不会卡住整段翻译；首段 Yandex 握手较慢时也能自动由 Google 兜底。
  Future<String> _raceReaderFast(
    String text,
    String? sourceLang,
    String source,
    _TranslationLanguageConfig config,
  ) {
    final chain = <String>[source];
    for (final fallback in _readerFallbackOrder) {
      if (fallback != source && !chain.contains(fallback)) chain.add(fallback);
    }
    final completer = Completer<String>();
    final cancelTokens = <CancelToken>[];
    var pending = 0;
    var nextIndex = 0;
    Object? lastError;
    Timer? hedgeTimer;
    Timer? hardTimer;

    void stopTimers() {
      hedgeTimer?.cancel();
      hardTimer?.cancel();
    }

    void cancelRemaining() {
      for (final token in cancelTokens) {
        if (!token.isCancelled) token.cancel('hedge_finished');
      }
    }

    void finishError() {
      if (completer.isCompleted || pending > 0) return;
      stopTimers();
      cancelRemaining();
      completer.completeError(
        lastError ?? ReadestTranslatorException('翻译失败，请检查网络节点'),
      );
    }

    late void Function() attemptNext;

    void scheduleHedge() {
      hedgeTimer?.cancel();
      if (nextIndex >= chain.length || completer.isCompleted) return;
      final delay = chain.first == 'readest_yandex' && nextIndex == 1
          ? const Duration(milliseconds: 2200)
          : const Duration(milliseconds: 900);
      hedgeTimer = Timer(delay, () {
        if (completer.isCompleted || nextIndex >= chain.length) return;
        attemptNext();
      });
    }

    attemptNext = () {
      if (completer.isCompleted || nextIndex >= chain.length) return;
      final src = chain[nextIndex++];
      final cancelToken = CancelToken();
      cancelTokens.add(cancelToken);
      pending++;
      _translateSingleTimed(
        text,
        sourceLang,
        src,
        config,
        fastMode: true,
        cancelToken: cancelToken,
      ).then(
        (result) {
          pending--;
          if (completer.isCompleted) return;
          stopTimers();
          // 胜出的引擎返回后，立即中止其它还在路上的对冲请求，
          // 避免失败引擎继续占用并发闸门和免费接口配额。
          cancelRemaining();
          completer.complete(result);
        },
        onError: (Object error) {
          pending--;
          lastError = error;
          if (completer.isCompleted) return;
          if (nextIndex < chain.length) attemptNext();
          if (pending == 0) finishError();
        },
      );
      if (pending == 1) scheduleHedge();
    };

    attemptNext();
    hardTimer = Timer(const Duration(seconds: 48), () {
      if (completer.isCompleted) return;
      stopTimers();
      cancelRemaining();
      completer.completeError(
        lastError ?? ReadestTranslatorException('翻译超时，请检查网络节点'),
      );
    });
    return completer.future;
  }

  String? _warmedSource;
  DateTime? _warmedAt;
  String? _warmUpInFlightSource;
  Future<void>? _warmUpInFlight;

  /// 打开阅读器/切换翻译开关时预热当前源的认证（Bing）或会话（Yandex）。
  /// 同一翻译源短时间内只预热一次；切换引擎或失败后会重新预热。
  Future<void> warmUp({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final source = prefs.getString('translation_source') ?? _defaultSourceValue;
    if (source != 'readest_google' &&
        source != 'readest_azure' &&
        source != 'readest_yandex') {
      return;
    }
    if (!force &&
        _warmedSource == source &&
        _warmedAt != null &&
        DateTime.now().difference(_warmedAt!) < const Duration(minutes: 5)) {
      return;
    }
    if (_warmUpInFlightSource == source && _warmUpInFlight != null) {
      return _warmUpInFlight!;
    }
    final future = _doWarmUp(source);
    _warmUpInFlightSource = source;
    _warmUpInFlight = future;
    try {
      await future;
      _warmedSource = source;
      _warmedAt = DateTime.now();
    } catch (e) {
      _warmedSource = null;
      _log.captureOutput('Translation warmUp failed: $e');
    } finally {
      if (identical(_warmUpInFlight, future)) {
        _warmUpInFlight = null;
        _warmUpInFlightSource = null;
      }
    }
  }

  Future<void> _doWarmUp(String source) async {
    switch (source) {
      case 'readest_google':
        await _readestGoogleTranslator.warmUp();
      case 'readest_azure':
        await _readestAzureTranslator.warmUp();
      case 'readest_yandex':
        await _readestYandexTranslator.warmUp();
    }
  }

  Future<String> _translateSingle(
    String text,
    String? sourceLang,
    String source,
    _TranslationLanguageConfig config, {
    CancelToken? cancelToken,
  }) async {
    final targetLocale = config.targetLocale;
    switch (source) {
      case 'readest_google':
        return _readestGoogleTranslator.translate(
          text,
          sourceLang: sourceLang,
          targetLang: _googleTargetLang(targetLocale),
          cancelToken: cancelToken,
        );
      case 'readest_azure':
        return _readestAzureTranslator.translate(
          text,
          sourceLang: sourceLang,
          targetLang: _microsoftTargetLang(targetLocale),
          cancelToken: cancelToken,
        );
      case 'readest_yandex':
        return _readestYandexTranslator.translate(
          text,
          sourceLang: sourceLang,
          targetLang: _yandexTargetLang(targetLocale),
          cancelToken: cancelToken,
        );
      case 'youdao':
        return _youdaoTranslator.translate(
          text,
          sourceLang: config.youdaoSourceLang(sourceLang),
          targetLang: _youdaoTargetLang(targetLocale),
        );
      case 'microsoft':
        return _microsoftTranslator.translate(
          text,
          sourceLang: config.microsoftSourceLang(sourceLang),
          targetLang: _microsoftTargetLang(targetLocale),
        );
      case 'llm':
        return _llmTranslator.translate(
          text,
          sourceLang: config.llmSourceLanguageName(sourceLang),
          locale: targetLocale,
          sourceLanguageName: config.llmSourceLanguageName(sourceLang),
          targetLanguageName: config.llmTargetLanguageName(),
        );
      case 'google':
      default:
        return _google2Translator.translate(
          text,
          from: config.googleSourceLang(sourceLang),
          to: _googleTargetLang(targetLocale),
        );
    }
  }

  /// 批量翻译
  Future<List<String>> translateBatch(
    List<String> texts, {
    String? sourceLang,
  }) async {
    if (texts.isEmpty) return [];

    // 获取并发设置：对照 Readest 各免费接口的并发闸门
    final prefs = await SharedPreferences.getInstance();
    final source = prefs.getString('translation_source') ?? _defaultSourceValue;
    int concurrency;
    switch (source) {
      case 'llm':
        concurrency = LLMSettings.normalizeConcurrency(
          prefs.getInt('llm_settings_concurrency'),
        );
        break;
      case 'readest_google':
        concurrency = _readestGoogleTranslator.concurrency;
        break;
      case 'readest_azure':
        concurrency = _readestAzureTranslator.concurrency;
        break;
      case 'readest_yandex':
        concurrency = _readestYandexTranslator.concurrency;
        break;
      case 'google':
        concurrency = 4;
        break;
      default:
        concurrency = 3;
    }

    final results = List<String>.filled(texts.length, '');
    int currentIndex = 0;

    Future<void> worker() async {
      while (true) {
        int index;
        if (currentIndex >= texts.length) return;
        index = currentIndex++;

        try {
          final translated = await translate(
            texts[index],
            sourceLang: sourceLang,
          );
          results[index] = translated;
        } catch (e) {
          _log.captureOutput('Translation batch item $index failed: $e');
          results[index] = texts[index];
        }
      }
    }

    final workers = List.generate(concurrency, (_) => worker());
    await Future.wait(workers);

    return results;
  }

  /// 分块翻译长文本
  /// 每块最多 1500 字符，避免超过翻译 API 的 URL 长度限制
  Future<String> translateLongText(
    String text, {
    String? sourceLang,
    Function(int current, int total)? onProgress,
  }) async {
    if (text.isEmpty) return text;

    // Google Translate 通过 URL 传参，URL 长度有限制
    // 考虑到 URL 编码后长度会增加，保守设置为 1500 字符
    const maxChunkSize = 1500;
    final chunks = <String>[];
    final lines = text.split('\n');

    String currentChunk = '';
    for (final line in lines) {
      // 预估加上换行符后的长度
      final estimatedLength = currentChunk.length + line.length + 1;

      if (estimatedLength > maxChunkSize && currentChunk.isNotEmpty) {
        // 当前块已满，保存并开始新块
        chunks.add(currentChunk);
        currentChunk = '';
      }

      // 如果单行就超过限制，按字符强制分割
      if (line.length > maxChunkSize) {
        if (currentChunk.isNotEmpty) {
          chunks.add(currentChunk);
          currentChunk = '';
        }

        for (int i = 0; i < line.length; i += maxChunkSize) {
          final endIndex = (i + maxChunkSize > line.length)
              ? line.length
              : i + maxChunkSize;
          chunks.add(line.substring(i, endIndex));
        }
      } else {
        // 正常情况，添加到当前块
        if (currentChunk.isNotEmpty) currentChunk += '\n';
        currentChunk += line;
      }
    }

    // 添加最后一块
    if (currentChunk.isNotEmpty) {
      chunks.add(currentChunk);
    }

    // 获取并发设置
    final prefs = await SharedPreferences.getInstance();
    final source = prefs.getString('translation_source') ?? _defaultSourceValue;
    int concurrency = 1;
    if (source == 'llm') {
      concurrency = LLMSettings.normalizeConcurrency(
        prefs.getInt('llm_settings_concurrency'),
      );
    }

    // 并发翻译
    final results = List<String>.filled(chunks.length, '');
    int currentIndex = 0;
    int completedCount = 0;

    Future<void> worker() async {
      while (true) {
        int index;
        if (currentIndex >= chunks.length) return;
        index = currentIndex++;

        try {
          final translated = await translate(
            chunks[index],
            sourceLang: sourceLang,
          );
          results[index] = translated;
        } catch (e) {
          _log.captureOutput('Translation chunk $index failed: $e');
          rethrow;
        } finally {
          completedCount++;
          onProgress?.call(completedCount, chunks.length);
        }
      }
    }

    final workers = List.generate(concurrency, (_) => worker());
    await Future.wait(workers);

    return results.join('\n');
  }

  /// 获取缓存的翻译
  Future<String?> _getCachedTranslation(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(key);
      if (cached != null) {
        final data = json.decode(cached);
        // 缓存7天有效
        final timestamp = data['timestamp'] as int;
        if (DateTime.now().millisecondsSinceEpoch - timestamp <
            7 * 24 * 60 * 60 * 1000) {
          return data['translation'] as String;
        }
      }
    } catch (e) {
      _log.captureOutput('Cache read error: $e');
    }
    return null;
  }

  /// 缓存翻译结果
  Future<void> _cacheTranslation(String key, String translation) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = json.encode({
        'translation': translation,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
      });
      await prefs.setString(key, data);
    } catch (e) {
      _log.captureOutput('Cache write error: $e');
    }
  }

  /// 清除所有翻译缓存
  Future<void> clearCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getKeys();
      for (final key in keys) {
        if (key.startsWith(_cachePrefix)) {
          await prefs.remove(key);
        }
      }
    } catch (e) {
      _log.captureOutput('Cache clear error: $e');
    }
  }

  /// 检测语言
  Future<String> detectLanguage(String text) async {
    try {
      final translation = await _googleTranslator.translate(text, from: 'auto');
      return translation.sourceLanguage.code;
    } catch (e) {
      _log.captureOutput('Language detection error: $e');
      return 'unknown';
    }
  }
}

class _TranslationLanguageConfig {
  const _TranslationLanguageConfig({
    required this.preferences,
    required this.allowCustomLanguage,
    required this.targetLocale,
  });

  final TranslationLanguagePreferences preferences;
  final bool allowCustomLanguage;
  final Locale targetLocale;

  String googleSourceLang(String? sourceLang) {
    return sourceLang ?? 'auto';
  }

  String? youdaoSourceLang(String? sourceLang) {
    return sourceLang;
  }

  String? microsoftSourceLang(String? sourceLang) {
    return sourceLang;
  }

  String cacheSourceLang(String? sourceLang) {
    return sourceLang ?? 'auto';
  }

  String cacheTargetLang() {
    if (allowCustomLanguage &&
        preferences.targetLanguage == TranslationTargetLanguage.custom &&
        preferences.customTargetLanguage.isNotEmpty) {
      return 'custom:${preferences.customTargetLanguage}';
    }
    return targetLocale.scriptCode != null
        ? '${targetLocale.languageCode}_${targetLocale.scriptCode}'
        : targetLocale.languageCode;
  }

  String? llmSourceLanguageName(String? sourceLang) {
    if (sourceLang != null && sourceLang != 'auto') {
      return _llmLanguageNameForCode(sourceLang);
    }
    return null;
  }

  String? llmTargetLanguageName() {
    if (allowCustomLanguage &&
        preferences.targetLanguage == TranslationTargetLanguage.custom &&
        preferences.customTargetLanguage.isNotEmpty) {
      return preferences.customTargetLanguage;
    }
    return null;
  }

  String _llmLanguageNameForCode(String code) {
    return switch (code.toLowerCase()) {
      'zh' ||
      'zh-cn' ||
      'zh-hans' ||
      'zh_chs' ||
      'zh-chs' => 'Simplified Chinese (zh-CN)',
      'zh-tw' ||
      'zh-hant' ||
      'zh_cht' ||
      'zh-cht' => 'Traditional Chinese (zh-TW)',
      'en' => 'English',
      'ja' => 'Japanese',
      'ru' => 'Russian',
      _ => code,
    };
  }
}

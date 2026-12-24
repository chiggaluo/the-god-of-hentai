import '../../hanime/hanime_runtime.dart';
import '../../models.dart';

/// 通过「片源」板块中已安装的 MissAV 插件进行搜索与解析。
///
/// 优先使用用户在片源管理里安装的 `missav` 模块（自带镜像切换），
/// 插件不可用时由调用方回退到内置 MissAV 解析链路。
class MissavPluginService {
  MissavPluginService._();

  static HanimeServices? _services;

  static Future<HanimeServices?> _ensureReady() async {
    if (_services != null) {
      return SourceSite.isAvailable('missav') ? _services : null;
    }
    try {
      final services = await HanimeRuntime.instance.load();
      _services = services;
      return SourceSite.isAvailable('missav') ? services : null;
    } catch (_) {
      return null;
    }
  }

  /// 在已安装的 MissAV 插件中搜索作品；优先匹配番号，其次标题。
  static Future<Drama?> find(
    String query, {
    String? code,
    String? fallbackQuery,
  }) async {
    final services = await _ensureReady();
    if (services == null) return null;
    final trimmed = query.trim();
    if (trimmed.isEmpty) return null;

    final tried = <String>{};
    Future<Drama?> searchOnce(String q) async {
      final key = q.trim().toLowerCase();
      if (key.isEmpty || !tried.add(key)) return null;
      try {
        final page = await services.repository.catalog(
          'missav',
          query: q.trim(),
          page: 1,
          force: true,
        );
        if (page.items.isEmpty) return null;
        return _pickBest(page.items, originalQuery: trimmed, code: code);
      } catch (_) {
        return null;
      }
    }

    var match = await searchOnce(trimmed);
    if (match == null && code != null && code.trim().isNotEmpty) {
      match = await searchOnce(code);
    }
    if (match == null &&
        fallbackQuery != null &&
        fallbackQuery.trim().isNotEmpty) {
      match = await searchOnce(fallbackQuery);
    }
    if (match == null) {
      final simplified = _simplify(trimmed);
      if (simplified != trimmed) match = await searchOnce(simplified);
    }
    return match;
  }

  /// 解析插件中的详情并取第一集播放地址。
  static Future<MissavPluginPlayback?> resolve(Drama drama) async {
    final services = await _ensureReady();
    if (services == null) return null;
    final detail = await services.repository.detail(drama);
    final episode = detail.episodes.isNotEmpty
        ? detail.episodes.first
        : Episode({'id': drama.id, 'title': drama.title}, 1);
    final plan = await services.repository.resolve(detail.drama, episode);
    final url = plan.decryptedOrRawUrl.trim();
    if (url.isEmpty) return null;
    return MissavPluginPlayback(
      url: url,
      headers: plan.headers,
      title: detail.drama.title.trim().isNotEmpty
          ? detail.drama.title.trim()
          : drama.title.trim(),
      cover: detail.drama.cover.trim().isNotEmpty
          ? detail.drama.cover.trim()
          : drama.cover.trim(),
      description: detail.drama.description.trim(),
    );
  }

  static Drama? _pickBest(
    List<Drama> items, {
    required String originalQuery,
    String? code,
  }) {
    final targetCode = _normalizeCode(code ?? originalQuery);
    if (targetCode.length >= 3) {
      for (final item in items) {
        if (_normalizeCode(item.title).contains(targetCode)) return item;
      }
    }
    final tokens = _tokens(originalQuery);
    if (tokens.isEmpty) return items.first;
    Drama? best;
    var bestScore = -1;
    for (final item in items) {
      final title = item.title.toLowerCase();
      var score = 0;
      for (final token in tokens) {
        if (title.contains(token)) score += token.length;
      }
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    return bestScore > 0 ? best : items.first;
  }

  static String _normalizeCode(String raw) {
    final m = RegExp(r'([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)').firstMatch(raw);
    final source = m?.group(1) ?? raw;
    return source.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  static String _simplify(String title) {
    var text = title
        .replaceAll(RegExp(r'[\[\]()（）【】|_]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.length > 80) text = text.substring(0, 80).trim();
    return text;
  }

  static Set<String> _tokens(String raw) {
    final text = raw.toLowerCase();
    final out = <String>{};
    for (final m in RegExp(r'[a-z0-9]{2,}').allMatches(text)) {
      out.add(m.group(0)!);
    }
    for (final m in RegExp(
      r'[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]{2,}',
    ).allMatches(text)) {
      final run = m.group(0)!;
      for (var i = 0; i < run.length - 1; i++) {
        out.add(run.substring(i, i + 2));
      }
    }
    return out;
  }
}

class MissavPluginPlayback {
  const MissavPluginPlayback({
    required this.url,
    required this.headers,
    required this.title,
    required this.cover,
    required this.description,
  });

  final String url;
  final Map<String, String> headers;
  final String title;
  final String cover;
  final String description;
}

/// 全局 RJ 编号识别与规范化工具。
///
/// 支持从任意文本（标题、文件名、DLsite 链接、用户输入等）中识别
/// `RJ / RE / VJ / BJ` 开头的作品编号，并统一转成大写、去掉空格与连字符。
/// DLsite 详情页、跨站搜索与 ASMR.one 搜索结果匹配都复用这一套逻辑。
class RjCodeUtils {
  RjCodeUtils._();

  static final RegExp _rjPattern = RegExp(
    r'(?<![A-Za-z0-9])((?:RJ|RE|VJ|BJ)[\s_-]*\d{5,})(?![0-9])',
    caseSensitive: false,
  );

  static final RegExp _urlProductPattern = RegExp(
    r'product_id/((?:RJ|RE|VJ|BJ)\d{5,})',
    caseSensitive: false,
  );

  /// 从 URL 或任意文本中提取编号；找不到时返回 null。
  static String? extract(String? raw) {
    if (raw == null) return null;
    final text = raw.trim();
    if (text.isEmpty) return null;

    final urlMatch = _urlProductPattern.firstMatch(text);
    if (urlMatch != null) return normalize(urlMatch.group(1)!);

    final match = _rjPattern.firstMatch(text);
    if (match != null) return normalize(match.group(1)!);
    return null;
  }

  /// 把单个输入规范成 RJ 编号。
  ///
  /// 输入 `rj01804480`、`RJ-01804480`、`RJ 01804480` 均可；
  /// 若输入是纯数字（至少 5 位），默认按 RJ 编号处理。
  static String? normalizeInput(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final extracted = extract(trimmed);
    if (extracted != null) return extracted;
    if (RegExp(r'^\d{5,}$').hasMatch(trimmed)) return 'RJ$trimmed';
    return null;
  }

  static String normalize(String raw) {
    return raw.replaceAll(RegExp(r'[\s_-]+'), '').toUpperCase();
  }

  /// 判断两个文本是否指向同一个编号。
  static bool sameCode(String? a, String? b) {
    final left = extract(a);
    final right = extract(b);
    return left != null && right != null && left == right;
  }

  /// 判断文本里是否包含可识别的 RJ 编号。
  static bool hasCode(String? raw) => extract(raw) != null;
}
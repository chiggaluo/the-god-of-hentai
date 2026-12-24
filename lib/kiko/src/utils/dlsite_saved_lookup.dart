import '../models/dlsite_work.dart';
import 'rj_code_utils.dart';

/// 在 DLsite 本地收藏中按 RJ 编号查找作品。
///
/// 兼容大小写、空格/连字符以及纯数字编号；找不到时返回 null。
DlsiteWork? findDlsiteSavedWork(Iterable<DlsiteWork> saved, String? rjCode) {
  final normalized = RjCodeUtils.normalizeInput(rjCode);
  if (normalized == null) return null;
  for (final work in saved) {
    final candidate =
        RjCodeUtils.normalizeInput(work.id) ?? RjCodeUtils.extract(work.url);
    if (candidate == normalized) return work;
  }
  return null;
}

import 'package:flutter/material.dart';

/// E-Hentai / ExHentai 官方 13 个 Tag Namespace。
///
/// 底层保持完整 13 类，不合并为普通关键词；详情页分组、快速搜索 tag 匹配
/// 和本地已有中文标签数据都统一走这里做规范化。
class MangaTagNamespace {
  const MangaTagNamespace({
    required this.id,
    required this.label,
    required this.color,
  });

  final String id;
  final String label;
  final Color color;
}

const mangaTagNamespaces = <MangaTagNamespace>[
  MangaTagNamespace(id: 'artist', label: '作者', color: Color(0xFFFFB59E)),
  MangaTagNamespace(id: 'character', label: '角色', color: Color(0xFFB9CCEB)),
  MangaTagNamespace(id: 'cosplayer', label: '扮演者', color: Color(0xFFF0B7DD)),
  MangaTagNamespace(id: 'female', label: '女性', color: Color(0xFFE6B7CF)),
  MangaTagNamespace(id: 'group', label: '社团', color: Color(0xFFF3C58F)),
  MangaTagNamespace(id: 'language', label: '语言', color: Color(0xFFC9C8F2)),
  MangaTagNamespace(id: 'location', label: '地点', color: Color(0xFFAEDDD5)),
  MangaTagNamespace(id: 'male', label: '男性', color: Color(0xFFB5C9EE)),
  MangaTagNamespace(id: 'mixed', label: '混合', color: Color(0xFFD8C3EE)),
  MangaTagNamespace(id: 'other', label: '其他', color: Color(0xFFE5D9BC)),
  MangaTagNamespace(id: 'parody', label: '原作', color: Color(0xFFE8BFA4)),
  MangaTagNamespace(id: 'reclass', label: '分类修正', color: Color(0xFFC7D3DF)),
  MangaTagNamespace(id: 'temp', label: '临时', color: Color(0xFFCFCFD6)),
];

const _mangTagNamespaceAliases = <String, String>{
  'artist': 'artist',
  'a': 'artist',
  '作者': 'artist',
  '画师': 'artist',
  '繪師': 'artist',
  '绘师': 'artist',
  'character': 'character',
  'c': 'character',
  '角色': 'character',
  'cosplayer': 'cosplayer',
  'cos': 'cosplayer',
  '扮演者': 'cosplayer',
  'cosplay扮演者': 'cosplayer',
  'female': 'female',
  'f': 'female',
  '女性': 'female',
  'group': 'group',
  'g': 'group',
  '社团': 'group',
  '社團': 'group',
  'language': 'language',
  'l': 'language',
  'lang': 'language',
  '语言': 'language',
  '語言': 'language',
  'location': 'location',
  'loc': 'location',
  '地点': 'location',
  '地點': 'location',
  'male': 'male',
  'm': 'male',
  '男性': 'male',
  'mixed': 'mixed',
  'x': 'mixed',
  '混合': 'mixed',
  'other': 'other',
  'o': 'other',
  '其他': 'other',
  'parody': 'parody',
  'p': 'parody',
  '原作': 'parody',
  'reclass': 'reclass',
  'r': 'reclass',
  'series': 'reclass',
  '分类修正': 'reclass',
  '分類修正': 'reclass',
  '修正': 'reclass',
  'temp': 'temp',
  '临时': 'temp',
  '臨時': 'temp',
};

/// 尝试把全称、官方缩写、中文名规范化为 13 个官方 namespace id；
/// 无法识别时返回 null（用于判断搜索语句里的 `xxx:` 是否是标签命名空间）。
String? tryCanonicalMangaTagNamespace(String raw) {
  final normalized = raw.trim().toLowerCase();
  return _mangTagNamespaceAliases[normalized] ??
      _mangTagNamespaceAliases[normalized.replaceAll(RegExp(r'\s+'), '')];
}

/// 把全称、官方缩写、中文名或旧数据统一成 13 个官方 namespace id。
String canonicalMangaTagNamespace(String raw) {
  return tryCanonicalMangaTagNamespace(raw) ?? 'other';
}

MangaTagNamespace mangaTagNamespaceInfo(String id) {
  final canonical = canonicalMangaTagNamespace(id);
  return mangaTagNamespaces.firstWhere(
    (item) => item.id == canonical,
    orElse: () => mangaTagNamespaces[9],
  );
}

String normalizeMangaTagKey(String raw) =>
    raw.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').toLowerCase();

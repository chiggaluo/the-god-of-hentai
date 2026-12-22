import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'google2_translator.dart';

/// DLsite 类型标签的本地常用词表 + Google2 翻译缓存。
///
/// 目的：让 Japanese ASMR / DLsite 详情与卡片里的类型标签统一显示中文，
/// 并且同一套中文标签可用于「兴趣偏好」匹配 ASMR.one 的中文标签。
class TagTranslationService {
  TagTranslationService._();
  static final TagTranslationService instance = TagTranslationService._();

  static const String _prefsKey = 'dlsite_genre_zh_cache_v1';

  static const Map<String, String> _known = {
    'バイノーラル': '双耳立体声',
    'バイノーラル録音': '双耳立体声录音',
    '耳かき': '掏耳',
    '耳舐め': '舔耳',
    '耳鳴り': '耳鸣',
    'ささやき': '低语',
    '囁き': '低语',
    '癒し': '治愈',
    '癒やし': '治愈',
    '睡眠導入': '助眠',
    '安眠': '安睡',
    '睡眠': '睡眠',
    '添い寝': '陪睡',
    '膝枕': '膝枕',
    'お姉さん': '姐姐',
    'お姉様': '大姐姐',
    '妹': '妹妹',
    '姉': '姐姐',
    '幼馴染': '青梅竹马',
    '恋人同士': '恋人',
    '恋人': '恋人',
    'ラブラブ': '甜蜜恩爱',
    'ラブラブ/あまあま': '甜蜜恩爱',
    'あまあま': '甜蜜宠爱',
    '甘やかし': '宠溺',
    '甘え': '撒娇',
    '同棲': '同居',
    'ハーレム': '后宫',
    '逆レ': '逆推',
    '逆レイプ': '逆推',
    'メイド': '女仆',
    'ナース': '护士',
    '看護婦': '护士',
    '学校/学園': '学校/学园',
    '学園': '学园',
    'お嬢様': '大小姐',
    '清楚': '清纯',
    'ツンデレ': '傲娇',
    'ヤンデレ': '病娇',
    'クール': '高冷',
    '真面目': '认真',
    '巨乳': '巨乳',
    '貧乳': '贫乳',
    'ロリ': '萝莉',
    'おっぱい': '胸部',
    '中出し': '内射',
    'フェラ': '口交',
    '手コキ': '手交',
    'バイブ': '震动棒',
    '玩具': '玩具',
    'オナニー': '自慰',
    'オナサポ': '自慰辅助',
    '3P': '3P',
    '4P以上': '4P以上',
    '複数プレイ': '多人玩法',
    '野外': '野外',
    '電車': '电车',
    'オフィス': '办公室',
    '和風': '和风',
    'ファンタジー': '奇幻',
    'SF': '科幻',
    'ホラー': '恐怖',
    'サスペンス': '悬疑',
    'コメディ': '喜剧',
    '音声なし': '无语音',
    '効果音': '音效',
    '環境音': '环境音',
    '実演': '实演',
    '実演オナニー': '实演自慰',
    'ASMR': 'ASMR',
    'マッサージ': '按摩',
    'くすぐり': '挠痒',
    'リフレ': '保健按摩',
    'エステ': '美容',
    '耳ツボ': '耳穴',
    '耳マッサージ': '耳部按摩',
    'ヘッドスパ': '头部SPA',
    'シャンプー': '洗头',
    '添い寝/添い寝': '陪睡',
    'オイルマッサージ': '精油按摩',
    '足コキ': '足交',
    'パイズリ': '乳交',
    'アナル': '后庭',
    'SM': 'SM',
    '拘束': '拘束',
    '調教': '调教',
    'ペット': '宠物',
    '獣耳': '兽耳',
    '猫耳': '猫耳',
    'メガネ': '眼镜',
    '制服': '制服',
    '水着': '泳装',
    '浴衣': '浴衣',
    '着物': '和服',
    '喪服': '丧服',
    '花嫁': '新娘',
    '人妻': '人妻',
    '熟女': '熟女',
    'OL': 'OL',
    '先輩': '前辈',
    '後輩': '后辈',
    '先生': '老师',
    '生徒': '学生',
    '医者': '医生',
    '患者': '患者',
    '王女': '公主',
    '姫': '公主',
    'エルフ': '精灵',
    '悪魔': '恶魔',
    '天使': '天使',
    '吸血鬼': '吸血鬼',
    '魔法使い': '魔法师',
    '異世界': '异世界',
    '転生': '转生',
    '声優': '声优',
    'CV': 'CV',
    '男性向け': '男性向',
    '女性向け': '女性向',
    '全年齢': '全年龄',
    'R-15': 'R-15',
    'R-18': 'R-18',
    'R18': 'R-18',
  };

  Map<String, String>? _cache;
  Future<Map<String, String>>? _loading;

  Future<Map<String, String>> _loadCache() async {
    if (_cache != null) return _cache!;
    if (_loading != null) return _loading!;
    _loading = () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_prefsKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            return decoded.map((key, value) => MapEntry('$key', '$value'));
          }
        }
      } catch (_) {
        // 缓存损坏时直接重建。
      }
      return <String, String>{};
    }();
    _cache = await _loading!;
    _loading = null;
    return _cache!;
  }

  Future<void> _saveCache(Map<String, String> cache) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(cache));
    } catch (_) {
      // 忽略持久化失败。
    }
  }

  String? lookupSync(String raw) {
    final key = raw.trim();
    if (key.isEmpty) return raw;
    final fromKnown = _known[key];
    if (fromKnown != null) return fromKnown;
    return _cache?[key];
  }

  /// 批量把 DLsite 日文标签转为简体中文；失败或无需翻译时保留原文。
  Future<List<String>> translateTags(
    List<String> tags, {
    String to = 'zh-CN',
  }) async {
    if (tags.isEmpty) return const [];
    final cache = await _loadCache();
    final result = List<String>.filled(tags.length, '');
    final pending = <String>[];
    final pendingIndexes = <String, List<int>>{};

    for (var i = 0; i < tags.length; i++) {
      final raw = tags[i].trim();
      if (raw.isEmpty) {
        result[i] = tags[i];
        continue;
      }
      if (_isMostlyChinese(raw)) {
        result[i] = raw;
        continue;
      }
      final known = _known[raw] ?? cache[raw];
      if (known != null && known.trim().isNotEmpty) {
        result[i] = known;
        continue;
      }
      pending.add(raw);
      pendingIndexes.putIfAbsent(raw, () => []).add(i);
      result[i] = raw;
    }

    if (pending.isEmpty) return result;

    try {
      final translator = Google2Translator();
      final translated = await translator.translateBatch(
        pending,
        from: 'ja',
        to: to,
      );
      var dirty = false;
      for (var i = 0; i < pending.length; i++) {
        final raw = pending[i];
        final zh = i < translated.length ? translated[i].trim() : raw;
        if (zh.isNotEmpty && zh != raw) {
          cache[raw] = zh;
          dirty = true;
          for (final index in pendingIndexes[raw] ?? const <int>[]) {
            result[index] = zh;
          }
        }
      }
      if (dirty) await _saveCache(cache);
    } catch (_) {
      // 网络失败时保留日文原文，不影响页面加载。
    }
    return result;
  }

  static bool _isMostlyChinese(String text) {
    // 含假名 → 肯定需要翻译；不含假名但含中文汉字 → 视为已是中文。
    if (RegExp(r'[\u3040-\u30ff]').hasMatch(text)) return false;
    return RegExp(r'[\u4e00-\u9fff]').hasMatch(text);
  }
}
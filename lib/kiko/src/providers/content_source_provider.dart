import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 内容来源：asmr.one、Japanese ASMR、DLsite 音声更新或 DLsite 游戏更新。
enum ContentSource { asmrOne, japaneseAsmr, dlsite, dlsiteGames }

final contentSourceProvider = StateProvider<ContentSource>(
  (ref) => ContentSource.asmrOne,
);

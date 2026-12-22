import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../safe_mode.dart';
import '../player/builtin_video_player.dart';
import 'idj_source_resolver.dart';

const _kSheetBg = Color(0xFF1B1D27);
const _kSheetPanel = Color(0xFF252938);
const _kSheetText = Color(0xFFF2F4FA);
const _kSheetMuted = Color(0xFF9AA3B8);
const _kSheetGreen = Color(0xFF3DDC84);

/// 简单可靠的 loading 句柄：延迟一小段时间后由调用方关闭。
Future<({void Function() close})> _openLoading(
  BuildContext context,
  String text,
) async {
  BuildContext? dialogContext;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogContext = ctx;
        return PopScope(
          canPop: false,
          child: AlertDialog(
            backgroundColor: _kSheetBg,
            content: Row(
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    text,
                    style: const TextStyle(fontSize: 13.5, color: _kSheetText),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  for (var i = 0; i < 20 && dialogContext == null; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
  var closed = false;
  return (
    close: () {
      if (closed) return;
      closed = true;
      final c = dialogContext;
      if (c != null && c.mounted) {
        Navigator.of(c, rootNavigator: true).pop();
      }
    },
  );
}

/// 多个片源同时匹配时让用户选择；只有一个匹配时直接返回。
Future<IdjSourceMatch?> pickIdjSourceMatch(
  BuildContext context,
  List<IdjSourceMatch> matches,
) async {
  if (matches.isEmpty) return null;
  if (matches.length == 1) return matches.first;
  final safe = SafeModeScope.enabledOf(context);
  return showModalBottomSheet<IdjSourceMatch>(
    context: context,
    backgroundColor: _kSheetBg,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.68,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 6),
                child: Row(
                  children: [
                    const Icon(
                      Icons.video_library_rounded,
                      color: _kSheetGreen,
                      size: 21,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '已识别 ${matches.length} 个片源，选择播放',
                        style: const TextStyle(
                          color: _kSheetText,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
                  itemCount: matches.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final match = matches[index];
                    Widget cover = match.cover.trim().isEmpty
                        ? Container(
                            color: _kSheetPanel,
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.movie_creation_outlined,
                              color: _kSheetMuted,
                              size: 24,
                            ),
                          )
                        : Image.network(
                            match.cover,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: _kSheetPanel,
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.broken_image_outlined,
                                color: _kSheetMuted,
                                size: 24,
                              ),
                            ),
                          );
                    if (safe) {
                      cover = ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                        child: cover,
                      );
                    }
                    return Material(
                      color: _kSheetPanel,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => Navigator.of(ctx).pop(match),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 86,
                                  height: 52,
                                  child: ColoredBox(
                                    color: _kSheetPanel,
                                    child: cover,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _kSheetGreen.withValues(
                                          alpha: 0.16,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        match.source.name,
                                        style: const TextStyle(
                                          color: _kSheetGreen,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      match.title.isEmpty
                                          ? match.itemId
                                          : match.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: _kSheetText,
                                        fontSize: 12,
                                        height: 1.32,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.play_circle_fill_rounded,
                                color: _kSheetGreen,
                                size: 28,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 通过片源匹配条目解析并播放。
Future<void> playIdjSourceMatch(
  BuildContext context,
  IdjSourceMatch match, {
  String? fallbackTitle,
  String? fallbackCover,
  String? fallbackDescription,
}) async {
  if (!context.mounted) return;
  final loading = await _openLoading(
    context,
    '正在通过「${match.source.name}」解析播放地址…',
  );
  try {
    final info = await IdjSourceResolver.instance.resolvePlayback(match);
    loading.close();
    if (!context.mounted) return;
    final stream = info.streams.first;
    final displayTitle = (fallbackTitle ?? '').trim().isNotEmpty
        ? fallbackTitle!.trim()
        : info.title;
    final cover = (fallbackCover ?? '').trim().isNotEmpty
        ? fallbackCover!.trim()
        : info.cover;
    final desc = (fallbackDescription ?? '').trim().isNotEmpty
        ? fallbackDescription!.trim()
        : info.description;
    await BuiltinVideoPlayer.open(
      context,
      BuiltinVideoRequest(
        title: displayTitle,
        source: stream.url,
        episodeTitle:
            '片源：${match.source.name}${stream.name.isNotEmpty ? ' · ${stream.name}' : ''}',
        description: desc,
        cover: cover,
        headers: stream.headers,
      ),
    );
  } catch (e) {
    loading.close();
    if (!context.mounted) return;
    final msg = e.toString().replaceFirst('IdjPluginException: ', '');
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('播放失败：$msg'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

/// 通过片源匹配条目解析全部播放/下载线路并展示。
Future<void> showIdjStreamsForMatch(
  BuildContext context,
  IdjSourceMatch match,
) async {
  if (!context.mounted) return;
  final loading = await _openLoading(
    context,
    '正在通过「${match.source.name}」解析线路…',
  );
  IdjPlaybackInfo info;
  try {
    info = await IdjSourceResolver.instance.resolvePlayback(match);
  } catch (e) {
    loading.close();
    if (!context.mounted) return;
    final msg = e.toString().replaceFirst('IdjPluginException: ', '');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('解析失败：$msg'), behavior: SnackBarBehavior.floating),
    );
    return;
  }
  loading.close();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: _kSheetBg,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.68,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.download_rounded,
                      color: _kSheetGreen,
                      size: 21,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '线路 / 下载地址 · ${match.source.name}',
                        style: const TextStyle(
                          color: _kSheetText,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '由当前启用的片源解析；可复制对应线路到下载工具，或返回播放。',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: info.streams.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final stream = info.streams[index];
                      final label = stream.name.trim().isEmpty
                          ? '线路 ${index + 1}'
                          : stream.name.trim();
                      return Container(
                        padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
                        decoration: BoxDecoration(
                          color: _kSheetPanel,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 78,
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _kSheetGreen.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: _kSheetGreen,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                stream.url,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: _kSheetMuted,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '复制地址',
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: stream.url),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.maybeOf(
                                    context,
                                  )?.showSnackBar(
                                    SnackBar(content: Text('已复制 $label 地址')),
                                  );
                                }
                              },
                              icon: const Icon(
                                Icons.copy_rounded,
                                size: 17,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

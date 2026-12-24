import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../idj/idj_playback.dart';
import '../idj/idj_source.dart';
import '../idj/idj_source_resolver.dart';
import '../player/builtin_video_player.dart';
import '../../models.dart';
import 'jav_api.dart';
import 'jav_models.dart';
import 'jav_store.dart';
import 'missav_plugin_service.dart';
import 'missav_web_bridge.dart';

/// 优先通过「片源」中已安装的 MissAV 插件解析并播放。
///
/// 返回 true 表示已成功打开内置播放器；返回 false 时调用方可以回退到内置
/// MissAV 解析链路（例如插件未安装、站点无结果或解析失败）。
Future<bool> playJavViaMissavPlugin(
  BuildContext context, {
  required String query,
  Drama? matchedDrama,
  String? code,
  String? fallbackQuery,
  String? fallbackTitle,
  String fallbackCover = '',
  String fallbackDescription = '',
}) async {
  var drama = matchedDrama;
  if (drama == null) {
    drama = await MissavPluginService.find(
      query,
      code: code,
      fallbackQuery: fallbackQuery,
    );
  }
  if (drama == null) return false;

  BuildContext? loadingContext;
  if (context.mounted) {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          loadingContext = ctx;
          return const PopScope(
            canPop: false,
            child: AlertDialog(
              content: Row(
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                  SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      '正在通过 MissAV 片源解析播放地址…',
                      style: TextStyle(fontSize: 13.5),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }

  void closeLoading() {
    final c = loadingContext;
    if (c != null && c.mounted) {
      Navigator.of(c, rootNavigator: true).pop();
    }
    loadingContext = null;
  }

  MissavPluginPlayback? playback;
  try {
    playback = await MissavPluginService.resolve(drama);
  } catch (_) {
    playback = null;
  }
  closeLoading();
  if (playback == null || !context.mounted) return false;

  final displayTitle = (fallbackTitle ?? '').trim().isNotEmpty
      ? fallbackTitle!.trim()
      : playback.title;
  await BuiltinVideoPlayer.open(
    context,
    BuiltinVideoRequest(
      title: displayTitle,
      source: playback.url,
      episodeTitle: '片源：MissAV',
      description: fallbackDescription.trim().isNotEmpty
          ? fallbackDescription.trim()
          : playback.description,
      cover: fallbackCover.trim().isNotEmpty
          ? fallbackCover.trim()
          : playback.cover,
      headers: playback.headers,
    ),
  );
  return true;
}

/// 统一的 JAV 播放入口：自动在 MissAV 匹配番号、解析 HLS 清晰度，
/// 再交给全软件共用的 [BuiltinVideoPlayer]（亨泰之神内置播放器）。
Future<void> playJavOnMissav(
  BuildContext context,
  WidgetRef ref,
  JavWork work, {
  String? qualityOverride,
}) async {
  final settings = ref.read(javSettingsProvider);
  final quality = qualityOverride ?? settings.defaultQuality;
  final cached = JavApiService.cachedMissavDetail(work.displayCode);
  if (cached != null && cached.playlist != null) {
    await playResolvedJavDetail(context, ref, cached, quality: quality);
    return;
  }
  BuildContext? loadingContext;
  void showLoading() {
    if (!context.mounted) return;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          loadingContext = ctx;
          return PopScope(
            canPop: false,
            child: AlertDialog(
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
                      '正在 MissAV 识别 ${work.code.trim().isEmpty ? work.title.trim() : work.displayCode} 并解析播放地址…',
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  showLoading();
  // 等一帧，确保 loadingContext 已被赋值。
  await Future<void>.delayed(const Duration(milliseconds: 40));

  void closeLoading() {
    final c = loadingContext;
    if (c != null && c.mounted) {
      Navigator.of(c, rootNavigator: true).pop();
    }
    loadingContext = null;
  }

  try {
    Future<JavDetailData> resolveDetail() {
      if (work.source == 'missav' && work.pageUrl.trim().isNotEmpty) {
        return JavApiService.fetchMissavDetail(work);
      }
      if (work.code.trim().isEmpty && work.title.trim().isNotEmpty) {
        return JavApiService.resolveMissavForTitle(work.title);
      }
      return JavApiService.resolveMissavForCode(work.code);
    }

    JavDetailData detail;
    try {
      detail = await resolveDetail();
    } on JavApiException catch (e) {
      final cloudflare =
          e.message.contains('Cloudflare') || e.message.contains('拦截');
      if (!cloudflare) rethrow;
      closeLoading();
      if (!context.mounted) return;
      final verified = await Navigator.of(context, rootNavigator: true)
          .push<MissAvWebResult>(
            MaterialPageRoute(
              builder: (_) => MissAvVerifyScreen(
                initialUrl: work.pageUrl.trim().isNotEmpty
                    ? work.pageUrl
                    : 'https://missav123.com/dm247/cn/new',
              ),
            ),
          );
      if (verified == null || !context.mounted) return;
      // 验证页已把 Cookie/UA 持久化；重建隐藏桥让它带着新会话启动。
      await MissAvBridge.instance.reset();
      JavDetailData? verifiedDetail;
      try {
        final parsed = JavApiService.parseMissavDetailHtml(
          verified.html,
          verified.url,
          work,
        );
        if (parsed.playlist != null) {
          verifiedDetail = parsed;
          JavApiService.cacheMissavDetail(parsed);
        }
      } catch (_) {}
      if (verifiedDetail != null) {
        detail = verifiedDetail;
      } else {
        if (!context.mounted) return;
        showLoading();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        detail = await resolveDetail();
      }
    }
    closeLoading();
    if (!context.mounted) return;
    await playResolvedJavDetail(context, ref, detail, quality: quality);
  } catch (error) {
    closeLoading();
    if (!context.mounted) return;
    final message = javErrorMessage(error, fallback: '请稍后重试或打开验证页');
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('播放失败：$message'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

/// 已经解析好 MissAV 详情时的直接播放入口（详情页绿灯按钮、缓存命中时使用）。
Future<void> playResolvedJavDetail(
  BuildContext context,
  WidgetRef ref,
  JavDetailData detail, {
  String? quality,
}) async {
  final playlist = detail.playlist;
  if (playlist == null) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('未解析到 MissAV 播放地址')));
    }
    return;
  }
  BuildContext? loadingContext;
  if (context.mounted) {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          loadingContext = ctx;
          return const PopScope(
            canPop: false,
            child: AlertDialog(
              content: Row(
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                  SizedBox(width: 16),
                  Expanded(
                    child: Text('正在打开播放器…', style: TextStyle(fontSize: 13.5)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  void closeLoading() {
    final c = loadingContext;
    if (c != null && c.mounted) {
      Navigator.of(c, rootNavigator: true).pop();
    }
    loadingContext = null;
  }

  try {
    final settings = ref.read(javSettingsProvider);
    final selection = await JavApiService.pickMissavStream(
      playlist,
      quality: quality ?? settings.defaultQuality,
      pageUrl: detail.work.pageUrl,
    );
    await ref.read(javHistoryProvider.notifier).add(detail.work);
    closeLoading();
    if (!context.mounted) return;
    final displayTitle = detail.work.title.trim().isEmpty
        ? detail.work.displayCode
        : '${detail.work.displayCode}  ${detail.work.title}';
    await BuiltinVideoPlayer.open(
      context,
      BuiltinVideoRequest(
        title: displayTitle,
        source: selection.url,
        episodeTitle: selection.variants.isEmpty
            ? selection.label
            : '清晰度：${selection.label}（播放器内自动切换码率）',
        description: detail.work.description,
        cover: detail.work.cover,
        headers: {
          'Referer': selection.referer,
          'User-Agent': javBrowserUserAgent,
          'Accept': '*/*',
        },
      ),
    );
  } catch (error) {
    closeLoading();
    if (!context.mounted) return;
    final message = javErrorMessage(error, fallback: '请稍后重试');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('播放失败：$message'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// 以「片源」中当前启用的站点为依据识别并播放。
Future<void> playJavFromEnabledSources(
  BuildContext context,
  WidgetRef ref,
  JavWork work,
) async {
  // JavDB / JavLib 的清单随机播放与详情页保持一致，默认直接使用 MissAV，
  // 不要求用户额外在「片源」里开启其他可播放片源。
  if (work.source == 'javdb' || work.source == 'javlib') {
    final code = work.displayCode.trim();
    final title = work.title.trim();
    final displayTitle = title.isEmpty
        ? work.displayCode
        : '${work.displayCode}  $title';
    unawaited(ref.read(javHistoryProvider.notifier).add(work));
    final playedFromPlugin = await playJavViaMissavPlugin(
      context,
      query: code.isNotEmpty ? code : title,
      code: code.isNotEmpty ? code : null,
      fallbackQuery: code.isNotEmpty && title.isNotEmpty ? title : null,
      fallbackTitle: displayTitle,
      fallbackCover: work.cover,
      fallbackDescription: work.description,
    );
    if (playedFromPlugin || !context.mounted) return;
    await playJavOnMissav(context, ref, work);
    return;
  }
  final sources = ref
      .read(idjSourcesProvider)
      .enabledFor('jav')
      .where((s) => s.canPlay)
      .toList(growable: false);
  if (sources.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('请先在「片源」中开启至少一个可播放片源')));
    }
    return;
  }
  BuildContext? loadingContext;
  if (context.mounted) {
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          loadingContext = ctx;
          return PopScope(
            canPop: false,
            child: AlertDialog(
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
                      '正在已开启的 ${sources.length} 个片源中识别 ${work.displayCode}…',
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  void closeLoading() {
    final c = loadingContext;
    if (c != null && c.mounted) {
      Navigator.of(c, rootNavigator: true).pop();
    }
    loadingContext = null;
  }

  try {
    final matches = await IdjSourceResolver.instance.probe(
      module: 'jav',
      code: work.displayCode,
      title: work.title,
      sources: sources,
    );
    closeLoading();
    if (!context.mounted) return;
    if (matches.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            '已开启的片源中没有找到 ${work.displayCode.isEmpty ? work.title : work.displayCode}',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final match = await pickIdjSourceMatch(context, matches);
    if (match == null || !context.mounted) return;
    unawaited(ref.read(javHistoryProvider.notifier).add(work));
    final displayTitle = work.title.trim().isEmpty
        ? work.displayCode
        : '${work.displayCode}  ${work.title}';
    await playIdjSourceMatch(
      context,
      match,
      fallbackTitle: displayTitle,
      fallbackCover: work.cover,
      fallbackDescription: work.description,
    );
  } catch (e) {
    closeLoading();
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

Future<void> openJavExternalUrl(String url, {BuildContext? context}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return;
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context != null && context.mounted) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('无法打开外部浏览器')));
  }
}

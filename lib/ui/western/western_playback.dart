import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../idj/idj_playback.dart';
import '../idj/idj_source.dart';
import '../idj/idj_source_resolver.dart';
import '../player/builtin_video_player.dart';
import 'western_api.dart';
import 'western_models.dart';
import 'western_store.dart';
import 'western_web.dart';

/// 欧美统一播放入口：Pornhub / XVideos / SpankBang / 聚合站都走这里，
/// 解析完成后交给全软件共用的内置视频播放器。
Future<void> playWesternWork(
  BuildContext context,
  WidgetRef ref,
  WesternWork work, {
  String? qualityOverride,
  WesternDetailData? preloaded,
}) async {
  if (work.source == 'dickdrainers' || work.previewOnly) {
    await _showDickDrainersPreviewDialog(context, work);
    return;
  }

  final settings = ref.read(westernSettingsProvider);
  final quality = qualityOverride ?? settings.defaultQuality;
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
                children: const [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                  SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      '正在解析视频播放地址…',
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
  }

  void closeLoading() {
    final c = loadingContext;
    if (c != null && c.mounted) {
      Navigator.of(c, rootNavigator: true).pop();
    }
    loadingContext = null;
  }

  bool isChallengeLike(WesternApiException e) {
    final m = e.message;
    return e is WesternChallengeException ||
        m.contains('Cloudflare') ||
        m.contains('拦截') ||
        m.contains('验证');
  }

  Future<WesternDetailData> loadDetail({bool allowPreloaded = true}) async {
    if (allowPreloaded && preloaded != null) return preloaded;
    final auth = ref.read(westernAuthProvider);
    return WesternApiService.fetchDetail(
      work,
      cookie: auth.cookieHeader,
      userAgent: auth.effectiveUserAgent,
    );
  }

  Future<WesternDetailData> resolveWithRecovery() async {
    try {
      return await loadDetail();
    } on WesternAuthRequiredException catch (e) {
      closeLoading();
      if (!context.mounted) throw e;
      final login = await Navigator.of(context, rootNavigator: true)
          .push<WesternLoginResult>(
            MaterialPageRoute(builder: (_) => const PornhubLoginWebScreen()),
          );
      if (login == null) {
        throw WesternApiException('已取消 Pornhub 登录');
      }
      await ref
          .read(westernAuthProvider.notifier)
          .save(cookie: login.cookie, userAgent: login.userAgent);
      if (!context.mounted) throw e;
      showLoading();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      return loadDetail(allowPreloaded: false);
    } on WesternApiException catch (e) {
      if (!isChallengeLike(e)) rethrow;
      closeLoading();
      if (!context.mounted) rethrow;
      final verified = await Navigator.of(context, rootNavigator: true)
          .push<WesternWebResult>(
            MaterialPageRoute(
              builder: (_) => WesternVerifyScreen(
                initialUrl: work.pageUrl,
                title: work.source == 'pornhub'
                    ? 'Pornhub 验证'
                    : '${work.siteName} 验证',
                contentSelector: work.source == 'pornhub'
                    ? 'li[data-video-vkey], .videoBox, #videoList, video, main'
                    : 'video, iframe, main, article, #content, .video-item, .entry',
              ),
            ),
          );
      if (verified == null) {
        throw WesternApiException('已取消站点验证');
      }
      WesternDetailData? parsed;
      try {
        if (work.source == 'pornhub') {
          final auth = ref.read(westernAuthProvider);
          final p = WesternApiService.parsePornhubDetailHtml(
            verified.html,
            verified.url,
            work,
            cookie: auth.cookieHeader,
            userAgent: auth.effectiveUserAgent,
          );
          if (p.media != null && p.media!.variants.isNotEmpty) parsed = p;
        } else {
          await WesternBridgePool.instance.resetOrigin(work.pageUrl);
          final p = await WesternApiService.parseAggregatorDetailFromHtml(
            verified.html,
            verified.url,
            work,
          );
          if (p.media != null && p.media!.variants.isNotEmpty) parsed = p;
        }
      } catch (_) {}
      if (parsed != null) return parsed;
      if (work.source == 'aggregator') {
        await WesternBridgePool.instance.resetOrigin(work.pageUrl);
        if (!context.mounted) rethrow;
        showLoading();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return loadDetail(allowPreloaded: false);
      }
      rethrow;
    }
  }

  showLoading();
  await Future<void>.delayed(const Duration(milliseconds: 40));

  try {
    final detail = await resolveWithRecovery();
    final media = detail.media;
    if (media == null || media.variants.isEmpty) {
      throw WesternApiException('未解析到可播放的视频地址，可点击详情页「原网页」在外部浏览器打开');
    }
    final auth = ref.read(westernAuthProvider);
    final selection = WesternApiService.selectStream(
      media,
      quality: quality,
      userAgent: auth.effectiveUserAgent,
    );
    await ref.read(westernHistoryProvider.notifier).add(detail.work);
    closeLoading();
    if (!context.mounted) return;
    await BuiltinVideoPlayer.open(
      context,
      BuiltinVideoRequest(
        title: detail.work.title,
        source: selection.variant.url,
        episodeTitle: '清晰度：${selection.variant.label}',
        description: detail.work.description,
        cover: detail.work.cover,
        headers: selection.headers,
      ),
    );
  } catch (error) {
    closeLoading();
    if (!context.mounted) return;
    final message = westernErrorMessage(error, fallback: '请稍后重试');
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

/// 以「片源」中当前启用的站点为依据识别并播放（欧美板块）。
Future<void> playWesternFromEnabledSources(
  BuildContext context,
  WidgetRef ref,
  WesternWork work,
) async {
  final sources = ref.read(idjSourcesProvider).enabledFor('western');
  if (sources.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('请先在「片源」中开启至少一个片源')));
    }
    return;
  }
  final title = work.title.trim();
  if (title.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('当前作品缺少标题，无法在片源中搜索')));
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
                      '正在已开启的 ${sources.length} 个片源中按标题识别…',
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
      module: 'western',
      code: '',
      title: title,
      sources: sources,
    );
    closeLoading();
    if (!context.mounted) return;
    if (matches.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('已开启的片源中没有找到本片'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final match = await pickIdjSourceMatch(context, matches);
    if (match == null || !context.mounted) return;
    unawaited(ref.read(westernHistoryProvider.notifier).add(work));
    await playIdjSourceMatch(
      context,
      match,
      fallbackTitle: title,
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

Future<void> _showDickDrainersPreviewDialog(
  BuildContext context,
  WesternWork work,
) async {
  if (!context.mounted) return;
  final open = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('DickDrainers 官方导览'),
      content: Text(
        '「${work.title}」来自 DickDrainers 官方导览页，仅展示预览图。'
        '完整影片需在官方站点开通会员观看，或者切到「聚合站」浏览相关片段。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('知道了'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('打开官方站点'),
        ),
      ],
    ),
  );
  if (open == true) {
    await openWesternExternalUrl(work.pageUrl, context: context);
  }
}

Future<bool> openWesternExternalUrl(String url, {BuildContext? context}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return false;
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context != null && context.mounted) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('无法打开外部浏览器')));
  }
  return ok;
}

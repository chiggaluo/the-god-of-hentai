import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../background_playback.dart';
import '../../hanime/hanime_runtime.dart';
import '../../models.dart';
import '../../page_animation.dart';
import '../../playback_session.dart';
import '../../webdav_sync.dart';
import '../app_scope.dart';
import '../shell/page_transition.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../widgets/focus_ring.dart';
import 'playback_handle.dart';
import 'playback_page.dart';

/// 交给「内置播放器」播放的一段视频。
///
/// 可以是本地文件（[local] 为 true，此时 [source] 为文件系统绝对路径），
/// 也可以是带鉴权的远程直链（[source] 为 http/https 地址，[headers] 透传给 media_kit）。
class BuiltinVideoRequest {
  const BuiltinVideoRequest({
    required this.title,
    required this.source,
    this.episodeTitle = '',
    this.description = '',
    this.cover = '',
    this.local = false,
    this.headers = const {},
  });

  final String title;
  final String source;
  final String episodeTitle;
  final String description;
  final String cover;
  final bool local;
  final Map<String, String> headers;
}

/// 全软件统一的内置视频播放入口（小果影视同款 [PlaybackPage]）。
///
/// 里番3d 详情页原本就直接走 [PlaybackPage]；音声板块偶尔出现的 MP4，
/// 以及后续 JAV、欧美板块需要直接播放地址时，都通过这里打开同一个播放器，
/// Windows 桌面与 iPhone/iOS 共用同一套播放页面与手势逻辑。
class BuiltinVideoPlayer {
  const BuiltinVideoPlayer._();

  static Future<void> open(
    BuildContext context,
    BuiltinVideoRequest request,
  ) async {
    final source = request.source.trim();
    if (source.isEmpty) {
      _showError(context, tr('没有可播放的视频地址'));
      return;
    }

    final HanimeServices services;
    try {
      services = await HanimeRuntime.instance.load();
    } catch (_) {
      if (context.mounted) {
        _showError(context, tr('内置播放器初始化失败，请稍后重试'));
      }
      return;
    }
    if (!context.mounted) return;

    final title = request.title.trim().isEmpty
        ? tr('视频')
        : request.title.trim();
    final episodeTitle = request.episodeTitle.trim();
    final detail = DramaDetail(
      Drama(
        id: 'builtin:${DateTime.now().microsecondsSinceEpoch}',
        source: hanimeSourceId,
        title: title,
        description: request.description.trim(),
        cover: request.cover.trim(),
        episodes: 1,
      ),
      [
        Episode({
          'id': '0',
          'currentEpisode': 1,
          if (episodeTitle.isNotEmpty) 'title': episodeTitle,
          'mediaType': 'video',
        }, 1),
      ],
    );
    final handle = PlaybackHandle(
      repository: services.repository,
      store: services.store,
      detail: detail,
      index: 0,
      directSource: DirectPlaybackSource(
        url: source,
        local: request.local,
        headers: request.headers,
      ),
    );

    try {
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => BuiltinVideoPlayerPage(
            services: services,
            handle: handle,
          ),
        ),
      );
    } catch (_) {
      handle.dispose();
      if (context.mounted) {
        _showError(context, tr('无法打开内置播放器，请稍后重试'));
      }
    }
  }

  static void _showError(BuildContext context, String message) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class BuiltinVideoPlayerPage extends StatefulWidget {
  const BuiltinVideoPlayerPage({
    super.key,
    required this.services,
    required this.handle,
  });

  final HanimeServices services;
  final PlaybackHandle handle;

  @override
  State<BuiltinVideoPlayerPage> createState() => _BuiltinVideoPlayerPageState();
}

class _BuiltinVideoPlayerPageState extends State<BuiltinVideoPlayerPage>
    with WidgetsBindingObserver {
  final _backgroundPlayback = BackgroundPlaybackController();
  late final WebDavSyncController _webDavSync;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _webDavSync = WebDavSyncController(widget.services.store);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _backgroundPlayback.syncAppLifecycle(state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _backgroundPlayback.dispose();
    _webDavSync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.services.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final mode = AppTheme.mode(store.themeMode);
        final platformBrightness = MediaQuery.platformBrightnessOf(context);
        final brightness = switch (mode) {
          ThemeMode.light => Brightness.light,
          ThemeMode.dark => Brightness.dark,
          ThemeMode.system => platformBrightness,
        };
        final theme = AppTheme.build(
          Color(store.themeColor.seed),
          brightness,
          television: false,
          pureBlack: store.pureBlack,
        );
        final reducedMotion = Motion.reduced(context);
        return Theme(
          data: theme,
          child: AppScope(
            repository: widget.services.repository,
            webDavSync: _webDavSync,
            backgroundPlayback: _backgroundPlayback,
            systemColorAvailable: false,
            version: widget.services.version,
            child: WindowBreakpoints(
              child: PageAnimationScope(
                animation: reducedMotion
                    ? PageAnimation.none
                    : store.pageAnimation,
                child: FocusOutlineMotion(
                  child: FocusOutlineLayer(
                    child: FocusTraversalGroup(
                      policy: ReadingOrderTraversalPolicy(
                        requestFocusCallback: revealFocus,
                      ),
                      child: PlaybackPage(
                        store: store,
                        handle: widget.handle,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
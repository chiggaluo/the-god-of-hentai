import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../app_scope.dart';
import '../shell/floating_section_nav.dart';
import 'jav_api.dart';
import 'jav_models.dart';
import 'jav_playback.dart';
import 'jav_store.dart';
import 'jav_web.dart';

/// JavDB 手机端默认一行 2 个封面；桌面窗口保持原有 3 列。
int javDbDefaultGridColumns(BuildContext context) =>
    AppScope.formFactorOf(context) == FormFactor.phone ? 2 : 3;

const javAccent = Color(0xFFFF7A8A);
const javDarkPanel = Color(0xFF171922);

Color javSourceColor(String source) {
  switch (source) {
    case 'javdb':
      return const Color(0xFFFFB454);
    case 'javlib':
      return const Color(0xFF7CC4FF);
    case 'missav':
      return const Color(0xFFFF7A8A);
    default:
      return javAccent;
  }
}

String javSourceLabel(String source) {
  switch (source) {
    case 'javdb':
      return 'JavDB';
    case 'javlib':
      return 'JavLib';
    case 'missav':
      return 'MissAV';
    default:
      if (source.startsWith('custom')) return '自定义源';
      return source.toUpperCase();
  }
}

Map<String, String> javCoverHeaders(JavWork work) {
  if (work.source == 'javdb') {
    return {
      'User-Agent': javBrowserUserAgent,
      'Referer': 'https://javdb.com/',
      'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
    };
  }
  if (work.source == 'missav') {
    return {
      'User-Agent': javBrowserUserAgent,
      'Referer': 'https://missav123.com/',
      'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
    };
  }
  if (work.source == 'javlib') {
    return {
      'User-Agent': javBrowserUserAgent,
      'Referer': 'https://www.javlibrary.com/cn/',
      'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
    };
  }
  return {'User-Agent': javBrowserUserAgent};
}

class JavTopSwitchButton extends StatelessWidget {
  const JavTopSwitchButton({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.accent = javAccent,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: selected
                ? accent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.06),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.85)
                  : Colors.white.withValues(alpha: 0.14),
              width: selected ? 1.2 : 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? accent : Colors.white.withValues(alpha: 0.62),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.68),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class JavPillButton extends StatelessWidget {
  const JavPillButton({
    super.key,
    required this.label,
    this.icon,
    this.selected = false,
    this.accent = javAccent,
    this.onTap,
    this.dense = false,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final Color accent;
  final VoidCallback? onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(
            horizontal: dense ? 10 : 13,
            vertical: dense ? 6 : 8,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: selected
                ? accent.withValues(alpha: 0.24)
                : Colors.white.withValues(alpha: 0.055),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.9)
                  : Colors.white.withValues(alpha: 0.12),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: dense ? 14 : 15,
                  color: selected
                      ? accent
                      : Colors.white.withValues(alpha: 0.65),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: dense ? 11.5 : 12,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class JavCoverRatioCache {
  JavCoverRatioCache._();

  static final Map<String, double> _ratios = <String, double>{};

  static double? get(String url) {
    if (url.trim().isEmpty) return null;
    return _ratios[url];
  }

  static void put(String url, double ratio) {
    if (url.trim().isEmpty || ratio <= 0) return;
    if (_ratios.length >= 800 && !_ratios.containsKey(url)) {
      _ratios.remove(_ratios.keys.first);
    }
    _ratios[url] = ratio;
  }
}

class JavCoverCard extends StatefulWidget {
  const JavCoverCard({
    super.key,
    required this.work,
    required this.blur,
    this.favorite = false,
    this.marked = false,
    this.onTap,
    this.onOpenMenu,
    this.onSecondaryTap,
    this.coverFit = BoxFit.cover,
    this.showDate = false,
    this.dynamicAspectRatio = false,
  });

  final JavWork work;
  final bool blur;
  final bool favorite;
  final bool marked;
  final VoidCallback? onTap;
  final VoidCallback? onOpenMenu;
  final VoidCallback? onSecondaryTap;
  final BoxFit coverFit;
  final bool showDate;

  /// true 时卡片外框按封面图片原始宽高比自适应，不再使用固定长竖框。
  final bool dynamicAspectRatio;

  @override
  State<JavCoverCard> createState() => _JavCoverCardState();
}

class _JavCoverCardState extends State<JavCoverCard> {
  static const double _fallbackAspectRatio = 0.70;

  double _aspectRatio = _fallbackAspectRatio;
  String _ratioUrl = '';
  ImageStream? _ratioStream;
  ImageStreamListener? _ratioListener;

  JavWork get work => widget.work;

  @override
  void initState() {
    super.initState();
    _aspectRatio = JavCoverRatioCache.get(work.cover) ?? _fallbackAspectRatio;
  }

  @override
  void didUpdateWidget(covariant JavCoverCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.cover != widget.work.cover) {
      _detachRatioStream();
      _aspectRatio =
          JavCoverRatioCache.get(widget.work.cover) ?? _fallbackAspectRatio;
    }
  }

  @override
  void dispose() {
    _detachRatioStream();
    super.dispose();
  }

  void _detachRatioStream() {
    final stream = _ratioStream;
    final listener = _ratioListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _ratioStream = null;
    _ratioListener = null;
    _ratioUrl = '';
  }

  void _applyRatioEventually(String url, double ratio) {
    if (!mounted || _ratioUrl != url) return;
    if ((ratio - _aspectRatio).abs() <= 0.002) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _ratioUrl != url) return;
      if ((ratio - _aspectRatio).abs() <= 0.002) return;
      setState(() => _aspectRatio = ratio);
    });
  }

  void _rememberCoverRatio(ImageProvider provider) {
    if (!widget.dynamicAspectRatio || work.cover.trim().isEmpty) return;
    if (!mounted) return;
    final url = work.cover;
    final cached = JavCoverRatioCache.get(url);
    if (cached != null) {
      if ((cached - _aspectRatio).abs() > 0.002) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if ((cached - _aspectRatio).abs() > 0.002) {
            setState(() => _aspectRatio = cached);
          }
        });
      }
      return;
    }
    if (_ratioUrl == url && _ratioStream != null) return;
    _detachRatioStream();
    _ratioUrl = url;
    final stream = provider.resolve(const ImageConfiguration());
    final listener = ImageStreamListener((info, _) {
      final w = info.image.width.toDouble();
      final h = info.image.height.toDouble();
      if (w <= 0 || h <= 0) return;
      final ratio = (w / h).clamp(0.35, 2.5).toDouble();
      JavCoverRatioCache.put(url, ratio);
      _applyRatioEventually(url, ratio);
    }, onError: (_, _) {});
    _ratioStream = stream;
    _ratioListener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final sourceColor = javSourceColor(work.source);
    final dynamicRatio = widget.dynamicAspectRatio;
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: Colors.white.withValues(alpha: 0.055),
            child: work.cover.trim().isEmpty
                ? const _CoverPlaceholder()
                : ImageFiltered(
                    enabled: widget.blur,
                    imageFilter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
                    child: CachedNetworkImage(
                      imageUrl: work.cover,
                      httpHeaders: javCoverHeaders(work),
                      fit: dynamicRatio ? BoxFit.contain : widget.coverFit,
                      memCacheWidth: 520,
                      fadeInDuration: const Duration(milliseconds: 180),
                      placeholder: (_, _) => const _CoverPlaceholder(),
                      errorWidget: (_, _, _) => const _CoverPlaceholder(),
                      imageBuilder: dynamicRatio
                          ? (context, imageProvider) {
                              _rememberCoverRatio(imageProvider);
                              return Image(
                                image: imageProvider,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              );
                            }
                          : null,
                    ),
                  ),
          ),
          if (widget.blur)
            const Center(
              child: Icon(
                Icons.visibility_off_rounded,
                color: Colors.white70,
                size: 26,
              ),
            ),
          // 顶部渐变，提升角标可读性。
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 34,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.62),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 7,
            top: 7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: sourceColor.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                javSourceLabel(work.source),
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF15151A),
                  height: 1.1,
                ),
              ),
            ),
          ),
          if (widget.favorite || widget.marked)
            Positioned(
              right: 6,
              top: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.favorite)
                    const Icon(
                      Icons.favorite_rounded,
                      size: 16,
                      color: Color(0xFFFF5B7A),
                    ),
                  if (widget.marked) ...[
                    if (widget.favorite) const SizedBox(width: 3),
                    const Icon(
                      Icons.bookmark_rounded,
                      size: 16,
                      color: Color(0xFFFFD166),
                    ),
                  ],
                ],
              ),
            ),
          if (work.duration.trim().isNotEmpty)
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  work.duration.trim(),
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onOpenMenu,
      onSecondaryTap: widget.onSecondaryTap ?? widget.onOpenMenu,
      child: Column(
        mainAxisSize: dynamicRatio ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (dynamicRatio)
            AspectRatio(aspectRatio: _aspectRatio, child: cover)
          else
            Expanded(child: cover),
          const SizedBox(height: 6),
          Row(
            children: [
              Flexible(
                child: Text(
                  work.displayCode.isEmpty
                      ? javSourceLabel(work.source)
                      : work.displayCode,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: sourceColor.withValues(alpha: 0.95),
                    height: 1.15,
                  ),
                ),
              ),
              if (work.hasMagnet) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4.5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2E9E5B),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    '有磁链',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.1,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Text(
            work.title.trim().isEmpty ? '（无标题）' : work.title.trim(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.22,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.88),
            ),
          ),
          if (widget.showDate && work.date.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              work.date.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.48),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(
        Icons.movie_creation_outlined,
        color: Colors.white30,
        size: 30,
      ),
    );
  }
}

class JavCoverGrid extends StatelessWidget {
  const JavCoverGrid({
    super.key,
    required this.works,
    required this.blur,
    required this.onTap,
    this.onOpenMenu,
    this.favorites = const [],
    this.marks = const [],
    this.padding = const EdgeInsets.fromLTRB(4, 8, 14, 120),
    this.footer,
    this.crossAxisCount = 3,
    this.coverFit = BoxFit.cover,
    this.showDate = false,
    this.childAspectRatio = 0.56,
    this.dynamicCoverRatio = true,
  });

  final List<JavWork> works;
  final bool blur;
  final void Function(JavWork work) onTap;
  final void Function(JavWork work)? onOpenMenu;
  final List<JavWork> favorites;
  final List<JavWork> marks;
  final EdgeInsets padding;
  final Widget? footer;
  final int crossAxisCount;
  final BoxFit coverFit;
  final bool showDate;
  final double childAspectRatio;

  /// true 时使用 masonry 网格，每张卡片外框跟随封面原始比例。
  final bool dynamicCoverRatio;

  bool _inList(List<JavWork> list, String id) => list.any((e) => e.id == id);

  @override
  Widget build(BuildContext context) {
    Widget buildCard(BuildContext context, int index) {
      final work = works[index];
      return JavCoverCard(
        work: work,
        blur: blur,
        favorite: _inList(favorites, work.id),
        marked: _inList(marks, work.id),
        coverFit: coverFit,
        showDate: showDate,
        dynamicAspectRatio: dynamicCoverRatio,
        onTap: () => onTap(work),
        onOpenMenu: onOpenMenu == null ? null : () => onOpenMenu!(work),
      );
    }

    final Widget gridSliver = dynamicCoverRatio
        ? SliverMasonryGrid.count(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 16,
            crossAxisSpacing: 12,
            childCount: works.length,
            itemBuilder: buildCard,
          )
        : SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: 12,
              mainAxisSpacing: 16,
              childAspectRatio: childAspectRatio,
            ),
            delegate: SliverChildBuilderDelegate(
              buildCard,
              childCount: works.length,
            ),
          );

    final safeBottomPadding = floatingSectionBottomInset(
      context,
      minimum: padding.bottom,
    );
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: footer == null
              ? padding.copyWith(bottom: safeBottomPadding)
              : padding.copyWith(bottom: 12),
          sliver: gridSliver,
        ),
        if (footer != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(4, 8, 14, safeBottomPadding),
              child: Center(child: footer!),
            ),
          ),
      ],
    );
  }
}

/// 右下角缩放控件：减号显示更多列（卡片变小），加号放大卡片。
class JavZoomControls extends StatelessWidget {
  const JavZoomControls({
    super.key,
    required this.columns,
    required this.onMinus,
    required this.onPlus,
  });

  final int columns;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  static const minColumns = 2;
  static const maxColumns = 5;

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, VoidCallback? onTap, String tip) {
      return Tooltip(
        message: tip,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(
              icon,
              size: 19,
              color: onTap == null
                  ? Colors.white24
                  : Colors.white.withValues(alpha: 0.86),
            ),
          ),
        ),
      );
    }

    return Material(
      color: const Color(0xFF1B1D28).withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(14),
      elevation: 6,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            btn(
              Icons.remove_rounded,
              columns >= maxColumns ? null : onMinus,
              '缩小卡片（显示更多列）',
            ),
            Text(
              '$columns 列',
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: Colors.white70,
              ),
            ),
            btn(
              Icons.add_rounded,
              columns <= minColumns ? null : onPlus,
              '放大卡片',
            ),
          ],
        ),
      ),
    );
  }
}

class JavLoadMoreFooter extends StatelessWidget {
  const JavLoadMoreFooter({
    super.key,
    required this.hasMore,
    required this.loading,
    required this.onTap,
  });

  final bool hasMore;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (!hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          '已经到底了',
          style: TextStyle(
            fontSize: 11.5,
            color: Colors.white.withValues(alpha: 0.35),
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: loading ? null : onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white70,
        side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
      ),
      icon: loading
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.expand_more_rounded, size: 18),
      label: Text(loading ? '加载中…' : '加载更多'),
    );
  }
}

class JavEmptyView extends StatelessWidget {
  const JavEmptyView({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle = '',
    this.action,
    this.onRefresh,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final content = Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 110),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: Colors.white.withValues(alpha: 0.28)),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
    return _wrapJavRefresh(content, onRefresh);
  }
}

class JavLoadingView extends StatelessWidget {
  const JavLoadingView({super.key, this.label = '正在加载…'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 96),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(height: 12),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: Colors.white.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class JavErrorView extends StatelessWidget {
  const JavErrorView({
    super.key,
    required this.message,
    this.onRetry,
    this.onVerify,
    this.onRefresh,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onVerify;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final content = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 20, 28, 110),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              size: 40,
              color: Color(0xFFFFC46B),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                if (onRetry != null)
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重试'),
                  ),
                if (onVerify != null)
                  OutlinedButton.icon(
                    onPressed: onVerify,
                    icon: const Icon(Icons.verified_user_outlined, size: 18),
                    label: const Text('打开验证页'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    return _wrapJavRefresh(content, onRefresh);
  }
}

Widget _wrapJavRefresh(Widget content, Future<void> Function()? onRefresh) {
  if (onRefresh == null) return content;
  return RefreshIndicator(
    onRefresh: onRefresh,
    child: LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [SizedBox(height: constraints.maxHeight, child: content)],
      ),
    ),
  );
}

Future<void> showJavWorkMenu(
  BuildContext context,
  WidgetRef ref,
  JavWork work, {
  VoidCallback? onPlay,
  VoidCallback? onOpenDetail,
}) async {
  final favorite = ref.read(javFavoritesProvider).any((e) => e.id == work.id);
  final marked = ref.read(javMarksProvider).any((e) => e.id == work.id);
  final want =
      work.wantWatched ||
      ref.read(javLocalWantProvider).any((e) => e.id == work.id);
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF1D1F2A),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      Widget tile(IconData icon, String title, String value, {Color? color}) {
        return ListTile(
          dense: true,
          leading: Icon(icon, color: color ?? Colors.white70, size: 21),
          title: Text(
            title,
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
          ),
          onTap: () => Navigator.of(ctx).pop(value),
        );
      }

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${work.displayCode}  ${work.title}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white12, height: 1),
              tile(
                favorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                favorite ? '取消本地收藏' : '加入本地收藏',
                'favorite',
                color: const Color(0xFFFF6B8B),
              ),
              tile(
                marked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                marked ? '取消本地标记' : '本地标记',
                'mark',
                color: const Color(0xFFFFD166),
              ),
              if (work.source == 'javdb')
                tile(
                  want ? Icons.visibility_rounded : Icons.visibility_outlined,
                  want ? '取消想看（本地）' : '想看（离线本地）',
                  'want',
                  color: const Color(0xFFFFB454),
                ),
              tile(
                Icons.playlist_add_rounded,
                '存入 JavDB 清单（在线）',
                'stored_list',
                color: const Color(0xFFFFB454),
              ),
              tile(
                Icons.play_circle_fill_rounded,
                '用已开启片源识别并播放',
                'play',
                color: const Color(0xFF7CE0A3),
              ),
              if (onOpenDetail != null)
                tile(Icons.info_outline_rounded, '查看详情', 'detail'),
              if (work.pageUrl.trim().isNotEmpty)
                tile(Icons.open_in_browser_rounded, '在外部浏览器打开原页面', 'external'),
              tile(Icons.copy_rounded, '复制番号', 'copy'),
            ],
          ),
        ),
      );
    },
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case 'favorite':
      final added = await ref.read(javFavoritesProvider.notifier).toggle(work);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(added ? '已加入本地收藏（离线）' : '已取消本地收藏')),
        );
      }
    case 'mark':
      final added = await ref.read(javMarksProvider.notifier).toggle(work);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(added ? '已添加本地标记（离线）' : '已取消本地标记')),
        );
      }
    case 'want':
      final added = await ref.read(javLocalWantProvider.notifier).toggle(work);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(added ? '已加入「我想看的」（离线本地）' : '已取消想看')),
        );
      }
    case 'stored_list':
      await showJavStoredListSheet(context, ref, work);
    case 'play':
      if (onPlay != null) {
        onPlay();
      } else {
        await playJavFromEnabledSources(context, ref, work);
      }
    case 'detail':
      onOpenDetail?.call();
    case 'external':
      await openJavExternalUrl(work.pageUrl);
    case 'copy':
      await Clipboard.setData(ClipboardData(text: work.displayCode));
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('已复制番号 ${work.displayCode}')));
      }
  }
}

/// JavDB 登录页返回后的持久化辅助。
Future<bool> loginJavDbWithWebView(BuildContext context, WidgetRef ref) async {
  final result = await Navigator.of(context, rootNavigator: true)
      .push<JavWebLoginResult>(
        MaterialPageRoute(builder: (_) => const JavLoginWebScreen()),
      );
  if (result == null) return false;
  await ref
      .read(javDbAuthProvider.notifier)
      .save(cookie: result.cookie, userAgent: result.userAgent);
  return true;
}

/// 「存入清单」：把当前作品保存到 JavDB 账号的某个清单（支持新建清单）。
Future<void> showJavStoredListSheet(
  BuildContext context,
  WidgetRef ref,
  JavWork work,
) async {
  final auth = ref.read(javDbAuthProvider);
  if (!auth.isLoggedIn) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('请先登录 JavDB，再存入账号清单')));
    return;
  }
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF1D1F2A),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            14,
            18,
            18 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.playlist_add_rounded,
                    color: Color(0xFFFFB454),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '存入 JavDB 清单',
                      style: TextStyle(
                        color: Colors.white,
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
              Text(
                '${work.displayCode}  ${work.title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 11.5,
                ),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: FutureBuilder<List<JavListItem>>(
                  future: JavApiService.fetchJavDbLists(
                    cookie: auth.cookieHeader,
                    userAgent: auth.effectiveUserAgent,
                  ),
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      );
                    }
                    if (snap.hasError) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Text(
                          javErrorMessage(
                            snap.error!,
                            fallback: '获取清单失败，请稍后重试',
                          ),
                          style: const TextStyle(
                            color: Color(0xFFFFC46B),
                            fontSize: 12,
                          ),
                        ),
                      );
                    }
                    final lists = snap.data ?? const <JavListItem>[];
                    return ListView(
                      shrinkWrap: true,
                      children: [
                        for (final list in lists)
                          ListTile(
                            dense: true,
                            leading: const Icon(
                              Icons.video_library_rounded,
                              color: Color(0xFFFFB454),
                              size: 20,
                            ),
                            title: Text(
                              list.title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                              ),
                            ),
                            subtitle: Text(
                              list.count.isEmpty
                                  ? 'JavDB 清单'
                                  : '共 ${list.count} 部',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.45),
                                fontSize: 11,
                              ),
                            ),
                            trailing: const Icon(
                              Icons.add_circle_outline_rounded,
                              color: Colors.white54,
                              size: 20,
                            ),
                            onTap: () =>
                                Navigator.of(ctx).pop('list:${list.id}'),
                          ),
                        if (lists.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Text(
                              '账号里还没有清单，可点下方新建一个。',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.45),
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(ctx).pop('new'),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('新建清单并存入'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (!context.mounted || action == null) return;
  String? listId;
  String? newName;
  if (action == 'new') {
    final ctrl = TextEditingController();
    newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建 JavDB 清单'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入清单名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('创建并存入'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newName == null || newName.trim().isEmpty) return;
  } else if (action.startsWith('list:')) {
    listId = action.substring('list:'.length);
  }
  try {
    if (newName != null) {
      await JavApiService.createJavDbListWithWork(
        work,
        newName,
        cookie: auth.cookieHeader,
        userAgent: auth.effectiveUserAgent,
      );
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('已创建清单「${newName.trim()}」并存入')));
      }
    } else if (listId != null && listId.isNotEmpty) {
      await JavApiService.saveJavDbVideoToList(
        work,
        JavListItem(title: '', url: '/users/list_detail?id=$listId'),
        checked: true,
        cookie: auth.cookieHeader,
        userAgent: auth.effectiveUserAgent,
      );
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('已存入 JavDB 清单')));
      }
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(javErrorMessage(e, fallback: '存入清单失败，请稍后重试'))),
      );
    }
  }
}

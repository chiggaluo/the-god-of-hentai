import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../safe_mode.dart';
import 'western_models.dart';
import 'western_playback.dart';
import 'western_sites.dart';
import 'western_store.dart';
import 'western_web.dart';

const Color kWesternBg = Color(0xFF0E1016);
const Color kWesternPanel = Color(0xFF171A22);
const Color kWesternPanelHi = Color(0xFF202431);
const Color kWesternAccent = Color(0xFF6CB8FF);
const Color kWesternText = Color(0xFFF2F5FA);
const Color kWesternMuted = Color(0xFF98A2B3);

String westernQualityLabel(String quality) {
  switch (quality) {
    case '1080p':
      return '1080P';
    case '720p':
      return '720P';
    case '480p':
      return '480P';
    case '360p':
      return '360P';
    default:
      return '自动（电脑最高 / 手机 720P）';
  }
}

Map<String, String> westernCoverHeaders(WesternWork work, String userAgent) {
  final origin = WesternSites.originOf(work.pageUrl);
  final ref = origin.isEmpty ? WesternSites.phBase : '$origin/';
  return {
    'Referer': ref,
    'User-Agent': userAgent.trim().isEmpty
        ? westernBrowserUserAgent
        : userAgent.trim(),
    'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
  };
}

void showWesternSnack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
}

class WesternTopSwitchButton extends StatelessWidget {
  const WesternTopSwitchButton({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: active ? kWesternAccent : kWesternPanel,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
            child: Text(
              label,
              style: TextStyle(
                color: active ? const Color(0xFF0B1522) : kWesternText,
                fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                fontSize: 13,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WesternPillButton extends StatelessWidget {
  const WesternPillButton({
    super.key,
    required this.label,
    this.icon,
    this.active = false,
    this.onTap,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fg = active ? const Color(0xFF0B1522) : kWesternText;
    return Material(
      color: active ? kWesternAccent : kWesternPanel,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 13,
            vertical: compact ? 6 : 8,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: compact ? 15 : 16, color: fg),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: compact ? 12 : 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class WesternCoverCard extends StatelessWidget {
  const WesternCoverCard({
    super.key,
    required this.work,
    required this.blurred,
    required this.headers,
    required this.favorite,
    required this.marked,
    required this.onTap,
    required this.onMenu,
    this.onLongPress,
  });

  final WesternWork work;
  final bool blurred;
  final Map<String, String> headers;
  final bool favorite;
  final bool marked;
  final VoidCallback onTap;
  final VoidCallback onMenu;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    Widget cover = work.cover.isEmpty
        ? const _CoverPlaceholder()
        : Image.network(
            work.cover,
            headers: headers,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const _CoverPlaceholder(),
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              return Stack(
                fit: StackFit.expand,
                children: [
                  const _CoverPlaceholder(),
                  Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: kWesternAccent.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
    final effectiveBlur = blurred || SafeModeScope.enabledOf(context);
    if (effectiveBlur) {
      cover = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
        child: cover,
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress ?? onMenu,
      onSecondaryTapDown: (_) => onMenu(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: kWesternPanel, child: cover),
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        work.previewOnly ? '导览预览' : work.siteName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: kWesternText,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  if (work.duration.trim().isNotEmpty)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          work.duration,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  if (favorite || marked)
                    Positioned(
                      right: 5,
                      top: 5,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (favorite)
                            const Icon(
                              Icons.favorite,
                              size: 15,
                              color: Color(0xFFFF5D7A),
                            ),
                          if (marked)
                            const Padding(
                              padding: EdgeInsets.only(left: 2),
                              child: Icon(
                                Icons.bookmark,
                                size: 15,
                                color: Color(0xFFFFC857),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            work.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: kWesternText,
              fontSize: 12,
              height: 1.25,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            work.maker.trim().isNotEmpty ? work.maker : work.siteName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: kWesternMuted,
              fontSize: 10,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: kWesternPanel,
      alignment: Alignment.center,
      child: const Icon(
        Icons.movie_creation_outlined,
        color: kWesternMuted,
        size: 26,
      ),
    );
  }
}

class WesternCoverGrid extends StatefulWidget {
  const WesternCoverGrid({
    super.key,
    required this.works,
    required this.blurred,
    required this.headersBuilder,
    required this.favoriteIds,
    required this.markedIds,
    required this.onTapWork,
    required this.onMenuWork,
    this.onLoadMore,
    this.hasMore = false,
    this.loadingMore = false,
    this.header,
    this.footer,
    this.bottomPadding = 28,
  });

  final List<WesternWork> works;
  final bool blurred;
  final Map<String, String> Function(WesternWork work) headersBuilder;
  final Set<String> favoriteIds;
  final Set<String> markedIds;
  final void Function(WesternWork work) onTapWork;
  final void Function(WesternWork work) onMenuWork;
  final VoidCallback? onLoadMore;
  final bool hasMore;
  final bool loadingMore;
  final Widget? header;
  final Widget? footer;
  final double bottomPadding;

  @override
  State<WesternCoverGrid> createState() => _WesternCoverGridState();
}

class _WesternCoverGridState extends State<WesternCoverGrid> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (!widget.hasMore || widget.loadingMore || widget.onLoadMore == null) {
      return;
    }
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 240) {
      widget.onLoadMore!();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 620;
        final hPad = compact ? 10.0 : 16.0;
        final spacing = compact ? 9.0 : 12.0;
        final itemWidth = (constraints.maxWidth - hPad * 2 - spacing * 2) / 3;
        final extent = itemWidth * 9 / 16 + (compact ? 55 : 59);
        return CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (widget.header != null)
              SliverToBoxAdapter(child: widget.header),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: compact ? 12 : 16,
                  crossAxisSpacing: spacing,
                  mainAxisExtent: extent,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final work = widget.works[index];
                  return WesternCoverCard(
                    work: work,
                    blurred: widget.blurred,
                    headers: widget.headersBuilder(work),
                    favorite: widget.favoriteIds.contains(work.id),
                    marked: widget.markedIds.contains(work.id),
                    onTap: () => widget.onTapWork(work),
                    onMenu: () => widget.onMenuWork(work),
                  );
                }, childCount: widget.works.length),
              ),
            ),
            if (widget.footer != null)
              SliverToBoxAdapter(child: widget.footer),
            if (widget.loadingMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                  ),
                ),
              )
            else if (widget.hasMore && widget.onLoadMore != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 14),
                  child: Center(
                    child: WesternPillButton(
                      label: '加载更多',
                      icon: Icons.expand_more,
                      compact: true,
                      onTap: widget.onLoadMore,
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: widget.bottomPadding),
            ),
          ],
        );
      },
    );
  }
}

class WesternEmptyView extends StatelessWidget {
  const WesternEmptyView({
    super.key,
    required this.title,
    this.subtitle = '',
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.onRefresh,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final content = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: kWesternMuted),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: kWesternText,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (subtitle.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: kWesternMuted,
                  fontSize: 12.5,
                  height: 1.5,
                ),
              ),
            ],
            if (actionLabel != null || secondaryLabel != null) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (actionLabel != null)
                    WesternPillButton(
                      label: actionLabel!,
                      active: true,
                      onTap: onAction,
                    ),
                  if (secondaryLabel != null)
                    WesternPillButton(
                      label: secondaryLabel!,
                      onTap: onSecondary,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
    final refresh = onRefresh;
    if (refresh == null) return content;
    return RefreshIndicator(
      color: kWesternAccent,
      backgroundColor: kWesternPanel,
      onRefresh: refresh,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: constraints.maxHeight, child: content),
          ],
        ),
      ),
    );
  }
}

class WesternErrorView extends StatelessWidget {
  const WesternErrorView({
    super.key,
    required this.message,
    required this.onRetry,
    this.extraLabel,
    this.onExtra,
    this.onRefresh,
  });

  final String message;
  final VoidCallback onRetry;
  final String? extraLabel;
  final VoidCallback? onExtra;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    return WesternEmptyView(
      icon: Icons.cloud_off_outlined,
      title: '加载失败',
      subtitle: message,
      actionLabel: '重新加载',
      onAction: onRetry,
      secondaryLabel: extraLabel,
      onSecondary: onExtra,
      onRefresh: onRefresh,
    );
  }
}

class WesternLoadMoreFooter extends StatelessWidget {
  const WesternLoadMoreFooter({
    super.key,
    required this.loading,
    required this.hasMore,
    required this.onLoadMore,
  });

  final bool loading;
  final bool hasMore;
  final VoidCallback? onLoadMore;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          ),
        ),
      );
    }
    if (!hasMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: Text(
            '已经到底了',
            style: TextStyle(color: kWesternMuted, fontSize: 11.5),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 14),
      child: Center(
        child: WesternPillButton(
          label: '加载更多',
          icon: Icons.expand_more,
          compact: true,
          onTap: onLoadMore,
        ),
      ),
    );
  }
}

Future<String?> showWesternQualityPicker(
  BuildContext context,
  String current,
) {
  const options = ['auto', '1080p', '720p', '480p', '360p'];
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: kWesternPanel,
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text(
                  '默认清晰度',
                  style: TextStyle(
                    color: kWesternText,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              for (final q in options)
                ListTile(
                  dense: true,
                  title: Text(
                    westernQualityLabel(q),
                    style: TextStyle(
                      color: q == current ? kWesternAccent : kWesternText,
                      fontWeight: q == current
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                  trailing: q == current
                      ? const Icon(Icons.check, color: kWesternAccent)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(q),
                ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> showWesternWorkMenu(
  BuildContext context,
  WidgetRef ref,
  WesternWork work, {
  VoidCallback? onOpenDetail,
}) async {
  final favorites = ref.read(westernFavoritesProvider);
  final marks = ref.read(westernMarksProvider);
  final isFav = favorites.any((w) => w.id == work.id);
  final isMarked = marks.any((w) => w.id == work.id);
  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: kWesternPanel,
    builder: (ctx) {
      Widget item(IconData icon, String label, String value) {
        return ListTile(
          dense: true,
          leading: Icon(icon, color: kWesternAccent, size: 20),
          title: Text(
            label,
            style: const TextStyle(color: kWesternText, fontSize: 13.5),
          ),
          onTap: () => Navigator.of(ctx).pop(value),
        );
      }

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                child: Text(
                  work.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: kWesternText,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (onOpenDetail != null)
                item(Icons.open_in_new, '查看详情', 'detail'),
              if (!work.previewOnly)
                item(Icons.play_circle_outline, '立即播放', 'play'),
              item(
                isFav ? Icons.heart_broken_outlined : Icons.favorite_border,
                isFav ? '取消喜欢' : '喜欢',
                'fav',
              ),
              item(
                isMarked ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined,
                isMarked ? '取消标记' : '标记',
                'mark',
              ),
              item(Icons.link, '复制链接', 'copy'),
              item(Icons.language, '原网页', 'external'),
            ],
          ),
        ),
      );
    },
  );
  if (action == null) return;
  switch (action) {
    case 'detail':
      onOpenDetail?.call();
      break;
    case 'play':
      if (context.mounted) {
        await playWesternFromEnabledSources(context, ref, work);
      }
      break;
    case 'fav':
      if (context.mounted) {
        final nowFav = await ref
            .read(westernFavoritesProvider.notifier)
            .toggle(work);
        showWesternSnack(context, nowFav ? '已加入喜欢' : '已取消喜欢');
      }
      break;
    case 'mark':
      if (context.mounted) {
        final nowMarked = await ref
            .read(westernMarksProvider.notifier)
            .toggle(work);
        showWesternSnack(context, nowMarked ? '已标记' : '已取消标记');
      }
      break;
    case 'copy':
      await Clipboard.setData(ClipboardData(text: work.pageUrl));
      if (context.mounted) showWesternSnack(context, '链接已复制');
      break;
    case 'external':
      await openWesternExternalUrl(work.pageUrl, context: context);
      break;
  }
}

Future<bool> loginPornhubWithWebView(
  BuildContext context,
  WidgetRef ref,
) async {
  final result = await Navigator.of(context, rootNavigator: true).push<WesternLoginResult>(
    MaterialPageRoute(builder: (_) => const PornhubLoginWebScreen()),
  );
  if (result == null) return false;
  await ref
      .read(westernAuthProvider.notifier)
      .save(cookie: result.cookie, userAgent: result.userAgent);
  if (context.mounted) showWesternSnack(context, '已保存 Pornhub 登录状态');
  return true;
}
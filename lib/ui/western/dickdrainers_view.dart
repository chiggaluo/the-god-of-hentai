import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../safe_mode.dart';
import '../shell/floating_section_nav.dart';
import 'western_api.dart';
import 'western_detail_screen.dart';
import 'western_models.dart';
import 'western_store.dart';
import 'western_widgets.dart';

class DickDrainersView extends ConsumerStatefulWidget {
  const DickDrainersView({super.key});

  @override
  ConsumerState<DickDrainersView> createState() => _DickDrainersViewState();
}

class _DickDrainersViewState extends ConsumerState<DickDrainersView> {
  List<WesternWork> _works = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  Future<void> _load({bool forceRefresh = false}) async {
    setState(() {
      _loading = _works.isEmpty;
      _error = null;
    });
    try {
      final result = await WesternApiService.fetchDickDrainersLatest(
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _works = result.works;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = westernErrorMessage(e, fallback: 'DickDrainers 主页加载失败，请稍后重试');
      });
    }
  }

  void _openDetail(WesternWork work) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => WesternDetailScreen(work: work)));
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(westernSettingsProvider);
    final favorites = ref.watch(westernFavoritesProvider);
    final marks = ref.watch(westernMarksProvider);
    final favIds = favorites.map((e) => e.id).toSet();
    final markIds = marks.map((e) => e.id).toSet();
    final auth = ref.watch(westernAuthProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 12, 8),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: kWesternPanel,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.info_outline, size: 14, color: kWesternMuted),
                    SizedBox(width: 5),
                    Text(
                      '官方主页 · 无需登录 · 固定上次页面（手动刷新才会更新）',
                      style: TextStyle(
                        color: kWesternMuted,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: '刷新',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.refresh, size: 19, color: kWesternText),
                onPressed: _loading ? null : () => _load(forceRefresh: true),
              ),
            ],
          ),
        ),
        Expanded(child: _buildBody(settings, auth, favIds, markIds)),
      ],
    );
  }

  Widget _buildBody(
    WesternSettingsState settings,
    WesternAuthState auth,
    Set<String> favIds,
    Set<String> markIds,
  ) {
    if (_loading && _works.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _works.isEmpty) {
      return WesternErrorView(
        message: _error!,
        onRetry: () => _load(forceRefresh: true),
        onRefresh: () => _load(forceRefresh: true),
      );
    }
    if (_works.isEmpty) {
      return WesternEmptyView(
        icon: Icons.image_outlined,
        title: '导览页没有可解析的预览图',
        subtitle: 'DickDrainers 官方导览页结构可能发生变化，可稍后重试或打开原网页。',
        actionLabel: '刷新',
        onAction: () => _load(forceRefresh: true),
        onRefresh: () => _load(forceRefresh: true),
      );
    }
    return RefreshIndicator(
      color: kWesternAccent,
      backgroundColor: kWesternPanel,
      onRefresh: () => _load(forceRefresh: true),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          14,
          4,
          14,
          floatingSectionBottomInset(context, minimum: 32),
        ),
        itemCount: _works.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 16),
        itemBuilder: (context, index) {
          if (index == _works.length) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                  child: Text(
                    '说明：以上为 DickDrainers 官方导览预览；每部作品竖排展示全部预览图与信息，'
                    '点击进入详情后，会通过欧美板块已开启的片源按标题识别并播放。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: kWesternMuted.withValues(alpha: 0.9),
                      fontSize: 11.5,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            );
          }
          final work = _works[index];
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: _DickDrainersWorkCard(
                work: work,
                blurred: settings.coverBlur,
                headers: westernCoverHeaders(work, auth.effectiveUserAgent),
                favorite: favIds.contains(work.id),
                marked: markIds.contains(work.id),
                onTap: () => _openDetail(work),
                onMenu: () => showWesternWorkMenu(
                  context,
                  ref,
                  work,
                  onOpenDetail: () => _openDetail(work),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DickDrainersWorkCard extends StatelessWidget {
  const _DickDrainersWorkCard({
    required this.work,
    required this.blurred,
    required this.headers,
    required this.favorite,
    required this.marked,
    required this.onTap,
    required this.onMenu,
  });

  final WesternWork work;
  final bool blurred;
  final Map<String, String> headers;
  final bool favorite;
  final bool marked;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final effectiveBlur = blurred || SafeModeScope.enabledOf(context);
    final allImages = <String>[];
    for (final raw in [work.cover, ...work.previewImages]) {
      final url = raw.trim();
      if (url.isNotEmpty && !allImages.contains(url)) allImages.add(url);
    }
    final mainImage = work.cover.trim().isNotEmpty
        ? work.cover.trim()
        : (allImages.isNotEmpty ? allImages.first : '');
    final otherImages = allImages
        .where((url) => url != mainImage)
        .toList(growable: false);
    final metaChips = <Widget>[
      if (work.date.trim().isNotEmpty)
        _DdInfoChip(
          icon: Icons.calendar_today_rounded,
          label: work.date.trim(),
        ),
      if (work.duration.trim().isNotEmpty)
        _DdInfoChip(icon: Icons.schedule_rounded, label: work.duration.trim()),
      if (work.actresses.isNotEmpty)
        _DdInfoChip(
          icon: Icons.person_outline_rounded,
          label: work.actresses.join(' / '),
          maxWidth: 260,
        ),
      if (work.tags.isNotEmpty)
        _DdInfoChip(
          icon: Icons.sell_outlined,
          label: work.tags.take(6).join(' · '),
          maxWidth: 300,
        ),
    ];

    return Material(
      color: kWesternPanel,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMenu,
        onSecondaryTapDown: (_) => onMenu(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: kWesternPanelHi,
                    child: _DdNetworkImage(
                      url: mainImage,
                      headers: headers,
                      blurred: effectiveBlur,
                      iconSize: 42,
                    ),
                  ),
                  Positioned(
                    left: 10,
                    top: 10,
                    child: _OverlayTag(
                      text: work.siteName.trim().isEmpty
                          ? 'DickDrainers 导览'
                          : '${work.siteName} · 导览',
                    ),
                  ),
                  if (work.duration.trim().isNotEmpty)
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: _OverlayTag(text: work.duration.trim()),
                    ),
                  if (allImages.length > 1)
                    Positioned(
                      left: 10,
                      bottom: 10,
                      child: _OverlayTag(text: '${allImages.length} 张预览'),
                    ),
                  if (favorite || marked)
                    Positioned(
                      right: 10,
                      top: 10,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (favorite)
                            const Icon(
                              Icons.favorite,
                              size: 17,
                              color: Color(0xFFFF5D7A),
                            ),
                          if (marked)
                            const Padding(
                              padding: EdgeInsets.only(left: 4),
                              child: Icon(
                                Icons.bookmark,
                                size: 17,
                                color: Color(0xFFFFC857),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (otherImages.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: SizedBox(
                  height: 92,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: otherImages.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final url = otherImages[index];
                      final galleryIndex = allImages.indexOf(url);
                      return GestureDetector(
                        onTap: () => _showPreviewGallery(
                          context,
                          allImages,
                          galleryIndex < 0 ? 0 : galleryIndex,
                          headers,
                          effectiveBlur,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 148,
                            height: 92,
                            child: ColoredBox(
                              color: kWesternPanelHi,
                              child: _DdNetworkImage(
                                url: url,
                                headers: headers,
                                blurred: effectiveBlur,
                                iconSize: 22,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    work.title.trim().isEmpty ? '未命名作品' : work.title.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: kWesternText,
                      fontSize: 16,
                      height: 1.32,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (metaChips.isNotEmpty) ...[
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: metaChips,
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '点击进入详情，可通过欧美板块已开启的片源识别播放',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: kWesternMuted.withValues(alpha: 0.9),
                            fontSize: 11.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: onTap,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: kWesternAccent,
                          side: BorderSide(
                            color: kWesternAccent.withValues(alpha: 0.4),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.play_circle_outline, size: 17),
                        label: const Text(
                          '详情',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DdNetworkImage extends StatelessWidget {
  const _DdNetworkImage({
    required this.url,
    required this.headers,
    required this.blurred,
    this.iconSize = 28,
  });

  final String url;
  final Map<String, String> headers;
  final bool blurred;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (url.trim().isEmpty) {
      child = _placeholder();
    } else {
      child = Image.network(
        url,
        headers: headers,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _placeholder(),
        loadingBuilder: (context, imageChild, progress) {
          if (progress == null) return imageChild;
          return Stack(
            fit: StackFit.expand,
            children: [
              _placeholder(),
              Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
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
    }
    if (blurred) {
      child = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: child,
      );
    }
    return child;
  }

  Widget _placeholder() {
    return ColoredBox(
      color: kWesternPanelHi,
      child: Center(
        child: Icon(
          Icons.movie_creation_outlined,
          color: kWesternMuted,
          size: iconSize,
        ),
      ),
    );
  }
}

class _OverlayTag extends StatelessWidget {
  const _OverlayTag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _DdInfoChip extends StatelessWidget {
  const _DdInfoChip({
    required this.icon,
    required this.label,
    this.maxWidth = 220,
  });

  final IconData icon;
  final String label;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: kWesternPanelHi,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kWesternMuted.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: kWesternAccent),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFC9D2E0),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _showPreviewGallery(
  BuildContext context,
  List<String> images,
  int initialIndex,
  Map<String, String> headers,
  bool blurred,
) {
  if (images.isEmpty) return;
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.94),
    builder: (_) => _PreviewGalleryDialog(
      images: images,
      initialIndex: initialIndex.clamp(0, images.length - 1),
      headers: headers,
      blurred: blurred,
    ),
  );
}

class _PreviewGalleryDialog extends StatefulWidget {
  const _PreviewGalleryDialog({
    required this.images,
    required this.initialIndex,
    required this.headers,
    required this.blurred,
  });

  final List<String> images;
  final int initialIndex;
  final Map<String, String> headers;
  final bool blurred;

  @override
  State<_PreviewGalleryDialog> createState() => _PreviewGalleryDialogState();
}

class _PreviewGalleryDialogState extends State<_PreviewGalleryDialog> {
  late final PageController _controller;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _go(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.images.length) return;
    _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final safeBlur = widget.blurred || SafeModeScope.enabledOf(context);
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            itemCount: widget.images.length,
            onPageChanged: (value) => setState(() => _index = value),
            itemBuilder: (context, index) {
              Widget image = Image.network(
                widget.images[index],
                headers: widget.headers,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white38,
                    size: 48,
                  ),
                ),
              );
              if (safeBlur) {
                image = ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: image,
                );
              }
              return Center(child: image);
            },
          ),
          Positioned(
            top: 10,
            left: 10,
            right: 10,
            child: SafeArea(
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      '${_index + 1} / ${widget.images.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
          if (_index > 0)
            Positioned(
              left: 8,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton.filledTonal(
                  tooltip: '上一张',
                  onPressed: () => _go(-1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
              ),
            ),
          if (_index < widget.images.length - 1)
            Positioned(
              right: 8,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton.filledTonal(
                  tooltip: '下一张',
                  onPressed: () => _go(1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

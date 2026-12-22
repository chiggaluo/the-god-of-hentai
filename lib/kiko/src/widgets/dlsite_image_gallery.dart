import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../safe_mode.dart';
import 'package:flutter/services.dart';

/// DLsite 作品图片画廊：主图 + 缩略图，支持点击放大、左右切换（首尾循环）。
class DlsiteImageGallery extends StatefulWidget {
  final List<String> images;
  final double aspectRatio;

  const DlsiteImageGallery({
    super.key,
    required this.images,
    this.aspectRatio = 4 / 3,
  });

  @override
  State<DlsiteImageGallery> createState() => _DlsiteImageGalleryState();
}

class _DlsiteImageGalleryState extends State<DlsiteImageGallery> {
  final PageController _pageController = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  int _wrappedIndex(int index) {
    final count = widget.images.length;
    if (count <= 0) return 0;
    return (index % count + count) % count;
  }

  void _goTo(int index) {
    final target = _wrappedIndex(index);
    setState(() => _index = target);
    if (!_pageController.hasClients) return;
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  void _openViewer(int index) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => _DlsiteImageViewer(
          images: widget.images,
          initialIndex: _wrappedIndex(index),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.images.isEmpty) {
      return AspectRatio(
        aspectRatio: widget.aspectRatio,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Container(
            color: theme.colorScheme.surfaceContainerHighest,
            child: const Icon(Icons.image_not_supported_outlined, size: 48),
          ),
        ),
      );
    }

    final hasMultiple = widget.images.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(
            aspectRatio: widget.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pageController,
                  itemCount: widget.images.length,
                  onPageChanged: (index) => setState(() => _index = index),
                  itemBuilder: (context, index) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _openViewer(index),
                    child: DlsiteDetailImage(imageUrl: widget.images[index]),
                  ),
                ),
                if (hasMultiple) ...[
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _GalleryArrowButton(
                        icon: Icons.chevron_left_rounded,
                        tooltip: '上一张',
                        onTap: () => _goTo(_index - 1),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _GalleryArrowButton(
                        icon: Icons.chevron_right_rounded,
                        tooltip: '下一张',
                        onTap: () => _goTo(_index + 1),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_index + 1}/${widget.images.length}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (hasMultiple) ...[
          const SizedBox(height: 8),
          // 使用 Wrap 展示全部缩略图，避免横向列表在桌面端截断最后一张。
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var index = 0; index < widget.images.length; index++)
                _GalleryThumbnail(
                  selected: index == _index,
                  imageUrl: widget.images[index],
                  onTap: () => _goTo(index),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _GalleryArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _GalleryArrowButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.48),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          onPressed: onTap,
          icon: Icon(icon, color: Colors.white, size: 26),
          tooltip: tooltip,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
        ),
      ),
    );
  }
}

class _FullscreenArrowButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _FullscreenArrowButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Material(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: Colors.white, size: 30),
                const SizedBox(height: 1),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GalleryThumbnail extends StatelessWidget {
  final bool selected;
  final String imageUrl;
  final VoidCallback onTap;

  const _GalleryThumbnail({
    required this.selected,
    required this.imageUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 78,
        height: 58,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? theme.colorScheme.primary : Colors.transparent,
            width: 2.5,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: DlsiteDetailImage(imageUrl: imageUrl),
        ),
      ),
    );
  }
}

class _DlsiteImageViewer extends StatefulWidget {
  final List<String> images;
  final int initialIndex;

  const _DlsiteImageViewer({
    required this.images,
    required this.initialIndex,
  });

  @override
  State<_DlsiteImageViewer> createState() => _DlsiteImageViewerState();
}

class _DlsiteImageViewerState extends State<_DlsiteImageViewer> {
  late int _index;
  late final PageController _controller;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.images.length - 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int _wrappedIndex(int index) {
    final count = widget.images.length;
    if (count <= 0) return 0;
    return (index % count + count) % count;
  }

  void _goTo(int index) {
    final target = _wrappedIndex(index);
    setState(() => _index = target);
    if (!_controller.hasClients) return;
    _controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasMultiple = widget.images.length > 1;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _goTo(_index - 1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _goTo(_index + 1),
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
          },
          child: Focus(
            autofocus: true,
            child: Stack(
              children: [
                PageView.builder(
                  controller: _controller,
                  itemCount: widget.images.length,
                  onPageChanged: (index) => setState(() => _index = index),
                  itemBuilder: (context, index) => Center(
                    child: DlsiteDetailImage(
                      imageUrl: widget.images[index],
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 12,
                  right: 12,
                  child: Row(
                    children: [
                      if (hasMultiple)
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
                            '${_index + 1}/${widget.images.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      const Spacer(),
                      Material(
                        color: Colors.black.withValues(alpha: 0.55),
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: IconButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white,
                          ),
                          tooltip: '关闭',
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasMultiple) ...[
                  Positioned(
                    left: 14,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _FullscreenArrowButton(
                        icon: Icons.chevron_left_rounded,
                        label: '上一张',
                        onTap: () => _goTo(_index - 1),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 14,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _FullscreenArrowButton(
                        icon: Icons.chevron_right_rounded,
                        label: '下一张',
                        onTap: () => _goTo(_index + 1),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DlsiteDetailImage extends StatelessWidget {
  final String imageUrl;
  final BoxFit fit;

  const DlsiteDetailImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
  });

  static const Map<String, String> networkHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 Chrome/148.0.0.0 Safari/537.36',
    'Referer': 'https://www.dlsite.com/',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeModeBlur(
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        httpHeaders: networkHeaders,
        placeholder: (_, __) => Container(
          color: theme.colorScheme.surfaceContainerHighest,
        ),
        errorWidget: (_, __, ___) => Container(
          color: theme.colorScheme.surfaceContainerHighest,
          child: Icon(
            Icons.broken_image_outlined,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
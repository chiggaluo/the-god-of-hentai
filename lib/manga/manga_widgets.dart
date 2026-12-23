import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:image/image.dart' as img;

import '../kiko/src/widgets/liquid_glass.dart';
import '../safe_mode.dart';
import 'manga_favorite_state.dart';
import 'manga_highlight.dart';
import 'manga_image_loader.dart';
import 'manga_models.dart';

const mangaAccent = Color(0xFFD1A2FF);
const mangaAccentSoft = Color(0xFF8E6BFF);
const mangaGlassDark = Color(0xD9161A2A);
const mangaFavMarker = Color(0xFF4BE3A3);

/// 漫画列表 / 详情加载与刷新后的统一底部提示。
/// 成功时短暂显示绿色提示；失败时把 ExHentai 返回的真实原因完整展示出来。
void showMangaResultSnack(
  BuildContext context,
  String message, {
  bool success = false,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 108),
      duration: Duration(seconds: success ? 2 : 6),
      backgroundColor: success
          ? const Color(0xF01C4D3D)
          : const Color(0xF05A2232),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
      ),
      content: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            success ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 19,
            color: success ? const Color(0xFF7CF0B8) : const Color(0xFFFFA7B4),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.45,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class MangaImage extends StatefulWidget {
  const MangaImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.headers,
    this.radius = 14,
    this.decodeWidth,
    this.backgroundColor,
    this.errorIconSize = 24,
    this.sourceRect,
    this.maxBytes,
    this.expand = true,
  });

  final String url;
  final BoxFit fit;
  final Map<String, String>? headers;
  final double radius;
  final int? decodeWidth;
  final Color? backgroundColor;
  final double errorIconSize;

  /// 非空时表示从雪碧图（sprite）中裁剪该像素区域显示，例如 E-Hentai 详情页缩略图。
  final Rect? sourceRect;

  /// 图片体积上限（字节）；超过时在后台 isolate 重编码压缩，用于阅读器“图片压缩”。
  final int? maxBytes;

  /// 是否撑满父级宽高。纵向列表里高度不受限，需要设为 false。
  final bool expand;

  @override
  State<MangaImage> createState() => _MangaImageState();
}

class _MangaImageState extends State<MangaImage> {
  late Future<Uint8List> _future;
  Uint8List? _initialBytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant MangaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.maxBytes != widget.maxBytes) {
      _load();
    }
  }

  void _load({bool force = false}) {
    final url = widget.url.trim();
    if (url.isEmpty) {
      _initialBytes = null;
      _future = Future<Uint8List>.value(Uint8List(0));
      return;
    }
    // 列表预载 / 返回上一页时，内存里已有字节就直接作为首帧数据，
    // 避免 FutureBuilder 第一帧先画转圈占位再切图。
    _initialBytes = (widget.maxBytes == null || widget.maxBytes! <= 0) && !force
        ? MangaImageLoader.instance.peekMemory(url)
        : null;
    _future = MangaImageLoader.instance
        .load(url, headers: widget.headers, force: force)
        .then(_maybeCompress);
  }

  Future<Uint8List> _maybeCompress(Uint8List bytes) async {
    final limit = widget.maxBytes;
    if (limit == null || limit <= 0 || bytes.length <= limit) return bytes;
    final cacheKey = '${widget.url}|$limit|${bytes.length}';
    final cached = _compressedImageCache[cacheKey];
    if (cached != null) return cached;
    try {
      final out = await compute(_compressImageBytes, <String, Object>{
        'bytes': bytes,
        'maxBytes': limit,
      });
      if (out.isEmpty) return bytes;
      _compressedImageCache[cacheKey] = out;
      if (_compressedImageCache.length > 16) {
        _compressedImageCache.remove(_compressedImageCache.keys.first);
      }
      return out;
    } catch (_) {
      return bytes;
    }
  }

  Future<void> _retry() async {
    final url = widget.url.trim();
    if (url.isEmpty) return;
    try {
      await MangaImageLoader.instance.evict(url, clearInflight: true);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _load(force: true));
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (widget.url.trim().isEmpty) {
      child = _placeholder(icon: Icons.auto_stories_outlined);
    } else if (widget.sourceRect != null) {
      child = _CroppedMangaImage(
        url: widget.url,
        sourceRect: widget.sourceRect!,
        fit: widget.fit,
        backgroundColor: widget.backgroundColor,
        errorIconSize: widget.errorIconSize,
      );
    } else {
      child = FutureBuilder<Uint8List>(
        key: ValueKey('${widget.url}|${widget.maxBytes ?? ''}'),
        future: _future,
        initialData: _initialBytes,
        builder: (context, snap) {
          if (snap.hasError) {
            return _retryPlaceholder();
          }
          final bytes = snap.data;
          if (bytes == null) {
            return Container(
              color:
                  widget.backgroundColor ??
                  Colors.white.withValues(alpha: 0.04),
              alignment: Alignment.center,
              height: widget.expand ? double.infinity : 240,
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
            );
          }
          return Image.memory(
            bytes,
            fit: widget.fit,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
            cacheWidth: widget.decodeWidth,
            width: double.infinity,
            height: widget.expand ? double.infinity : null,
            errorBuilder: (_, __, ___) => _retryPlaceholder(),
          );
        },
      );
    }
    if (widget.radius > 0) {
      child = ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: child,
      );
    }
    return SafeModeBlur(child: child);
  }

  Widget _placeholder({required IconData icon}) {
    return Container(
      color: widget.backgroundColor ?? Colors.white.withValues(alpha: 0.04),
      alignment: Alignment.center,
      height: widget.expand ? double.infinity : 240,
      child: Icon(
        icon,
        size: widget.errorIconSize,
        color: Colors.white.withValues(alpha: 0.30),
      ),
    );
  }

  /// 图片加载失败时显示可点击的刷新图标：点击后清掉这张图的缓存并强制重新下载。
  /// 阅读器里的图标做得更大更亮，并附带“点击重试”提示。
  Widget _retryPlaceholder() {
    final large = widget.errorIconSize >= 30;
    return Tooltip(
      message: '点击重新加载图片',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _retry,
        child: Container(
          color: widget.backgroundColor ?? Colors.white.withValues(alpha: 0.04),
          alignment: Alignment.center,
          height: widget.expand ? double.infinity : 240,
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.refresh_rounded,
                size: widget.errorIconSize,
                color: Colors.white.withValues(alpha: large ? 0.88 : 0.34),
              ),
              if (large) ...[
                const SizedBox(height: 8),
                Text(
                  '点击重试',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 在后台 isolate 把图片重编码到指定体积以内，避免大图压缩阻塞阅读器 UI。
final Map<String, Uint8List> _compressedImageCache = <String, Uint8List>{};

Uint8List _compressImageBytes(Map<String, Object> input) {
  final bytes = input['bytes'] as Uint8List;
  final maxBytes = input['maxBytes'] as int;
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return Uint8List(0);
  var current = decoded;
  var quality = 88;
  List<int>? best;
  for (var round = 0; round < 14; round++) {
    final encoded = img.encodeJpg(current, quality: quality);
    if (best == null || encoded.length < best.length) best = encoded;
    if (encoded.length <= maxBytes) return Uint8List.fromList(encoded);
    if (quality > 64) {
      quality -= 8;
      continue;
    }
    if (current.width <= 420 && current.height <= 420) break;
    final scale = 0.84;
    final nextW = (current.width * scale).round().clamp(1, current.width);
    final nextH = (current.height * scale).round().clamp(1, current.height);
    current = img.copyResize(
      current,
      width: nextW,
      height: nextH,
      interpolation: img.Interpolation.linear,
    );
    quality = 82;
  }
  if (best == null) return Uint8List(0);
  return Uint8List.fromList(
    best.length < bytes.length ? best : bytes.toList(growable: false),
  );
}

class _CroppedMangaImage extends StatefulWidget {
  const _CroppedMangaImage({
    required this.url,
    required this.sourceRect,
    required this.fit,
    this.backgroundColor,
    this.errorIconSize = 24,
  });

  final String url;
  final Rect sourceRect;
  final BoxFit fit;
  final Color? backgroundColor;
  final double errorIconSize;

  @override
  State<_CroppedMangaImage> createState() => _CroppedMangaImageState();
}

class _CroppedMangaImageState extends State<_CroppedMangaImage> {
  late Future<ui.Image> _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _CroppedMangaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  void _load() {
    _future = MangaImageLoader.instance.loadDecoded(widget.url.trim());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ui.Image>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(_load),
            child: Container(
              color:
                  widget.backgroundColor ??
                  Colors.white.withValues(alpha: 0.04),
              alignment: Alignment.center,
              child: Icon(
                Icons.refresh_rounded,
                size: widget.errorIconSize,
                color: Colors.white.withValues(alpha: 0.30),
              ),
            ),
          );
        }
        final image = snap.data;
        if (image == null) {
          return Container(
            color:
                widget.backgroundColor ?? Colors.white.withValues(alpha: 0.04),
            alignment: Alignment.center,
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ),
          );
        }
        return SizedBox.expand(
          child: CustomPaint(
            painter: _CroppedImagePainter(
              image: image,
              sourceRect: widget.sourceRect,
              fit: widget.fit,
            ),
          ),
        );
      },
    );
  }
}

class _CroppedImagePainter extends CustomPainter {
  const _CroppedImagePainter({
    required this.image,
    required this.sourceRect,
    required this.fit,
  });

  final ui.Image image;
  final Rect sourceRect;
  final BoxFit fit;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || sourceRect.isEmpty) return;
    final fitted = applyBoxFit(fit, sourceRect.size, size);
    final src = Alignment.center.inscribe(fitted.source, sourceRect);
    final dst = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      image,
      src,
      dst,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _CroppedImagePainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.sourceRect != sourceRect ||
        oldDelegate.fit != fit;
  }
}

class MangaGlassCard extends StatelessWidget {
  const MangaGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 22,
    this.accent,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return KikoGlassSurface(
      borderRadius: BorderRadius.circular(radius),
      padding: padding,
      tintAlpha: 0.08,
      borderAlpha: 0.22,
      blur: 18,
      glowColor: accent,
      glowAlpha: accent == null ? 0 : 0.12,
      child: child,
    );
  }
}

class MangaHeader extends StatelessWidget {
  const MangaHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon = Icons.auto_stories_rounded,
    this.actions = const [],
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: LinearGradient(
                colors: [
                  mangaAccent.withValues(alpha: 0.34),
                  mangaAccentSoft.withValues(alpha: 0.16),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
            ),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 12),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
          ],
        ],
      ),
    );
  }
}

class MangaRoundButton extends StatelessWidget {
  const MangaRoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.07),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: busy ? null : onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    icon,
                    size: 21,
                    color: Colors.white.withValues(alpha: 0.82),
                  ),
          ),
        ),
      ),
    );
  }
}

class MangaEmptyView extends StatelessWidget {
  const MangaEmptyView({
    super.key,
    required this.title,
    required this.message,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  final String title;
  final String message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Colors.white.withValues(alpha: 0.28)),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.55,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ),
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

class MangaErrorPanel extends StatelessWidget {
  const MangaErrorPanel({
    super.key,
    required this.message,
    required this.onRetry,
    this.isHistoryHint = false,
  });

  final String message;
  final VoidCallback onRetry;
  final bool isHistoryHint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: MangaGlassCard(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.cloud_off_rounded, color: Color(0xFFFFB86B)),
                const SizedBox(width: 10),
                const Text(
                  '暂时没有连上 ExHentai',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SelectableText(
              message,
              style: TextStyle(
                fontSize: 13,
                height: 1.55,
                color: Colors.white.withValues(alpha: 0.72),
              ),
            ),
            if (isHistoryHint) ...[
              const SizedBox(height: 8),
              Text(
                '左侧「历史」仍然可以直接阅读本软件本地保存的历史记录。',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.white.withValues(alpha: 0.50),
                ),
              ),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重新加载'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.26)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MangaTagPill extends StatefulWidget {
  const MangaTagPill({
    super.key,
    required this.text,
    this.color,
    this.compact = false,
    this.onTap,
    this.onSecondaryTapDown,
    this.onLongPressStart,
  });

  final String text;
  final Color? color;
  final bool compact;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final GestureLongPressStartCallback? onLongPressStart;

  @override
  State<MangaTagPill> createState() => _MangaTagPillState();
}

class _MangaTagPillState extends State<MangaTagPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    final c = widget.color ?? mangaAccent;
    final interactive =
        widget.onTap != null ||
        widget.onSecondaryTapDown != null ||
        widget.onLongPressStart != null;
    Widget child = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: c.withValues(alpha: interactive && _hover ? 0.28 : 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: c.withValues(alpha: interactive && _hover ? 0.62 : 0.32),
          width: 0.7,
        ),
      ),
      child: Text(
        widget.text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: compact ? 10 : 11,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: Colors.white.withValues(alpha: 0.88),
        ),
      ),
    );
    if (interactive) {
      child = MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapDown: widget.onSecondaryTapDown,
          onLongPressStart: widget.onLongPressStart == null
              ? null
              : (details) {
                  Feedback.forLongPress(context);
                  widget.onLongPressStart!(details);
                },
          child: child,
        ),
      );
    }
    return child;
  }
}

class MangaGalleryCard extends StatefulWidget {
  const MangaGalleryCard({
    super.key,
    required this.gallery,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.selecting = false,
    this.footer,
    this.showLastSeenMarker = false,
  });

  final MangaGallery gallery;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool selecting;
  final String? footer;

  /// 主页瀑布流中用来标记“上次看到这里”的边界画廊。
  final bool showLastSeenMarker;

  @override
  State<MangaGalleryCard> createState() => _MangaGalleryCardState();
}

class _MangaGalleryCardState extends State<MangaGalleryCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final g = widget.gallery;

    return ValueListenableBuilder<int>(
      valueListenable: mangaQuickSearchRevision,
      builder: (context, _, __) {
        return ValueListenableBuilder<int>(
          valueListenable: mangaFavoriteRevision,
          builder: (context, ___, ____) {
            final matched = hasQuickSearchTitleMatch(
              g.title,
              mangaQuickSearchKeywords,
            );
            final matchedTag = hasQuickSearchTagMatch(
              g,
              mangaQuickSearchTagMatchers,
            );
            final favorite = effectiveMangaFavorite(g).favorite;
            Color borderColor;
            double borderWidth;
            if (widget.selected) {
              borderColor = const Color(0xFF7FD4FF);
              borderWidth = 2.4;
            } else if (widget.showLastSeenMarker) {
              borderColor = const Color(0xFFFFC400);
              borderWidth = 4.4;
            } else if (matchedTag) {
              // 快速搜索里的标签类 tag 命中作品 tag：亮绿粗框 + 强发光。
              borderColor = const Color(0xFF39FF88);
              borderWidth = 4.4;
            } else if (matched) {
              // 快速搜索关键词命中标题：更醒目的亮红粗框 + 强发光。
              borderColor = const Color(0xFFFF3347);
              borderWidth = 4.4;
            } else if (favorite) {
              borderColor = const Color(0xFFFF3D71);
              borderWidth = 2.2;
            } else {
              borderColor = _hover
                  ? mangaAccent.withValues(alpha: 0.48)
                  : Colors.white.withValues(alpha: 0.12);
              borderWidth = 0.8;
            }
            final emphasisShadow = widget.selected
                ? null
                : widget.showLastSeenMarker
                ? const BoxShadow(
                    color: Color(0xEEFFC400),
                    blurRadius: 28,
                    spreadRadius: 1,
                    offset: Offset(0, 6),
                  )
                : matchedTag
                ? const BoxShadow(
                    color: Color(0xE639FF88),
                    blurRadius: 28,
                    spreadRadius: 1.5,
                    offset: Offset(0, 6),
                  )
                : matched
                ? const BoxShadow(
                    color: Color(0xE6FF3347),
                    blurRadius: 28,
                    spreadRadius: 1.5,
                    offset: Offset(0, 6),
                  )
                : favorite
                ? const BoxShadow(
                    color: Color(0x66FF3D71),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  )
                : null;

            final card = MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: AnimatedScale(
                scale: _hover ? 1.018 : 1,
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTap,
                  onLongPress: widget.onLongPress == null
                      ? null
                      : () {
                          Feedback.forLongPress(context);
                          widget.onLongPress!();
                        },
                  onSecondaryTap: widget.onLongPress,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      color: mangaGlassDark,
                      border: Border.all(
                        color: borderColor,
                        width: borderWidth,
                      ),
                      boxShadow: [
                        emphasisShadow ??
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: _hover ? 0.34 : 0.22,
                              ),
                              blurRadius: _hover ? 22 : 14,
                              offset: const Offset(0, 8),
                            ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 对齐 JHenTai 瀑布流卡片：先用封面元数据里的原始宽高
                            // 算出固定占位高度，图片加载完成后卡片高度不再变化，
                            // Masonry 也就不会整体重排闪烁。
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final ratioWidth =
                                    g.coverWidth != null && g.coverWidth! > 0
                                    ? g.coverWidth!
                                    : 150.0;
                                final ratioHeight =
                                    g.coverHeight != null && g.coverHeight! > 0
                                    ? g.coverHeight!
                                    : 200.0;
                                final fitted = applyBoxFit(
                                  BoxFit.fitWidth,
                                  Size(ratioWidth, ratioHeight),
                                  Size(constraints.maxWidth, double.infinity),
                                );
                                return SizedBox(
                                  height: fitted.destination.height,
                                  width: double.infinity,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      MangaImage(
                                        url: g.coverUrl,
                                        radius: 0,
                                        fit: BoxFit.contain,
                                        decodeWidth: 420,
                                        expand: true,
                                      ),
                                      Positioned.fill(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: [
                                                Colors.black.withValues(
                                                  alpha: 0.18,
                                                ),
                                                Colors.transparent,
                                                Colors.black.withValues(
                                                  alpha: 0.58,
                                                ),
                                              ],
                                              stops: const [0, 0.5, 1],
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (g.category.isNotEmpty)
                                        Positioned(
                                          left: 8,
                                          top: 8,
                                          child: MangaTagPill(
                                            text: g.category,
                                            compact: true,
                                          ),
                                        ),
                                      if (g.pageCount != null)
                                        Positioned(
                                          right: 8,
                                          top: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(
                                                alpha: 0.58,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color: Colors.white.withValues(
                                                  alpha: 0.16,
                                                ),
                                              ),
                                            ),
                                            child: Text(
                                              '${g.pageCount}P',
                                              style: const TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (widget.footer != null)
                                        Positioned(
                                          left: 8,
                                          bottom: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(
                                                alpha: 0.55,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              widget.footer!,
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                color: Colors.white.withValues(
                                                  alpha: 0.82,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (widget.selecting || widget.selected)
                                        Positioned(
                                          left: 8,
                                          bottom: 8,
                                          child: Container(
                                            width: 24,
                                            height: 24,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: widget.selected
                                                  ? const Color(0xFF4DA6FF)
                                                  : Colors.black.withValues(
                                                      alpha: 0.48,
                                                    ),
                                              border: Border.all(
                                                color: Colors.white,
                                                width: 1.4,
                                              ),
                                            ),
                                            child: widget.selected
                                                ? const Icon(
                                                    Icons.check_rounded,
                                                    size: 16,
                                                    color: Colors.white,
                                                  )
                                                : null,
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text.rich(
                                    TextSpan(
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        height: 1.32,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFF4F7FB),
                                      ),
                                      children:
                                          buildQuickSearchHighlightedSpans(
                                            title: g.title,
                                            keywords: matched
                                                ? mangaQuickSearchKeywords
                                                : const [],
                                          ),
                                    ),
                                    // 对齐 JHenTai：最多 3 行，超出直接省略号。
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.star_rounded,
                                        size: 13,
                                        color: Color(0xFFFFD166),
                                      ),
                                      const SizedBox(width: 2),
                                      Text(
                                        g.rating > 0
                                            ? g.rating.toStringAsFixed(1)
                                            : '—',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white.withValues(
                                            alpha: 0.74,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          g.uploader?.isNotEmpty == true
                                              ? g.uploader!
                                              : g.category,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: Colors.white.withValues(
                                              alpha: 0.46,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (widget.showLastSeenMarker)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 10,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFC400),
                                  border: Border(
                                    top: BorderSide(
                                      color: Colors.black.withValues(
                                        alpha: 0.9,
                                      ),
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (favorite)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Center(
                                child: FractionallySizedBox(
                                  widthFactor: 0.30,
                                  child: AspectRatio(
                                    aspectRatio: 1,
                                    child: FittedBox(
                                      fit: BoxFit.contain,
                                      child: Icon(
                                        Icons.favorite_rounded,
                                        color: const Color(
                                          0xFFFF3D71,
                                        ).withValues(alpha: 0.95),
                                        shadows: const [
                                          Shadow(
                                            color: Color(0xAA000000),
                                            blurRadius: 14,
                                            offset: Offset(0, 4),
                                          ),
                                          Shadow(
                                            color: Color(0x88FF2D6F),
                                            blurRadius: 22,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            if (!widget.showLastSeenMarker) return card;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFC400),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.black.withValues(alpha: 0.92),
                      width: 2.4,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0xCCFFB300),
                        blurRadius: 18,
                        spreadRadius: 1,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.bookmark_rounded,
                        size: 21,
                        color: Colors.black,
                      ),
                      SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '上次看到这里',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                card,
              ],
            );
          },
        );
      },
    );
  }
}

int mangaGridColumns(double width, {int? maxColumns}) {
  int v;
  if (width >= 1500) {
    v = 6;
  } else if (width >= 1180) {
    v = 5;
  } else if (width >= 860) {
    v = 4;
  } else if (width >= 560) {
    v = 3;
  } else {
    v = 2;
  }
  if (maxColumns != null && v > maxColumns) v = maxColumns;
  return v < 1 ? 1 : v;
}

class MangaGallerySliverGrid extends StatelessWidget {
  const MangaGallerySliverGrid({
    super.key,
    required this.galleries,
    required this.onTap,
    this.footerBuilder,
    this.onLongPress,
    this.lastSeenGid,
    this.selectedGids = const {},
    this.selecting = false,
    this.maxColumns,
    this.horizontalPadding = 20,
    this.bottomPadding = 150,
    this.onItemBuilt,
  });

  final List<MangaGallery> galleries;
  final ValueChanged<MangaGallery> onTap;
  final String? Function(MangaGallery)? footerBuilder;
  final ValueChanged<MangaGallery>? onLongPress;

  /// 仅在主页传入：为该画廊卡片显示“上次看到这里”的边界标记。
  final int? lastSeenGid;
  final Set<int> selectedGids;
  final bool selecting;
  final int? maxColumns;
  final double horizontalPadding;
  final double bottomPadding;
  final ValueChanged<int>? onItemBuilt;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final cols = mangaGridColumns(
          constraints.crossAxisExtent,
          maxColumns: maxColumns,
        );
        // 避开全局底部胶囊 + 模块浮动子导航胶囊。
        final dockBottom = MediaQuery.paddingOf(context).bottom + 16;
        final resolvedBottom = bottomPadding > dockBottom
            ? bottomPadding
            : dockBottom;
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            4,
            horizontalPadding,
            resolvedBottom,
          ),
          sliver: SliverMasonryGrid.count(
            crossAxisCount: cols,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childCount: galleries.length,
            itemBuilder: (context, i) {
              final g = galleries[i];
              onItemBuilt?.call(i);
              return MangaGalleryCard(
                key: ValueKey('manga-${g.gid}-${g.token}'),
                gallery: g,
                footer: footerBuilder?.call(g),
                showLastSeenMarker: lastSeenGid != null && g.gid == lastSeenGid,
                selected: selectedGids.contains(g.gid),
                selecting: selecting,
                onTap: () => onTap(g),
                onLongPress: onLongPress == null ? null : () => onLongPress!(g),
              );
            },
          ),
        );
      },
    );
  }
}

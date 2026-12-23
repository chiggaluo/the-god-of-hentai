import 'dart:io';

import 'package:flutter/material.dart';

import 'novel_models.dart';
import 'novel_shelf_preferences.dart';

class NovelBookCard extends StatelessWidget {
  const NovelBookCard({
    super.key,
    required this.book,
    required this.onTap,
    required this.onLongPress,
    required this.onFavorite,
    this.selectionMode = false,
    this.selected = false,
  });

  final NovelBook book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onFavorite;
  final bool selectionMode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final coverFile = book.coverPath != null ? File(book.coverPath!) : null;
    final hasCover = coverFile != null && coverFile.existsSync();
    final percent = (book.progress.clamp(0.0, 1.0) * 100).round();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: Container(
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF9BE7C4).withValues(alpha: 0.10)
                : Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? const Color(0xFF9BE7C4).withValues(alpha: 0.85)
                  : Colors.white.withValues(alpha: 0.10),
              width: selected ? 1.6 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasCover)
                      Image.file(
                        coverFile,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            const NovelCoverPlaceholder(),
                      )
                    else
                      const NovelCoverPlaceholder(),
                    if (selectionMode)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: _SelectionBadge(selected: selected),
                      ),
                    if (!selectionMode)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: onFavorite,
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.42),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              book.favorite
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 17,
                              color: book.favorite
                                  ? const Color(0xFFFF5C7A)
                                  : Colors.white70,
                            ),
                          ),
                        ),
                      ),
                    if (book.inPlace)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.58),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            '原位',
                            style: TextStyle(
                              color: Color(0xFF9BE7C4),
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    if (book.progress > 0.004)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: book.progress.clamp(0.0, 1.0),
                          minHeight: 4,
                          backgroundColor: Colors.black38,
                          color: const Color(0xFF7CFFB2),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      book.author.isEmpty ? '未知作者' : book.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 10.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      book.progress > 0.004 ? '上次读到这里 $percent%' : '尚未阅读',
                      style: TextStyle(
                        color: book.progress > 0.004
                            ? const Color(0xFFFFD54F)
                            : Colors.white38,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NovelBookListTile extends StatelessWidget {
  const NovelBookListTile({
    super.key,
    required this.book,
    required this.onTap,
    required this.onLongPress,
    required this.onFavorite,
    this.selectionMode = false,
    this.selected = false,
  });

  final NovelBook book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onFavorite;
  final bool selectionMode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final coverFile = book.coverPath != null ? File(book.coverPath!) : null;
    final hasCover = coverFile != null && coverFile.existsSync();
    final percent = (book.progress.clamp(0.0, 1.0) * 100).round();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF9BE7C4).withValues(alpha: 0.10)
                : Colors.white.withValues(alpha: 0.055),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? const Color(0xFF9BE7C4).withValues(alpha: 0.85)
                  : Colors.white.withValues(alpha: 0.10),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 54,
                  height: 74,
                  color: const Color(0xFF111827),
                  child: hasCover
                      ? Image.file(
                          coverFile,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) =>
                              const NovelCoverPlaceholder(),
                        )
                      : const NovelCoverPlaceholder(),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      book.author.isEmpty ? '未知作者' : book.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        _MiniTag(
                          text: novelBookFormatLabel(book),
                          color: const Color(0xFFB9C6FF),
                        ),
                        if (book.inPlace) ...[
                          const SizedBox(width: 5),
                          const _MiniTag(text: '原位', color: Color(0xFF9BE7C4)),
                        ],
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            book.progress > 0.004 ? '上次读到这里 $percent%' : '尚未阅读',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: book.progress > 0.004
                                  ? const Color(0xFFFFD54F)
                                  : Colors.white38,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (book.progress > 0.004) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: book.progress.clamp(0.0, 1.0),
                          minHeight: 3,
                          backgroundColor: Colors.black38,
                          color: const Color(0xFF7CFFB2),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (selectionMode)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: _SelectionBadge(selected: selected),
                )
              else
                InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: onFavorite,
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Icon(
                      book.favorite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: 19,
                      color: book.favorite
                          ? const Color(0xFFFF5C7A)
                          : Colors.white54,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectionBadge extends StatelessWidget {
  const _SelectionBadge({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? const Color(0xFF7CFFB2)
            : Colors.black.withValues(alpha: 0.48),
        border: Border.all(
          color: selected ? const Color(0xFF7CFFB2) : Colors.white70,
          width: 1.5,
        ),
      ),
      child: selected
          ? const Icon(Icons.check_rounded, size: 15, color: Color(0xFF0B1B12))
          : null,
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class NovelCoverPlaceholder extends StatelessWidget {
  const NovelCoverPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF23344D), Color(0xFF111827)],
        ),
      ),
      child: const Center(
        child: Icon(
          Icons.auto_stories_rounded,
          size: 40,
          color: Colors.white24,
        ),
      ),
    );
  }
}

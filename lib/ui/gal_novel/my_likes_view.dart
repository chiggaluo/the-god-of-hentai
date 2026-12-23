import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../kiko/src/models/dlsite_work.dart';
import '../../kiko/src/providers/dlsite_game_favorites_provider.dart';
import '../../kiko/src/providers/dlsite_game_reviews_provider.dart';
import '../../kiko/src/screens/dlsite_detail_screen.dart';
import '../../kiko/src/widgets/dlsite_game_review_dialog.dart';
import '../../kiko/src/widgets/dlsite_image_gallery.dart';
import '../../safe_mode.dart';
import '../shell/floating_section_nav.dart';
import 'novel_models.dart';
import 'novel_store.dart';

/// 「我的喜欢」：汇总游戏的喜欢/标记（与音声收藏独立），以及 EPUB 书评、高亮、划线、摘要、笔记。
class MyLikesView extends ConsumerStatefulWidget {
  const MyLikesView({super.key, required this.onOpenBook});

  final void Function(NovelBook book) onOpenBook;

  @override
  ConsumerState<MyLikesView> createState() => _MyLikesViewState();
}

class _MyLikesViewState extends ConsumerState<MyLikesView> {
  NovelAnnotationType? _annotationFilter;

  Future<void> _refresh() async {
    await Future.wait([
      ref.read(novelBooksProvider.notifier).reload(),
      ref.read(novelAnnotationsProvider.notifier).reload(),
      ref.read(novelReviewsProvider.notifier).reload(),
      ref.read(dlsiteGameLikedWorksProvider.notifier).reload(),
      ref.read(dlsiteGameSavedWorksProvider.notifier).reload(),
      ref.read(dlsiteGameReviewsProvider.notifier).reload(),
    ]);
  }

  Future<void> _openBook(WidgetRef ref, String bookId) async {
    final books = ref.read(novelBooksProvider);
    final found = books.where((b) => b.id == bookId).toList();
    if (found.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('这本书已经从书架删除，但书评和笔记仍保留在这里')),
        );
      return;
    }
    widget.onOpenBook(found.first);
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(dlsiteGameSavedWorksProvider);
    final liked = ref.watch(dlsiteGameLikedWorksProvider);
    final gameReviews = ref.watch(dlsiteGameReviewsProvider);
    final reviews = ref.watch(novelReviewsProvider);
    final annotations = ref.watch(novelAnnotationsProvider);
    final books = ref.watch(novelBooksProvider);
    final favoriteBooks = books.where((b) => b.favorite).toList();

    // 合并 DLsite 的喜欢与标记（同一作品同时存在时只显示一次并带两个徽标）。
    final dlsiteMap = <String, DlsiteWork>{};
    final likedIds = <String>{};
    final markedIds = <String>{};
    for (final w in liked) {
      dlsiteMap[w.id] = w;
      likedIds.add(w.id);
    }
    for (final w in saved) {
      dlsiteMap.putIfAbsent(w.id, () => w);
      markedIds.add(w.id);
    }
    final dlsiteWorks = dlsiteMap.values.toList();

    final reviewList = reviews.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final filteredAnnotations = annotations
        .where((a) => _annotationFilter == null || a.type == _annotationFilter)
        .toList();
    final empty =
        favoriteBooks.isEmpty &&
        dlsiteWorks.isEmpty &&
        reviewList.isEmpty &&
        annotations.isEmpty;

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          6,
          4,
          14,
          floatingSectionBottomInset(context, minimum: 130),
        ),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '我的喜欢',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                '${dlsiteWorks.length} 个作品 · ${reviews.length} 条书评 · ${annotations.length} 条摘录',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.42),
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          const Text(
            '游戏的喜欢/标记（与音声收藏分开保存），在游戏卡片上右键单击或长按即可评价与编辑；EPUB 的书评、摘要、高亮句子、划线句子、笔记也会汇总到这里。',
            style: TextStyle(
              color: Colors.white54,
              fontSize: 11.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          if (empty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 70),
              child: Column(
                children: [
                  Icon(
                    Icons.favorite_border_rounded,
                    size: 56,
                    color: Colors.white.withValues(alpha: 0.30),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '这里还没有内容',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '在游戏详情页点喜欢/标记，或在小说阅读器里收藏书本、写书评和高亮句子。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 12.5,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          if (favoriteBooks.isNotEmpty) ...[
            _SectionTitle(
              icon: Icons.auto_stories_rounded,
              title: '收藏的小说',
              count: favoriteBooks.length,
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: favoriteBooks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, index) {
                  final book = favoriteBooks[index];
                  return _FavoriteBookCard(
                    book: book,
                    onTap: () => widget.onOpenBook(book),
                  );
                },
              ),
            ),
            const SizedBox(height: 20),
          ],
          if (reviewList.isNotEmpty) ...[
            _SectionTitle(
              icon: Icons.rate_review_rounded,
              title: '书评',
              count: reviewList.length,
            ),
            const SizedBox(height: 10),
            for (final review in reviewList) ...[
              _ReviewCard(
                review: review,
                onTap: () => _openBook(ref, review.bookId),
              ),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 10),
          ],
          if (annotations.isNotEmpty) ...[
            _SectionTitle(
              icon: Icons.format_quote_rounded,
              title: '摘录 · 高亮 · 划线 · 笔记',
              count: filteredAnnotations.length,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _FilterChip(
                  label: '全部',
                  selected: _annotationFilter == null,
                  onTap: () => setState(() => _annotationFilter = null),
                ),
                for (final type in NovelAnnotationType.values)
                  _FilterChip(
                    label: type.label,
                    selected: _annotationFilter == type,
                    onTap: () => setState(() => _annotationFilter = type),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (filteredAnnotations.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  '这个分类下还没有内容。',
                  style: TextStyle(color: Colors.white38, fontSize: 12.5),
                ),
              )
            else
              for (final ann in filteredAnnotations) ...[
                _AnnotationCard(
                  annotation: ann,
                  onTap: () => _openBook(ref, ann.bookId),
                  onDelete: () async {
                    await ref
                        .read(novelAnnotationsProvider.notifier)
                        .remove(ann.id);
                  },
                ),
                const SizedBox(height: 10),
              ],
            const SizedBox(height: 12),
          ],
          if (dlsiteWorks.isNotEmpty) ...[
            _SectionTitle(
              icon: Icons.favorite_rounded,
              title: '游戏喜欢与标记',
              count: dlsiteWorks.length,
            ),
            const SizedBox(height: 10),
            for (final work in dlsiteWorks) ...[
              _LikedWorkRow(
                work: work,
                liked: likedIds.contains(work.id),
                marked: markedIds.contains(work.id),
                review: gameReviews[work.id],
                onTap: () {
                  Navigator.of(context).push(
                    DlsiteDetailScreen.route(work, showCrossSource: false),
                  );
                },
                onLongPress: () =>
                    showDlsiteGameReviewEditor(context, ref, work),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.icon,
    required this.title,
    required this.count,
  });

  final IconData icon;
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 17, color: const Color(0xFFB9C6FF)),
        const SizedBox(width: 7),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 7),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '$count',
            style: const TextStyle(color: Colors.white70, fontSize: 10.5),
          ),
        ),
      ],
    );
  }
}

class _FavoriteBookCard extends StatelessWidget {
  const _FavoriteBookCard({required this.book, required this.onTap});
  final NovelBook book;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cover = book.coverPath != null ? File(book.coverPath!) : null;
    final hasCover = cover != null && cover.existsSync();
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: SizedBox(
        width: 112,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 112,
                  child: hasCover
                      ? Image.file(
                          cover,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) =>
                              const _MiniCoverPlaceholder(),
                        )
                      : const _MiniCoverPlaceholder(),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniCoverPlaceholder extends StatelessWidget {
  const _MiniCoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF26364E), Color(0xFF111827)],
        ),
      ),
      child: const Center(
        child: Icon(
          Icons.auto_stories_rounded,
          color: Colors.white24,
          size: 32,
        ),
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.review, required this.onTap});
  final NovelReview review;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    review.bookTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 1; i <= 5; i++)
                      Icon(
                        i <= review.rating
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 15,
                        color: const Color(0xFFFFD54F),
                      ),
                  ],
                ),
              ],
            ),
            if (review.plotSummary.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.045),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: const Color(0xFF81C784).withValues(alpha: 0.22),
                  ),
                ),
                child: Text(
                  '剧情总结：${review.plotSummary.trim()}',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              review.text.isEmpty ? '（只打了分，没有写文字评价）' : review.text,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12.5,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              _formatDate(review.updatedAt),
              style: const TextStyle(color: Colors.white30, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnnotationCard extends StatelessWidget {
  const _AnnotationCard({
    required this.annotation,
    required this.onTap,
    required this.onDelete,
  });

  final NovelAnnotation annotation;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  Color get _color => switch (annotation.type) {
    NovelAnnotationType.highlight => const Color(0xFFFFD54F),
    NovelAnnotationType.underline => const Color(0xFFFF6B6B),
    NovelAnnotationType.summary => const Color(0xFF81C784),
    NovelAnnotationType.note => const Color(0xFF90CAF9),
  };

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(13, 11, 8, 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.055),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _color.withValues(alpha: 0.22)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    annotation.type.label,
                    style: TextStyle(
                      color: _color,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    annotation.bookTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onDelete,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: Colors.white38,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              '“${annotation.quote.trim()}”',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                height: 1.55,
              ),
            ),
            if (annotation.note.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.045),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '笔记：${annotation.note}',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 7),
            Text(
              _formatDate(annotation.createdAt),
              style: const TextStyle(color: Colors.white30, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFFB9C6FF).withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? const Color(0xFFB9C6FF).withValues(alpha: 0.7)
                : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white60,
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _LikedWorkRow extends StatelessWidget {
  const _LikedWorkRow({
    required this.work,
    required this.liked,
    required this.marked,
    required this.onTap,
    required this.onLongPress,
    this.review,
  });

  final DlsiteWork work;
  final bool liked;
  final bool marked;
  final DlsiteGameReview? review;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final rating = review?.rating ?? 0;
    final note = review?.note.trim() ?? '';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 104,
                height: 78,
                child: SafeModeBlur(
                  child: CachedNetworkImage(
                    imageUrl: work.imageUrl,
                    httpHeaders: DlsiteDetailImage.networkHeaders,
                    fit: BoxFit.contain,
                    errorWidget: (_, __, ___) => Container(
                      color: Colors.white10,
                      child: const Icon(
                        Icons.image_not_supported_outlined,
                        color: Colors.white38,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    work.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    work.circle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11.5,
                    ),
                  ),
                  if (note.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.045),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: const Color(
                            0xFFFFD54F,
                          ).withValues(alpha: 0.22),
                        ),
                      ),
                      child: Text(
                        '我的评价：$note',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (liked)
                              _MiniBadge(
                                icon: Icons.favorite_rounded,
                                label: '喜欢',
                                color: const Color(0xFFFF5C7A),
                              ),
                            if (marked)
                              _MiniBadge(
                                icon: Icons.bookmark_rounded,
                                label: '标记',
                                color: const Color(0xFFFFD54F),
                              ),
                            if (rating > 0)
                              _MiniBadge(
                                icon: Icons.star_rounded,
                                label: '$rating 星',
                                color: const Color(0xFFFFC857),
                              ),
                          ],
                        ),
                      ),
                      if (work.priceText.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            work.priceText,
                            style: const TextStyle(
                              color: Color(0xFF7CFFB2),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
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
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10.5, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatDate(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

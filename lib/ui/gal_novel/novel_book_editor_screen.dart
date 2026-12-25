import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'novel_models.dart';
import 'novel_store.dart';

const _kAccent = Color(0xFFB9C6FF);

/// 从书架右键/长按进入的「编辑书本」页面。
///
/// 在阅读器外集中查看、编辑：
/// - 书名与作者
/// - 剧情总结与我的点评（同步到「我的喜欢」）
/// - 全部高亮句子、摘要、笔记、划线
/// - 一键全选高亮 / 复制全部高亮 / 复制全部笔记整理
class NovelBookEditorScreen extends ConsumerStatefulWidget {
  const NovelBookEditorScreen({super.key, required this.book});

  final NovelBook book;

  @override
  ConsumerState<NovelBookEditorScreen> createState() =>
      _NovelBookEditorScreenState();
}

class _NovelBookEditorScreenState
    extends ConsumerState<NovelBookEditorScreen> {
  late final TextEditingController _titleController;
  late final TextEditingController _authorController;
  late final TextEditingController _summaryController;
  late final TextEditingController _reviewController;
  final Set<String> _selected = {};
  int _rating = 0;
  bool _autoSelectedHighlights = false;
  bool _reviewSynced = false;

  static const _typeOrder = [
    NovelAnnotationType.highlight,
    NovelAnnotationType.summary,
    NovelAnnotationType.note,
    NovelAnnotationType.underline,
  ];

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.book.title);
    _authorController = TextEditingController(text: widget.book.author);
    final review = ref.read(novelReviewsProvider)[widget.book.id];
    _reviewSynced = review != null;
    _summaryController = TextEditingController(text: review?.plotSummary ?? '');
    _reviewController = TextEditingController(text: review?.text ?? '');
    _rating = review?.rating ?? 0;

    // 默认把这本书的高亮句子全部勾上，进入后即可直接复制，无需逐句勾选。
    final annotations = ref
        .read(novelAnnotationsProvider)
        .where((a) => a.bookId == widget.book.id)
        .toList();
    final highlightIds = annotations
        .where((a) => a.type == NovelAnnotationType.highlight)
        .map((a) => a.id)
        .toList();
    if (annotations.isNotEmpty) _autoSelectedHighlights = true;
    _selected.addAll(highlightIds);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _authorController.dispose();
    _summaryController.dispose();
    _reviewController.dispose();
    super.dispose();
  }

  String get _displayTitle {
    final value = _titleController.text.trim();
    return value.isEmpty ? widget.book.title : value;
  }

  List<NovelAnnotation> _annotationsFor(List<NovelAnnotation> all) {
    final list = all.where((a) => a.bookId == widget.book.id).toList();
    list.sort((a, b) {
      final ta = _typeOrder.indexOf(a.type);
      final tb = _typeOrder.indexOf(b.type);
      if (ta != tb) return ta.compareTo(tb);
      final pa = a.pid < 0 ? 1 << 30 : a.pid;
      final pb = b.pid < 0 ? 1 << 30 : b.pid;
      if (pa != pb) return pa.compareTo(pb);
      return a.start.compareTo(b.start);
    });
    return list;
  }

  Future<void> _saveBookInfo() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _snack('书名不能为空');
      return;
    }
    await ref
        .read(novelBooksProvider.notifier)
        .rename(widget.book.id, title, _authorController.text.trim());
    if (!mounted) return;
    setState(() {});
    _snack('书目信息已保存');
  }

  Future<void> _saveReview() async {
    final review = NovelReview(
      bookId: widget.book.id,
      bookTitle: _displayTitle,
      rating: _rating,
      text: _reviewController.text.trim(),
      plotSummary: _summaryController.text.trim(),
      updatedAt: DateTime.now(),
    );
    await ref.read(novelReviewsProvider.notifier).save(review);
    if (!mounted) return;
    _snack('剧情总结与点评已保存');
  }

  List<NovelAnnotation> _allHighlights(List<NovelAnnotation> annotations) {
    return annotations
        .where((a) => a.type == NovelAnnotationType.highlight)
        .toList();
  }

  void _selectHighlights(List<NovelAnnotation> annotations) {
    final highlights = _allHighlights(annotations);
    setState(() {
      _selected
        ..clear()
        ..addAll(highlights.map((a) => a.id));
    });
    if (highlights.isEmpty) {
      _snack('这本书还没有高亮句子');
    } else {
      _snack('已全选 ${highlights.length} 条高亮句子');
    }
  }

  void _selectAll(List<NovelAnnotation> annotations) {
    setState(() {
      _selected
        ..clear()
        ..addAll(annotations.map((a) => a.id));
    });
    if (annotations.isNotEmpty) _snack('已全选 ${annotations.length} 条笔记');
  }

  void _clearSelection() {
    setState(_selected.clear);
  }

  String _typeTitle(NovelAnnotationType type) {
    return switch (type) {
      NovelAnnotationType.highlight => '高亮句子',
      NovelAnnotationType.summary => '剧情总结 / 摘要',
      NovelAnnotationType.note => '笔记',
      NovelAnnotationType.underline => '划线句子',
    };
  }

  String _buildHighlightsText(List<NovelAnnotation> highlights) {
    if (highlights.isEmpty) return '';
    final buffer = StringBuffer()
      ..writeln('《$_displayTitle》高亮句子（${highlights.length} 条）')
      ..writeln();
    for (var i = 0; i < highlights.length; i++) {
      buffer.writeln('${i + 1}. “${highlights[i].quote.trim()}”');
    }
    return buffer.toString().trim();
  }

  String _buildAnnotationsText(
    List<NovelAnnotation> annotations, {
    bool includeTitle = true,
  }) {
    final buffer = StringBuffer();
    if (includeTitle) {
      buffer
        ..writeln('《$_displayTitle》笔记整理')
        ..writeln();
    }
    for (final type in _typeOrder) {
      final group = annotations.where((a) => a.type == type).toList();
      if (group.isEmpty) continue;
      buffer.writeln('【${_typeTitle(type)}】');
      for (var i = 0; i < group.length; i++) {
        final ann = group[i];
        final quote = ann.quote.trim();
        final note = ann.note.trim();
        if (type == NovelAnnotationType.note) {
          if (quote.isNotEmpty) buffer.writeln('原文：“$quote”');
          if (note.isNotEmpty) buffer.writeln('笔记：$note');
          buffer.writeln();
        } else {
          buffer.writeln('${i + 1}. “$quote”');
          if (note.isNotEmpty) buffer.writeln('   笔记：$note');
        }
      }
      buffer.writeln();
    }
    return buffer.toString().trim();
  }

  String _buildFullBookNotesText(List<NovelAnnotation> annotations) {
    final summary = _summaryController.text.trim();
    final review = _reviewController.text.trim();
    if (summary.isEmpty &&
        review.isEmpty &&
        _rating <= 0 &&
        annotations.isEmpty) {
      return '';
    }
    final buffer = StringBuffer()
      ..writeln('《$_displayTitle》完整笔记')
      ..writeln();
    if (summary.isNotEmpty) {
      buffer
        ..writeln('【剧情总结】')
        ..writeln(summary)
        ..writeln();
    }
    if (review.isNotEmpty || _rating > 0) {
      buffer.writeln(
        _rating > 0 ? '【我的点评 · $_rating 星】' : '【我的点评】',
      );
      if (review.isNotEmpty) buffer.writeln(review);
      buffer.writeln();
    }
    final annotationsText = _buildAnnotationsText(
      annotations,
      includeTitle: false,
    );
    if (annotationsText.isNotEmpty) buffer.writeln(annotationsText);
    return buffer.toString().trim();
  }

  Future<void> _copy(String text, String emptyMessage, String successMessage) async {
    final content = text.trim();
    if (content.isEmpty) {
      _snack(emptyMessage);
      return;
    }
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    _snack(successMessage);
  }

  Future<void> _editAnnotationNote(NovelAnnotation ann) async {
    final controller = TextEditingController(text: ann.note);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) {
        void closeAndSave() => Navigator.of(ctx).pop(controller.text.trim());
        return AlertDialog(
          backgroundColor: const Color(0xFF121821),
          titlePadding: const EdgeInsets.fromLTRB(24, 18, 12, 0),
          title: Row(
            children: [
              const Expanded(
                child: Text(
                  '编辑笔记',
                  style: TextStyle(color: Colors.white),
                ),
              ),
              IconButton(
                tooltip: '关闭并保存',
                onPressed: closeAndSave,
                icon: const Icon(Icons.close_rounded, color: Colors.white70),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                maxLines: 6,
                minLines: 3,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: '写下这段文字对应的笔记、总结或想法…',
                  hintStyle: TextStyle(color: Colors.white38),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '关闭窗口时自动保存',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        );
      },
    );
    final nextNote = (result ?? controller.text).trim();
    controller.dispose();
    if (!mounted) return;
    if (nextNote == ann.note.trim()) return;
    await ref
        .read(novelAnnotationsProvider.notifier)
        .update(ann.copyWith(note: nextNote));
    if (!mounted) return;
    _snack(nextNote.isEmpty ? '已清空该条笔记' : '笔记已自动保存');
  }

  Future<void> _deleteAnnotation(NovelAnnotation ann) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121821),
        title: const Text('删除这条记录？', style: TextStyle(color: Colors.white)),
        content: Text(
          '“${ann.quote.trim()}”',
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white70, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB71C1C),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(novelAnnotationsProvider.notifier).remove(ann.id);
    if (!mounted) return;
    setState(() => _selected.remove(ann.id));
    _snack('已删除');
  }

  void _snack(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 108),
          duration: const Duration(seconds: 2),
          content: Text(message),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(novelAnnotationsProvider);
    final annotations = _annotationsFor(all);
    final highlights = _allHighlights(annotations);
    final review = ref.watch(novelReviewsProvider)[widget.book.id];
    if (!_reviewSynced && review != null) {
      _reviewSynced = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _summaryController.text = review.plotSummary;
        _reviewController.text = review.text;
        setState(() => _rating = review.rating);
      });
    }
    if (!_autoSelectedHighlights && annotations.isNotEmpty) {
      _autoSelectedHighlights = true;
      final ids = highlights.map((a) => a.id).toList();
      if (ids.isNotEmpty && _selected.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _selected.addAll(ids));
        });
      }
    }
    final selectedAnnotations = annotations
        .where((a) => _selected.contains(a.id))
        .toList();
    final selectedHighlightCount = selectedAnnotations
        .where((a) => a.type == NovelAnnotationType.highlight)
        .length;

    return Scaffold(
      backgroundColor: const Color(0xFF0D121B),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D121B),
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          '编辑书本',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            6,
            16,
            130 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle(
                          Icons.menu_book_rounded,
                          '书目信息',
                          trailing: widget.book.author.isEmpty
                              ? ''
                              : widget.book.author,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _titleController,
                          style: const TextStyle(color: Colors.white),
                          decoration: _inputDecoration('书名'),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _authorController,
                          style: const TextStyle(color: Colors.white),
                          decoration: _inputDecoration('作者'),
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            onPressed: _saveBookInfo,
                            icon: const Icon(Icons.save_rounded, size: 17),
                            label: const Text('保存书目信息'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle(
                          Icons.rate_review_rounded,
                          '剧情总结与我的点评',
                          trailing: '同步到「我的喜欢」',
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '剧情总结',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _summaryController,
                          maxLines: 5,
                          minLines: 3,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            height: 1.5,
                          ),
                          decoration: _inputDecoration(
                            '',
                            hint: '概括这本书的剧情走向、关键转折和结局…',
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '我的点评',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            for (var i = 1; i <= 5; i++)
                              IconButton(
                                padding: const EdgeInsets.only(right: 2),
                                constraints: const BoxConstraints(
                                  minWidth: 34,
                                  minHeight: 34,
                                ),
                                onPressed: () => setState(() => _rating = i),
                                icon: Icon(
                                  i <= _rating
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  color: const Color(0xFFFFD54F),
                                  size: 25,
                                ),
                              ),
                            if (_rating > 0)
                              TextButton(
                                onPressed: () => setState(() => _rating = 0),
                                child: const Text('清除评分'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _reviewController,
                          maxLines: 5,
                          minLines: 3,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            height: 1.5,
                          ),
                          decoration: _inputDecoration(
                            '',
                            hint: '写下你对这本书的评价、读后感和想法…',
                          ),
                        ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed: _saveReview,
                            icon: const Icon(Icons.save_rounded, size: 17),
                            label: const Text('保存总结与点评'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _sectionTitle(
                          Icons.format_quote_rounded,
                          '高亮句子与笔记',
                          trailing:
                              '高亮 ${highlights.length} · 全部 ${annotations.length} 条',
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: () => _copy(
                                _buildHighlightsText(highlights),
                                '这本书还没有高亮句子',
                                '已复制全部 ${highlights.length} 条高亮句子',
                              ),
                              icon: const Icon(
                                Icons.copy_all_rounded,
                                size: 18,
                              ),
                              label: Text('复制全部高亮句子 (${highlights.length})'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _selectHighlights(annotations),
                              icon: const Icon(
                                Icons.checklist_rounded,
                                size: 18,
                              ),
                              label: const Text('全选高亮'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _selectAll(annotations),
                              icon: const Icon(
                                Icons.done_all_rounded,
                                size: 18,
                              ),
                              label: const Text('全选全部笔记'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _selected.isEmpty
                                  ? null
                                  : _clearSelection,
                              icon: const Icon(
                                Icons.deselect_rounded,
                                size: 18,
                              ),
                              label: const Text('取消全选'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _copy(
                                _buildAnnotationsText(selectedAnnotations),
                                '请先勾选要高亮或导出内容的句子',
                                '已复制选中的 ${selectedAnnotations.length} 条（其中高亮 $selectedHighlightCount 条）',
                              ),
                              icon: const Icon(
                                Icons.copy_rounded,
                                size: 18,
                              ),
                              label: Text(
                                '复制选中 (${selectedAnnotations.length})',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _copy(
                                _buildFullBookNotesText(annotations),
                                '还没有可复制的总结、点评或笔记',
                                '已复制整本书的总结、点评与全部笔记',
                              ),
                              icon: const Icon(
                                Icons.article_rounded,
                                size: 18,
                              ),
                              label: const Text('复制完整整理'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '默认已勾选全部高亮句子；点任意条目可切换勾选。'
                          '「复制全部高亮句子」会把所有高亮一次性汇总复制出来。',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.48),
                            fontSize: 11.5,
                            height: 1.45,
                          ),
                        ),
                        if (annotations.isEmpty) ...[
                          const SizedBox(height: 18),
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: Text(
                                '还没有高亮、摘要或笔记。\n进入阅读器选中文字即可记录。',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 12.5,
                                  height: 1.6,
                                ),
                              ),
                            ),
                          ),
                        ] else
                          for (final type in _typeOrder) ...[
                            if (annotations.any((a) => a.type == type)) ...[
                              const SizedBox(height: 18),
                              _groupHeader(type, annotations),
                              const SizedBox(height: 8),
                              for (final ann in annotations.where(
                                (a) => a.type == type,
                              ))
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: _annotationTile(ann),
                                ),
                            ],
                          ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _groupHeader(
    NovelAnnotationType type,
    List<NovelAnnotation> annotations,
  ) {
    final count = annotations.where((a) => a.type == type).length;
    final color = _typeColor(type);
    return Row(
      children: [
        Container(
          width: 4,
          height: 15,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 7),
        Text(
          _typeTitle(type),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$count',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.42),
            fontSize: 11.5,
          ),
        ),
        const Spacer(),
        if (type == NovelAnnotationType.highlight)
          TextButton(
            onPressed: () {
              setState(() {
                _selected.addAll(
                  annotations
                      .where((a) => a.type == NovelAnnotationType.highlight)
                      .map((a) => a.id),
                );
              });
            },
            child: const Text('本组全选'),
          ),
      ],
    );
  }

  Widget _annotationTile(NovelAnnotation ann) {
    final color = _typeColor(ann.type);
    final selected = _selected.contains(ann.id);
    final quote = ann.quote.trim();
    final note = ann.note.trim();
    return Container(
      decoration: BoxDecoration(
        color: color.withValues(alpha: selected ? 0.10 : 0.045),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: color.withValues(alpha: selected ? 0.48 : 0.18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() {
              if (!_selected.remove(ann.id)) _selected.add(ann.id);
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 5, 4, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: selected,
                    onChanged: (_) => setState(() {
                      if (!_selected.remove(ann.id)) _selected.add(ann.id);
                    }),
                    activeColor: color,
                    checkColor: const Color(0xFF10151F),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.42),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: Text(
                        ann.type == NovelAnnotationType.note && quote.isEmpty
                            ? '（无原文摘录）'
                            : '“$quote”',
                        style: TextStyle(
                          color: quote.isEmpty ? Colors.white38 : Colors.white,
                          fontSize: 13.5,
                          height: 1.55,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '编辑笔记',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _editAnnotationNote(ann),
                    icon: const Icon(
                      Icons.edit_note_rounded,
                      color: Colors.white60,
                      size: 20,
                    ),
                  ),
                  IconButton(
                    tooltip: '删除',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _deleteAnnotation(ann),
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.white38,
                      size: 19,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (note.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(46, 0, 12, 10),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.055),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                note,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Color _typeColor(NovelAnnotationType type) {
    return switch (type) {
      NovelAnnotationType.highlight => const Color(0xFFFFD54F),
      NovelAnnotationType.summary => const Color(0xFF81C784),
      NovelAnnotationType.note => const Color(0xFF90CAF9),
      NovelAnnotationType.underline => const Color(0xFFFF6B6B),
    };
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: child,
    );
  }

  Widget _sectionTitle(IconData icon, String title, {String trailing = ''}) {
    return Row(
      children: [
        Icon(icon, size: 18, color: _kAccent),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (trailing.isNotEmpty)
          Text(
            trailing,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 11.5),
          ),
      ],
    );
  }

  InputDecoration _inputDecoration(String label, {String? hint}) {
    return InputDecoration(
      labelText: label.isEmpty ? null : label,
      labelStyle: const TextStyle(color: Colors.white60),
      hintText: hint,
      hintStyle: const TextStyle(color: Colors.white38, fontSize: 12.5),
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.045),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kAccent, width: 1.2),
      ),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );
  }
}
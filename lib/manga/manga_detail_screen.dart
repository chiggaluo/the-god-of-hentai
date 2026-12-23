import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import 'eh_client.dart';
import 'eh_parser.dart';
import 'manga_block_rules.dart';
import 'manga_favorite_state.dart';
import 'manga_models.dart';
import 'manga_pages.dart';
import 'manga_quick_search.dart';
import 'manga_reader_screen.dart';
import 'manga_store.dart';
import 'manga_tag_namespace.dart';
import 'manga_widgets.dart';

class MangaDetailScreen extends StatefulWidget {
  const MangaDetailScreen({
    super.key,
    required this.gallery,
    this.embedded = false,
    this.onSearchText,
  });

  final MangaGallery gallery;

  /// 桌面端主从分栏时嵌入右侧面板，不再套一层 Scaffold。
  final bool embedded;

  /// 选中标题后点“在软件内搜索”时回调；未提供时（手机端）自行打开搜索页。
  final ValueChanged<String>? onSearchText;

  @override
  State<MangaDetailScreen> createState() => _MangaDetailScreenState();
}

class _MangaDetailScreenState extends State<MangaDetailScreen> {
  final ScrollController _scroll = ScrollController();
  final ScrollController _commentScroll = ScrollController();
  MangaDetail? _detail;
  final List<MangaThumb> _thumbs = [];
  int _loadedThumbPages = 0;
  int _totalThumbPages = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _favoriteBusy = false;
  bool _ratingBusy = false;
  String? _error;
  int? _readIndex;
  MangaSettingsSnapshot? _snap;

  MangaDetail get _displayDetail =>
      _detail ??
      MangaDetail(
        gallery: widget.gallery,
        favoriteTagIndex: widget.gallery.favoriteTagIndex,
        favoriteTagName: widget.gallery.favoriteTagName,
      );

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadAll();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _commentScroll.dispose();
    super.dispose();
  }

  Future<void> _loadAll({
    bool showSpinner = true,
    bool forceRefresh = false,
    bool announceSuccess = false,
  }) async {
    if (showSpinner) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait<dynamic>([
        EhClient.instance.fetchDetail(
          widget.gallery,
          thumbPage: 0,
          forceRefresh: forceRefresh,
        ),
        JhentaiStore.instance.loadSnapshot(),
        JhentaiStore.instance.loadReadIndex(widget.gallery.gid),
      ]);
      final detail = results[0] as MangaDetail;
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _snap = results[1] as MangaSettingsSnapshot;
        _readIndex = results[2] as int?;
        _thumbs
          ..clear()
          ..addAll(detail.thumbnails);
        _totalThumbPages = detail.thumbsPageCount;
        _loadedThumbPages = 1;
        _loading = false;
        _error = null;
      });
      if (announceSuccess) {
        showMangaResultSnack(context, '刷新成功：详情与缩略图已更新', success: true);
      }
      await JhentaiStore.instance.saveHistory(detail.gallery);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
      showMangaResultSnack(
        context,
        '${forceRefresh || announceSuccess ? '刷新失败' : '加载详情失败'}：$e',
      );
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final cols = _snap?.detailThumbnailColumns ?? 3;
    final threshold = cols == 1 ? 1400.0 : 700.0;
    if (_scroll.position.pixels >=
        _scroll.position.maxScrollExtent - threshold) {
      _loadMoreThumbs();
    }
  }

  void _scrollTo(double target) {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _cornerScrollButton({
    required IconData icon,
    required String tip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tip,
      child: Material(
        color: const Color(0xDD1A2030),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.20)),
        ),
        elevation: 4,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Icon(
              icon,
              color: Colors.white.withValues(alpha: 0.86),
              size: 22,
            ),
          ),
        ),
      ),
    );
  }

  void _maybeLoadMoreForIndex(int index) {
    final cols = _snap?.detailThumbnailColumns ?? 3;
    final remaining = _thumbs.length - index;
    if (cols == 1 ? remaining <= 10 : remaining <= cols * 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadMoreThumbs();
      });
    }
  }

  Future<void> _loadMoreThumbs() async {
    final detail = _detail;
    if (detail == null ||
        _loadingMore ||
        _loadedThumbPages >= _totalThumbPages) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      final next = await EhClient.instance.fetchDetail(
        detail.gallery,
        thumbPage: _loadedThumbPages,
      );
      if (!mounted) return;
      final existing = _thumbs.map((e) => e.index).toSet();
      setState(() {
        for (final t in next.thumbnails) {
          if (existing.add(t.index)) _thumbs.add(t);
        }
        _totalThumbPages = next.thumbsPageCount;
        _loadedThumbPages++;
        _loadingMore = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loadingMore = false);
        showMangaResultSnack(context, '加载更多缩略图失败：$e');
      }
    }
  }

  void _openReader(int index) {
    final detail = _detail;
    if (detail == null) return;
    if (_thumbs.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('还没有读取到缩略图，请稍后重试。')));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MangaReaderScreen(
          gallery: detail.gallery,
          initialThumbs: List<MangaThumb>.from(_thumbs),
          initialIndex: index,
          loadedThumbPages: _loadedThumbPages,
          totalThumbPages: _totalThumbPages,
          pageCount: detail.gallery.pageCount ?? _thumbs.length,
        ),
      ),
    );
  }

  Future<void> _showNotLoggedInDialog({String purpose = '管理收藏夹'}) async {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161D2D),
        title: const Text('尚未登录 ExHentai'),
        content: Text('请先在漫画设置 → 账户里登录 ExHentai（里站），然后即可$purpose。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _applyFavorite(
    int? categoryIndex, {
    required String message,
  }) async {
    final detail = _detail;
    if (detail == null || _favoriteBusy) return;
    setState(() => _favoriteBusy = true);
    try {
      await EhClient.instance.setFavorite(
        detail.gallery,
        categoryIndex: categoryIndex,
      );
      final snap = _snap ?? await JhentaiStore.instance.loadSnapshot();
      final categoryName =
          (categoryIndex != null &&
              categoryIndex >= 0 &&
              categoryIndex < snap.favoriteCategories.length)
          ? snap.favoriteCategories[categoryIndex].name
          : null;
      setMangaFavoriteMark(
        detail.gallery.gid,
        categoryIndex: categoryIndex,
        categoryName: categoryName,
      );
      if (!mounted) return;
      setState(() {
        final current = _detail;
        if (current != null && current.gallery.gid == detail.gallery.gid) {
          _detail = current.copyWithFavorite(
            categoryIndex: categoryIndex,
            categoryName: categoryName,
          );
        }
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      // 收藏状态已经在本地立即更新；不再强制重新下载整页详情，
      // 避免原站限流或网络抖动把已经成功的收藏误报成“刷新失败”。
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }

  /// 短按收藏按钮：开启“使用默认收藏夹”且设置了默认收藏夹时直接加入/移出；
  /// 否则弹出收藏夹选择框。长按始终弹出选择框。
  Future<void> _handleFavoriteTap() async {
    final detail = _detail;
    if (detail == null || _favoriteBusy) return;
    final snap = _snap ?? await JhentaiStore.instance.loadSnapshot();
    if (!mounted) return;
    if (!snap.isLoggedIn) {
      await _showNotLoggedInDialog();
      return;
    }
    final current = detail.favoriteTagIndex ?? detail.gallery.favoriteTagIndex;
    final def = snap.defaultFavoriteIndex;
    if (snap.enableDefaultFavorite && def != null) {
      if (current == def) {
        await _applyFavorite(null, message: '已移出收藏夹');
      } else {
        await _applyFavorite(def, message: '已加入默认收藏夹');
      }
      return;
    }
    await _openFavoriteDialog();
  }

  Future<void> _openFavoriteDialog() async {
    final detail = _detail;
    if (detail == null || _favoriteBusy) return;
    final snap = _snap ?? await JhentaiStore.instance.loadSnapshot();
    if (!mounted) return;
    if (!snap.isLoggedIn) {
      await _showNotLoggedInDialog();
      return;
    }
    final currentIndex =
        detail.favoriteTagIndex ?? detail.gallery.favoriteTagIndex;
    final isFavorite = currentIndex != null;
    final defaultIndex = snap.enableDefaultFavorite
        ? snap.defaultFavoriteIndex
        : null;
    final selected = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161D2D),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Row(
          children: [
            const Icon(Icons.favorite_rounded, color: Color(0xFFFF6F91)),
            const SizedBox(width: 9),
            Text(isFavorite ? '管理收藏' : '加入收藏夹'),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isFavorite)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.pop(ctx, -1),
                      icon: const Icon(Icons.heart_broken_outlined, size: 18),
                      label: const Text('移出收藏夹'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFFF9AAA),
                        side: BorderSide(
                          color: const Color(
                            0xFFFF6F91,
                          ).withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final cat in snap.favoriteCategories)
                        _FavoriteOption(
                          color: cat.index < EhParser.favoriteColors.length
                              ? EhParser.favoriteColors[cat.index]
                              : Colors.grey,
                          name: cat.name,
                          count: cat.count,
                          selected: currentIndex == cat.index,
                          isDefault: defaultIndex == cat.index,
                          onTap: () => Navigator.pop(ctx, cat.index),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await _applyFavorite(
      selected == -1 ? null : selected,
      message: selected == -1 ? '已移出收藏夹' : '已加入收藏夹',
    );
  }

  Future<void> _handleRatingTap() async {
    final detail = _detail;
    if (detail == null || _ratingBusy) return;
    final snap = _snap ?? await JhentaiStore.instance.loadSnapshot();
    if (!mounted) return;
    if (!snap.isLoggedIn) {
      await _showNotLoggedInDialog(purpose: '给作品评分');
      return;
    }
    if (detail.apiKey.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('还没有读取到原站评分密钥，请点右上角刷新详情后重试。')),
      );
      return;
    }
    final g = detail.gallery;
    final initial = detail.hasRated && g.rating > 0 ? g.rating : 0.5;
    final picked = await showDialog<double>(
      context: context,
      builder: (_) => _MangaRatingDialog(
        initialRating: initial.clamp(0.5, 5.0),
        averageRating: detail.realRating,
        ratingCount: detail.ratingCount,
        hasRated: detail.hasRated,
      ),
    );
    if (picked == null || !mounted) return;
    await _submitRating(picked);
  }

  Future<void> _submitRating(double rating) async {
    final detail = _detail;
    if (detail == null || _ratingBusy) return;
    setState(() => _ratingBusy = true);
    try {
      final info = await EhClient.instance.submitRating(
        detail.gallery,
        rating: rating,
        apiKey: detail.apiKey,
        token: detail.gallery.token,
      );
      if (!mounted) return;
      setState(() {
        final current = _detail ?? detail;
        _detail = current.copyWithRating(
          userRating: info.userRating,
          averageRating: info.averageRating,
          ratingCount: info.ratingCount,
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '评分成功：我的评分 ${info.userRating.toStringAsFixed(1)} 星'
            ' · 平均 ${info.averageRating.toStringAsFixed(2)}（${info.ratingCount} 人）',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final message = e.toString();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      if (message.contains('过期') || message.contains('密钥')) {
        await _loadAll(showSpinner: false, forceRefresh: true);
      }
    } finally {
      if (mounted) setState(() => _ratingBusy = false);
    }
  }

  /// 左键点击标签：按 E-Hentai 的精确标签语法搜索该标签（与 JHenTai 一致）。
  void _searchTag(MangaTag tag) {
    final key = tag.key.trim();
    if (key.isEmpty) return;
    final ns = tag.namespace.trim();
    final q = ns.isEmpty ? key : '$ns:"$key\$"';
    _searchSelected(q);
  }

  Future<void> _copyTagText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制标签：$text')));
  }

  /// 右键 / 手机长按标签：弹出与选中文本右键一致的上下文菜单。
  Future<void> _showTagContextMenu(MangaTag tag, Offset globalPosition) async {
    final text = tag.key.trim();
    if (text.isEmpty) return;
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.transparent,
      builder: (dialogContext) {
        void closeThen(VoidCallback action) {
          Navigator.of(dialogContext).pop();
          action();
        }

        final items = <ContextMenuButtonItem>[
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: () => closeThen(() => _copyTagText(text)),
          ),
          ContextMenuButtonItem(
            label: '在软件内搜索',
            onPressed: () => closeThen(() => _searchSelected(text)),
          ),
          ContextMenuButtonItem(
            label: '添加到快速搜索',
            onPressed: () => closeThen(() => _addQuickSearchSelected(text)),
          ),
          ContextMenuButtonItem(
            label: '本地屏蔽该标签',
            onPressed: () => closeThen(() => _blockTag(tag)),
          ),
        ];
        return Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(dialogContext).maybePop(),
                  onSecondaryTap: () => Navigator.of(dialogContext).maybePop(),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned.fill(
                child: AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: TextSelectionToolbarAnchors(
                    primaryAnchor: globalPosition,
                  ),
                  buttonItems: items,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _searchSelected(String text) {
    final q = text.trim();
    if (q.isEmpty) return;
    if (widget.onSearchText != null) {
      widget.onSearchText!(q);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: const Color(0xFF0B1020),
          body: SafeArea(
            child: MangaSearchPage(
              request: ValueNotifier(
                MangaSearchRequest(query: q, seq: 1, name: q),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _blockSelected(String text) async {
    final expr = text.trim();
    if (expr.isEmpty) return;
    final added = await JhentaiStore.instance.addTitleBlockRule(expr);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(added ? '已加入本地屏蔽：$expr' : '这条本地屏蔽规则已经存在')),
    );
  }

  Future<void> _blockTag(MangaTag tag) async {
    final label = tag.display;
    if (label.trim().isEmpty) return;
    final added = await JhentaiStore.instance.addTagBlockRule(tag);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(added ? '已加入本地屏蔽标签：$label' : '这个标签已经在本地屏蔽规则中')),
    );
  }

  Future<void> _blockUploader(String uploader) async {
    final name = MangaBlockRules.normalizeUploader(uploader);
    if (name.isEmpty) return;
    final added = await JhentaiStore.instance.addUploaderBlockRule(name);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(added ? '已加入本地屏蔽上传者：$name' : '这个上传者已经在本地屏蔽规则中')),
    );
  }

  Future<void> _showUploaderContextMenu(
    String uploader,
    Offset globalPosition,
  ) async {
    final name = MangaBlockRules.normalizeUploader(uploader);
    if (name.isEmpty) return;
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.transparent,
      builder: (dialogContext) {
        void closeThen(VoidCallback action) {
          Navigator.of(dialogContext).pop();
          action();
        }

        final items = <ContextMenuButtonItem>[
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: () => closeThen(() async {
              await Clipboard.setData(ClipboardData(text: name));
              if (!mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text('已复制上传者：$name')));
            }),
          ),
          ContextMenuButtonItem(
            label: '在软件内搜索上传者',
            onPressed: () => closeThen(() => _searchSelected('uploader:$name')),
          ),
          ContextMenuButtonItem(
            label: '本地屏蔽上传者',
            onPressed: () => closeThen(() => _blockUploader(name)),
          ),
        ];
        return Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(dialogContext).maybePop(),
                  onSecondaryTap: () => Navigator.of(dialogContext).maybePop(),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned.fill(
                child: AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: TextSelectionToolbarAnchors(
                    primaryAnchor: globalPosition,
                  ),
                  buttonItems: items,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 把选中的标题片段新增到快速搜索（名称和关键词都使用选中的文本）。
  Future<void> _addQuickSearchSelected(String text) async {
    final expr = text.trim();
    if (expr.isEmpty) return;
    final result = await addTextToMangaQuickSearch(context, expr);
    if (!mounted || result == null) return;
    final message = result.added
        ? '已添加到快速搜索「${result.category}」：$expr'
        : result.movedCategory
        ? '已移动到分类「${result.category}」：$expr'
        : '快速搜索已存在（分类：${result.category}）：$expr';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _selectableTitle(
    String text, {
    required TextStyle style,
    int? maxLines,
  }) {
    return SelectableText(
      text,
      style: style,
      maxLines: maxLines,
      contextMenuBuilder: (ctx, state) {
        final value = state.textEditingValue;
        final selected = value.selection.textInside(value.text).trim();
        final items = <ContextMenuButtonItem>[
          ...state.contextMenuButtonItems,
          if (selected.isNotEmpty)
            ContextMenuButtonItem(
              label: '在软件内搜索',
              onPressed: () {
                ContextMenuController.removeAny();
                _searchSelected(selected);
              },
            ),
          if (selected.isNotEmpty)
            ContextMenuButtonItem(
              label: '添加到快速搜索',
              onPressed: () {
                ContextMenuController.removeAny();
                _addQuickSearchSelected(selected);
              },
            ),
          if (selected.isNotEmpty)
            ContextMenuButtonItem(
              label: '本地屏蔽',
              onPressed: () {
                ContextMenuController.removeAny();
                _blockSelected(selected);
              },
            ),
        ];
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: items,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
            child: Row(
              children: [
                if (!widget.embedded) ...[
                  MangaRoundButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: '返回',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 14),
                ],
                Text(
                  widget.embedded ? '作品详情' : '作品详情',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                MangaRoundButton(
                  icon: Icons.refresh_rounded,
                  tooltip: '刷新详情',
                  busy: _loading,
                  onTap: () =>
                      _loadAll(forceRefresh: true, announceSuccess: true),
                ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  // 对齐 JHenTai：列表传入的 gallery 本身已有标题、封面、上传者等
                  // 信息，进入详情后立即先渲染页面头部，再在后台补齐标签、评论
                  // 与缩略图，不再整页转圈等待网络返回。
                  child: _error != null && _detail == null
                      ? _buildRefreshableError()
                      : _buildContent(context, _displayDetail),
                ),
                if (_detail != null)
                  Positioned(
                    right: 20,
                    bottom: 24,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _cornerScrollButton(
                          icon: Icons.vertical_align_top_rounded,
                          tip: '回到顶部',
                          onTap: () => _scrollTo(0),
                        ),
                        const SizedBox(height: 8),
                        _cornerScrollButton(
                          icon: Icons.vertical_align_bottom_rounded,
                          tip: '回到底部',
                          onTap: () => _scrollTo(
                            _scroll.hasClients
                                ? _scroll.position.maxScrollExtent
                                : 0,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (widget.embedded) {
      return Material(color: Colors.transparent, child: body);
    }
    return Scaffold(backgroundColor: Colors.transparent, body: body);
  }

  Widget _buildRefreshableError() {
    return RefreshIndicator(
      onRefresh: () => _loadAll(
        showSpinner: false,
        forceRefresh: true,
        announceSuccess: true,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: MangaErrorPanel(
              message: _error!,
              onRetry: () => _loadAll(announceSuccess: true),
              isHistoryHint: true,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context, MangaDetail detail) {
    final pageCount = detail.gallery.pageCount ?? _thumbs.length;
    return RefreshIndicator(
      onRefresh: () => _loadAll(
        showSpinner: false,
        forceRefresh: true,
        announceSuccess: true,
      ),
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: MangaGlassCard(
                padding: const EdgeInsets.all(16),
                accent: mangaAccent,
                child: _buildSummary(detail, pageCount),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
              child: _buildSectionDivider(),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: MangaGlassCard(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                accent: mangaAccent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildActionButtons(detail),
                    _buildTagsAndComments(detail),
                  ],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.photo_library_rounded,
                    size: 19,
                    color: mangaAccent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '缩略图',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${_thumbs.length} / $pageCount 页',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_thumbs.isEmpty && _loading && _detail == null && _error == null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 36),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '正在加载详情与缩略图…',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.white.withValues(alpha: 0.56),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (_thumbs.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: MangaEmptyView(
                  title: '暂时没有缩略图',
                  message: '可能在当前网络环境下页面未完整加载，点右上角刷新重试。',
                ),
              ),
            )
          else
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final cols = (_snap?.detailThumbnailColumns ?? 3).clamp(1, 6);
                final noImage = _snap?.inNoImageMode == true;
                if (cols == 1) {
                  return SliverPadding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
                    sliver: SliverList.builder(
                      itemCount: _thumbs.length,
                      itemBuilder: (context, i) {
                        _maybeLoadMoreForIndex(i);
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 820),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: SizedBox(
                                width: double.infinity,
                                child: _ThumbCard(
                                  thumb: _thumbs[i],
                                  singleColumn: true,
                                  noImage: noImage,
                                  onTap: () {
                                    final startIndex = _thumbs[i].index;
                                    final pos = _thumbs.indexWhere(
                                      (t) => t.index == startIndex,
                                    );
                                    _openReader(pos >= 0 ? pos : i);
                                  },
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                }
                // 使用瀑布流布局：每个缩略图按 E-Hentai 原比例（雪碧图 CSS 宽高，
                // 或旧式单图的固有宽高）决定自身的宽度和高度，不再强制裁剪成统一比例。
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
                  sliver: SliverMasonryGrid.count(
                    crossAxisCount: cols,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childCount: _thumbs.length,
                    itemBuilder: (context, i) {
                      _maybeLoadMoreForIndex(i);
                      return _ThumbCard(
                        thumb: _thumbs[i],
                        noImage: noImage,
                        onTap: () {
                          final startIndex = _thumbs[i].index;
                          final pos = _thumbs.indexWhere(
                            (t) => t.index == startIndex,
                          );
                          _openReader(pos >= 0 ? pos : i);
                        },
                      );
                    },
                  ),
                );
              },
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 36),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : _thumbs.length < pageCount &&
                          _loadedThumbPages < _totalThumbPages
                    ? TextButton.icon(
                        onPressed: _loadMoreThumbs,
                        icon: const Icon(Icons.expand_more_rounded),
                        label: const Text('加载更多缩略图'),
                      )
                    : Text(
                        _thumbs.length >= pageCount
                            ? '已加载全部缩略图'
                            : '继续滚动加载更多缩略图',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.42),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummary(MangaDetail detail, int pageCount) {
    final g = detail.gallery;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560;
        final coverWidth = compact
            ? (constraints.maxWidth * 0.38).clamp(108.0, 148.0)
            : 176.0;
        final title = g.title.isEmpty ? '未命名作品 #${g.gid}' : g.title;
        final jpTitle = detail.japaneseTitle?.trim() ?? '';
        final uploader = g.uploader?.trim() ?? '';
        final language = g.language.trim();
        final size = detail.size.trim();
        final rating = detail.realRating ?? (g.rating > 0 ? g.rating : null);
        final category = g.category.trim();
        final metaRows = <(String, String)>[
          ('语言', language.isEmpty ? '—' : language),
          ('下载大小', size.isEmpty ? '—' : size),
          ('收藏数', '${detail.favoriteCount}'),
          ('评分数', detail.ratingCount > 0 ? '${detail.ratingCount} 人' : '—'),
          ('总页数', pageCount > 0 ? '$pageCount 页' : '—'),
          ('上传时间', g.publishTime.trim().isEmpty ? '—' : g.publishTime.trim()),
          (
            '平均分',
            rating != null && rating > 0
                ? '${rating.toStringAsFixed(2)} / 5'
                : '—',
          ),
          ('画廊种类', category.isEmpty ? '—' : category),
        ];
        final coverRatioW = g.coverWidth;
        final coverRatioH = g.coverHeight;
        final reservedCoverHeight =
            coverRatioW != null &&
                coverRatioH != null &&
                coverRatioW > 0 &&
                coverRatioH > 0
            ? coverWidth * coverRatioH / coverRatioW
            : null;
        // 注意：不能用 DefaultTextStyle.merge(maxLines: null)，因为 merge 的
        // null 表示沿用父级限制。必须用 DefaultTextStyle 构造器把 maxLines
        // 显式重置为 null，并指定 overflow: visible / softWrap: true，
        // 否则“上传时间”等字段会继承外层 maxLines:1 + ellipsis 变成
        // `2026-12-23...`，把小时和分钟藏起来。
        final parentTextStyle = DefaultTextStyle.of(context);
        return DefaultTextStyle(
          style: parentTextStyle.style.copyWith(overflow: TextOverflow.visible),
          textAlign: parentTextStyle.textAlign ?? TextAlign.start,
          softWrap: true,
          overflow: TextOverflow.visible,
          maxLines: null,
          textWidthBasis: parentTextStyle.textWidthBasis,
          textHeightBehavior: parentTextStyle.textHeightBehavior,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: coverWidth,
                height: reservedCoverHeight,
                child: _buildCover(
                  g,
                  pageCount,
                  fillReserved: reservedCoverHeight != null,
                ),
              ),
              SizedBox(width: compact ? 14 : 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _selectableTitle(
                      title,
                      style: TextStyle(
                        fontSize: compact ? 16 : 19,
                        fontWeight: FontWeight.w800,
                        height: 1.28,
                      ),
                    ),
                    if (jpTitle.isNotEmpty && jpTitle != g.title) ...[
                      const SizedBox(height: 4),
                      _selectableTitle(
                        jpTitle,
                        style: TextStyle(
                          fontSize: compact ? 11 : 12.5,
                          height: 1.35,
                          color: Colors.white.withValues(alpha: 0.46),
                        ),
                      ),
                    ],
                    const SizedBox(height: 7),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: uploader.isEmpty
                          ? null
                          : () => _searchSelected('uploader:$uploader'),
                      onSecondaryTapDown: uploader.isEmpty
                          ? null
                          : (details) => _showUploaderContextMenu(
                              uploader,
                              details.globalPosition,
                            ),
                      onLongPressStart: uploader.isEmpty
                          ? null
                          : (details) => _showUploaderContextMenu(
                              uploader,
                              details.globalPosition,
                            ),
                      child: MouseRegion(
                        cursor: uploader.isEmpty
                            ? SystemMouseCursors.basic
                            : SystemMouseCursors.click,
                        child: Text(
                          '上传者：${uploader.isEmpty ? '未知' : uploader}',
                          maxLines: null,
                          softWrap: true,
                          overflow: TextOverflow.visible,
                          style: TextStyle(
                            fontSize: compact ? 11.5 : 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.62),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (final row in metaRows)
                      _buildMetaRow(
                        label: row.$1,
                        value: row.$2,
                        compact: compact,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMetaRow({
    required String label,
    required String value,
    required bool compact,
  }) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 2.4 : 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: compact ? 66 : 76,
            child: Text(
              label,
              maxLines: null,
              softWrap: true,
              overflow: TextOverflow.visible,
              style: TextStyle(
                fontSize: compact ? 11 : 11.5,
                height: 1.3,
                color: Colors.white.withValues(alpha: 0.45),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: null,
              softWrap: true,
              overflow: TextOverflow.visible,
              style: TextStyle(
                fontSize: compact ? 11.5 : 12,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFE9EEF8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionDivider() {
    return Container(
      height: 1,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.white.withValues(alpha: 0.05),
            Colors.white.withValues(alpha: 0.26),
            Colors.white.withValues(alpha: 0.05),
          ],
        ),
      ),
    );
  }

  Widget _buildCover(
    MangaGallery g,
    int pageCount, {
    bool fillReserved = false,
  }) {
    final progress = pageCount > 0 && _readIndex != null
        ? ((_readIndex! + 1) / pageCount).clamp(0.0, 1.0)
        : 0.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        children: [
          // 封面同样不做固定比例裁剪：按封面原图长宽比完整显示。
          MangaImage(
            url: g.coverUrl,
            radius: 0,
            fit: fillReserved ? BoxFit.contain : BoxFit.fitWidth,
            expand: fillReserved,
            backgroundColor: Colors.black.withValues(alpha: 0.22),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.28),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (progress > 0)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: Colors.black.withValues(alpha: 0.55),
                  valueColor: const AlwaysStoppedAnimation(mangaAccent),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(MangaDetail detail) {
    final g = detail.gallery;
    final pageCount = g.pageCount ?? _thumbs.length;
    final isFavorite = detail.favoriteTagIndex != null;
    final readLabel = _readIndex != null && pageCount > 0
        ? '继续阅读 · 第 ${_readIndex! + 1} 页'
        : '开始阅读';
    final snap = _snap;
    final favName =
        detail.favoriteTagName ??
        (detail.favoriteTagIndex != null &&
                snap != null &&
                detail.favoriteTagIndex! >= 0 &&
                detail.favoriteTagIndex! < snap.favoriteCategories.length
            ? snap.favoriteCategories[detail.favoriteTagIndex!].name
            : null);
    final favoriteLabel = isFavorite
        ? '已收藏${favName != null && favName.isNotEmpty ? ' · $favName' : ''}'
        : '加入收藏夹';

    final readButton = FilledButton.icon(
      onPressed: _thumbs.isEmpty ? null : () => _openReader(_readIndex ?? 0),
      icon: const Icon(Icons.menu_book_rounded, size: 20),
      label: Text(
        readLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
      ),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        backgroundColor: mangaAccent.withValues(alpha: 0.36),
        foregroundColor: Colors.white,
        disabledBackgroundColor: Colors.white.withValues(alpha: 0.07),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
        ),
      ),
    );

    final favoriteButton = Tooltip(
      message: favoriteLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTap: _favoriteBusy ? null : _openFavoriteDialog,
        child: OutlinedButton.icon(
          onPressed: _favoriteBusy ? null : _handleFavoriteTap,
          onLongPress: _favoriteBusy ? null : _openFavoriteDialog,
          icon: _favoriteBusy
              ? const SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 20,
                ),
          label: Text(
            favoriteLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 50),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            foregroundColor: isFavorite
                ? const Color(0xFFFF9AAA)
                : Colors.white,
            side: BorderSide(
              color: isFavorite
                  ? const Color(0xFFFF6F91).withValues(alpha: 0.55)
                  : Colors.white.withValues(alpha: 0.24),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
          ),
        ),
      ),
    );

    final ratingButton = OutlinedButton.icon(
      onPressed: _ratingBusy ? null : _handleRatingTap,
      icon: _ratingBusy
          ? const SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.star_rounded, size: 21, color: Color(0xFFFFD166)),
      label: const Text(
        '评分',
        maxLines: 1,
        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
      ),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        foregroundColor: const Color(0xFFFFE08A),
        side: BorderSide(
          color: const Color(0xFFFFD166).withValues(alpha: 0.45),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 560) {
          return Row(
            children: [
              Expanded(flex: 6, child: readButton),
              const SizedBox(width: 10),
              Expanded(flex: 4, child: favoriteButton),
              const SizedBox(width: 10),
              Expanded(flex: 3, child: ratingButton),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            readButton,
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(flex: 3, child: favoriteButton),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: ratingButton),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildTagsAndComments(MangaDetail detail) {
    final g = detail.gallery;
    if (g.tags.isEmpty && detail.comments.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (g.tags.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            '标签',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.46),
            ),
          ),
          const SizedBox(height: 8),
          _MangaTagGroups(
            tags: g.tags,
            onTagTap: _searchTag,
            onTagMenu: _showTagContextMenu,
          ),
        ],
        if (detail.comments.isNotEmpty) ...[
          const SizedBox(height: 18),
          Row(
            children: [
              const Icon(
                Icons.forum_outlined,
                size: 16,
                color: Color(0xFF8ED8FF),
              ),
              const SizedBox(width: 6),
              Text(
                '评论 ${detail.comments.length}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.62),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '左右滑动查看全部评论',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.36),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 156,
            child: ScrollConfiguration(
              behavior: const MaterialScrollBehavior().copyWith(
                dragDevices: const {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.trackpad,
                  PointerDeviceKind.stylus,
                },
              ),
              child: Scrollbar(
                controller: _commentScroll,
                thumbVisibility: detail.comments.length > 1,
                thickness: 4,
                radius: const Radius.circular(99),
                child: ListView.separated(
                  controller: _commentScroll,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 10, right: 4),
                  itemCount: detail.comments.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, index) =>
                      _MangaCommentCard(comment: detail.comments[index]),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 按 E-Hentai / ExHentai 官方 13 个 Namespace 完整分组展示标签：
/// 作者、角色、扮演者、女性、社团、语言、地点、男性、混合、其他、原作、分类修正、临时。
class _MangaTagGroups extends StatelessWidget {
  const _MangaTagGroups({
    required this.tags,
    required this.onTagTap,
    required this.onTagMenu,
  });

  final List<MangaTag> tags;
  final ValueChanged<MangaTag> onTagTap;
  final void Function(MangaTag tag, Offset globalPosition) onTagMenu;

  @override
  Widget build(BuildContext context) {
    final buckets = <String, List<MangaTag>>{
      for (final namespace in mangaTagNamespaces) namespace.id: <MangaTag>[],
    };
    for (final tag in tags) {
      buckets[canonicalMangaTagNamespace(tag.namespace)]!.add(tag);
    }
    final groups = [
      for (final namespace in mangaTagNamespaces)
        if (buckets[namespace.id]!.isNotEmpty)
          (namespace, buckets[namespace.id]!),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < groups.length; index++) ...[
          if (index > 0) const SizedBox(height: 9),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: groups[index].$1.label.length >= 4
                    ? 68
                    : groups[index].$1.label.length == 3
                    ? 56
                    : 48,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: groups[index].$1.color,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  groups[index].$1.label,
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                    color: Color(0xFF1A1F2B),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in groups[index].$2)
                      _MangaTagChip(
                        tag: tag,
                        onTap: () => onTagTap(tag),
                        onMenu: (position) => onTagMenu(tag, position),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _MangaTagChip extends StatefulWidget {
  const _MangaTagChip({
    required this.tag,
    required this.onTap,
    required this.onMenu,
  });

  final MangaTag tag;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;

  @override
  State<_MangaTagChip> createState() => _MangaTagChipState();
}

class _MangaTagChipState extends State<_MangaTagChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapDown: (details) => widget.onMenu(details.globalPosition),
        onLongPressStart: (details) => widget.onMenu(details.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: _hovered ? 0.17 : 0.10),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: Colors.white.withValues(alpha: _hovered ? 0.24 : 0.10),
            ),
          ),
          child: Text(
            widget.tag.key,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.15,
              color: Colors.white.withValues(alpha: 0.94),
              decoration: TextDecoration.underline,
              decorationStyle: TextDecorationStyle.dotted,
              decorationColor: Colors.white.withValues(alpha: 0.40),
              decorationThickness: 1,
            ),
          ),
        ),
      ),
    );
  }
}

class _MangaRatingDialog extends StatefulWidget {
  const _MangaRatingDialog({
    required this.initialRating,
    required this.averageRating,
    required this.ratingCount,
    required this.hasRated,
  });

  final double initialRating;
  final double? averageRating;
  final int ratingCount;
  final bool hasRated;

  @override
  State<_MangaRatingDialog> createState() => _MangaRatingDialogState();
}

class _MangaRatingDialogState extends State<_MangaRatingDialog> {
  late double _rating;

  @override
  void initState() {
    super.initState();
    _rating = widget.initialRating.clamp(0.5, 5.0);
  }

  void _pick(int starIndex, double localX, double width) {
    final half = localX < width / 2;
    setState(() {
      _rating = (starIndex + (half ? 0.5 : 1.0)).clamp(0.5, 5.0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final avg = widget.averageRating;
    return AlertDialog(
      backgroundColor: const Color(0xFF161D2D),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Row(
        children: [
          const Icon(Icons.star_rounded, color: Color(0xFFFFD166)),
          const SizedBox(width: 8),
          const Text('给作品评分'),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _rating.toStringAsFixed(1),
              style: const TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w900,
                color: Color(0xFFFFE08A),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '我的评分（支持半星，点击星星左半边/右半边）',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.white.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 5; i++)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) => _pick(i, d.localPosition.dx, 44),
                      child: SizedBox(
                        width: 44,
                        height: 48,
                        child: Icon(
                          _rating >= i + 1
                              ? Icons.star_rounded
                              : _rating >= i + 0.5
                              ? Icons.star_half_rounded
                              : Icons.star_border_rounded,
                          size: 38,
                          color: const Color(0xFFFFD166),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              avg == null || avg <= 0
                  ? '原站暂无平均分'
                  : '原站平均 ${avg.toStringAsFixed(2)} 星'
                        '${widget.ratingCount > 0 ? ' · ${widget.ratingCount} 人评分' : ''}',
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.62),
              ),
            ),
            if (widget.hasRated) ...[
              const SizedBox(height: 4),
              Text(
                '你之前已经评过分，再次提交会覆盖原评分。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.42),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _rating),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFCFA24A),
            foregroundColor: const Color(0xFF201607),
          ),
          child: const Text('提交评分'),
        ),
      ],
    );
  }
}

class _MangaCommentCard extends StatelessWidget {
  const _MangaCommentCard({required this.comment});

  final MangaComment comment;

  @override
  Widget build(BuildContext context) {
    final initial = comment.author.trim().isEmpty
        ? '?'
        : comment.author.trim().characters.first.toUpperCase();
    return Container(
      width: 280,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: 0.055),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF8ED8FF).withValues(alpha: 0.18),
                ),
                child: Text(
                  initial,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFB9E8FF),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  comment.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (comment.isUploader)
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF4BE3A3).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'UP',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF7AF0BF),
                    ),
                  ),
                ),
              if (comment.score != null)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text(
                    '★ ${comment.score}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFFD166),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            comment.timeText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: Colors.white.withValues(alpha: 0.38),
            ),
          ),
          const SizedBox(height: 7),
          Expanded(
            child: Text(
              comment.content,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: Colors.white.withValues(alpha: 0.78),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThumbCard extends StatelessWidget {
  const _ThumbCard({
    required this.thumb,
    required this.onTap,
    this.singleColumn = false,
    this.noImage = false,
  });

  final MangaThumb thumb;
  final VoidCallback onTap;
  final bool singleColumn;
  final bool noImage;

  @override
  Widget build(BuildContext context) {
    final aspect = thumb.aspectRatio > 0 ? thumb.aspectRatio : 0.70;
    final badge = Positioned(
      right: 5,
      bottom: 5,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.66),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          '${thumb.index + 1}',
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
        ),
      ),
    );

    Widget media;
    if (noImage) {
      media = AspectRatio(
        aspectRatio: aspect,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              alignment: Alignment.center,
              child: Text(
                '${thumb.index + 1}',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            badge,
          ],
        ),
      );
    } else if (thumb.isSprite) {
      // E-Hentai 新版雪碧图缩略图：CSS 宽高就是它在网页上的原比例。
      // 外层 AspectRatio 按这个比例决定卡片长宽，内部 contain 不再裁剪。
      media = AspectRatio(
        aspectRatio: aspect,
        child: Stack(
          fit: StackFit.expand,
          children: [
            MangaImage(
              url: thumb.thumbUrl,
              radius: 0,
              fit: BoxFit.contain,
              decodeWidth: singleColumn ? 960 : null,
              backgroundColor: Colors.black.withValues(alpha: 0.28),
              sourceRect: Rect.fromLTWH(
                thumb.offsetX,
                thumb.offsetY,
                thumb.thumbWidth,
                thumb.cropHeight,
              ),
            ),
            badge,
          ],
        ),
      );
    } else {
      // 旧式单图缩略图没有尺寸元数据：关闭撑满，让图片按自身固有宽高比
      // 自适应高度，宽度跟随瀑布流列宽，做到“是什么样就是什么样”。
      media = Stack(
        fit: StackFit.passthrough,
        children: [
          MangaImage(
            url: thumb.thumbUrl,
            radius: 0,
            fit: BoxFit.fitWidth,
            expand: false,
            decodeWidth: singleColumn ? 960 : null,
            backgroundColor: Colors.black.withValues(alpha: 0.28),
          ),
          badge,
        ],
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            color: Colors.white.withValues(alpha: 0.04),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.11),
              width: 0.7,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: media,
        ),
      ),
    );
  }
}

class _FavoriteOption extends StatelessWidget {
  const _FavoriteOption({
    required this.color,
    required this.name,
    required this.count,
    required this.selected,
    required this.onTap,
    this.isDefault = false,
  });

  final Color color;
  final String name;
  final int count;
  final bool selected;
  final bool isDefault;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected
            ? color.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.04),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(
            color: selected
                ? color.withValues(alpha: 0.7)
                : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (isDefault) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: const Text(
                            '默认',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.48),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 7),
                  const Icon(Icons.check_rounded, size: 16),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

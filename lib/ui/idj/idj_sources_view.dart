import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../safe_mode.dart';
import '../jav/jav_detail_screen.dart';
import '../jav/javdb_source.dart';
import '../player/builtin_video_player.dart';
import '../widgets/pull_load_more.dart';
import 'idj_runtime.dart';
import 'idj_source.dart';

const _kIdjBg = Color(0xFF0B0D14);
const _kIdjPanel = Color(0xFF141824);
const _kIdjText = Color(0xFFF2F4FA);
const _kIdjMuted = Color(0xFF8B93A8);
const _kIdjAccent = Color(0xFF7CC4FF);

class IdjSourceSettingsScreen extends ConsumerStatefulWidget {
  const IdjSourceSettingsScreen({super.key, required this.module});

  /// `jav` 或 `western`。
  final String module;

  @override
  ConsumerState<IdjSourceSettingsScreen> createState() =>
      _IdjSourceSettingsScreenState();
}

class _IdjSourceSettingsScreenState
    extends ConsumerState<IdjSourceSettingsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(idjSourcesProvider);
    final notifier = ref.read(idjSourcesProvider.notifier);
    final isWestern = widget.module == 'western';
    final enabled = isWestern ? state.westernEnabled : state.javEnabled;
    final moduleName = isWestern ? '欧美' : '视频片源管理';
    final q = _query.trim().toLowerCase();
    final moduleSources = state.sources
        .where((s) => s.supportsModule(widget.module))
        .toList(growable: false);
    final sources = moduleSources
        .where((s) {
          if (q.isEmpty) return true;
          return s.name.toLowerCase().contains(q) ||
              s.id.toLowerCase().contains(q) ||
              s.description.toLowerCase().contains(q) ||
              s.hostLabel.toLowerCase().contains(q);
        })
        .toList(growable: false);

    return Scaffold(
      backgroundColor: _kIdjBg,
      appBar: AppBar(
        backgroundColor: _kIdjBg,
        foregroundColor: _kIdjText,
        surfaceTintColor: Colors.transparent,
        title: Text(
          isWestern
              ? '欧美订阅源（${moduleSources.length}）'
              : '$moduleName（${moduleSources.length}）',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          TextButton(
            onPressed: () => notifier.setAll(widget.module, true),
            child: const Text('全部开启'),
          ),
          TextButton(
            onPressed: () => notifier.setAll(widget.module, false),
            child: const Text('全部关闭'),
          ),
        ],
      ),
      body: !state.ready
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        style: const TextStyle(color: _kIdjText, fontSize: 13),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixIcon: const Icon(
                            Icons.search,
                            size: 18,
                            color: _kIdjMuted,
                          ),
                          hintText: '筛选片源名称或站点',
                          hintStyle: const TextStyle(
                            color: _kIdjMuted,
                            fontSize: 12.5,
                          ),
                          filled: true,
                          fillColor: _kIdjPanel,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '已从订阅导入全部片源，当前已开启 ${enabled.length} 个。'
                        '${isWestern ? '开启后会作为欧美顶部同级的订阅源标签显示，并出现在「片源」中；' : '开启后会出现在「视频 → 片源 → 订阅片源」里；'}'
                        '详情页的播放识别只使用可播放片源，只读资讯源不参与播放。',
                        style: const TextStyle(
                          color: _kIdjMuted,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: sources.isEmpty
                      ? const Center(
                          child: Text(
                            '没有找到匹配的片源',
                            style: TextStyle(color: _kIdjMuted),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                          itemCount: sources.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final s = sources[index];
                            final on = enabled.contains(s.id);
                            final subtitle = [
                              if (!s.canPlay) '只读资讯源',
                              if (s.hostLabel.isNotEmpty) s.hostLabel,
                              if (s.description.trim().isNotEmpty)
                                s.description.trim(),
                            ].join(' · ');
                            return Container(
                              decoration: BoxDecoration(
                                color: _kIdjPanel,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: SwitchListTile(
                                value: on,
                                onChanged: (_) =>
                                    notifier.toggle(widget.module, s.id),
                                activeThumbColor: _kIdjAccent,
                                title: Text(
                                  s.name,
                                  style: const TextStyle(
                                    color: _kIdjText,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: subtitle.isEmpty
                                    ? null
                                    : Text(
                                        subtitle,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _kIdjMuted,
                                          fontSize: 11.5,
                                        ),
                                      ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

class IdjSourcesView extends ConsumerStatefulWidget {
  const IdjSourcesView({
    super.key,
    required this.module,
    this.manageOnly = false,
    this.initialSourceId,
    this.lockSource = false,
  });

  final String module;
  final bool manageOnly;

  /// 欧美板块顶部「订阅源」标签页使用：固定进入指定订阅站点。
  final String? initialSourceId;

  /// 为 true 时隐藏内部片源切换行，只浏览 [initialSourceId] 对应的站点。
  final bool lockSource;

  @override
  ConsumerState<IdjSourcesView> createState() => _IdjSourcesViewState();
}

class _IdjSourcesViewState extends ConsumerState<IdjSourcesView>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _searchCtrl = TextEditingController();
  IdjSource? _source;
  List<Map<String, dynamic>> _categories = const [];
  String? _categoryId;
  List<Map<String, dynamic>> _items = const [];
  int _page = 1;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _searchMode = false;
  String? _error;
  int _reqSeq = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String get _moduleName => widget.module == 'western' ? '欧美' : '视频';

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IdjSourceSettingsScreen(module: widget.module),
      ),
    );
  }

  void _selectSource(IdjSource source) {
    if (_source?.id == source.id) return;
    _searchCtrl.clear();
    _searchMode = false;
    _categories = const [];
    _categoryId = null;
    _items = const [];
    _page = 1;
    _hasMore = false;
    _error = null;
    setState(() => _source = source);
    _loadHome(source);
  }

  Future<void> _loadHome(IdjSource source, {bool silent = false}) async {
    final seq = ++_reqSeq;
    setState(() {
      if (!silent) {
        _loading = true;
        _error = null;
      }
    });
    try {
      final raw = await IdjRuntime.instance.call(source, 'home');
      if (!mounted || seq != _reqSeq) return;
      final map = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final cats = <Map<String, dynamic>>[];
      final rawCats = map['categories'];
      if (rawCats is List) {
        for (final c in rawCats) {
          if (c is Map) {
            final m = Map<String, dynamic>.from(c);
            if ((m['id'] ?? '').toString().isNotEmpty) cats.add(m);
          }
        }
      }
      final items = _parseItems(map['items']);
      setState(() {
        _categories = cats;
        _categoryId = cats.isNotEmpty ? cats.first['id'].toString() : null;
        _items = items;
        _page = 1;
        _hasMore = map['hasMore'] == true || items.isNotEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _reqSeq) return;
      setState(() {
        _loading = false;
        _error = _friendlyError(e);
      });
    }
  }

  Future<void> _selectCategory(String id) async {
    final source = _source;
    if (source == null) return;
    _searchCtrl.clear();
    _searchMode = false;
    setState(() {
      _categoryId = id;
      _items = const [];
      _page = 1;
      _hasMore = false;
      _loading = true;
      _error = null;
    });
    await _loadCategory(id, 1, replace: true);
  }

  Future<void> _loadCategory(
    String id,
    int page, {
    required bool replace,
  }) async {
    final source = _source;
    if (source == null) return;
    final seq = ++_reqSeq;
    try {
      final raw = await IdjRuntime.instance.call(
        source,
        'category',
        args: {'id': id, 'page': page},
      );
      if (!mounted || seq != _reqSeq) return;
      final map = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final items = _parseItems(map['items']);
      setState(() {
        _items = replace ? items : [..._items, ...items];
        _page = page;
        _hasMore = map['hasMore'] == true;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _reqSeq) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = _friendlyError(e);
      });
    }
  }

  Future<void> _submitSearch() async {
    final source = _source;
    if (source == null) return;
    final keyword = _searchCtrl.text.trim();
    if (keyword.isEmpty) {
      await _exitSearch();
      return;
    }
    final seq = ++_reqSeq;
    setState(() {
      _searchMode = true;
      _items = const [];
      _page = 1;
      _hasMore = false;
      _loading = true;
      _error = null;
    });
    await _doSearch(keyword, 1, replace: true, seq: seq);
  }

  Future<void> _doSearch(
    String keyword,
    int page, {
    required bool replace,
    int? seq,
  }) async {
    final source = _source;
    if (source == null) return;
    final requestSeq = seq ?? ++_reqSeq;
    try {
      final raw = await IdjRuntime.instance.call(
        source,
        'search',
        args: {'keyword': keyword, 'page': page},
      );
      if (!mounted || requestSeq != _reqSeq) return;
      final map = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final items = _parseItems(map['items']);
      setState(() {
        _items = replace ? items : [..._items, ...items];
        _page = page;
        _hasMore = map['hasMore'] == true;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || requestSeq != _reqSeq) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = _friendlyError(e);
      });
    }
  }

  Future<void> _exitSearch() async {
    _searchCtrl.clear();
    final category = _categoryId;
    final source = _source;
    if (source == null) return;
    setState(() {
      _searchMode = false;
      _loading = true;
      _error = null;
      _items = const [];
    });
    if (category != null) {
      await _loadCategory(category, 1, replace: true);
    } else {
      await _loadHome(source);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    final next = _page + 1;
    if (_searchMode) {
      await _doSearch(_searchCtrl.text.trim(), next, replace: false);
    } else if (_categoryId != null) {
      await _loadCategory(_categoryId!, next, replace: false);
    } else {
      setState(() => _loadingMore = false);
    }
  }

  Future<void> _refresh() async {
    final source = _source;
    if (source == null) {
      setState(() {});
      return;
    }
    if (_searchMode) {
      final keyword = _searchCtrl.text.trim();
      if (keyword.isEmpty) {
        if (_categoryId != null) {
          await _loadCategory(_categoryId!, 1, replace: true);
        } else {
          await _loadHome(source, silent: true);
        }
        return;
      }
      await _doSearch(keyword, 1, replace: true);
    } else if (_categoryId != null) {
      await _loadCategory(_categoryId!, 1, replace: true);
    } else {
      await _loadHome(source, silent: true);
    }
  }

  Widget _refreshableMessage(Widget child) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [SizedBox(height: constraints.maxHeight, child: child)],
        ),
      ),
    );
  }

  List<Map<String, dynamic>> _parseItems(dynamic raw) {
    final out = <Map<String, dynamic>>[];
    if (raw is! List) return out;
    for (final e in raw) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        if ((m['id'] ?? '').toString().isNotEmpty) out.add(m);
      }
    }
    return out;
  }

  String _friendlyError(Object e) {
    final msg = e.toString().replaceFirst('IdjPluginException: ', '');
    return msg.isEmpty ? '片源加载失败，请稍后重试' : msg;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(idjSourcesProvider);
    // 「订阅片源」只展示可播放源；JavDB 这类只读资讯源由 JAVDB 子板块承担。
    final enabled = state
        .enabledFor(widget.module)
        .where((s) => s.canPlay)
        .toList(growable: false);
    if (!state.ready) {
      return const Center(child: CircularProgressIndicator());
    }
    IdjSource? preferred;
    final wantedId = widget.initialSourceId;
    if (wantedId != null && wantedId.isNotEmpty) {
      for (final s in enabled) {
        if (s.id == wantedId) {
          preferred = s;
          break;
        }
      }
    }
    if (widget.lockSource) {
      if (preferred == null) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              '该订阅源已关闭或不存在\n可在右上角「订阅源」中重新开启',
              textAlign: TextAlign.center,
              style: TextStyle(color: _kIdjMuted, fontSize: 13, height: 1.6),
            ),
          ),
        );
      }
      if (_source?.id != preferred.id) {
        final target = preferred;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _source?.id != target.id) _selectSource(target);
        });
        return const Center(child: CircularProgressIndicator());
      }
    } else if (_source == null || !enabled.any((e) => e.id == _source!.id)) {
      final first = enabled.isEmpty ? null : enabled.first;
      if (first != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _source == null) _selectSource(first);
        });
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.lockSource)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final s in enabled) ...[
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _SourceChip(
                              label: s.name,
                              active: _source?.id == s.id,
                              onTap: () => _selectSource(s),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '片源管理',
                  onPressed: _openSettings,
                  icon: const Icon(
                    Icons.tune_rounded,
                    size: 19,
                    color: _kIdjText,
                  ),
                ),
              ],
            ),
          ),
        if (enabled.isEmpty)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.video_library_outlined,
                      size: 42,
                      color: _kIdjMuted,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '还没有开启$_moduleName片源\n已导入 ${state.sources.where((s) => s.supportsModule(widget.module)).length} 个订阅片源，可自由打开或关闭',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: _kIdjMuted,
                        fontSize: 13,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _openSettings,
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: const Text('管理片源'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              style: const TextStyle(color: _kIdjText, fontSize: 13),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submitSearch(),
              decoration: InputDecoration(
                isDense: true,
                hintText: _source == null ? '先选择片源' : '只在「${_source!.name}」内搜索',
                hintStyle: const TextStyle(color: _kIdjMuted, fontSize: 12.5),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 18,
                  color: _kIdjMuted,
                ),
                suffixIcon: _searchMode
                    ? IconButton(
                        tooltip: '退出搜索',
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: _kIdjMuted,
                        ),
                        onPressed: _exitSearch,
                      )
                    : IconButton(
                        tooltip: '搜索当前片源',
                        icon: const Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: _kIdjAccent,
                        ),
                        onPressed: _submitSearch,
                      ),
                filled: true,
                fillColor: _kIdjPanel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          if (!_searchMode && _categories.isNotEmpty)
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final c in _categories)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _CategoryChip(
                        label: (c['name'] ?? c['id'] ?? '').toString(),
                        active: _categoryId == c['id'].toString(),
                        onTap: () => _selectCategory(c['id'].toString()),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(child: _buildBody()),
        ],
      ],
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.4),
            SizedBox(height: 12),
            Text(
              '正在通过片源直连加载…',
              style: TextStyle(color: _kIdjMuted, fontSize: 12),
            ),
          ],
        ),
      );
    }
    if (_error != null && _items.isEmpty) {
      return _refreshableMessage(
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 38,
                  color: Color(0xFFFF7A8A),
                ),
                const SizedBox(height: 10),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _kIdjMuted, fontSize: 12.5),
                ),
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: _searchMode
                      ? _submitSearch
                      : () {
                          final s = _source;
                          final c = _categoryId;
                          if (s == null) return;
                          if (c != null) {
                            setState(() {
                              _loading = true;
                              _error = null;
                            });
                            _loadCategory(c, 1, replace: true);
                          } else {
                            _loadHome(s);
                          }
                        },
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return _refreshableMessage(
        Center(
          child: Text(
            _searchMode ? '当前片源没有搜索到结果' : '当前片源暂无内容',
            style: const TextStyle(color: _kIdjMuted, fontSize: 13),
          ),
        ),
      );
    }
    return PullLoadMore(
      hasMore: _hasMore,
      loading: _loadingMore,
      onLoadMore: _loadMore,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final source = _source;
            final isJavDb = source?.adapter == 'javdb';
            const horizontalPadding = 24.0;
            const crossAxisSpacing = 10.0;
            const crossAxisCount = 3;
            final itemWidth =
                (constraints.maxWidth -
                    horizontalPadding -
                    crossAxisSpacing * (crossAxisCount - 1)) /
                crossAxisCount;
            // 竖版海报按 2:3 展示，再为两行标题与备注留出高度。
            final posterRatio = itemWidth / (itemWidth * 1.5 + 56);
            return GridView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                mainAxisSpacing: 12,
                crossAxisSpacing: crossAxisSpacing,
                childAspectRatio: isJavDb ? posterRatio : 0.84,
              ),
              itemCount: _items.length,
              itemBuilder: (context, index) {
                final item = _items[index];
                if (source == null) return const SizedBox.shrink();
                return _IdjItemCard(
                  item: item,
                  poster: isJavDb,
                  onTap: () {
                    if (isJavDb) {
                      final work = JavDbReadOnlySource.workFromItem(item);
                      if (work != null) {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => JavDetailScreen(work: work),
                          ),
                        );
                        return;
                      }
                    }
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => IdjDetailScreen(
                          source: source,
                          itemId: (item['id'] ?? '').toString(),
                          initialTitle: (item['title'] ?? '').toString(),
                          initialCover: (item['cover'] ?? '').toString(),
                        ),
                      ),
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? _kIdjAccent.withValues(alpha: 0.22) : _kIdjPanel,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: active ? _kIdjAccent : _kIdjText,
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? const Color(0xFF2A3550) : _kIdjPanel,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: active ? _kIdjAccent : _kIdjMuted,
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _IdjItemCard extends StatelessWidget {
  const _IdjItemCard({
    required this.item,
    required this.onTap,
    this.poster = false,
  });

  final Map<String, dynamic> item;
  final VoidCallback onTap;
  final bool poster;

  @override
  Widget build(BuildContext context) {
    final title = (item['title'] ?? '').toString().trim();
    final code = (item['code'] ?? '').toString().trim();
    final cover = (item['cover'] ?? '').toString().trim();
    final remarks =
        (item['remarks'] ?? item['remark'] ?? item['duration'] ?? '')
            .toString()
            .trim();
    final displayTitle =
        poster &&
            code.isNotEmpty &&
            !title.toUpperCase().startsWith(code.toUpperCase())
        ? '$code  $title'
        : title;
    final safe = SafeModeScope.enabledOf(context);
    Widget img = cover.isEmpty
        ? Container(
            color: _kIdjPanel,
            alignment: Alignment.center,
            child: const Icon(
              Icons.movie_creation_outlined,
              color: _kIdjMuted,
              size: 30,
            ),
          )
        : Image.network(
            cover,
            fit: poster ? BoxFit.contain : BoxFit.cover,
            headers: poster ? const {'Referer': 'https://javdb.com/'} : null,
            errorBuilder: (_, __, ___) => Container(
              color: _kIdjPanel,
              alignment: Alignment.center,
              child: const Icon(
                Icons.broken_image_outlined,
                color: _kIdjMuted,
                size: 28,
              ),
            ),
          );
    if (safe) {
      img = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
        child: img,
      );
    }
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: poster ? 2 / 3 : 16 / 9,
              child: ColoredBox(color: _kIdjPanel, child: img),
            ),
          ),
          const SizedBox(height: 5),
          Expanded(
            child: Text(
              displayTitle.isEmpty ? '未命名视频' : displayTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _kIdjText,
                fontSize: 11.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (remarks.isNotEmpty)
            Text(
              remarks,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _kIdjMuted, fontSize: 10.5),
            ),
        ],
      ),
    );
  }
}

class IdjDetailScreen extends StatefulWidget {
  const IdjDetailScreen({
    super.key,
    required this.source,
    required this.itemId,
    this.initialTitle = '',
    this.initialCover = '',
  });

  final IdjSource source;
  final String itemId;
  final String initialTitle;
  final String initialCover;

  @override
  State<IdjDetailScreen> createState() => _IdjDetailScreenState();
}

class _IdjDetailScreenState extends State<IdjDetailScreen> {
  Map<String, dynamic>? _detail;
  bool _loading = true;
  String? _error;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await IdjRuntime.instance.call(
        widget.source,
        'detail',
        args: {'id': widget.itemId},
      );
      if (!mounted) return;
      setState(() {
        _detail = raw is Map
            ? Map<String, dynamic>.from(raw)
            : <String, dynamic>{};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('IdjPluginException: ', '');
      });
    }
  }

  String get _title {
    final t = (_detail?['title'] ?? '').toString().trim();
    return t.isNotEmpty ? t : widget.initialTitle;
  }

  String get _cover {
    final c = (_detail?['cover'] ?? '').toString().trim();
    return c.isNotEmpty ? c : widget.initialCover;
  }

  List<String> get _tags {
    final raw = _detail?['tags'];
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  String get _desc {
    final raw = _detail?['desc'] ?? _detail?['description'] ?? '';
    return raw.toString().trim();
  }

  List<({String line, String id, String name})> get _episodes {
    final out = <({String line, String id, String name})>[];
    final lines = _detail?['lines'];
    if (lines is List) {
      for (final line in lines) {
        if (line is! Map) continue;
        final lineName = (line['name'] ?? '').toString();
        final eps = line['episodes'];
        if (eps is List) {
          for (final ep in eps) {
            if (ep is! Map) continue;
            final id = (ep['id'] ?? '').toString();
            if (id.isEmpty) continue;
            out.add((
              line: lineName,
              id: id,
              name: (ep['name'] ?? id).toString(),
            ));
          }
        }
      }
    }
    if (out.isEmpty && widget.source.canPlay) {
      out.add((line: '', id: widget.itemId, name: '播放'));
    }
    return out;
  }

  Future<void> _play(String episodeId, String episodeName) async {
    if (_playing) return;
    setState(() => _playing = true);
    BuildContext? loadingContext;
    if (mounted) {
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) {
            loadingContext = ctx;
            return const PopScope(
              canPop: false,
              child: AlertDialog(
                content: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                    SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        '正在从当前片源解析播放地址…',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }
    try {
      final raw = await IdjRuntime.instance.call(
        widget.source,
        'play',
        args: {'id': widget.itemId, 'episodeId': episodeId},
      );
      final map = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final streams = <Map<String, dynamic>>[];
      final rawStreams = map['streams'];
      if (rawStreams is List) {
        for (final s in rawStreams) {
          if (s is Map) {
            final m = Map<String, dynamic>.from(s);
            if ((m['url'] ?? '').toString().trim().isNotEmpty) streams.add(m);
          }
        }
      }
      if (streams.isEmpty) {
        throw const IdjPluginException('当前片源没有返回可播放地址');
      }
      Map<String, dynamic> picked = streams.first;
      final lc = loadingContext;
      if (lc != null && lc.mounted) Navigator.of(lc, rootNavigator: true).pop();
      if (streams.length > 1 && mounted) {
        final chosenIndex = await showModalBottomSheet<int>(
          context: context,
          backgroundColor: _kIdjPanel,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    '选择播放线路',
                    style: TextStyle(
                      color: _kIdjText,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                for (var i = 0; i < streams.length; i++)
                  ListTile(
                    dense: true,
                    title: Text(
                      (streams[i]['name'] ?? '线路 ${i + 1}').toString(),
                      style: const TextStyle(color: _kIdjText, fontSize: 13),
                    ),
                    subtitle: Text(
                      (streams[i]['format'] ?? 'mp4').toString().toUpperCase(),
                      style: const TextStyle(color: _kIdjMuted, fontSize: 11),
                    ),
                    onTap: () => Navigator.of(ctx).pop(i),
                  ),
              ],
            ),
          ),
        );
        if (chosenIndex == null) {
          if (mounted) setState(() => _playing = false);
          return;
        }
        picked = streams[chosenIndex];
      }
      final url = (picked['url'] ?? '').toString();
      final headers = <String, String>{};
      final rawHeaders = picked['headers'];
      if (rawHeaders is Map) {
        rawHeaders.forEach((k, v) {
          if (v != null && v.toString().isNotEmpty) {
            headers[k.toString()] = v.toString();
          }
        });
      }
      if (!mounted) return;
      await BuiltinVideoPlayer.open(
        context,
        BuiltinVideoRequest(
          title: _title,
          source: url,
          episodeTitle: episodeName,
          description: _desc,
          cover: _cover,
          headers: headers,
        ),
      );
    } catch (e) {
      final lc = loadingContext;
      if (lc != null && lc.mounted) Navigator.of(lc, rootNavigator: true).pop();
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '播放失败：${e.toString().replaceFirst('IdjPluginException: ', '')}',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final safe = SafeModeScope.enabledOf(context);
    final episodes = _episodes;
    return Scaffold(
      backgroundColor: _kIdjBg,
      appBar: AppBar(
        backgroundColor: _kIdjBg,
        foregroundColor: _kIdjText,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.source.name,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: Color(0xFFFF7A8A),
                      size: 40,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: _kIdjMuted, fontSize: 13),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: SizedBox(
                                width: widget.source.adapter == 'javdb'
                                    ? 118
                                    : 150,
                                child: AspectRatio(
                                  aspectRatio: widget.source.adapter == 'javdb'
                                      ? 2 / 3
                                      : 16 / 9,
                                  child: _buildCover(safe),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _title.isEmpty ? '未命名视频' : _title,
                                    style: const TextStyle(
                                      color: _kIdjText,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      height: 1.32,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      _pill(
                                        '片源：${widget.source.name}',
                                        _kIdjAccent,
                                      ),
                                      if (!widget.source.canPlay)
                                        _pill('只读资讯源 · 不含播放', _kIdjMuted),
                                      if (widget.source.hostLabel.isNotEmpty)
                                        _pill(
                                          widget.source.hostLabel,
                                          _kIdjMuted,
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (_tags.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final t in _tags) _pill(t, _kIdjMuted),
                            ],
                          ),
                        ],
                        if (_desc.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          const Text(
                            '简介',
                            style: TextStyle(
                              color: _kIdjText,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            _desc,
                            style: const TextStyle(
                              color: _kIdjMuted,
                              fontSize: 12.5,
                              height: 1.55,
                            ),
                          ),
                        ],
                        if (episodes.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          const Text(
                            '选集 / 播放',
                            style: TextStyle(
                              color: _kIdjText,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final ep in episodes)
                                FilledButton.icon(
                                  onPressed: _playing
                                      ? null
                                      : () => _play(ep.id, ep.name),
                                  icon: const Icon(
                                    Icons.play_arrow_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    ep.name.length > 28
                                        ? '${ep.name.substring(0, 28)}…'
                                        : ep.name,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildCover(bool safe) {
    Widget child = _cover.isEmpty
        ? Container(
            color: _kIdjPanel,
            alignment: Alignment.center,
            child: const Icon(
              Icons.movie_creation_outlined,
              color: _kIdjMuted,
              size: 34,
            ),
          )
        : Image.network(
            _cover,
            fit: widget.source.adapter == 'javdb'
                ? BoxFit.contain
                : BoxFit.cover,
            headers: widget.source.adapter == 'javdb'
                ? const {'Referer': 'https://javdb.com/'}
                : null,
            errorBuilder: (_, __, ___) => Container(
              color: _kIdjPanel,
              alignment: Alignment.center,
              child: const Icon(
                Icons.broken_image_outlined,
                color: _kIdjMuted,
                size: 30,
              ),
            ),
          );
    if (safe) {
      child = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
        child: child,
      );
    }
    return ColoredBox(color: _kIdjPanel, child: child);
  }

  Widget _pill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

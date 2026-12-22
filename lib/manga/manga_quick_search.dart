import 'package:flutter/material.dart';

import '../kiko/src/widgets/liquid_glass.dart';
import 'manga_highlight.dart';
import 'manga_store.dart';
import 'manga_widgets.dart';

String quickSearchConfigText(dynamic config) {
  if (config is! Map) return '';
  final parts = <String>[
    (config['keyword'] ?? '').toString(),
    ...((config['tags'] is List)
        ? (config['tags'] as List).map((e) => e is Map ? (e['_key'] ?? e['key'] ?? '').toString() : e.toString())
        : const <String>[]),
    (config['language'] ?? '').toString(),
  ];
  return parts.where((e) => e.trim().isNotEmpty).join(' ').toLowerCase();
}

/// 把详情页选中的文本（名称及其关键词）直接新增为一条快速搜索。
/// 返回 false 表示这条快速搜索已经存在，没有重复添加。
Future<bool> addTextToMangaQuickSearch(String rawText) async {
  final text = rawText.trim();
  if (text.isEmpty) return false;
  final map = await JhentaiStore.instance.loadQuickSearchMap();
  final existing = map[text];
  if (existing is Map && (existing['keyword'] ?? '').toString().trim() == text) {
    return false;
  }
  final next = Map<String, dynamic>.from(map);
  next[text] = <String, dynamic>{
    'keyword': text,
    'tags': <String>[],
    'searchType': 0,
  };
  await JhentaiStore.instance.saveQuickSearchMap(next);
  updateMangaQuickSearchKeywords(next);
  return true;
}

class MangaQuickSearchPanel extends StatefulWidget {
  const MangaQuickSearchPanel({
    super.key,
    required this.onRun,
    this.onClose,
  });

  final void Function(String name, String query) onRun;
  final VoidCallback? onClose;

  @override
  State<MangaQuickSearchPanel> createState() => _MangaQuickSearchPanelState();
}

class _MangaQuickSearchPanelState extends State<MangaQuickSearchPanel> {
  final TextEditingController _filterController = TextEditingController();
  Map<String, dynamic> _entries = <String, dynamic>{};
  bool _loading = true;
  bool _showFilter = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final map = await JhentaiStore.instance.loadQuickSearchMap();
    if (!mounted) return;
    setState(() {
      _entries = map;
      _loading = false;
    });
    updateMangaQuickSearchKeywords(map);
  }

  Future<void> _save(Map<String, dynamic> next) async {
    await JhentaiStore.instance.saveQuickSearchMap(next);
    if (!mounted) return;
    setState(() => _entries = next);
    updateMangaQuickSearchKeywords(next);
  }

  Future<void> _addOrEdit({String? oldName}) async {
    final oldConfig = oldName == null ? null : _entries[oldName];
    final nameCtrl = TextEditingController(text: oldName ?? '');
    final queryCtrl = TextEditingController(
      text: oldConfig == null ? '' : quickSearchQueryFromConfig(oldConfig),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: Text(oldName == null ? '新增快速搜索' : '修改快速搜索'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '名称（如 [Hisato]）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: queryCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: '搜索关键词（EH 语法）',
                  hintText: r'''例如：artist:"name$" language:chinese''',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameCtrl.text.trim();
    final query = queryCtrl.text.trim();
    nameCtrl.dispose();
    queryCtrl.dispose();
    if (name.isEmpty || query.isEmpty) return;

    final next = <String, dynamic>{};
    if (oldName == null) {
      next.addAll(_entries);
      next[name] = {'keyword': query, 'tags': <String>[], 'searchType': 0};
    } else {
      for (final e in _entries.entries) {
        if (e.key == oldName) {
          final base = e.value is Map
              ? Map<String, dynamic>.from(e.value as Map)
              : <String, dynamic>{};
          base['keyword'] = query;
          if (base['tags'] is! List) base['tags'] = <String>[];
          next[name] = base;
        } else {
          next[e.key] = e.value;
        }
      }
      if (!next.containsKey(name)) {
        next[name] = {'keyword': query, 'tags': <String>[], 'searchType': 0};
      }
    }
    await _save(next);
  }

  Future<void> _delete(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: const Text('删除快速搜索？'),
        content: Text('将删除「$name」，不会影响其他配置。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    final next = Map<String, dynamic>.from(_entries)..remove(name);
    await _save(next);
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final list = _entries.entries.toList();
    if (newIndex > oldIndex) newIndex -= 1;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    final next = <String, dynamic>{for (final e in list) e.key: e.value};
    await _save(next);
  }

  @override
  Widget build(BuildContext context) {
    final q = _filterController.text.trim().toLowerCase();
    final all = _entries.entries.toList();
    final filtered = q.isEmpty
        ? all
        : all.where((e) {
            return e.key.toLowerCase().contains(q) ||
                quickSearchConfigText(e.value).contains(q);
          }).toList();

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xF2191E2E), Color(0xF2101320)],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
              child: Row(
                children: [
                  const Icon(Icons.travel_explore_rounded, color: mangaAccent),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '快速搜索',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    tooltip: '按名称 / 关键词 / 标签筛选',
                    onPressed: () {
                      setState(() => _showFilter = !_showFilter);
                      if (!_showFilter) {
                        _filterController.clear();
                        setState(() {});
                      }
                    },
                    icon: Icon(
                      _showFilter ? Icons.search_off_rounded : Icons.search_rounded,
                      color: _showFilter ? mangaAccent : Colors.white70,
                    ),
                  ),
                  IconButton(
                    tooltip: '添加快速搜索',
                    onPressed: () => _addOrEdit(),
                    icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      tooltip: '关闭',
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded, color: Colors.white60),
                    ),
                ],
              ),
            ),
            if (_showFilter)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: TextField(
                  controller: _filterController,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: '筛选名称、关键词、标签名…',
                    prefixIcon: const Icon(Icons.filter_alt_outlined, size: 18),
                    suffixIcon: _filterController.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 17),
                            onPressed: () {
                              _filterController.clear();
                              setState(() {});
                            },
                          ),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.06),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : all.isEmpty
                      ? const MangaEmptyView(
                          title: '还没有快速搜索',
                          message: '点右上角「+」添加一个常用搜索，之后点一下即可搜索。',
                          icon: Icons.travel_explore_rounded,
                        )
                      : filtered.isEmpty
                          ? const MangaEmptyView(
                              title: '没有匹配的快速搜索',
                              message: '清空筛选关键词再试一次。',
                              icon: Icons.search_off_rounded,
                            )
                          : q.isEmpty
                              ? ReorderableListView.builder(
                                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 30),
                                  itemCount: filtered.length,
                                  onReorder: _reorder,
                                  proxyDecorator: (child, _, __) => Material(
                                    color: Colors.transparent,
                                    child: child,
                                  ),
                                  itemBuilder: (context, i) {
                                    final e = filtered[i];
                                    return _QuickTile(
                                      key: ValueKey('qs_${e.key}'),
                                      name: e.key,
                                      query: quickSearchQueryFromConfig(e.value),
                                      onTap: () {
                                        final query = quickSearchQueryFromConfig(e.value);
                                        if (query.isNotEmpty) widget.onRun(e.key, query);
                                      },
                                      onEdit: () => _addOrEdit(oldName: e.key),
                                      onDelete: () => _delete(e.key),
                                      trailing: ReorderableDragStartListener(
                                        index: i,
                                        child: const Padding(
                                          padding: EdgeInsets.all(10),
                                          child: Icon(Icons.drag_indicator_rounded, size: 19, color: Colors.white38),
                                        ),
                                      ),
                                    );
                                  },
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 30),
                                  itemCount: filtered.length,
                                  itemBuilder: (context, i) {
                                    final e = filtered[i];
                                    return _QuickTile(
                                      key: ValueKey('qsf_${e.key}'),
                                      name: e.key,
                                      query: quickSearchQueryFromConfig(e.value),
                                      onTap: () {
                                        final query = quickSearchQueryFromConfig(e.value);
                                        if (query.isNotEmpty) widget.onRun(e.key, query);
                                      },
                                      onEdit: () => _addOrEdit(oldName: e.key),
                                      onDelete: () => _delete(e.key),
                                    );
                                  },
                                ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Text(
                q.isEmpty
                    ? '共 ${all.length} 项 · 按住右侧手柄可拖动排序'
                    : '筛选结果 ${filtered.length} / ${all.length} · 筛选时已禁用拖拽排序',
                style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.42)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({
    super.key,
    required this.name,
    required this.query,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    this.trailing,
  });

  final String name;
  final String query;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: KikoGlassSurface(
        borderRadius: BorderRadius.circular(16),
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        tintAlpha: 0.06,
        borderAlpha: 0.14,
        blur: 10,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                      if (query.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          query,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            color: Colors.white.withValues(alpha: 0.48),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '操作',
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.more_vert_rounded, size: 18, color: Colors.white54),
              onSelected: (v) {
                if (v == 'edit') onEdit();
                if (v == 'delete') onDelete();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('修改')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
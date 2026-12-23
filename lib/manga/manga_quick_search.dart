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
        ? (config['tags'] as List).map(
            (e) => e is Map
                ? (e['_key'] ?? e['key'] ?? '').toString()
                : e.toString(),
          )
        : const <String>[]),
    (config['language'] ?? '').toString(),
  ];
  return parts.where((e) => e.trim().isNotEmpty).join(' ').toLowerCase();
}

String quickSearchCategoryForConfig(dynamic config, List<String> categories) {
  if (config is Map) {
    final raw = (config['category'] ?? config['categoryName'] ?? '')
        .toString()
        .trim();
    if (raw.isNotEmpty) return raw;
  }
  if (categories.isNotEmpty) return categories.first;
  return kDefaultMangaQuickSearchCategory;
}

class QuickSearchAddResult {
  const QuickSearchAddResult({
    required this.added,
    required this.alreadyExists,
    required this.category,
    this.movedCategory = false,
  });

  final bool added;
  final bool alreadyExists;
  final String category;
  final bool movedCategory;
}

class QuickSearchDraft {
  const QuickSearchDraft({
    required this.name,
    required this.query,
    required this.category,
  });

  final String name;
  final String query;
  final String category;
}

/// 把详情页选中的文本（名称及其关键词）新增为一条带分类的快速搜索。
/// 返回 null 表示用户取消了分类选择。
Future<QuickSearchAddResult?> addTextToMangaQuickSearch(
  BuildContext context,
  String rawText,
) async {
  final text = rawText.trim();
  if (text.isEmpty) return null;
  final store = JhentaiStore.instance;
  final map = await store.loadQuickSearchMap();
  final categories = await store.loadQuickSearchCategories();
  final existing = map[text];
  final existingSame =
      existing is Map && (existing['keyword'] ?? '').toString().trim() == text;
  final previousCategory = existingSame
      ? quickSearchCategoryForConfig(existing, categories)
      : null;

  if (!context.mounted) return null;
  final category = await pickQuickSearchCategory(
    context,
    categories: categories,
    title: existingSame ? '修改快速搜索分类' : '添加到快速搜索',
    message: existingSame
        ? '「$text」已经在快速搜索中，请选择要保存到的分类：'
        : '「$text」需要加入一个分类，请选择要添加到的分类：',
    confirmLabel: existingSame ? '保存分类' : '添加',
    initialCategory: existingSame ? previousCategory : null,
  );
  if (category == null) return null;

  final latestMap = await store.loadQuickSearchMap();
  final latestExisting = latestMap[text];
  final latestExistingSame =
      latestExisting is Map &&
      (latestExisting['keyword'] ?? '').toString().trim() == text;
  final next = Map<String, dynamic>.from(latestMap);
  if (latestExistingSame) {
    final base = Map<String, dynamic>.from(latestExisting);
    if (base['tags'] is! List) base['tags'] = <String>[];
    base['category'] = category;
    next[text] = base;
    await store.saveQuickSearchMap(next);
    updateMangaQuickSearchKeywords(next);
    return QuickSearchAddResult(
      added: false,
      alreadyExists: true,
      category: category,
      movedCategory: previousCategory != category,
    );
  }

  next[text] = <String, dynamic>{
    'keyword': text,
    'tags': <String>[],
    'searchType': 0,
    'category': category,
  };
  await store.saveQuickSearchMap(next);
  updateMangaQuickSearchKeywords(next);
  return QuickSearchAddResult(
    added: true,
    alreadyExists: false,
    category: category,
  );
}

/// 把分类选择、条目编辑等修改统一落盘，并立即刷新卡片高亮关键词。
Future<void> upsertQuickSearchEntry({
  String? oldName,
  required QuickSearchDraft draft,
}) async {
  final store = JhentaiStore.instance;
  final current = await store.loadQuickSearchMap();
  final next = <String, dynamic>{};

  Map<String, dynamic> buildConfig(dynamic existing) {
    final base = existing is Map
        ? Map<String, dynamic>.from(existing)
        : <String, dynamic>{};
    // 编辑框内展示的是合并后的完整查询串，保存时直接写入 keyword，
    // 避免旧 tags / language 字段再次拼接造成重复。
    base['keyword'] = draft.query;
    base['tags'] = <String>[];
    base.remove('language');
    base['category'] = draft.category;
    return base;
  }

  if (oldName == null) {
    next.addAll(current);
    next[draft.name] = buildConfig(current[draft.name]);
  } else {
    var replaced = false;
    for (final entry in current.entries) {
      if (entry.key == oldName) {
        next[draft.name] = buildConfig(entry.value);
        replaced = true;
      } else if (entry.key != draft.name) {
        next[entry.key] = entry.value;
      }
    }
    if (!replaced) {
      next[draft.name] = buildConfig(current[draft.name]);
    }
  }
  await store.saveQuickSearchMap(next);
  updateMangaQuickSearchKeywords(next);
}

Future<void> deleteQuickSearchEntry(String name) async {
  final store = JhentaiStore.instance;
  final current = await store.loadQuickSearchMap();
  final next = Map<String, dynamic>.from(current)..remove(name);
  await store.saveQuickSearchMap(next);
  updateMangaQuickSearchKeywords(next);
}

class QuickSearchBatchMoveResult {
  const QuickSearchBatchMoveResult({
    required this.entries,
    required this.categories,
    required this.matchedCount,
    required this.movedCount,
  });

  final Map<String, dynamic> entries;
  final List<String> categories;
  final int matchedCount;
  final int movedCount;
}

/// 批量把选中的快速搜索条目移动到目标分类。
///
/// 保持原有条目顺序和条目内其他配置不变，只更新 `category` 字段；目标分类
/// 不存在时会自动补进分类列表。抽离成纯函数便于对批量移动行为做回归测试。
QuickSearchBatchMoveResult buildQuickSearchBatchMove({
  required Map<String, dynamic> current,
  required Iterable<String> names,
  required List<String> categories,
  required String targetCategory,
}) {
  final target = targetCategory.trim();
  final selected = names
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toSet();
  final nextCategories = List<String>.from(categories);
  if (selected.isEmpty || target.isEmpty) {
    return QuickSearchBatchMoveResult(
      entries: Map<String, dynamic>.from(current),
      categories: nextCategories,
      matchedCount: 0,
      movedCount: 0,
    );
  }
  if (!nextCategories.contains(target)) {
    nextCategories.add(target);
  }
  final next = <String, dynamic>{};
  var matchedCount = 0;
  var movedCount = 0;
  for (final entry in current.entries) {
    if (!selected.contains(entry.key)) {
      next[entry.key] = entry.value;
      continue;
    }
    matchedCount++;
    final previousCategory = quickSearchCategoryForConfig(
      entry.value,
      categories,
    );
    final base = entry.value is Map
        ? Map<String, dynamic>.from(entry.value as Map)
        : <String, dynamic>{};
    base['category'] = target;
    if (previousCategory != target) movedCount++;
    next[entry.key] = base;
  }
  return QuickSearchBatchMoveResult(
    entries: next,
    categories: nextCategories,
    matchedCount: matchedCount,
    movedCount: movedCount,
  );
}

/// 批量把选中的快速搜索条目移动到指定分类并落盘，随后刷新高亮关键词。
Future<QuickSearchBatchMoveResult> moveQuickSearchEntries(
  Iterable<String> names,
  String targetCategory,
) async {
  final target = targetCategory.trim();
  if (target.isEmpty) {
    return const QuickSearchBatchMoveResult(
      entries: <String, dynamic>{},
      categories: <String>[],
      matchedCount: 0,
      movedCount: 0,
    );
  }
  final store = JhentaiStore.instance;
  final categories = await store.loadQuickSearchCategories();
  final current = await store.loadQuickSearchMap();
  final result = buildQuickSearchBatchMove(
    current: current,
    names: names,
    categories: categories,
    targetCategory: target,
  );
  if (result.categories.length != categories.length) {
    await store.saveQuickSearchCategories(result.categories);
  }
  if (result.matchedCount > 0) {
    await store.saveQuickSearchMap(result.entries);
    updateMangaQuickSearchKeywords(result.entries);
  }
  return result;
}

Future<bool> renameQuickSearchCategory(String oldName, String newName) async {
  final oldTrim = oldName.trim();
  final newTrim = newName.trim();
  if (oldTrim.isEmpty || newTrim.isEmpty || oldTrim == newTrim) return false;
  final store = JhentaiStore.instance;
  final categories = await store.loadQuickSearchCategories();
  if (!categories.contains(oldTrim) || categories.contains(newTrim)) {
    return false;
  }
  final nextCategories = categories
      .map((c) => c == oldTrim ? newTrim : c)
      .toList();
  final map = await store.loadQuickSearchMap();
  final nextMap = <String, dynamic>{};
  for (final entry in map.entries) {
    if (entry.value is Map) {
      final config = Map<String, dynamic>.from(entry.value as Map);
      if (quickSearchCategoryForConfig(entry.value, categories) == oldTrim) {
        config['category'] = newTrim;
      }
      nextMap[entry.key] = config;
    } else {
      nextMap[entry.key] = entry.value;
    }
  }
  await store.saveQuickSearchCategories(nextCategories);
  await store.saveQuickSearchMap(nextMap);
  updateMangaQuickSearchKeywords(nextMap);
  return true;
}

Future<bool> deleteQuickSearchCategory(String name, {String? moveTo}) async {
  final targetName = name.trim();
  final store = JhentaiStore.instance;
  final categories = await store.loadQuickSearchCategories();
  if (!categories.contains(targetName) || categories.length <= 1) {
    return false;
  }
  final map = await store.loadQuickSearchMap();
  final affected = <String>[];
  for (final entry in map.entries) {
    if (quickSearchCategoryForConfig(entry.value, categories) == targetName) {
      affected.add(entry.key);
    }
  }
  final moveToTrim = (moveTo ?? '').trim();
  if (affected.isNotEmpty) {
    if (moveToTrim.isEmpty ||
        moveToTrim == targetName ||
        !categories.contains(moveToTrim)) {
      return false;
    }
  }
  final nextCategories = categories.where((c) => c != targetName).toList();
  final nextMap = <String, dynamic>{};
  for (final entry in map.entries) {
    if (affected.contains(entry.key) && entry.value is Map) {
      final config = Map<String, dynamic>.from(entry.value as Map);
      config['category'] = moveToTrim;
      nextMap[entry.key] = config;
    } else {
      nextMap[entry.key] = entry.value;
    }
  }
  await store.saveQuickSearchCategories(nextCategories);
  await store.saveQuickSearchMap(nextMap);
  updateMangaQuickSearchKeywords(nextMap);
  return true;
}

Future<String?> promptQuickSearchCategoryName(
  BuildContext context, {
  String title = '新建分类',
  String initial = '',
  List<String> existing = const [],
}) async {
  final controller = TextEditingController(text: initial);
  String? error;
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        void submit() {
          final name = controller.text.trim();
          if (name.isEmpty) {
            setLocal(() => error = '分类名称不能为空');
            return;
          }
          if (name != initial.trim() && existing.contains(name)) {
            setLocal(() => error = '已存在同名分类');
            return;
          }
          Navigator.pop(ctx, name);
        }

        return AlertDialog(
          backgroundColor: const Color(0xFF1B2030),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Text(title),
          content: SizedBox(
            width: 360,
            child: TextField(
              controller: controller,
              autofocus: true,
              maxLength: 24,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: '分类名称',
                hintText: '例如：画师 / 社团 / 题材',
                errorText: error,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: submit, child: const Text('保存')),
          ],
        );
      },
    ),
  );
  controller.dispose();
  return result;
}

Future<String?> pickQuickSearchCategory(
  BuildContext context, {
  List<String>? categories,
  String title = '选择分类',
  String? message,
  String confirmLabel = '确定',
  String? initialCategory,
  bool allowCreate = true,
}) async {
  final current =
      categories ?? await JhentaiStore.instance.loadQuickSearchCategories();
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (_) => _QuickSearchCategoryPickerDialog(
      categories: current,
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      initialCategory: initialCategory,
      allowCreate: allowCreate,
    ),
  );
}

class _QuickSearchCategoryPickerDialog extends StatefulWidget {
  const _QuickSearchCategoryPickerDialog({
    required this.categories,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.initialCategory,
    required this.allowCreate,
  });

  final List<String> categories;
  final String title;
  final String? message;
  final String confirmLabel;
  final String? initialCategory;
  final bool allowCreate;

  @override
  State<_QuickSearchCategoryPickerDialog> createState() =>
      _QuickSearchCategoryPickerDialogState();
}

class _QuickSearchCategoryPickerDialogState
    extends State<_QuickSearchCategoryPickerDialog> {
  late List<String> _categories;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _categories = List<String>.from(widget.categories);
    if (_categories.isEmpty) {
      _categories = [kDefaultMangaQuickSearchCategory];
    }
    final initial = (widget.initialCategory ?? '').trim();
    _selected = initial.isNotEmpty && _categories.contains(initial)
        ? initial
        : null;
  }

  Future<void> _createCategory() async {
    final name = await promptQuickSearchCategoryName(
      context,
      title: '新建分类',
      existing: _categories,
    );
    if (name == null || !mounted) return;
    final next = [..._categories, name];
    await JhentaiStore.instance.saveQuickSearchCategories(next);
    if (!mounted) return;
    setState(() {
      _categories = next;
      _selected = name;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1B2030),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Row(
        children: [
          const Icon(Icons.folder_special_rounded, color: mangaAccent),
          const SizedBox(width: 9),
          Expanded(child: Text(widget.title)),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.message != null) ...[
              Text(
                widget.message!,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
              const SizedBox(height: 10),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final category in _categories)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Material(
                          color: _selected == category
                              ? mangaAccent.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(13),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(13),
                            onTap: () => setState(() => _selected = category),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 11,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    _selected == category
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: 19,
                                    color: _selected == category
                                        ? mangaAccent
                                        : Colors.white38,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      category,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: _selected == category
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (widget.allowCreate)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _createCategory,
                          icon: const Icon(
                            Icons.create_new_folder_outlined,
                            size: 18,
                          ),
                          label: const Text('新建分类'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _selected == null
              ? null
              : () => Navigator.pop(context, _selected),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _QuickSearchEntryDialog extends StatefulWidget {
  const _QuickSearchEntryDialog({
    this.oldName,
    this.oldConfig,
    required this.categories,
  });

  final String? oldName;
  final dynamic oldConfig;
  final List<String> categories;

  @override
  State<_QuickSearchEntryDialog> createState() =>
      _QuickSearchEntryDialogState();
}

class _QuickSearchEntryDialogState extends State<_QuickSearchEntryDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _queryCtrl;
  late List<String> _categories;
  String? _category;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.oldName ?? '');
    _queryCtrl = TextEditingController(
      text: widget.oldConfig == null
          ? ''
          : quickSearchQueryFromConfig(widget.oldConfig),
    );
    _categories = List<String>.from(widget.categories);
    if (_categories.isEmpty) {
      _categories = [kDefaultMangaQuickSearchCategory];
    }
    _category = widget.oldConfig == null
        ? null
        : quickSearchCategoryForConfig(widget.oldConfig, _categories);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _chooseCategory() async {
    final picked = await pickQuickSearchCategory(
      context,
      categories: _categories,
      title: '选择分类',
      confirmLabel: '确定',
      initialCategory: _category,
    );
    if (picked == null || !mounted) return;
    final latest = await JhentaiStore.instance.loadQuickSearchCategories();
    if (!mounted) return;
    setState(() {
      _categories = latest;
      _category = picked;
      _error = null;
    });
  }

  void _save() {
    final name = _nameCtrl.text.trim();
    final query = _queryCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入名称');
      return;
    }
    if (query.isEmpty) {
      setState(() => _error = '请输入搜索关键词');
      return;
    }
    if (_category == null || _category!.trim().isEmpty) {
      setState(() => _error = '请选择快速搜索分类');
      return;
    }
    Navigator.pop(
      context,
      QuickSearchDraft(name: name, query: query, category: _category!),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1B2030),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(widget.oldName == null ? '新增快速搜索' : '修改快速搜索'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '名称（如 [Hisato]）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _queryCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: '搜索关键词（EH 语法）',
                  hintText: r'''例如：artist:"name$" language:chinese''',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Material(
                color: Colors.white.withValues(alpha: 0.05),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _chooseCategory,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.folder_outlined,
                          size: 19,
                          color: mangaAccent,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            _category ?? '选择分类（必选）',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: _category == null
                                  ? Colors.white.withValues(alpha: 0.48)
                                  : Colors.white,
                              fontWeight: _category == null
                                  ? FontWeight.w500
                                  : FontWeight.w700,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.expand_more_rounded,
                          size: 20,
                          color: Colors.white54,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFFF8A9B),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

Future<QuickSearchDraft?> showQuickSearchEntryDialog(
  BuildContext context, {
  String? oldName,
  dynamic oldConfig,
  List<String>? categories,
}) async {
  final current =
      categories ?? await JhentaiStore.instance.loadQuickSearchCategories();
  if (!context.mounted) return null;
  return showDialog<QuickSearchDraft>(
    context: context,
    builder: (_) => _QuickSearchEntryDialog(
      oldName: oldName,
      oldConfig: oldConfig,
      categories: current,
    ),
  );
}

Future<bool> _renameCategoryInteractive(
  BuildContext context,
  String oldName,
  List<String> categories,
) async {
  final newName = await promptQuickSearchCategoryName(
    context,
    title: '重命名分类',
    initial: oldName,
    existing: categories.where((c) => c != oldName).toList(),
  );
  if (newName == null || newName == oldName) return false;
  return renameQuickSearchCategory(oldName, newName);
}

Future<bool> _deleteCategoryInteractive(
  BuildContext context,
  String category,
  List<String> categories,
) async {
  if (categories.length <= 1) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: const Text('无法删除分类'),
        content: const Text('至少需要保留一个快速搜索分类。'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
    return false;
  }
  final store = JhentaiStore.instance;
  final map = await store.loadQuickSearchMap();
  final count = map.values
      .where(
        (config) =>
            quickSearchCategoryForConfig(config, categories) == category,
      )
      .length;
  if (!context.mounted) return false;
  if (count > 0) {
    final target = await pickQuickSearchCategory(
      context,
      categories: categories.where((c) => c != category).toList(),
      title: '删除分类「$category」',
      message: '该分类下有 $count 项快速搜索，请选择删除后要移动到哪个分类：',
      confirmLabel: '移动并删除',
      allowCreate: false,
    );
    if (target == null) return false;
    return deleteQuickSearchCategory(category, moveTo: target);
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B2030),
      title: Text('删除分类「$category」？'),
      content: const Text('该分类下没有快速搜索，删除后不会影响其他内容。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  return deleteQuickSearchCategory(category);
}

Future<void> showQuickSearchCategoryManager(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (_) => const _QuickSearchCategoryManagerDialog(),
  );
}

class _QuickSearchCategoryManagerDialog extends StatefulWidget {
  const _QuickSearchCategoryManagerDialog();

  @override
  State<_QuickSearchCategoryManagerDialog> createState() =>
      _QuickSearchCategoryManagerDialogState();
}

class _QuickSearchCategoryManagerDialogState
    extends State<_QuickSearchCategoryManagerDialog> {
  bool _loading = true;
  List<String> _categories = const [];
  Map<String, int> _counts = const {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final store = JhentaiStore.instance;
    final categories = await store.loadQuickSearchCategories();
    final map = await store.loadQuickSearchMap();
    final counts = <String, int>{for (final c in categories) c: 0};
    for (final value in map.values) {
      final category = quickSearchCategoryForConfig(value, categories);
      counts[category] = (counts[category] ?? 0) + 1;
    }
    if (!mounted) return;
    setState(() {
      _categories = categories;
      _counts = counts;
      _loading = false;
    });
  }

  Future<void> _addCategory() async {
    final name = await promptQuickSearchCategoryName(
      context,
      title: '新建分类',
      existing: _categories,
    );
    if (name == null) return;
    await JhentaiStore.instance.saveQuickSearchCategories([
      ..._categories,
      name,
    ]);
    await _reload();
  }

  Future<void> _rename(String category) async {
    final changed = await _renameCategoryInteractive(
      context,
      category,
      _categories,
    );
    if (changed && mounted) await _reload();
  }

  Future<void> _delete(String category) async {
    final changed = await _deleteCategoryInteractive(
      context,
      category,
      _categories,
    );
    if (changed && mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1B2030),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: const Row(
        children: [
          Icon(Icons.folder_special_rounded, color: mangaAccent),
          SizedBox(width: 9),
          Expanded(child: Text('管理快速搜索分类')),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: _loading
            ? const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 360),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final category in _categories)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Material(
                              color: Colors.white.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(10, 4, 2, 4),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.folder_rounded,
                                      size: 19,
                                      color: mangaAccent,
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            category,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            '${_counts[category] ?? 0} 项',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.white.withValues(
                                                alpha: 0.45,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: '重命名分类',
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 18,
                                      ),
                                      onPressed: () => _rename(category),
                                    ),
                                    IconButton(
                                      tooltip: '删除分类',
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                      ),
                                      onPressed: () => _delete(category),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _addCategory,
                      icon: const Icon(
                        Icons.create_new_folder_outlined,
                        size: 18,
                      ),
                      label: const Text('新建分类'),
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    );
  }
}

mixin _QuickSearchBatchSelectionMixin<T extends StatefulWidget> on State<T> {
  final Set<String> _selectedNames = <String>{};
  bool _selecting = false;
  bool _batchBusy = false;

  List<String> get batchCategories;
  Future<void> reloadAfterBatchChange();

  void enterQuickSearchSelection(String name) {
    if (_batchBusy || !mounted) return;
    setState(() {
      _selecting = true;
      _selectedNames.add(name);
    });
  }

  void exitQuickSearchSelection() {
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selectedNames.clear();
    });
  }

  void toggleQuickSearchSelection(String name) {
    if (_batchBusy || !mounted) return;
    setState(() {
      if (!_selectedNames.remove(name)) {
        _selectedNames.add(name);
      }
      if (_selectedNames.isEmpty) {
        _selecting = false;
      }
    });
  }

  void selectAllQuickSearchEntries(Iterable<String> names) {
    if (_batchBusy || !mounted) return;
    setState(() {
      _selecting = true;
      _selectedNames.addAll(names);
    });
  }

  /// 在页面/抽屉重载数据时同步选中集合，避免已删除条目的旧选中状态残留。
  void pruneQuickSearchSelection(Map<String, dynamic> entries) {
    _selectedNames.removeWhere((name) => !entries.containsKey(name));
    if (_selectedNames.isEmpty) _selecting = false;
  }

  Future<void> moveQuickSearchSelection() async {
    if (_batchBusy || _selectedNames.isEmpty || !mounted) return;
    final names = Set<String>.from(_selectedNames);
    final target = await pickQuickSearchCategory(
      context,
      categories: batchCategories,
      title: '移动到分类（已选 ${names.length} 项）',
      message: '请选择要移动到的快速搜索分类收藏夹：',
      confirmLabel: '移动',
    );
    if (target == null || !mounted) return;
    setState(() => _batchBusy = true);
    try {
      final result = await moveQuickSearchEntries(names, target);
      if (!mounted) return;
      setState(() {
        _batchBusy = false;
        _selecting = false;
        _selectedNames.clear();
      });
      await reloadAfterBatchChange();
      if (!mounted) return;
      final msg = result.movedCount == 0
          ? '所选条目已在「$target」中'
          : '已将 ${result.movedCount} 项移动到「$target」';
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _batchBusy = false);
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('移动失败：$e')));
    }
  }
}

class _QuickSearchSelectionBadge extends StatelessWidget {
  const _QuickSearchSelectionBadge({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? const Color(0xFF4DA6FF)
            : Colors.black.withValues(alpha: 0.38),
        border: Border.all(
          color: selected ? Colors.white : Colors.white70,
          width: 1.4,
        ),
      ),
      child: selected
          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
          : null,
    );
  }
}

class _QuickSearchSelectionBar extends StatelessWidget {
  const _QuickSearchSelectionBar({
    required this.selectedCount,
    required this.busy,
    required this.onCancel,
    required this.onSelectAll,
    required this.onMove,
  });

  final int selectedCount;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onSelectAll;
  final VoidCallback onMove;

  @override
  Widget build(BuildContext context) {
    return KikoGlassSurface(
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.fromLTRB(12, 5, 8, 5),
      tintAlpha: 0.14,
      borderAlpha: 0.26,
      blur: 20,
      glowColor: const Color(0xFF4DA6FF),
      glowAlpha: 0.12,
      child: Row(
        children: [
          Expanded(
            child: Text(
              '已选 $selectedCount 项',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: busy ? null : onCancel,
            child: const Text('取消'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: busy ? null : onSelectAll,
            child: const Text('全选'),
          ),
          const SizedBox(width: 4),
          FilledButton(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: selectedCount == 0 || busy ? null : onMove,
            child: busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('移动到分类'),
          ),
        ],
      ),
    );
  }
}

class MangaQuickSearchPanel extends StatefulWidget {
  const MangaQuickSearchPanel({super.key, required this.onRun, this.onClose});

  final void Function(String name, String query) onRun;
  final VoidCallback? onClose;

  @override
  State<MangaQuickSearchPanel> createState() => _MangaQuickSearchPanelState();
}

class _MangaQuickSearchPanelState extends State<MangaQuickSearchPanel>
    with _QuickSearchBatchSelectionMixin<MangaQuickSearchPanel> {
  final TextEditingController _filterController = TextEditingController();
  Map<String, dynamic> _entries = <String, dynamic>{};
  List<String> _categories = const [kDefaultMangaQuickSearchCategory];
  final Set<String> _collapsed = <String>{};
  bool _loading = true;
  bool _showFilter = false;

  @override
  List<String> get batchCategories => _categories;

  @override
  Future<void> reloadAfterBatchChange() => _load();

  @override
  void initState() {
    super.initState();
    mangaQuickSearchDataRevision.addListener(_onCatalogChanged);
    _load();
  }

  @override
  void dispose() {
    mangaQuickSearchDataRevision.removeListener(_onCatalogChanged);
    _filterController.dispose();
    super.dispose();
  }

  void _onCatalogChanged() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    final store = JhentaiStore.instance;
    final map = await store.loadQuickSearchMap();
    final categories = await store.loadQuickSearchCategories();
    if (!mounted) return;
    setState(() {
      _entries = map;
      _categories = categories;
      _loading = false;
      pruneQuickSearchSelection(map);
    });
    updateMangaQuickSearchKeywords(map);
  }

  void _handleEntryTap(String name, String query) {
    if (_selecting) {
      toggleQuickSearchSelection(name);
      return;
    }
    if (query.isNotEmpty) widget.onRun(name, query);
  }

  Future<void> _addOrEdit({String? oldName}) async {
    final oldConfig = oldName == null ? null : _entries[oldName];
    final draft = await showQuickSearchEntryDialog(
      context,
      oldName: oldName,
      oldConfig: oldConfig,
      categories: _categories,
    );
    if (draft == null) return;
    await upsertQuickSearchEntry(oldName: oldName, draft: draft);
  }

  Future<void> _delete(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: const Text('删除快速搜索？'),
        content: Text('将删除「$name」，不会影响其他配置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await deleteQuickSearchEntry(name);
  }

  Future<void> _reorderInCategory(
    String category,
    int oldIndex,
    int newIndex,
  ) async {
    if (_selecting) return;
    final all = _entries.entries.toList();
    final inCategory = all
        .where(
          (e) => quickSearchCategoryForConfig(e.value, _categories) == category,
        )
        .toList();
    if (oldIndex < 0 || oldIndex >= inCategory.length) return;
    final moved = inCategory.removeAt(oldIndex);
    final target = newIndex.clamp(0, inCategory.length);
    inCategory.insert(target, moved);
    var cursor = 0;
    final next = <String, dynamic>{};
    for (final entry in all) {
      if (quickSearchCategoryForConfig(entry.value, _categories) == category) {
        next[inCategory[cursor].key] = inCategory[cursor].value;
        cursor++;
      } else {
        next[entry.key] = entry.value;
      }
    }
    await JhentaiStore.instance.saveQuickSearchMap(next);
    updateMangaQuickSearchKeywords(next);
  }

  void _toggleCollapsed(String category) {
    setState(() {
      if (!_collapsed.add(category)) {
        _collapsed.remove(category);
      }
    });
  }

  Widget _buildCategoryHeader(
    BuildContext context,
    String category,
    int count,
    bool collapsed,
    bool filterActive,
  ) {
    return Material(
      color: Colors.white.withValues(alpha: 0.075),
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: filterActive ? null : () => _toggleCollapsed(category),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 2, 7),
          child: Row(
            children: [
              Icon(
                collapsed ? Icons.folder_outlined : Icons.folder_open_rounded,
                size: 19,
                color: mangaAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  category,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '分类操作',
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  size: 19,
                  color: Colors.white54,
                ),
                onSelected: (value) async {
                  if (value == 'rename') {
                    await _renameCategoryInteractive(
                      context,
                      category,
                      _categories,
                    );
                  } else if (value == 'delete') {
                    await _deleteCategoryInteractive(
                      context,
                      category,
                      _categories,
                    );
                  }
                  if (mounted) await _load();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('重命名分类')),
                  PopupMenuItem(value: 'delete', child: Text('删除分类')),
                ],
              ),
              if (!filterActive)
                Icon(
                  collapsed
                      ? Icons.expand_more_rounded
                      : Icons.expand_less_rounded,
                  size: 20,
                  color: Colors.white54,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSection(
    BuildContext context,
    String category,
    List<MapEntry<String, dynamic>> items,
    String q,
  ) {
    final filterActive = q.isNotEmpty;
    final collapsed = !filterActive && _collapsed.contains(category);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildCategoryHeader(
            context,
            category,
            items.length,
            collapsed,
            filterActive,
          ),
          if (!collapsed) ...[
            const SizedBox(height: 4),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Text(
                  '这个分类下还没有快速搜索',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.42),
                  ),
                ),
              )
            else
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                padding: EdgeInsets.zero,
                itemCount: items.length,
                onReorderItem: (oldIndex, newIndex) {
                  if (!filterActive && !_selecting) {
                    _reorderInCategory(category, oldIndex, newIndex);
                  }
                },
                proxyDecorator: (child, _, _) =>
                    Material(color: Colors.transparent, child: child),
                itemBuilder: (context, i) {
                  final entry = items[i];
                  final query = quickSearchQueryFromConfig(entry.value);
                  return _QuickTile(
                    key: ValueKey('qs_${category}_${entry.key}'),
                    name: entry.key,
                    query: query,
                    selecting: _selecting,
                    selected: _selectedNames.contains(entry.key),
                    onTap: () => _handleEntryTap(entry.key, query),
                    onLongPress: () => enterQuickSearchSelection(entry.key),
                    onEdit: () => _addOrEdit(oldName: entry.key),
                    onDelete: () => _delete(entry.key),
                    trailing: filterActive || _selecting
                        ? null
                        : ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                              padding: EdgeInsets.all(10),
                              child: Icon(
                                Icons.drag_indicator_rounded,
                                size: 19,
                                color: Colors.white38,
                              ),
                            ),
                          ),
                  );
                },
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _filterController.text.trim().toLowerCase();
    final all = _entries.entries.toList();
    final filtered = q.isEmpty
        ? all
        : all.where((e) {
            return e.key.toLowerCase().contains(q) ||
                quickSearchCategoryForConfig(
                  e.value,
                  _categories,
                ).toLowerCase().contains(q) ||
                quickSearchConfigText(e.value).contains(q);
          }).toList();

    final categories = List<String>.from(_categories);
    final grouped = <String, List<MapEntry<String, dynamic>>>{
      for (final category in categories) category: [],
    };
    for (final entry in filtered) {
      final category = quickSearchCategoryForConfig(entry.value, categories);
      if (!grouped.containsKey(category)) {
        categories.add(category);
        grouped[category] = [];
      }
      grouped[category]!.add(entry);
    }
    final visibleCategories = q.isEmpty
        ? categories
        : categories
              .where((category) => grouped[category]!.isNotEmpty)
              .toList();
    final selectableNames = filtered.map((entry) => entry.key).toList();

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
            if (_selecting)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
                child: Row(
                  children: [
                    const Icon(Icons.checklist_rounded, color: mangaAccent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '已选 ${_selectedNames.length} 项',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _batchBusy ? null : exitQuickSearchSelection,
                      child: const Text('取消选择'),
                    ),
                    if (widget.onClose != null)
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () {
                          exitQuickSearchSelection();
                          widget.onClose?.call();
                        },
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white60,
                        ),
                      ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 4, 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.travel_explore_rounded,
                      color: mangaAccent,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '快速搜索',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '按名称 / 关键词 / 分类筛选',
                      onPressed: () {
                        setState(() => _showFilter = !_showFilter);
                        if (!_showFilter) {
                          _filterController.clear();
                          setState(() {});
                        }
                      },
                      icon: Icon(
                        _showFilter
                            ? Icons.search_off_rounded
                            : Icons.search_rounded,
                        color: _showFilter ? mangaAccent : Colors.white70,
                      ),
                    ),
                    IconButton(
                      tooltip: '管理分类',
                      onPressed: () async {
                        await showQuickSearchCategoryManager(context);
                        if (mounted) await _load();
                      },
                      icon: const Icon(
                        Icons.folder_special_rounded,
                        color: Colors.white70,
                      ),
                    ),
                    IconButton(
                      tooltip: '添加快速搜索',
                      onPressed: () => _addOrEdit(),
                      icon: const Icon(
                        Icons.add_circle_outline_rounded,
                        color: Colors.white,
                      ),
                    ),
                    if (widget.onClose != null)
                      IconButton(
                        tooltip: '关闭',
                        onPressed: widget.onClose,
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white60,
                        ),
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
                    hintText: '筛选名称、关键词、分类…',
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
                      borderSide: BorderSide(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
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
                      message:
                          '点右上角「+」新增，或在作品详情长按标签/选中文本选择「添加到快速搜索」；添加时需要选择分类。',
                      icon: Icons.travel_explore_rounded,
                    )
                  : filtered.isEmpty
                  ? const MangaEmptyView(
                      title: '没有匹配的快速搜索',
                      message: '清空筛选关键词再试一次。',
                      icon: Icons.search_off_rounded,
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 30),
                      children: [
                        for (final category in visibleCategories)
                          _buildSection(
                            context,
                            category,
                            grouped[category] ?? const [],
                            q,
                          ),
                      ],
                    ),
            ),
            if (_selecting)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: _QuickSearchSelectionBar(
                  selectedCount: _selectedNames.length,
                  busy: _batchBusy,
                  onCancel: exitQuickSearchSelection,
                  onSelectAll: () =>
                      selectAllQuickSearchEntries(selectableNames),
                  onMove: moveQuickSearchSelection,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Text(
                  q.isEmpty
                      ? '共 ${all.length} 项 · ${_categories.length} 个分类 · 长按条目可多选'
                      : '筛选结果 ${filtered.length} / ${all.length} · 筛选时已禁用拖拽排序',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.42),
                  ),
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
    required this.onLongPress,
    required this.onEdit,
    required this.onDelete,
    this.selecting = false,
    this.selected = false,
    this.trailing,
  });

  final String name;
  final String query;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final bool selecting;
  final bool selected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final showSelection = selecting || selected;
    final card = KikoGlassSurface(
      borderRadius: BorderRadius.circular(16),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      tintAlpha: selected ? 0.14 : 0.06,
      borderAlpha: selected ? 0.58 : 0.14,
      blur: 10,
      selected: selected,
      glowColor: selected ? const Color(0xFF4DA6FF) : null,
      glowAlpha: selected ? 0.5 : 0,
      child: Row(
        children: [
          if (showSelection)
            Padding(
              padding: const EdgeInsets.only(right: 9),
              child: _QuickSearchSelectionBadge(selected: selected),
            ),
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
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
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
          if (!selecting)
            PopupMenuButton<String>(
              tooltip: '操作',
              padding: EdgeInsets.zero,
              icon: const Icon(
                Icons.more_vert_rounded,
                size: 18,
                color: Colors.white54,
              ),
              onSelected: (v) {
                if (v == 'edit') onEdit();
                if (v == 'delete') onDelete();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('修改')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
          if (!selecting && trailing != null) trailing!,
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress == null
            ? null
            : () {
                Feedback.forLongPress(context);
                onLongPress!();
              },
        onSecondaryTap: onLongPress,
        child: card,
      ),
    );
  }
}

class MangaQuickSearchPage extends StatefulWidget {
  const MangaQuickSearchPage({super.key, required this.onRun});

  final void Function(String name, String query) onRun;

  @override
  State<MangaQuickSearchPage> createState() => _MangaQuickSearchPageState();
}

class _MangaQuickSearchPageState extends State<MangaQuickSearchPage>
    with _QuickSearchBatchSelectionMixin<MangaQuickSearchPage> {
  Map<String, dynamic> _entries = <String, dynamic>{};
  List<String> _categories = const [kDefaultMangaQuickSearchCategory];
  bool _loading = true;

  @override
  List<String> get batchCategories => _categories;

  @override
  Future<void> reloadAfterBatchChange() => _load();

  @override
  void initState() {
    super.initState();
    mangaQuickSearchDataRevision.addListener(_onCatalogChanged);
    _load();
  }

  @override
  void dispose() {
    mangaQuickSearchDataRevision.removeListener(_onCatalogChanged);
    super.dispose();
  }

  void _onCatalogChanged() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    final store = JhentaiStore.instance;
    final map = await store.loadQuickSearchMap();
    final categories = await store.loadQuickSearchCategories();
    if (!mounted) return;
    setState(() {
      _entries = map;
      _categories = categories;
      _loading = false;
      pruneQuickSearchSelection(map);
    });
    updateMangaQuickSearchKeywords(map);
  }

  void _handleEntryTap(String name, String query) {
    if (_selecting) {
      toggleQuickSearchSelection(name);
      return;
    }
    if (query.isNotEmpty) widget.onRun(name, query);
  }

  Future<void> _addOrEdit({String? oldName}) async {
    final oldConfig = oldName == null ? null : _entries[oldName];
    final draft = await showQuickSearchEntryDialog(
      context,
      oldName: oldName,
      oldConfig: oldConfig,
      categories: _categories,
    );
    if (draft == null) return;
    await upsertQuickSearchEntry(oldName: oldName, draft: draft);
    if (mounted) await _load();
  }

  Future<void> _delete(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: const Text('删除快速搜索？'),
        content: Text('将删除「$name」，不会影响其他配置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await deleteQuickSearchEntry(name);
    if (mounted) await _load();
  }

  Widget _buildCategoryGrid(
    String category,
    List<MapEntry<String, dynamic>> items,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: Row(
              children: [
                const Icon(
                  Icons.folder_open_rounded,
                  size: 18,
                  color: mangaAccent,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    category,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  '${items.length} 项',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.48),
                  ),
                ),
              ],
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 124,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final entry = items[i];
              final query = quickSearchQueryFromConfig(entry.value);
              return _QuickSearchCard(
                key: ValueKey('qsp_${category}_${entry.key}'),
                name: entry.key,
                query: query,
                category: category,
                selecting: _selecting,
                selected: _selectedNames.contains(entry.key),
                onTap: () => _handleEntryTap(entry.key, query),
                onLongPress: () => enterQuickSearchSelection(entry.key),
                onEdit: () => _addOrEdit(oldName: entry.key),
                onDelete: () => _delete(entry.key),
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _entries.entries.toList();
    final allNames = all.map((entry) => entry.key).toList();
    final categories = List<String>.from(_categories);
    final grouped = <String, List<MapEntry<String, dynamic>>>{
      for (final category in categories) category: [],
    };
    for (final entry in all) {
      final category = quickSearchCategoryForConfig(entry.value, categories);
      if (!grouped.containsKey(category)) {
        categories.add(category);
        grouped[category] = [];
      }
      grouped[category]!.add(entry);
    }
    final categoriesWithItems = categories
        .where((category) => grouped[category]!.isNotEmpty)
        .toList();
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: MangaHeader(
                  title: _selecting ? '已选 ${_selectedNames.length} 项' : '快速搜索',
                  subtitle: _selecting
                      ? '点击卡片继续多选，点击底部「移动到分类」批量移动。'
                      : '本地保存的常用搜索，按分类两列展示；长按卡片可多选并批量移动分类。右滑可快速展开。',
                  icon: Icons.travel_explore_rounded,
                  actions: _selecting
                      ? [
                          MangaRoundButton(
                            icon: Icons.close_rounded,
                            tooltip: '取消选择',
                            onTap: exitQuickSearchSelection,
                          ),
                        ]
                      : [
                          MangaRoundButton(
                            icon: Icons.folder_special_rounded,
                            tooltip: '管理快速搜索分类',
                            onTap: () async {
                              await showQuickSearchCategoryManager(context);
                              if (mounted) await _load();
                            },
                          ),
                          const SizedBox(width: 8),
                          MangaRoundButton(
                            icon: Icons.add_rounded,
                            tooltip: '新增快速搜索',
                            onTap: () => _addOrEdit(),
                          ),
                        ],
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (all.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: MangaEmptyView(
                    title: '还没有快速搜索',
                    message: '在作品详情长按标签或选中文本，选择「添加到快速搜索」并选择分类；也可以点下方按钮手动新增。',
                    icon: Icons.travel_explore_rounded,
                    action: FilledButton.icon(
                      onPressed: () => _addOrEdit(),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新增快速搜索'),
                    ),
                  ),
                )
              else ...[
                SliverList(
                  delegate: SliverChildListDelegate([
                    for (final category in categoriesWithItems)
                      _buildCategoryGrid(category, grouped[category]!),
                  ]),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(height: _selecting ? 226 : 148),
                ),
              ],
            ],
          ),
        ),
        if (_selecting)
          Positioned(
            left: 12,
            right: 12,
            bottom: bottomInset + 8,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: _QuickSearchSelectionBar(
                  selectedCount: _selectedNames.length,
                  busy: _batchBusy,
                  onCancel: exitQuickSearchSelection,
                  onSelectAll: () => selectAllQuickSearchEntries(allNames),
                  onMove: moveQuickSearchSelection,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _QuickSearchCard extends StatelessWidget {
  const _QuickSearchCard({
    super.key,
    required this.name,
    required this.query,
    required this.category,
    required this.onTap,
    required this.onLongPress,
    required this.onEdit,
    required this.onDelete,
    this.selecting = false,
    this.selected = false,
  });

  final String name;
  final String query;
  final String category;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final showSelection = selecting || selected;
    final card = KikoGlassSurface(
      borderRadius: BorderRadius.circular(18),
      padding: EdgeInsets.zero,
      tintAlpha: selected ? 0.14 : 0.08,
      borderAlpha: selected ? 0.58 : 0.16,
      blur: 12,
      selected: selected,
      glowColor: selected ? const Color(0xFF4DA6FF) : null,
      glowAlpha: selected ? 0.5 : 0,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Stack(
            children: [
              if (showSelection)
                Positioned(
                  left: 10,
                  top: 11,
                  child: _QuickSearchSelectionBadge(selected: selected),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  showSelection ? 40 : 13,
                  11,
                  selecting ? 12 : 36,
                  10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Text(
                        query.isEmpty ? '（未设置关键词）' : query,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: Colors.white.withValues(alpha: 0.58),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        const Icon(
                          Icons.folder_rounded,
                          size: 13,
                          color: mangaAccent,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            category,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white.withValues(alpha: 0.52),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (!selecting)
                Positioned(
                  right: 0,
                  top: 0,
                  child: PopupMenuButton<String>(
                    tooltip: '操作',
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.more_vert_rounded,
                      size: 18,
                      color: Colors.white54,
                    ),
                    onSelected: (v) {
                      if (v == 'edit') onEdit();
                      if (v == 'delete') onDelete();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('修改')),
                      PopupMenuItem(value: 'delete', child: Text('删除')),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress == null
          ? null
          : () {
              Feedback.forLongPress(context);
              onLongPress!();
            },
      onSecondaryTap: onLongPress,
      child: card,
    );
  }
}

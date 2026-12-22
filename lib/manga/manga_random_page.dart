import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'eh_client.dart';
import 'manga_desktop.dart';
import 'manga_favorite_sync.dart';
import 'manga_models.dart';
import 'manga_store.dart';
import 'manga_widgets.dart';

enum _DrawSource { pool, site }

class MangaRandomPage extends StatefulWidget {
  const MangaRandomPage({super.key});

  @override
  State<MangaRandomPage> createState() => _MangaRandomPageState();
}

class _MangaRandomPageState extends State<MangaRandomPage> {
  MangaSettingsSnapshot? _snap;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  MangaGallery? _last;

  int _poolIndex = 0;
  bool _merged = false;
  _DrawSource _source = _DrawSource.pool;
  String _siteMode = 'toplist';
  String _topList = '15';
  final Set<int> _drawnGids = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final snap = await JhentaiStore.instance.loadSnapshot(force: true);
    final sync = MangaFavoriteSyncService.instance;
    await sync.loadRecentAdded();
    if (!mounted) return;
    setState(() {
      _snap = snap;
      _poolIndex = snap.randomPools.isEmpty
          ? 0
          : snap.currentPoolIndex.clamp(0, snap.randomPools.length - 1);
      _merged = snap.randomPools.isNotEmpty && snap.currentPoolIndex < 0;
      _loading = false;
    });
  }

  Future<void> _reload() async {
    final snap = await JhentaiStore.instance.loadSnapshot(force: true);
    if (!mounted) return;
    setState(() {
      _snap = snap;
      if (snap.randomPools.isEmpty) {
        _poolIndex = 0;
        _merged = false;
      } else if (_poolIndex >= snap.randomPools.length) {
        _poolIndex = snap.randomPools.length - 1;
      }
    });
  }

  List<MangaRandomPool> get _pools => _snap?.randomPools ?? const [];

  MangaRandomPool? _selectedPool({bool allowMerged = true}) {
    final pools = _pools;
    if (pools.isEmpty) return null;
    if (allowMerged && _merged) {
      final seen = <int>{};
      final all = <String>[];
      for (final p in pools) {
        for (final u in p.galleries) {
          final m = RegExp(r'/g/(\d+)/').firstMatch(u);
          final gid = m == null ? null : int.tryParse(m.group(1)!);
          if (gid != null && seen.add(gid)) all.add(u);
        }
      }
      return MangaRandomPool(name: '全部卡池（合并池）', galleries: all);
    }
    if (_poolIndex < 0 || _poolIndex >= pools.length) return pools.first;
    return pools[_poolIndex];
  }

  Future<void> _selectPoolValue(int value) async {
    setState(() {
      if (value < 0) {
        _merged = true;
      } else {
        _merged = false;
        _poolIndex = value;
      }
    });
    if (value >= 0) {
      await JhentaiStore.instance.updateRandomPoolConfig(
        currentPoolIndex: value,
      );
    }
  }

  Future<void> _savePools(
    List<MangaRandomPool> pools, {
    int? currentIndex,
  }) async {
    await JhentaiStore.instance.updateRandomPoolConfig(
      pools: pools,
      currentPoolIndex: currentIndex,
    );
    await _reload();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  int? _gidOf(String url) {
    final m = RegExp(r'/g/(\d+)/').firstMatch(url);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  List<String> _extractUrls(String text) {
    final seen = <int>{};
    final out = <String>[];
    for (final m in RegExp(r'/g/(\d+)/([0-9A-Za-z]+)').allMatches(text)) {
      final gid = int.tryParse(m.group(1)!);
      final token = m.group(2)!;
      if (gid == null) continue;
      if (seen.add(gid)) out.add('https://e-hentai.org/g/$gid/$token/');
    }
    return out;
  }

  MangaRandomPool _mergeInto(MangaRandomPool pool, List<String> urls) {
    final seen = pool.galleries.map(_gidOf).whereType<int>().toSet();
    final merged = List<String>.from(pool.galleries);
    for (final u in urls) {
      final gid = _gidOf(u);
      if (gid == null) continue;
      if (seen.add(gid)) merged.add(u);
    }
    return MangaRandomPool(name: pool.name, galleries: merged);
  }

  Future<void> _newPool() async {
    final nameCtrl = TextEditingController(text: '0-新卡池');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: const Text('新建卡池'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '卡池名称',
            hintText: '同步收藏夹的编号卡池请以 0- ~ 9- 开头',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (name == null || name.isEmpty) return;
    if (_pools.any((p) => p.name == name)) {
      _snack('已存在同名卡池：$name');
      return;
    }
    final next = [..._pools, MangaRandomPool(name: name, galleries: const [])];
    await _savePools(next, currentIndex: next.length - 1);
  }

  Future<void> _renamePool() async {
    final pool = _selectedPool(allowMerged: false);
    if (pool == null || _merged) {
      _snack('合并池不能重命名，请先选择一个普通卡池。');
      return;
    }
    final ctrl = TextEditingController(text: pool.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: const Text('重命名卡池'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || name == pool.name) return;
    final next = List<MangaRandomPool>.from(_pools);
    final idx = next.indexWhere((p) => p.name == pool.name);
    if (idx >= 0)
      next[idx] = MangaRandomPool(name: name, galleries: next[idx].galleries);
    await _savePools(next, currentIndex: idx >= 0 ? idx : _poolIndex);
  }

  Future<void> _deletePool() async {
    final pool = _selectedPool(allowMerged: false);
    if (pool == null || _merged) {
      _snack('合并池不能删除，请先选择一个普通卡池。');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: Text('删除卡池「${pool.name}」？'),
        content: Text('将删除该池内的 ${pool.galleries.length} 条记录，且不可恢复。'),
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
    final next = _pools.where((p) => p.name != pool.name).toList();
    final idx = next.isEmpty
        ? 0
        : (_poolIndex >= next.length ? next.length - 1 : _poolIndex);
    await _savePools(next, currentIndex: idx);
  }

  Future<void> _importTxt() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择 TXT 卡池文件（可多选）',
        type: FileType.custom,
        allowedExtensions: const ['txt'],
      );
      if (files.isEmpty) return;
      final snap = await JhentaiStore.instance.loadSnapshot(force: true);
      final pools = List<MangaRandomPool>.from(snap.randomPools);
      var totalAdded = 0;
      var totalPools = 0;
      for (final f in files) {
        String text = '';
        try {
          text = utf8.decode(await f.readAsBytes(), allowMalformed: true);
        } catch (_) {}
        final urls = _extractUrls(text);
        if (urls.isEmpty) continue;
        final baseName = f.name
            .replaceAll(RegExp(r'\.txt$', caseSensitive: false), '')
            .trim();
        final poolName = snap.splitByFile || pools.isEmpty
            ? (baseName.isEmpty ? 'TXT 导入' : baseName)
            : (pools[snap.currentPoolIndex.clamp(0, pools.length - 1)].name);
        final existingIdx = pools.indexWhere((p) => p.name == poolName);
        if (existingIdx >= 0) {
          final before = pools[existingIdx].galleries.length;
          pools[existingIdx] = _mergeInto(pools[existingIdx], urls);
          totalAdded += pools[existingIdx].galleries.length - before;
        } else {
          pools.add(MangaRandomPool(name: poolName, galleries: urls));
          totalAdded += urls.length;
          totalPools++;
        }
      }
      if (pools.isEmpty) {
        _snack('没有从 TXT 中识别到画廊链接（需包含 /g/数字/token）。');
        return;
      }
      await _savePools(
        pools,
        currentIndex: _poolIndex.clamp(0, pools.length - 1),
      );
      _snack(
        'TXT 导入完成：新增 $totalAdded 条${totalPools > 0 ? '，新建 $totalPools 个卡池' : ''}。',
      );
    } catch (e) {
      _snack('TXT 导入失败：$e');
    }
  }

  Future<void> _importClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text ?? '';
    final urls = _extractUrls(text);
    if (urls.isEmpty) {
      _snack('剪贴板里没有识别到画廊链接。');
      return;
    }
    final pools = List<MangaRandomPool>.from(_pools);
    if (pools.isEmpty || _merged) {
      pools.add(MangaRandomPool(name: '剪贴板导入', galleries: urls));
      await _savePools(pools, currentIndex: pools.length - 1);
      _snack('已新建「剪贴板导入」卡池，添加 ${urls.length} 条。');
      return;
    }
    final idx = _poolIndex.clamp(0, pools.length - 1);
    final before = pools[idx].galleries.length;
    pools[idx] = _mergeInto(pools[idx], urls);
    final added = pools[idx].galleries.length - before;
    await _savePools(pools, currentIndex: idx);
    _snack('已把 $added 条新链接加入「${pools[idx].name}」。');
  }

  Future<void> _drawAndOpen() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final snap = await JhentaiStore.instance.loadSnapshot(force: true);
      MangaGallery? gallery;
      if (_source == _DrawSource.site) {
        if (_siteMode == 'toplist') {
          final r = await EhClient.instance.fetchTopList(tl: _topList);
          if (r.galleries.isEmpty)
            throw MangaException('排行榜没有拿到作品，可能当前网络被限制或类型为空。');
          gallery =
              r.galleries[DateTime.now().microsecond % r.galleries.length];
        } else {
          gallery = await EhClient.instance.fetchRandomOnline();
        }
        if (gallery == null) throw MangaException('在线随机没有拿到作品，请检查网络或代理。');
      } else {
        final pool = _selectedPool();
        if (pool == null || pool.galleries.isEmpty)
          throw MangaException('当前卡池是空的，请先导入 TXT / 剪贴板或同步收藏夹。');
        var candidates = List<String>.from(pool.galleries);
        if (snap.shuffleWithoutRepetition) {
          candidates = candidates.where((u) {
            final gid = _gidOf(u);
            return gid != null && !_drawnGids.contains(gid);
          }).toList();
          if (candidates.isEmpty) {
            _drawnGids.clear();
            candidates = List<String>.from(pool.galleries);
          }
        }
        final raw = candidates[DateTime.now().microsecond % candidates.length];
        final m = RegExp(r'/g/(\d+)/([0-9A-Za-z]+)').firstMatch(raw);
        if (m == null) throw MangaException('卡池条目地址无效：$raw');
        final gid = int.parse(m.group(1)!);
        final token = m.group(2)!;
        final base = snap.site.toUpperCase() == 'EX' && snap.isLoggedIn
            ? 'https://exhentai.org'
            : 'https://e-hentai.org';
        gallery = MangaGallery(
          gid: gid,
          token: token,
          title: '随机作品 #$gid',
          galleryUrl: '$base/g/$gid/$token/',
        );
        _drawnGids.add(gid);
      }
      if (!mounted) return;
      setState(() {
        _last = gallery;
        _busy = false;
      });
      await openMangaGallery(context, gallery!);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  Future<void> _startSync({required bool full}) async {
    await _reload();
    await MangaFavoriteSyncService.instance.syncFavorites(full: full);
    await _reload();
    if (!mounted) return;
    final msg = MangaFavoriteSyncService.instance.lastResult;
    if (msg != null && msg.isNotEmpty) _snack(msg);
  }

  Future<void> _showLatestAdded() async {
    final items = await MangaFavoriteSyncService.instance.loadRecentAdded();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: Text('检查最新入库（最近 ${items.length} 条）'),
        content: SizedBox(
          width: 560,
          height: 420,
          child: items.isEmpty
              ? const Center(
                  child: Text('还没有同步记录。完成一次「收藏夹快速识别新增」或「全量识别」后会显示这里。'),
                )
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: Colors.white12),
                  itemBuilder: (_, i) {
                    final it = items[i];
                    final time = (it['time'] ?? '').toString();
                    return ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.favorite_rounded,
                        color: mangaFavMarker,
                        size: 18,
                      ),
                      title: Text(
                        '${it['gid']} · ${it['pool']}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      subtitle: Text(
                        '$time\n${it['url']}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      isThreeLine: true,
                      onTap: () {
                        final raw = (it['url'] ?? '').toString();
                        final m = RegExp(
                          r'/g/(\d+)/([0-9A-Za-z]+)',
                        ).firstMatch(raw);
                        if (m == null) return;
                        Navigator.pop(ctx);
                        openMangaGallery(
                          context,
                          MangaGallery(
                            gid: int.parse(m.group(1)!),
                            token: m.group(2)!,
                            title: '新入库作品 #${m.group(1)}',
                            galleryUrl: raw,
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  List<DropdownMenuItem<int>> _poolMenuItems() {
    return [
      const DropdownMenuItem<int>(
        value: -1,
        child: Text(
          '全部卡池（合并池）',
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13.5),
        ),
      ),
      for (var i = 0; i < _pools.length; i++)
        DropdownMenuItem<int>(
          value: i,
          child: Text(
            '${_pools[i].name} · ${_pools[i].galleries.length} 部',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
    ];
  }

  Widget _sectionTitle(String title, {String? trailing}) {
    return Row(
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
        ),
        const Spacer(),
        if (trailing != null)
          Text(
            trailing,
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.white.withValues(alpha: 0.48),
            ),
          ),
      ],
    );
  }

  Widget _actionBtn({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool primary = false,
  }) {
    if (primary) {
      return FilledButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 44),
          backgroundColor: mangaAccent.withValues(alpha: 0.34),
          foregroundColor: Colors.white,
          disabledBackgroundColor: Colors.white.withValues(alpha: 0.07),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        foregroundColor: Colors.white,
        side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final snap = _snap!;
    final pools = _pools;
    final selected = _selectedPool();
    final sync = MangaFavoriteSyncService.instance;
    final selectedValue = _merged
        ? -1
        : _poolIndex.clamp(0, pools.isEmpty ? 0 : pools.length - 1);

    return AnimatedBuilder(
      animation: sync,
      builder: (context, _) {
        return RefreshIndicator(
          onRefresh: _reload,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MangaHeader(
                  title: '随机抽',
                  subtitle: '本软件独立卡池：支持合并池、TXT/剪贴板导入、收藏夹识别、不重复抽取与排行榜来源。',
                  icon: Icons.casino_rounded,
                  actions: [
                    MangaRoundButton(
                      icon: Icons.refresh_rounded,
                      tooltip: '刷新卡池',
                      onTap: _reload,
                    ),
                  ],
                ),
                if (pools.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: MangaGlassCard(
                      child: Text(
                        '还没有卡池。可以点下方「从 TXT 导入」「新建卡池」，或导入原版 JHenTai 导出的随机池配置。',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.white.withValues(alpha: 0.66),
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                MangaGlassCard(
                  padding: const EdgeInsets.all(20),
                  accent: mangaAccent,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _sectionTitle(
                        '抽取设置',
                        trailing:
                            '不重复抽取：${snap.shuffleWithoutRepetition ? '开' : '关'}',
                      ),
                      const SizedBox(height: 12),
                      SegmentedButton<_DrawSource>(
                        segments: const [
                          ButtonSegment(
                            value: _DrawSource.pool,
                            icon: Icon(Icons.inventory_2_outlined, size: 17),
                            label: Text('卡池'),
                          ),
                          ButtonSegment(
                            value: _DrawSource.site,
                            icon: Icon(Icons.public_rounded, size: 17),
                            label: Text('站点 / 排行榜'),
                          ),
                        ],
                        selected: {_source},
                        onSelectionChanged: (v) =>
                            setState(() => _source = v.first),
                        style: ButtonStyle(
                          foregroundColor: WidgetStateProperty.all(
                            Colors.white,
                          ),
                          side: WidgetStateProperty.all(
                            BorderSide(
                              color: Colors.white.withValues(alpha: 0.20),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_source == _DrawSource.pool)
                        _dropDownBox(
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<int>(
                              value: pools.isEmpty ? null : selectedValue,
                              isExpanded: true,
                              dropdownColor: const Color(0xFF1A2235),
                              iconEnabledColor: Colors.white70,
                              hint: const Text('还没有卡池'),
                              items: pools.isEmpty ? null : _poolMenuItems(),
                              onChanged: _busy || pools.isEmpty
                                  ? null
                                  : (v) {
                                      if (v != null) _selectPoolValue(v);
                                    },
                            ),
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: _dropDownBox(
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: _siteMode,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF1A2235),
                                    iconEnabledColor: Colors.white70,
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'random',
                                        child: Text(
                                          '站点随机',
                                          style: TextStyle(fontSize: 13.5),
                                        ),
                                      ),
                                      DropdownMenuItem(
                                        value: 'toplist',
                                        child: Text(
                                          '按排行榜抽取',
                                          style: TextStyle(fontSize: 13.5),
                                        ),
                                      ),
                                    ],
                                    onChanged: _busy
                                        ? null
                                        : (v) {
                                            if (v != null)
                                              setState(() => _siteMode = v);
                                          },
                                  ),
                                ),
                              ),
                            ),
                            if (_siteMode == 'toplist') ...[
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 3,
                                child: _dropDownBox(
                                  child: DropdownButtonHideUnderline(
                                    child: DropdownButton<String>(
                                      value: _topList,
                                      isExpanded: true,
                                      dropdownColor: const Color(0xFF1A2235),
                                      iconEnabledColor: Colors.white70,
                                      items: const [
                                        DropdownMenuItem(
                                          value: '15',
                                          child: Text(
                                            '24 小时排行',
                                            style: TextStyle(fontSize: 13.5),
                                          ),
                                        ),
                                        DropdownMenuItem(
                                          value: '13',
                                          child: Text(
                                            '2 周排行',
                                            style: TextStyle(fontSize: 13.5),
                                          ),
                                        ),
                                        DropdownMenuItem(
                                          value: '12',
                                          child: Text(
                                            '1 个月排行',
                                            style: TextStyle(fontSize: 13.5),
                                          ),
                                        ),
                                        DropdownMenuItem(
                                          value: '11',
                                          child: Text(
                                            '1 年排行',
                                            style: TextStyle(fontSize: 13.5),
                                          ),
                                        ),
                                        DropdownMenuItem(
                                          value: '10',
                                          child: Text(
                                            '全站排行',
                                            style: TextStyle(fontSize: 13.5),
                                          ),
                                        ),
                                      ],
                                      onChanged: _busy
                                          ? null
                                          : (v) {
                                              if (v != null)
                                                setState(() => _topList = v);
                                            },
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 30,
                                child: Switch(
                                  value: snap.shuffleWithoutRepetition,
                                  onChanged: (v) async {
                                    await JhentaiStore.instance
                                        .updateRandomPoolConfig(
                                          shuffleWithoutRepetition: v,
                                        );
                                    await _reload();
                                  },
                                ),
                              ),
                              const Text(
                                '不重复抽取',
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ],
                          ),
                          Text(
                            '当前卡池：${selected?.galleries.length ?? 0} 部${_source == _DrawSource.pool && snap.shuffleWithoutRepetition ? ' · 本轮已抽 ${_drawnGids.length}' : ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.56),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _actionBtn(
                              icon: _busy
                                  ? Icons.hourglass_top_rounded
                                  : Icons.casino_rounded,
                              label: _busy ? '抽取中…' : '抽一个并打开',
                              primary: true,
                              onTap: _busy ? null : _drawAndOpen,
                            ),
                          ),
                        ],
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        SelectableText(
                          _error!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFFFFB4AB),
                            height: 1.5,
                          ),
                        ),
                      ],
                      if (_last != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          '最近抽到：#${_last!.gid}',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.55),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                MangaGlassCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _sectionTitle(
                        '卡池管理',
                        trailing: '共 ${pools.length} 个普通卡池',
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _actionBtn(
                            icon: Icons.add_rounded,
                            label: '新建池',
                            onTap: _newPool,
                          ),
                          _actionBtn(
                            icon: Icons.drive_file_rename_outline_rounded,
                            label: '重命名',
                            onTap: _renamePool,
                          ),
                          _actionBtn(
                            icon: Icons.delete_outline_rounded,
                            label: '删除',
                            onTap: _deletePool,
                          ),
                          _actionBtn(
                            icon: Icons.file_open_outlined,
                            label: '从 TXT 导入（可多选）',
                            onTap: _importTxt,
                          ),
                          _actionBtn(
                            icon: Icons.content_paste_rounded,
                            label: '从剪贴板导入',
                            onTap: _importClipboard,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          SizedBox(
                            height: 30,
                            child: Switch(
                              value: snap.splitByFile,
                              onChanged: (v) async {
                                await JhentaiStore.instance
                                    .updateRandomPoolConfig(splitByFile: v);
                                await _reload();
                              },
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Expanded(
                            child: Text(
                              '按文件名自动分池（导入 TXT 时每个文件成为一个池）',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 26, color: Colors.white12),
                      _sectionTitle(
                        '收藏夹同步与识别',
                        trailing: '只写回 0-... ~ 9-... 编号卡池',
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _actionBtn(
                            icon: Icons.fact_check_outlined,
                            label: '全量识别',
                            onTap: sync.running
                                ? null
                                : () => _startSync(full: true),
                          ),
                          _actionBtn(
                            icon: Icons.bolt_rounded,
                            label: '收藏夹快速识别新增',
                            onTap: sync.running
                                ? null
                                : () => _startSync(full: false),
                          ),
                          _actionBtn(
                            icon: Icons.new_releases_outlined,
                            label: '检查最新入库',
                            onTap: _showLatestAdded,
                          ),
                          _actionBtn(
                            icon: Icons.casino_rounded,
                            label: '抽一个并打开',
                            onTap: _busy ? null : _drawAndOpen,
                          ),
                        ],
                      ),
                      if (sync.running) ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                sync.progressText.isEmpty
                                    ? '正在识别收藏夹…'
                                    : sync.progressText,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton.icon(
                              onPressed: sync.stopping
                                  ? null
                                  : sync.requestStop,
                              icon: const Icon(
                                Icons.stop_circle_outlined,
                                size: 17,
                              ),
                              label: Text(sync.stopping ? '正在停止…' : '停止'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (sync.lastResult != null &&
                          sync.lastResult!.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SelectableText(
                          sync.lastResult!,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Text(
                        '规则：按 gid 去重、只增不删；「全量识别」完整翻页后才对齐取消收藏（只移除上次由站点同步进来的条目，TXT 本地条目不动）；中断时保留已新增内容且不删除未完成分类。应用每次启动会在后台自动执行一次「收藏夹快速识别新增」。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.55,
                          color: Colors.white.withValues(alpha: 0.46),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _dropDownBox({required Widget child}) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
      ),
      alignment: Alignment.centerLeft,
      child: child,
    );
  }
}

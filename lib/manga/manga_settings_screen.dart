import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'eh_client.dart';
import 'eh_web_login_screen.dart';
import 'manga_block_rules.dart';
import 'manga_highlight.dart';
import 'manga_image_loader.dart';
import 'manga_models.dart';
import 'manga_store.dart';
import 'manga_widgets.dart';

enum _MangaSettingKind {
  account,
  ehStyle,
  style,
  readPreference,
  network,
  preference,
  blockRules,
  mouseWheel,
  advanced,
  security,
  about,
}

/// 阅读器右上角“阅读设置”直接进入的图片/阅读设置页。
/// 复用漫画设置里的完整 JHenTai 对齐阅读项，不再经过设置首页。
class MangaReadSettingsScreen extends StatelessWidget {
  const MangaReadSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const _SettingDetailScaffold(kind: _MangaSettingKind.readPreference);
  }
}

class MangaSettingsScreen extends StatefulWidget {
  const MangaSettingsScreen({super.key});

  @override
  State<MangaSettingsScreen> createState() => _MangaSettingsScreenState();
}

class _MangaSettingsScreenState extends State<MangaSettingsScreen> {
  MangaSettingsSnapshot? _snap;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final snap = await JhentaiStore.instance.loadSnapshot(force: true);
    updateMangaQuickSearchKeywords(snap.config('quickSearch'));
    if (!mounted) return;
    setState(() {
      _snap = snap;
      _loading = false;
    });
  }

  Future<void> _open(_MangaSettingKind kind) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => _SettingDetailScaffold(kind: kind)),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snap;
    final entries = <_SettingEntry>[
      _SettingEntry(
        kind: _MangaSettingKind.account,
        icon: Icons.person_rounded,
        title: '账户',
        subtitle: snap == null
            ? '登录、登出、查看与复制 Cookie'
            : '${snap.userName} · ${snap.isLoggedIn ? '已登录' : '未登录'} · ExHentai',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.ehStyle,
        icon: Icons.public_rounded,
        title: 'ExHentai 设置',
        subtitle: '漫画模块固定使用 ExHentai（里站）· 标题语言与首页样式',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.style,
        icon: Icons.dashboard_customize_outlined,
        title: '样式设置',
        subtitle: snap == null
            ? '缩略图列数（含 1 列单列大图）与布局'
            : '详情页缩略图 ${snap.detailThumbnailColumns} 列 · 列表模式 ${snap.intOf('styleSetting', 'listMode')}',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.readPreference,
        icon: Icons.chrome_reader_mode_outlined,
        title: '阅读设置',
        subtitle: '阅读方向、图片间距、预加载、自动翻页等原版全部阅读项',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.network,
        icon: Icons.wifi_tethering_rounded,
        title: '网络设置',
        subtitle: snap == null
            ? '代理地址（留空=系统代理）、按域名代理、缓存时间与并发；自定义代理不可用时自动回退系统代理'
            : '代理：${snap.proxyAddress.isEmpty ? '跟随系统' : snap.proxyAddress}（失效时自动回退系统代理） · 图片并发 ${snap.imageConcurrency}',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.preference,
        icon: Icons.tune_rounded,
        title: '偏好设置',
        subtitle: '评论、默认收藏夹、内置用户屏蔽名单、浏览位置、收藏自动入池',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.blockRules,
        icon: Icons.block_rounded,
        title: '屏蔽规则',
        subtitle: snap == null
            ? '查看与编辑本软件独立规则库'
            : '共 ${snap.blockRules.length} 条规则',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.mouseWheel,
        icon: Icons.mouse_outlined,
        title: '鼠标滚轮',
        subtitle: snap == null
            ? '滚轮翻页速度'
            : '当前速度 ${snap.doubleOf('mouseSetting', 'wheelScrollSpeed', fallback: 1.0).toStringAsFixed(1)}x',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.advanced,
        icon: Icons.import_export_rounded,
        title: '高级',
        subtitle: '导入 / 导出数据（兼容 JHenTai 导出文件）、日志与无图模式',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.security,
        icon: Icons.shield_outlined,
        title: '安全',
        subtitle: '模糊遮罩、应用锁、后台恢复验证与相册隐藏',
      ),
      _SettingEntry(
        kind: _MangaSettingKind.about,
        icon: Icons.info_outline_rounded,
        title: '关于',
        subtitle: '独立数据库、JHenTai 数据迁移与导入说明',
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Row(
                children: [
                  MangaRoundButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: '返回我的',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '漫画设置',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '功能逐项对照原版 JHenTai · 数据保存在本软件独立数据库',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.white54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  MangaRoundButton(
                    icon: Icons.refresh_rounded,
                    tooltip: '重新读取本软件配置',
                    busy: _loading,
                    onTap: _load,
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading && snap == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
                      children: [
                        if (snap != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: MangaGlassCard(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Icon(
                                    snap.dbAvailable
                                        ? Icons.verified_user_outlined
                                        : Icons.warning_amber_rounded,
                                    color: snap.dbAvailable
                                        ? const Color(0xFF6FE3B0)
                                        : const Color(0xFFFFC46B),
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      snap.migratedFromLegacy
                                          ? '首次启动已把旧 JHenTai 数据复制迁移到本软件独立数据库；此后不再读取或写入 JHenTai 文件。'
                                          : '本软件使用独立数据库（${snap.dbPath.split(Platform.pathSeparator).last}），不需要设备上安装 JHenTai。',
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.5,
                                        color: Colors.white.withValues(
                                          alpha: 0.66,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        for (final e in entries)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _SettingEntryCard(
                              entry: e,
                              onTap: () => _open(e.kind),
                            ),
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

class _SettingEntry {
  const _SettingEntry({
    required this.kind,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final _MangaSettingKind kind;
  final IconData icon;
  final String title;
  final String subtitle;
}

class _SettingEntryCard extends StatelessWidget {
  const _SettingEntryCard({required this.entry, required this.onTap});

  final _SettingEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: MangaGlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: mangaAccent.withValues(alpha: 0.16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: Icon(entry.icon, color: Colors.white, size: 21),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      entry.subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 子页面骨架
// ---------------------------------------------------------------------------

class _SettingDetailScaffold extends StatefulWidget {
  const _SettingDetailScaffold({required this.kind});

  final _MangaSettingKind kind;

  @override
  State<_SettingDetailScaffold> createState() => _SettingDetailScaffoldState();
}

class _SettingDetailScaffoldState extends State<_SettingDetailScaffold> {
  MangaSettingsSnapshot? _snap;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final snap = await JhentaiStore.instance.loadSnapshot(force: true);
    if (!mounted) return;
    setState(() {
      _snap = snap;
      _loading = false;
    });
  }

  String get _title => switch (widget.kind) {
    _MangaSettingKind.account => '账户',
    _MangaSettingKind.ehStyle => 'EH 设置',
    _MangaSettingKind.style => '样式设置',
    _MangaSettingKind.readPreference => '阅读设置',
    _MangaSettingKind.network => '网络设置',
    _MangaSettingKind.preference => '偏好设置',
    _MangaSettingKind.blockRules => '屏蔽规则',
    _MangaSettingKind.mouseWheel => '鼠标滚轮',
    _MangaSettingKind.advanced => '高级',
    _MangaSettingKind.security => '安全',
    _MangaSettingKind.about => '关于',
  };

  @override
  Widget build(BuildContext context) {
    final snap = _snap;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                children: [
                  MangaRoundButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: '返回',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _title,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  MangaRoundButton(
                    icon: Icons.refresh_rounded,
                    tooltip: '刷新',
                    busy: _loading,
                    onTap: _load,
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading && snap == null
                  ? const Center(child: CircularProgressIndicator())
                  : snap == null
                  ? const MangaEmptyView(title: '无法读取设置', message: '请稍后重试。')
                  : ListView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 60),
                      children: [_buildBody(snap, _load)],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    MangaSettingsSnapshot snap,
    Future<void> Function() reload,
  ) {
    switch (widget.kind) {
      case _MangaSettingKind.account:
        return _AccountView(snap: snap, reload: reload);
      case _MangaSettingKind.ehStyle:
        return _EhSettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.style:
        return _StyleSettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.readPreference:
        return _ReadSettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.network:
        return _NetworkSettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.preference:
        return _PreferenceSettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.blockRules:
        return _BlockRulesView(snap: snap, reload: reload);
      case _MangaSettingKind.mouseWheel:
        return _MouseSettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.advanced:
        return _AdvancedSettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.security:
        return _SecuritySettingsView(snap: snap, reload: reload);
      case _MangaSettingKind.about:
        return _AboutView(snap: snap);
    }
  }
}

const List<({int value, String label})> _listModeOptions = [
  (value: 0, label: '列表（无标签）'),
  (value: 1, label: '列表（含标签）'),
  (value: 2, label: '瀑布流 · 小'),
  (value: 3, label: '瀑布流 · 大'),
  (value: 4, label: '平铺'),
  (value: 5, label: '平铺（无标签）'),
  (value: 6, label: '瀑布流 · 中'),
];

const List<({int value, String label})> _layoutModeOptions = [
  (value: 0, label: '手机布局（mobile）'),
  (value: 1, label: '平板布局（tablet）'),
  (value: 2, label: '桌面布局（desktop）'),
  (value: 3, label: '手机布局 V2（mobileV2）'),
  (value: 4, label: '平板布局 V2（tabletV2）'),
];

const List<({int value, String label})> _readDirectionOptions = [
  (value: 0, label: '从上到下列表（top2bottomList）'),
  (value: 1, label: '从左到右单页（left2rightSinglePage）'),
  (value: 2, label: '从左到右单页适应宽度'),
  (value: 3, label: '从左到右双列'),
  (value: 4, label: '从左到右列表'),
  (value: 5, label: '从右到左单页（right2leftSinglePage）'),
  (value: 6, label: '从右到左单页适应宽度'),
  (value: 7, label: '从右到左双列'),
  (value: 8, label: '从右到左列表'),
];

Future<void> _updateField(
  String configKey,
  String field,
  Object? value,
  Future<void> Function() reload,
) async {
  await JhentaiStore.instance.updateConfigField(configKey, field, value);
  await EhClient.instance.refreshSettings();
  await reload();
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.children,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: MangaGlassCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                if (trailing != null)
                  Text(
                    trailing!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.48),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    hint!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.46),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.hint,
  });

  final String label;
  final T value;
  final List<({T value, String label})> options;
  final ValueChanged<T> onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final hasValue = options.any((o) => o.value == value);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    hint!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.46),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            constraints: const BoxConstraints(minWidth: 130, maxWidth: 210),
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                value: hasValue ? value : null,
                isExpanded: true,
                dropdownColor: const Color(0xFF1A2235),
                iconEnabledColor: Colors.white70,
                style: const TextStyle(fontSize: 12.5, color: Colors.white),
                hint: Text(
                  hasValue ? '' : '默认/未设置',
                  style: const TextStyle(fontSize: 12.5, color: Colors.white54),
                ),
                items: [
                  for (final o in options)
                    DropdownMenuItem<T>(
                      value: o.value,
                      child: Text(
                        o.label,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) onChanged(v);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepperRow extends StatelessWidget {
  const _StepperRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.step = 1,
    this.hint,
  });

  final String label;
  final num value;
  final num min;
  final num max;
  final num step;
  final ValueChanged<num> onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final isDouble =
        value is double && step is double && step != step.roundToDouble();
    final shown = value is double && value != value.roundToDouble()
        ? value.toStringAsFixed(1)
        : value.round().toString();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    hint!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.46),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: value > min
                ? () => onChanged(
                    isDouble
                        ? (value - step).clamp(min, max)
                        : (value - step).round().clamp(min, max),
                  )
                : null,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 21),
          ),
          SizedBox(
            width: 52,
            child: Text(
              shown,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: value < max
                ? () => onChanged(
                    isDouble
                        ? (value + step).clamp(min, max)
                        : (value + step).round().clamp(min, max),
                  )
                : null,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 21),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 账户
// ---------------------------------------------------------------------------

class _AccountView extends StatefulWidget {
  const _AccountView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  @override
  State<_AccountView> createState() => _AccountViewState();
}

class _AccountViewState extends State<_AccountView> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _passwordBusy = false;
  bool _quickBusy = false;
  String? _msg;
  String? _quickMsg;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_passwordBusy) return;
    final u = _user.text.trim();
    final p = _pass.text;
    if (u.isEmpty || p.isEmpty) {
      setState(() => _msg = '请输入用户名和密码。');
      return;
    }
    setState(() {
      _passwordBusy = true;
      _msg = null;
    });
    try {
      final r = await EhClient.instance.login(u, p);
      _pass.clear();
      await widget.reload();
      if (!mounted) return;
      setState(() {
        _passwordBusy = false;
        _msg = r;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _passwordBusy = false;
        _msg = e.toString();
      });
    }
  }

  Future<void> _loginFromClipboard() async {
    if (_quickBusy) return;
    setState(() {
      _quickBusy = true;
      _quickMsg = null;
    });
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty) {
        throw MangaException('剪贴板为空：请先复制浏览器里 ExHentai 的完整 Cookie。');
      }
      final r = await EhClient.instance.loginWithCookies(text);
      await widget.reload();
      if (!mounted) return;
      setState(() {
        _quickBusy = false;
        _quickMsg = r;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _quickBusy = false;
        _quickMsg = e.toString();
      });
    }
  }

  Future<void> _loginViaWeb() async {
    if (_quickBusy) return;
    setState(() => _quickMsg = null);
    final cookie = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const EhWebLoginScreen()));
    if (!mounted) return;
    if (cookie == null || cookie.trim().isEmpty) {
      return;
    }
    setState(() {
      _quickBusy = true;
      _quickMsg = '已获取网页登录 Cookie，正在保存…';
    });
    try {
      final r = await EhClient.instance.loginWithCookies(cookie);
      await widget.reload();
      if (!mounted) return;
      setState(() {
        _quickBusy = false;
        _quickMsg = r;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _quickBusy = false;
        _quickMsg = e.toString();
      });
    }
  }

  Future<void> _refreshExSession() async {
    if (_quickBusy) return;
    setState(() {
      _quickBusy = true;
      _quickMsg = '正在向 exhentai.org 刷新并验证里站凭证…';
    });
    try {
      final r = await EhClient.instance.refreshExSession();
      await widget.reload();
      if (!mounted) return;
      setState(() {
        _quickBusy = false;
        _quickMsg = r;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _quickBusy = false;
        _quickMsg = e.toString();
      });
    }
  }

  Future<void> _logout() async {
    if (_quickBusy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: const Text('退出登录？'),
        content: const Text('会清除本软件独立数据库中保存的 ExHentai Cookie 与账户名，不影响其他软件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _quickBusy = true);
    await JhentaiStore.instance.logout();
    await EhClient.instance.refreshSettings();
    await widget.reload();
    if (!mounted) return;
    setState(() {
      _quickBusy = false;
      _msg = null;
      _quickMsg = '已退出登录。';
    });
  }

  bool _isSuccessMessage(String? msg) {
    if (msg == null) return false;
    return msg.startsWith('已登录') ||
        msg.contains('ExHentai 登录有效') ||
        msg.contains('已退出') ||
        msg.contains('已复制') ||
        msg.contains('已获取') ||
        msg.contains('已保存');
  }

  Widget _messageText(String? msg) {
    if (msg == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SelectableText(
        msg,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.5,
          color: _isSuccessMessage(msg)
              ? const Color(0xFF7CE3B0)
              : const Color(0xFFFFB4AB),
        ),
      ),
    );
  }

  Future<void> _showCookie() async {
    final cookie = widget.snap.cookiesHeader;
    if (cookie.isEmpty) {
      setState(() => _quickMsg = '当前没有保存的 Cookie。');
      return;
    }
    var obscure = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: const Color(0xFF1B2030),
          title: const Text('ExHentai Cookie'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '仅保存在本软件独立数据库中，请勿分享给他人。',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 220),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      obscure
                          ? cookie
                                .split(';')
                                .map(
                                  (e) => '${e.trim().split('=').first}=••••••',
                                )
                                .join('; ')
                          : cookie,
                      style: const TextStyle(fontSize: 12, height: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                TextButton.icon(
                  onPressed: () => setDlg(() => obscure = !obscure),
                  icon: Icon(
                    obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 17,
                  ),
                  label: Text(obscure ? '显示完整 Cookie' : '隐藏 Cookie'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: cookie));
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) setState(() => _quickMsg = 'Cookie 已复制到剪贴板。');
              },
              icon: const Icon(Icons.copy_rounded, size: 17),
              label: const Text('复制 Cookie'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.snap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionCard(
          title: '登录状态',
          trailing: snap.isLoggedIn ? '已登录' : '未登录',
          children: [
            Text(
              '账户：${snap.userName}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              snap.isLoggedIn
                  ? 'UID：${snap.memberId.isEmpty ? '—' : snap.memberId} · 站点：ExHentai（里站）${snap.hasValidIgneousCookie ? ' · igneous 有效' : ' · 缺少有效 igneous，请点下方「刷新 ExHentai 凭证」'}'
                  : '在本软件内登录 ExHentai 即可查看收藏、关注并同步收藏夹到随机卡池。',
              style: TextStyle(
                fontSize: 12.5,
                color: Colors.white.withValues(alpha: 0.58),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _showCookie,
                  icon: const Icon(Icons.key_rounded, size: 18),
                  label: const Text('查看 / 复制 Cookie'),
                ),
                if (snap.isLoggedIn)
                  OutlinedButton.icon(
                    onPressed: _quickBusy ? null : _refreshExSession,
                    icon: const Icon(Icons.sync_rounded, size: 18),
                    label: const Text('刷新 ExHentai 凭证'),
                  ),
                if (snap.isLoggedIn)
                  OutlinedButton.icon(
                    onPressed: _quickBusy ? null : _logout,
                    icon: const Icon(Icons.logout_rounded, size: 18),
                    label: const Text('退出登录'),
                  ),
              ],
            ),
          ],
        ),
        _SectionCard(
          title: '快捷登录（手机端推荐）',
          children: [
            const Text(
              '账号密码登录在手机网络下可能被 Cloudflare 或握手问题拦截，可以直接用下面两种方式：',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: Colors.white60,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _quickBusy ? null : _loginFromClipboard,
                  icon: _quickBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('从剪贴板导入 Cookie'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _quickBusy ? null : _loginViaWeb,
                  icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                  label: const Text('打开网页登录'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              '网页登录：在软件内完成官方账户登录后，不再跳转表站或里站网页，由软件直接向 exhentai.org 获取 igneous 并验证里站画廊；如遇 Cloudflare 请手动完成一次验证。\n'
              '剪贴板登录：先在浏览器登录 ExHentai，再复制完整 Cookie（需包含 ipb_member_id、ipb_pass_hash；缺少 igneous 时软件会自动向 exhentai.org 刷新）；也支持 Cookie-Editor 导出的 JSON。',
              style: TextStyle(
                fontSize: 12,
                height: 1.55,
                color: Colors.white54,
              ),
            ),
            _messageText(_quickMsg),
          ],
        ),
        _SectionCard(
          title: '账号密码登录（备用）',
          children: [
            const Text(
              '直接使用 ExHentai 官方论坛账号密码登录（ExHentai 没有独立密码接口，认证仍走官方 forums.e-hentai.org，但后续只访问和验证 exhentai.org）。Cookie 只保存在本软件自己的数据库。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: Colors.white60,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _user,
              decoration: const InputDecoration(
                labelText: '用户名',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pass,
              obscureText: true,
              onSubmitted: (_) => _login(),
              decoration: const InputDecoration(
                labelText: '密码',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _passwordBusy ? null : _login,
              icon: _passwordBusy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login_rounded, size: 18),
              label: Text(_passwordBusy ? '正在登录…' : '登录'),
            ),
            _messageText(_msg),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// EH 设置
// ---------------------------------------------------------------------------

class _EhSettingsView extends StatelessWidget {
  const _EhSettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  Future<void> _openExternal(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('无法打开浏览器：$url')));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('无法打开浏览器：$url')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final siteBase = 'https://exhentai.org';
    final siteConfigUrl = '$siteBase/uconfig.php';
    final myTagsUrl = '$siteBase/mytags';
    return Column(
      children: [
        _SectionCard(
          title: 'ExHentai（里站）',
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                '本软件漫画模块固定只访问 ExHentai 里站（https://exhentai.org），不会回落到 E-Hentai 表站，也不再提供站点切换或 redirect2Eh。'
                '账户密码认证仍走官方 forums.e-hentai.org（ExHentai 没有独立登录接口），完成后由软件向 exhentai.org 获取 igneous 并验证里站访问。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: Colors.white60,
                ),
              ),
            ),
            Text(
              '当前凭证：${snap.isLoggedIn ? (snap.hasValidIgneousCookie ? '已登录，igneous 有效' : '已登录，但缺少有效 igneous（请在账户页点「刷新 ExHentai 凭证」）') : '未登录'}',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        _SectionCard(
          title: 'ExHentai 站点设置',
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                '在外部浏览器打开 ExHentai 里站的站点设置与 My Tags。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: Colors.white60,
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _openExternal(context, siteConfigUrl),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('打开 ExHentai 站点设置'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _openExternal(context, myTagsUrl),
              icon: const Icon(Icons.sell_outlined, size: 18),
              label: const Text('打开 My Tags（我的标签）'),
            ),
          ],
        ),
        _SectionCard(
          title: '标题与首页样式',
          children: [
            _ToggleRow(
              label: '优先显示日文标题',
              value: snap.preferJapaneseTitle,
              onChanged: (v) =>
                  _updateField('siteSetting', 'preferJapaneseTitle', v, reload),
            ),
            _ToggleRow(
              label: '使用大缩略图',
              value: snap.isLargeThumbnail,
              onChanged: (v) =>
                  _updateField('siteSetting', 'isLargeThumbnail', v, reload),
            ),
            _ChoiceRow<int>(
              label: '首页显示类型',
              value: snap.intOf('siteSetting', 'frontPageDisplayType'),
              options: const [
                (value: 0, label: '默认'),
                (value: 1, label: '简洁'),
                (value: 2, label: '紧凑'),
              ],
              onChanged: (v) => _updateField(
                'siteSetting',
                'frontPageDisplayType',
                v,
                reload,
              ),
            ),
            _StepperRow(
              label: '缩略图每行数量',
              value: snap.intOf('siteSetting', 'thumbnailRows', fallback: 4),
              min: 1,
              max: 12,
              onChanged: (v) => _updateField(
                'siteSetting',
                'thumbnailRows',
                v.toInt(),
                reload,
              ),
            ),
            _StepperRow(
              label: '每页缩略图数量',
              value: snap.intOf(
                'siteSetting',
                'thumbnailsCountPerPage',
                fallback: 20,
              ),
              min: 5,
              max: 100,
              step: 5,
              onChanged: (v) => _updateField(
                'siteSetting',
                'thumbnailsCountPerPage',
                v.toInt(),
                reload,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 样式设置
// ---------------------------------------------------------------------------

class _StyleSettingsView extends StatelessWidget {
  const _StyleSettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final detailCols = snap.detailThumbnailColumns;
    final waterfallCols = snap
        .intOf('styleSetting', 'crossAxisCountInWaterFallFlow', fallback: 2)
        .clamp(1, 6)
        .toInt();
    final listMode = snap.intOf('styleSetting', 'listMode');
    final layout = snap.intOf('styleSetting', 'layout');
    final themeMode = snap.intOf('styleSetting', 'themeMode');
    return Column(
      children: [
        _SectionCard(
          title: '主题',
          children: [
            _ChoiceRow<int>(
              label: '主题模式',
              value: themeMode,
              options: const [
                (value: 0, label: '跟随系统'),
                (value: 1, label: '浅色'),
                (value: 2, label: '深色'),
              ],
              onChanged: (v) =>
                  _updateField('styleSetting', 'themeMode', v, reload),
            ),
          ],
        ),
        _SectionCard(
          title: '详情页缩略图',
          children: [
            _ChoiceRow<int>(
              label: '详情页缩略图列数',
              hint: '1 列 = 单列大图（只用站点缩略图，不加载原图）；列数支持 1~6。',
              value: detailCols,
              options: const [
                (value: 1, label: '1 列（单列大图）'),
                (value: 2, label: '2 列'),
                (value: 3, label: '3 列'),
                (value: 4, label: '4 列'),
                (value: 5, label: '5 列'),
                (value: 6, label: '6 列'),
              ],
              onChanged: (v) async {
                await JhentaiStore.instance.updateConfigFields('styleSetting', {
                  'crossAxisCountInDetailPage': v,
                  'thumbnailSingleColumn': v == 1,
                });
                await reload();
              },
            ),
          ],
        ),
        _SectionCard(
          title: '列表与布局',
          children: [
            _ChoiceRow<int>(
              label: '瀑布流列数（窄屏/手机）',
              value: waterfallCols,
              options: const [
                (value: 1, label: '1 列'),
                (value: 2, label: '2 列'),
                (value: 3, label: '3 列'),
                (value: 4, label: '4 列'),
                (value: 5, label: '5 列'),
                (value: 6, label: '6 列'),
              ],
              onChanged: (v) => _updateField(
                'styleSetting',
                'crossAxisCountInWaterFallFlow',
                v,
                reload,
              ),
            ),
            _ChoiceRow<int>(
              label: '列表显示模式',
              value: listMode,
              options: _listModeOptions,
              onChanged: (v) =>
                  _updateField('styleSetting', 'listMode', v, reload),
            ),
            _ChoiceRow<int>(
              label: '整体布局',
              value: layout,
              options: _layoutModeOptions,
              onChanged: (v) =>
                  _updateField('styleSetting', 'layout', v, reload),
            ),
            _ToggleRow(
              label: '布局跟随屏幕方向（layoutFollowOrientation）',
              value: snap.boolOf('styleSetting', 'layoutFollowOrientation'),
              onChanged: (v) => _updateField(
                'styleSetting',
                'layoutFollowOrientation',
                v,
                reload,
              ),
            ),
            _ChoiceRow<int>(
              label: '竖屏布局',
              value: snap.intOf('styleSetting', 'portraitLayout', fallback: 3),
              options: _layoutModeOptions,
              onChanged: (v) =>
                  _updateField('styleSetting', 'portraitLayout', v, reload),
            ),
            _ChoiceRow<int>(
              label: '横屏布局',
              value: snap.intOf('styleSetting', 'landscapeLayout', fallback: 2),
              options: _layoutModeOptions,
              onChanged: (v) =>
                  _updateField('styleSetting', 'landscapeLayout', v, reload),
            ),
            _ChoiceRow<int>(
              label: '下载页分组列数',
              value: snap
                  .intOf(
                    'styleSetting',
                    'crossAxisCountInGridDownloadPageForGroup',
                    fallback: 2,
                  )
                  .clamp(1, 6)
                  .toInt(),
              options: const [
                (value: 1, label: '1 列'),
                (value: 2, label: '2 列'),
                (value: 3, label: '3 列'),
                (value: 4, label: '4 列'),
                (value: 5, label: '5 列'),
                (value: 6, label: '6 列'),
              ],
              onChanged: (v) => _updateField(
                'styleSetting',
                'crossAxisCountInGridDownloadPageForGroup',
                v,
                reload,
              ),
            ),
            _ChoiceRow<int>(
              label: '下载页画廊列数',
              value: snap
                  .intOf(
                    'styleSetting',
                    'crossAxisCountInGridDownloadPageForGallery',
                    fallback: 5,
                  )
                  .clamp(1, 6)
                  .toInt(),
              options: const [
                (value: 1, label: '1 列'),
                (value: 2, label: '2 列'),
                (value: 3, label: '3 列'),
                (value: 4, label: '4 列'),
                (value: 5, label: '5 列'),
                (value: 6, label: '6 列'),
              ],
              onChanged: (v) => _updateField(
                'styleSetting',
                'crossAxisCountInGridDownloadPageForGallery',
                v,
                reload,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 阅读设置
// ---------------------------------------------------------------------------

class _ReadSettingsView extends StatelessWidget {
  const _ReadSettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  bool _b(String f, {bool def = false}) =>
      snap.boolOf('readSetting', f, fallback: def);
  int _i(String f, {int def = 0}) =>
      snap.intOf('readSetting', f, fallback: def);
  double _d(String f, {double def = 0}) =>
      snap.doubleOf('readSetting', f, fallback: def);
  Future<void> _set(String f, Object? v) =>
      _updateField('readSetting', f, v, reload);

  Widget _toggle(
    String field,
    String label, {
    String? hint,
    bool def = false,
  }) => _ToggleRow(
    label: label,
    hint: hint,
    value: _b(field, def: def),
    onChanged: (v) => _set(field, v),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _SectionCard(
          title: '翻页与方向',
          children: [
            _ChoiceRow<int>(
              label: '阅读方向',
              value: _i('readDirection'),
              options: _readDirectionOptions,
              onChanged: (v) => _set('readDirection', v),
            ),
            _ChoiceRow<int>(
              label: '翻页模式',
              value: _i('turnPageMode'),
              options: const [
                (value: 0, label: '按图片翻页（image）'),
                (value: 1, label: '按屏幕翻页（screen）'),
                (value: 2, label: '自适应（adaptive）'),
              ],
              onChanged: (v) => _set('turnPageMode', v),
            ),
            _ChoiceRow<int>(
              label: '屏幕方向',
              value: _i('deviceDirection'),
              options: const [
                (value: 0, label: '跟随系统'),
                (value: 1, label: '横屏'),
                (value: 2, label: '竖屏'),
              ],
              onChanged: (v) => _set('deviceDirection', v),
            ),
            _StepperRow(
              label: '图片间距',
              value: _i('imageSpace', def: 10),
              min: 0,
              max: 50,
              onChanged: (v) => _set('imageSpace', v.toInt()),
            ),
            _toggle('showScrollBar', '显示滚动条', def: true),
            _toggle('showStatusInfo', '显示状态信息', def: true),
            _toggle('enableBottomMenu', '启用底部菜单', def: true),
            _toggle('enableMaxImageKilobyte', '图片压缩（超过体积上限时压缩）'),
            if (_b('enableMaxImageKilobyte'))
              _StepperRow(
                label: '图片体积上限（KB）',
                value: _i('maxImageKilobyte', def: 100),
                min: 10,
                max: 2048,
                step: 10,
                onChanged: (v) => _set('maxImageKilobyte', v.toInt()),
              ),
            _toggle('enableImmersiveMode', '沉浸式阅读'),
            _toggle('keepScreenAwakeWhenReading', '阅读时保持屏幕常亮', def: true),
            _toggle('enableCustomReadBrightness', '自定义阅读亮度'),
            if (_b('enableCustomReadBrightness'))
              _StepperRow(
                label: '自定义亮度（0~100）',
                value: _d('customBrightness', def: 50),
                min: 0,
                max: 100,
                step: 5,
                onChanged: (v) => _set('customBrightness', v.round()),
              ),
          ],
        ),
        _SectionCard(
          title: '缩略图与自动翻页',
          children: [
            _toggle('showThumbnails', '显示缩略图', def: true),
            _toggle('enableAutoSwitchGallery', '自动切换下一部作品'),
            if (_b('enableAutoSwitchGallery')) ...[
              _StepperRow(
                label: '自动切换间隔',
                value: _d('autoModeInterval', def: 0.5),
                min: 0.1,
                max: 60.0,
                step: 0.1,
                onChanged: (v) => _set(
                  'autoModeInterval',
                  double.parse(v.toStringAsFixed(1)),
                ),
              ),
              _ChoiceRow<int>(
                label: '自动模式样式',
                value: _i('autoModeStyle'),
                options: const [
                  (value: 0, label: '滚动（scroll）'),
                  (value: 1, label: '翻页（turnPage）'),
                ],
                onChanged: (v) => _set('autoModeStyle', v),
              ),
            ],
            _toggle('displayFirstPageAlone', '竖屏首页单独显示'),
            _toggle('portraitDisplayFirstPageAlone', '竖屏时首页单独显示', def: true),
            _toggle('landscapeDisplayFirstPageAlone', '横屏时首页单独显示', def: true),
          ],
        ),
        _SectionCard(
          title: '手势与触控',
          children: [
            _toggle('enableDoubleTapToScaleUp', '双击放大', def: true),
            _toggle('enableTapDragToScaleUp', '点击拖动放大', def: true),
            _toggle('enablePageTurnByVolumeKeys', '音量键翻页'),
            _toggle('enablePageTurnAnime', '翻页动画', def: true),
            _toggle('notchOptimization', '刘海屏优化'),
          ],
        ),
        _SectionCard(
          title: '预加载',
          children: [
            _StepperRow(
              label: '在线预加载距离',
              value: _i('preloadDistance', def: 3),
              min: 0,
              max: 20,
              hint: '提前加载当前页之后多少页。',
              onChanged: (v) => _set('preloadDistance', v.toInt()),
            ),
            _StepperRow(
              label: '本地预加载距离',
              value: _i('preloadDistanceLocal', def: 3),
              min: 0,
              max: 20,
              onChanged: (v) => _set('preloadDistanceLocal', v.toInt()),
            ),
            _StepperRow(
              label: '在线预加载页数',
              value: _i('preloadPageCount', def: 5),
              min: 1,
              max: 20,
              onChanged: (v) => _set('preloadPageCount', v.toInt()),
            ),
            _StepperRow(
              label: '本地预加载页数',
              value: _i('preloadPageCountLocal', def: 5),
              min: 1,
              max: 20,
              onChanged: (v) => _set('preloadPageCountLocal', v.toInt()),
            ),
          ],
        ),
        _SectionCard(
          title: '高级阅读选项',
          children: [
            _ToggleRow(
              label: '自动检测条漫（Webtoon）',
              value: _b('autoDetectWebtoon', def: true),
              onChanged: (v) => _set('autoDetectWebtoon', v),
            ),
            _ToggleRow(
              label: '竖屏/横屏使用不同阅读方向',
              value: _b('enableOrientationSpecificReadDirection'),
              onChanged: (v) =>
                  _set('enableOrientationSpecificReadDirection', v),
            ),
            _ChoiceRow<int>(
              label: '竖屏阅读方向',
              value: _i('portraitReadDirection'),
              options: _readDirectionOptions,
              onChanged: (v) => _set('portraitReadDirection', v),
            ),
            _ChoiceRow<int>(
              label: '横屏阅读方向',
              value: _i('landscapeReadDirection'),
              options: _readDirectionOptions,
              onChanged: (v) => _set('landscapeReadDirection', v),
            ),
            _StepperRow(
              label: '图片区域宽度比例（%）',
              value: _d('imageRegionWidthRatio', def: 100),
              min: 30,
              max: 100,
              step: 5,
              onChanged: (v) => _set('imageRegionWidthRatio', v.round()),
            ),
            _StepperRow(
              label: '竖屏图片区域宽度比例（%）',
              value: _d('portraitImageRegionWidthRatio', def: 100),
              min: 30,
              max: 100,
              step: 5,
              onChanged: (v) =>
                  _set('portraitImageRegionWidthRatio', v.round()),
            ),
            _StepperRow(
              label: '横屏图片区域宽度比例（%）',
              value: _d('landscapeImageRegionWidthRatio', def: 100),
              min: 30,
              max: 100,
              step: 5,
              onChanged: (v) =>
                  _set('landscapeImageRegionWidthRatio', v.round()),
            ),
            _ToggleRow(
              label: '使用第三方阅读器',
              value: _b('useThirdPartyViewer'),
              onChanged: (v) => _set('useThirdPartyViewer', v),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 网络设置
// ---------------------------------------------------------------------------

class _NetworkSettingsView extends StatefulWidget {
  const _NetworkSettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  @override
  State<_NetworkSettingsView> createState() => _NetworkSettingsViewState();
}

class _NetworkSettingsViewState extends State<_NetworkSettingsView> {
  late final TextEditingController _proxy;
  late final TextEditingController _pageCacheMin;
  late final TextEditingController _imageCacheDays;
  late final TextEditingController _connectSec;
  late final TextEditingController _receiveSec;
  final _concurrency = TextEditingController();
  bool _saving = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    final n = widget.snap.config('networkSetting');
    _proxy = TextEditingController(text: (n['proxyAddress'] ?? '').toString());
    _pageCacheMin = TextEditingController(
      text: ((widget.snap.pageCacheMaxAgeMs / 60000).round()).toString(),
    );
    _imageCacheDays = TextEditingController(
      text: (widget.snap.imageCacheExpireMs / 86400000).toStringAsFixed(1),
    );
    _connectSec = TextEditingController(
      text: ((widget.snap.connectTimeoutMs) / 1000).round().toString(),
    );
    _receiveSec = TextEditingController(
      text: ((widget.snap.receiveTimeoutMs) / 1000).round().toString(),
    );
    _concurrency.text = '${widget.snap.imageConcurrency}';
  }

  @override
  void dispose() {
    _proxy.dispose();
    _pageCacheMin.dispose();
    _imageCacheDays.dispose();
    _connectSec.dispose();
    _receiveSec.dispose();
    _concurrency.dispose();
    super.dispose();
  }

  int _intOf(TextEditingController c, int fallback, int min, int max) {
    final v = int.tryParse(c.text.trim()) ?? fallback;
    return v.clamp(min, max);
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _msg = null;
    });
    final pageMin = _intOf(_pageCacheMin, 60, 1, 10080);
    final imageDays = (double.tryParse(_imageCacheDays.text.trim()) ?? 7).clamp(
      0.1,
      3650.0,
    );
    final connect = _intOf(_connectSec, 20, 3, 60);
    final receive = _intOf(_receiveSec, 30, 5, 120);
    final conc = _intOf(_concurrency, 8, 1, 32);
    await JhentaiStore.instance.updateConfigFields('networkSetting', {
      'proxyAddress': _proxy.text.trim(),
      'pageCacheMaxAge': pageMin * 60000,
      'cacheImageExpireDuration': (imageDays * 86400000).round(),
      'connectTimeout': connect * 1000,
      'receiveTimeout': receive * 1000,
      'imageConcurrency': conc,
    });
    await EhClient.instance.refreshSettings();
    await widget.reload();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _msg = '网络设置已保存，新的请求会立即使用这些设置（自定义代理失效时自动回退系统代理）。';
    });
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.snap;
    return Column(
      children: [
        _SectionCard(
          title: '代理服务器',
          children: [
            const Text(
              '代理服务器地址：留空表示使用系统代理（Windows 系统代理 / 环境变量）；填写后优先使用自定义代理，例如 127.0.0.1:7897。自定义代理端口不可用时自动回退到当前系统代理，不会直接掉到直连。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.55,
                color: Colors.white60,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _proxy,
              decoration: const InputDecoration(
                labelText: '代理服务器地址（host:port）',
                hintText: '留空 = 系统代理',
                prefixIcon: Icon(Icons.lan_outlined, size: 19),
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            _ToggleRow(
              label: '是否按域名自动选择代理',
              hint: '开启后，ExHentai 与图片域名走代理，其他请求直连。',
              value: snap.perHostProxyRouting,
              onChanged: (v) => _updateField(
                'networkSetting',
                'perHostProxyRouting',
                v,
                widget.reload,
              ),
            ),
            _ToggleRow(
              label: '启用域前置（Domain Fronting）',
              hint: '对应原版 networkSetting.enableDomainFronting。',
              value: snap.boolOf('networkSetting', 'enableDomainFronting'),
              onChanged: (v) => _updateField(
                'networkSetting',
                'enableDomainFronting',
                v,
                widget.reload,
              ),
            ),
          ],
        ),
        _SectionCard(
          title: '缓存时间',
          children: [
            TextField(
              controller: _pageCacheMin,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: '页面缓存时间（分钟）',
                helperText: '对应原版 pageCacheMaxAge（毫秒）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _imageCacheDays,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '图片缓存时间（天）',
                helperText: '对应原版 cacheImageExpireDuration；缩略图与阅读图片共用磁盘缓存。',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        _SectionCard(
          title: '连接与并发',
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _connectSec,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '连接超时（秒）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _receiveSec,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '接收超时（秒）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _concurrency,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '图片并发 1~32',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_rounded, size: 18),
                  label: Text(_saving ? '保存中…' : '保存网络设置'),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    await MangaImageLoader.instance.clearDiskCache();
                    if (!mounted) return;
                    setState(() => _msg = '图片磁盘缓存已清空。');
                  },
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: const Text('清空图片缓存'),
                ),
              ],
            ),
            if (_msg != null) ...[
              const SizedBox(height: 10),
              SelectableText(
                _msg!,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: Color(0xFF7CE3B0),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 偏好设置
// ---------------------------------------------------------------------------

class _PreferenceSettingsView extends StatelessWidget {
  const _PreferenceSettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  bool _b(String f, {bool def = false}) =>
      snap.boolOf('preferenceSetting', f, fallback: def);
  Future<void> _set(String f, bool v) async {
    await _updateField('preferenceSetting', f, v, reload);
    MangaBlockRules.notifyChanged();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _SectionCard(
          title: '显示与浏览',
          children: [
            _ToggleRow(
              label: '显示评论',
              value: _b('showComments'),
              onChanged: (v) => _set('showComments', v),
            ),
            _ToggleRow(
              label: '显示画廊所有评论',
              value: _b('showAllComments'),
              onChanged: (v) => _set('showAllComments', v),
            ),
            _ToggleRow(
              label: '使用默认收藏夹',
              value: _b('enableDefaultFavorite'),
              onChanged: (v) => _set('enableDefaultFavorite', v),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '默认收藏夹（短按“加入收藏夹”时直接加入；长按仍可选择其它收藏夹）',
                    style: TextStyle(fontSize: 12.5, color: Colors.white70),
                  ),
                  const SizedBox(height: 4),
                  DropdownButton<int>(
                    isDense: true,
                    value:
                        snap.favoriteCategories.any(
                          (c) => c.index == snap.defaultFavoriteIndex,
                        )
                        ? snap.defaultFavoriteIndex
                        : -1,
                    dropdownColor: const Color(0xFF161D2D),
                    underline: const SizedBox.shrink(),
                    items: [
                      const DropdownMenuItem<int>(
                        value: -1,
                        child: Text(
                          '不指定（每次弹窗选择）',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                      for (final cat in snap.favoriteCategories)
                        DropdownMenuItem<int>(
                          value: cat.index,
                          child: Text(
                            '${cat.index}: ${cat.name}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                    ],
                    onChanged: (v) async {
                      await JhentaiStore.instance.saveDefaultFavoriteIndex(
                        v == null || v < 0 ? null : v,
                      );
                      await reload();
                    },
                  ),
                ],
              ),
            ),
            _ToggleRow(
              label: '使用默认标签集',
              value: _b('enableDefaultTagSet'),
              onChanged: (v) => _set('enableDefaultTagSet', v),
            ),
            _ToggleRow(
              label: '记住浏览位置（启动时询问回溯 / 从头开始）',
              value: _b('resumeBrowsingPosition', def: true),
              onChanged: (v) => _set('resumeBrowsingPosition', v),
            ),
            _ToggleRow(
              label: '允许通过手势唤起快速搜索（右侧往左滑）',
              value: _b('enableQuickSearchDrawerGesture', def: true),
              onChanged: (v) => _set('enableQuickSearchDrawerGesture', v),
            ),
            _ToggleRow(
              label: '预加载画廊封面',
              value: _b('preloadGalleryCover', def: true),
              onChanged: (v) => _set('preloadGalleryCover', v),
            ),
            _ToggleRow(
              label: '显示所有画廊标题',
              value: _b('showAllGalleryTitles', def: true),
              onChanged: (v) => _set('showAllGalleryTitles', v),
            ),
            _ToggleRow(
              label: '显示标签投票状态',
              value: _b('showGalleryTagVoteStatus', def: true),
              onChanged: (v) => _set('showGalleryTagVoteStatus', v),
            ),
            _ToggleRow(
              label: '显示 UTC 时间',
              value: _b('showUtcTime'),
              onChanged: (v) => _set('showUtcTime', v),
            ),
            _ToggleRow(
              label: '显示黎明 / 黄昏信息',
              value: _b('showDawnInfo'),
              onChanged: (v) => _set('showDawnInfo', v),
            ),
            _ToggleRow(
              label: '显示 HV 信息',
              value: _b('showHVInfo'),
              onChanged: (v) => _set('showHVInfo', v),
            ),
            _ToggleRow(
              label: '直接显示 R18G 图片',
              value: _b('showR18GImageDirectly'),
              onChanged: (v) => _set('showR18GImageDirectly', v),
            ),
            _ToggleRow(
              label: '启用标签中文翻译',
              value: _b('enableTagZHTranslation', def: true),
              onChanged: (v) => _set('enableTagZHTranslation', v),
            ),
            _ToggleRow(
              label: '启用标签中文搜索顺序优化',
              value: _b('enableTagZHSearchOrderOptimization', def: true),
              onChanged: (v) => _set('enableTagZHSearchOrderOptimization', v),
            ),
            _ToggleRow(
              label: '启动时全屏',
              value: _b('launchInFullScreen'),
              onChanged: (v) => _set('launchInFullScreen', v),
            ),
            _ToggleRow(
              label: '隐藏“回到顶部”按钮',
              value:
                  snap.intOf('preferenceSetting', 'hideScroll2TopButton') != 0,
              onChanged: (v) => _updateField(
                'preferenceSetting',
                'hideScroll2TopButton',
                v ? 1 : 0,
                reload,
              ),
            ),
            _ToggleRow(
              label: '简洁面板模式',
              value: _b('simpleDashboardMode'),
              onChanged: (v) => _set('simpleDashboardMode', v),
            ),
            _ToggleRow(
              label: '隐藏底部栏',
              value: _b('hideBottomBar'),
              onChanged: (v) => _set('hideBottomBar', v),
            ),
            _ToggleRow(
              label: '危险操作前确认',
              value: _b('confirmDestructiveActions', def: true),
              onChanged: (v) => _set('confirmDestructiveActions', v),
            ),
            _ToggleRow(
              label: '被屏蔽内容显示占位块',
              value: _b('showBlockedPlaceholder'),
              onChanged: (v) => _set('showBlockedPlaceholder', v),
            ),
            _ToggleRow(
              label: '启用滑动返回手势',
              value: _b('enableSwipeBackGesture', def: true),
              onChanged: (v) => _set('enableSwipeBackGesture', v),
            ),
            _ToggleRow(
              label: '启用左侧菜单抽屉手势',
              value: _b('enableLeftMenuDrawerGesture', def: true),
              onChanged: (v) => _set('enableLeftMenuDrawerGesture', v),
            ),
            _StepperRow(
              label: '抽屉手势边缘宽度（px）',
              value: snap.intOf(
                'preferenceSetting',
                'drawerGestureEdgeWidth',
                fallback: 100,
              ),
              min: 10,
              max: 300,
              step: 10,
              onChanged: (v) => _updateField(
                'preferenceSetting',
                'drawerGestureEdgeWidth',
                v.toInt(),
                reload,
              ),
            ),
          ],
        ),
        _SectionCard(
          title: '屏蔽与随机卡池',
          children: [
            _ToggleRow(
              label: '使用内置用户屏蔽名单（${snap.builtInBlockedUsers.length} 人）',
              hint:
                  '对应原版 preferenceSetting.useBuiltInBlockedUsers + builtInBlockedUser。',
              value: _b('useBuiltInBlockedUsers', def: true),
              onChanged: (v) => _set('useBuiltInBlockedUsers', v),
            ),
            _ToggleRow(
              label: '收藏时自动加入卡池',
              hint:
                  '对应原版 randomPoolSetting.autoAddFavorite：收藏成功后追加到当前选中的卡池，并按 gid 去重。',
              value: snap.autoAddFavorite,
              onChanged: (v) async {
                await JhentaiStore.instance.updateRandomPoolConfig(
                  autoAddFavorite: v,
                );
                await reload();
              },
            ),
            _ToggleRow(
              label: '导入 TXT 时按文件名自动分池',
              value: snap.splitByFile,
              onChanged: (v) async {
                await JhentaiStore.instance.updateRandomPoolConfig(
                  splitByFile: v,
                );
                await reload();
              },
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    final users = snap.builtInBlockedUsers;
                    showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: const Color(0xFF1B2030),
                        title: Text('内置用户屏蔽名单（${users.length} 人）'),
                        content: SizedBox(
                          width: 420,
                          height: 300,
                          child: users.isEmpty
                              ? const Center(child: Text('名单为空。'))
                              : ListView.separated(
                                  itemCount: users.length,
                                  separatorBuilder: (_, __) => const Divider(
                                    height: 1,
                                    color: Colors.white12,
                                  ),
                                  itemBuilder: (_, i) => ListTile(
                                    dense: true,
                                    leading: const Icon(
                                      Icons.person_off_outlined,
                                      size: 18,
                                    ),
                                    title: Text('${users[i]['name'] ?? ''}'),
                                    subtitle: Text(
                                      'UID ${users[i]['userId'] ?? ''}',
                                    ),
                                  ),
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
                  },
                  icon: const Icon(Icons.person_off_outlined, size: 18),
                  label: Text('查看内置用户屏蔽名单（${snap.builtInBlockedUsers.length}）'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const _BlockRulesStandalonePage(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.block_rounded, size: 18),
                  label: Text('查看 / 编辑屏蔽规则（${snap.blockRules.length} 条）'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '屏蔽规则修改后会即时递增规则版本，列表会在下一次刷新时重新过滤。内置屏蔽用户已随首次迁移或导出文件导入本软件独立数据库。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: Colors.white38,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 屏蔽规则
// ---------------------------------------------------------------------------

class _BlockRulesStandalonePage extends StatelessWidget {
  const _BlockRulesStandalonePage();

  @override
  Widget build(BuildContext context) {
    return const _BlockRulesViewStandalone();
  }
}

class _BlockRulesViewStandalone extends StatefulWidget {
  const _BlockRulesViewStandalone();

  @override
  State<_BlockRulesViewStandalone> createState() =>
      _BlockRulesViewStandaloneState();
}

class _BlockRulesViewStandaloneState extends State<_BlockRulesViewStandalone> {
  MangaSettingsSnapshot? _snap;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = await JhentaiStore.instance.loadSnapshot(force: true);
    if (!mounted) return;
    setState(() => _snap = s);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                children: [
                  MangaRoundButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: '返回',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text(
                      '屏蔽规则',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _snap == null
                  ? const Center(child: CircularProgressIndicator())
                  : _BlockRulesBody(
                      snap: _snap!,
                      search: _search,
                      onChanged: _load,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlockRulesView extends StatelessWidget {
  const _BlockRulesView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final search = TextEditingController();
    return _BlockRulesBody(snap: snap, search: search, onChanged: reload);
  }
}

class _BlockRulesBody extends StatefulWidget {
  const _BlockRulesBody({
    required this.snap,
    required this.search,
    required this.onChanged,
  });
  final MangaSettingsSnapshot snap;
  final TextEditingController search;
  final Future<void> Function() onChanged;

  @override
  State<_BlockRulesBody> createState() => _BlockRulesBodyState();
}

class _BlockRulesBodyState extends State<_BlockRulesBody> {
  Future<void> _edit([Map<String, dynamic>? rule]) async {
    final target = TextEditingController(text: '${rule?['target'] ?? 0}');
    final attribute = TextEditingController(text: '${rule?['attribute'] ?? 0}');
    final pattern = TextEditingController(text: '${rule?['pattern'] ?? 50}');
    final expression = TextEditingController(
      text: '${rule?['expression'] ?? ''}',
    );
    final group = TextEditingController(text: '${rule?['group_id'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2030),
        title: Text(rule == null ? '新增屏蔽规则' : '编辑屏蔽规则'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: expression,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '匹配内容（expression）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: target,
                        decoration: const InputDecoration(
                          labelText: 'target',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: attribute,
                        decoration: const InputDecoration(
                          labelText: 'attribute',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: pattern,
                        decoration: const InputDecoration(
                          labelText: 'pattern',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: group,
                  decoration: const InputDecoration(
                    labelText: 'group_id（留空自动生成）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final newRule = {
      if (rule?['id'] != null) 'id': rule!['id'],
      'group_id': group.text.trim().isEmpty
          ? (rule?['group_id'] ??
                'custom-${DateTime.now().millisecondsSinceEpoch}')
          : group.text.trim(),
      'target': int.tryParse(target.text.trim()) ?? 0,
      'attribute': int.tryParse(attribute.text.trim()) ?? 0,
      'pattern': int.tryParse(pattern.text.trim()) ?? 50,
      'expression': expression.text.trim(),
    };
    target.dispose();
    attribute.dispose();
    pattern.dispose();
    expression.dispose();
    group.dispose();
    if (ok != true || (newRule['expression'] as String).isEmpty) return;
    await JhentaiStore.instance.upsertBlockRule(newRule);
    await JhentaiStore.instance.bumpBlockRuleVersion();
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.search.text.trim().toLowerCase();
    final all = widget.snap.blockRules;
    final rules = q.isEmpty
        ? all
        : all.where((r) {
            return '${r['expression']} ${r['pattern']} ${r['group_id']}'
                .toLowerCase()
                .contains(q);
          }).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: widget.search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '搜索屏蔽规则内容…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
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
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: () => _edit(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('新增规则'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Row(
            children: [
              Text(
                '共 ${all.length} 条 · 当前显示 ${rules.length} 条',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.52),
                ),
              ),
              const Spacer(),
              Text(
                '修改后实时生效（版本号已递增）',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Colors.white.withValues(alpha: 0.38),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: rules.isEmpty
              ? const MangaEmptyView(
                  title: '没有匹配的屏蔽规则',
                  message: '清空搜索关键词，或新增一条规则。',
                  icon: Icons.block_rounded,
                )
              : ListView.separated(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 60),
                  itemCount: rules.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final r = rules[i];
                    final id = r['id'];
                    return MangaGlassCard(
                      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.block_rounded,
                            size: 18,
                            color: Color(0xFFFF9AAA),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${r['expression'] ?? ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'ID $id · target ${r['target']} · attribute ${r['attribute']} · pattern ${r['pattern']} · group ${r['group_id']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.42),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '编辑',
                            onPressed: () => _edit(r),
                            icon: const Icon(Icons.edit_outlined, size: 18),
                          ),
                          if (id is num)
                            IconButton(
                              tooltip: '删除',
                              onPressed: () async {
                                await JhentaiStore.instance.deleteBlockRule(
                                  id.toInt(),
                                );
                                await JhentaiStore.instance
                                    .bumpBlockRuleVersion();
                                await widget.onChanged();
                              },
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 鼠标
// ---------------------------------------------------------------------------

class _MouseSettingsView extends StatelessWidget {
  const _MouseSettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final speed = snap
        .doubleOf('mouseSetting', 'wheelScrollSpeed', fallback: 1.0)
        .clamp(0.2, 3.0);
    return _SectionCard(
      title: '鼠标滚轮',
      children: [
        _StepperRow(
          label: '滚轮滚动速度',
          hint: '原版 mouseSetting.wheelScrollSpeed，支持 0.2x ~ 3.0x。',
          value: speed,
          min: 0.2,
          max: 3.0,
          step: 0.1,
          onChanged: (v) => _updateField(
            'mouseSetting',
            'wheelScrollSpeed',
            double.parse(v.toStringAsFixed(1)),
            reload,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 高级：导入 / 导出（6 类，兼容 JHenTai）
// ---------------------------------------------------------------------------

class _AdvancedSettingsView extends StatefulWidget {
  const _AdvancedSettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  @override
  State<_AdvancedSettingsView> createState() => _AdvancedSettingsViewState();
}

class _AdvancedSettingsViewState extends State<_AdvancedSettingsView> {
  static const _exportTypes =
      <({int code, String key, String label, String hint})>[
        (code: 1, key: 'readIndex', label: '阅读进度', hint: '每部作品上次读到的页码'),
        (code: 2, key: 'quickSearch', label: '快速搜索', hint: '快速搜索名称与关键词/标签配置'),
        (code: 3, key: 'blockRules', label: '屏蔽规则', hint: '规则分组与匹配内容'),
        (code: 4, key: 'searchHistory', label: '搜索历史', hint: '历史搜索关键词'),
        (code: 5, key: 'history', label: '阅读历史', hint: '最近最多 10000 条历史记录'),
        (
          code: 6,
          key: 'randomPools',
          label: '随机卡池配置',
          hint: '全部卡池、池名称、池内条目与抽取设置',
        ),
      ];

  final Set<int> _checked = {1, 2, 3, 4, 5, 6};
  bool _busy = false;
  String? _msg;
  bool _msgOk = true;

  Future<void> _export() async {
    if (_checked.isEmpty) {
      setState(() {
        _msg = '请至少勾选一类要导出的内容。';
        _msgOk = false;
      });
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final list = <Map<String, dynamic>>[];
      final now = DateTime.now();
      for (final t in _exportTypes) {
        if (!_checked.contains(t.code)) continue;
        String? config;
        switch (t.code) {
          case 1:
            final rows = await JhentaiStore.instance.loadAllReadIndexRecords();
            if (rows.isNotEmpty) config = jsonEncode(rows);
            break;
          case 2:
            config = await JhentaiStore.instance.readRawConfig('quickSearch');
            if (config == null || config.isEmpty) config = '{}';
            break;
          case 3:
            final rules = await JhentaiStore.instance.loadBlockRules();
            config = jsonEncode(
              rules
                  .map((e) => Map<String, dynamic>.from(e)..remove('id'))
                  .toList(),
            );
            break;
          case 4:
            config = await JhentaiStore.instance.readRawConfig('searchHistory');
            if (config == null || config.isEmpty) config = '[]';
            break;
          case 5:
            final rows = await JhentaiStore.instance.loadHistoryRaw(
              limit: 10000,
            );
            config = jsonEncode(rows);
            break;
          case 6:
            config = await JhentaiStore.instance.readRawConfig(
              'randomPoolSetting',
            );
            if (config == null || config.isEmpty) config = '{}';
            break;
        }
        if (config == null) continue;
        list.add({
          'id': -1,
          'shareCode': 'local',
          'identificationCode': 'local',
          'type': t.code,
          'version': '1.0.0',
          'config': config,
          'ctime': now.toUtc().millisecondsSinceEpoch,
        });
      }
      final stamp =
          '${now.year}${_two(now.month)}${_two(now.day)}${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';
      final fileName = 'JHenTaiConfig-$stamp.json';
      final text = jsonEncode(list);
      final bytes = Uint8List.fromList(utf8.encode(text));
      final uri = await FilePicker.saveFile(
        dialogTitle: '导出漫画数据',
        fileName: fileName,
        mimeType: 'application/json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
      );
      if (uri == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final savedPath = uri.scheme == 'file'
          ? uri.toFilePath()
          : uri.toString();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msg =
            '已导出 ${list.length} 类数据：$savedPath（JHenTai 同格式 CloudConfig JSON）。';
        _msgOk = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msg = '导出失败：$e';
        _msgOk = false;
      });
    }
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final f = await FilePicker.pickFile(
        dialogTitle: '选择 JHenTai 导出文件（JHenTaiConfig-*.json）或本软件导出文件',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (f == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final text = utf8.decode(await f.readAsBytes(), allowMalformed: true);
      final decoded = jsonDecode(text);
      final items = decoded is List ? decoded : [decoded];
      final applied = <String>[];
      final failed = <String>[];
      for (final raw in items) {
        if (raw is! Map) continue;
        final type = (raw['type'] as num?)?.toInt();
        final cfgRaw = raw['config'];
        if (type == null || cfgRaw == null) continue;
        final cfg = cfgRaw is String ? cfgRaw : jsonEncode(cfgRaw);
        try {
          switch (type) {
            case 1:
              final list = jsonDecode(cfg) as List;
              final n = await JhentaiStore.instance.importReadIndexRecords(
                list,
              );
              applied.add('阅读进度 $n 条');
              break;
            case 2:
              final map = jsonDecode(cfg);
              if (map is Map) {
                final m = Map<String, dynamic>.from(map);
                await JhentaiStore.instance.saveQuickSearchMap(m);
                updateMangaQuickSearchKeywords(m);
                applied.add('快速搜索 ${m.length} 项');
              }
              break;
            case 3:
              final list = jsonDecode(cfg) as List;
              final rules = list.whereType<Map>().map((e) {
                final m = Map<String, dynamic>.from(e);
                m['group_id'] ??=
                    m['groupId'] ??
                    'imported-${DateTime.now().microsecondsSinceEpoch}';
                return m;
              }).toList();
              await JhentaiStore.instance.replaceBlockRules(rules);
              await JhentaiStore.instance.bumpBlockRuleVersion();
              applied.add('屏蔽规则 ${rules.length} 条');
              break;
            case 4:
              final list = jsonDecode(cfg) as List;
              final hist = list.map((e) => e.toString()).toList();
              await JhentaiStore.instance.saveSearchHistory(hist);
              applied.add('搜索历史 ${hist.length} 条');
              break;
            case 5:
              final list = jsonDecode(cfg) as List;
              final n = await JhentaiStore.instance.importHistoryRaw(list);
              applied.add('阅读历史 $n 条');
              break;
            case 6:
              final map = jsonDecode(cfg);
              if (map is Map) {
                await JhentaiStore.instance.writeConfigJson(
                  'randomPoolSetting',
                  Map<String, dynamic>.from(map),
                );
                applied.add('随机卡池配置');
              }
              break;
          }
        } catch (e) {
          failed.add('类型 $type 导入失败：$e');
        }
      }
      await EhClient.instance.refreshSettings();
      final snap = await JhentaiStore.instance.loadSnapshot(force: true);
      updateMangaQuickSearchKeywords(snap.config('quickSearch'));
      await widget.reload();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msgOk = failed.isEmpty;
        _msg = [
          if (applied.isNotEmpty)
            '导入完成（已识别 JHenTai / 本软件导出格式）：${applied.join('、')}。',
          if (failed.isNotEmpty) ...failed,
          if (applied.isEmpty && failed.isEmpty) '文件里没有识别到可导入的 CloudConfig 数据。',
        ].join('\n');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msgOk = false;
        _msg = '导入失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.snap;
    bool b(String f) => snap.boolOf('advancedSetting', f);
    return Column(
      children: [
        _SectionCard(
          title: '导入 / 导出数据',
          trailing: '已勾选 ${_checked.length}/6 类',
          children: [
            const Text(
              '默认全选 6 类内容；导出文件格式与原版 JHenTai 的 CloudConfig JSON 兼容，可直接用于多端迁移（例如从手机 JHenTai 导入到本软件，或在本软件各设备间互传）。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.55,
                color: Colors.white60,
              ),
            ),
            const SizedBox(height: 10),
            for (final t in _exportTypes)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _checked.contains(t.code),
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          _checked.add(t.code);
                        } else {
                          _checked.remove(t.code);
                        }
                      }),
                title: Text(
                  '${t.code}. ${t.label}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  t.hint,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.48),
                  ),
                ),
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _import,
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.file_download_outlined, size: 18),
                  label: Text(_busy ? '处理中…' : '导入数据'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _export,
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('导出数据'),
                ),
              ],
            ),
            if (_msg != null) ...[
              const SizedBox(height: 10),
              SelectableText(
                _msg!,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.55,
                  color: _msgOk
                      ? const Color(0xFF7CE3B0)
                      : const Color(0xFFFFB4AB),
                ),
              ),
            ],
          ],
        ),
        _SectionCard(
          title: '高级选项',
          children: [
            _ToggleRow(
              label: '启用日志',
              value: b('enableLogging'),
              onChanged: (v) => _updateField(
                'advancedSetting',
                'enableLogging',
                v,
                widget.reload,
              ),
            ),
            _ToggleRow(
              label: '详细日志',
              value: b('enableVerboseLogging'),
              onChanged: (v) => _updateField(
                'advancedSetting',
                'enableVerboseLogging',
                v,
                widget.reload,
              ),
            ),
            _ToggleRow(
              label: '检查更新',
              value: b('enableCheckUpdate'),
              onChanged: (v) => _updateField(
                'advancedSetting',
                'enableCheckUpdate',
                v,
                widget.reload,
              ),
            ),
            _ToggleRow(
              label: '检查剪贴板链接',
              value: b('enableCheckClipboard'),
              onChanged: (v) => _updateField(
                'advancedSetting',
                'enableCheckClipboard',
                v,
                widget.reload,
              ),
            ),
            _ToggleRow(
              label: '无图模式（不加载图片）',
              value: b('inNoImageMode'),
              hint: '开启后画廊卡片和详情缩略图只显示占位，不发起图片请求。',
              onChanged: (v) => _updateField(
                'advancedSetting',
                'inNoImageMode',
                v,
                widget.reload,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 安全
// ---------------------------------------------------------------------------

class _SecuritySettingsView extends StatelessWidget {
  const _SecuritySettingsView({required this.snap, required this.reload});
  final MangaSettingsSnapshot snap;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    bool b(String f) => snap.boolOf('securitySetting', f);
    return Column(
      children: [
        _SectionCard(
          title: '隐私与锁定',
          children: [
            _ToggleRow(
              label: '应用切换时模糊画面',
              value: b('enableBlur'),
              onChanged: (v) =>
                  _updateField('securitySetting', 'enableBlur', v, reload),
            ),
            _ToggleRow(
              label: '启用密码锁',
              value: b('enablePasswordAuth'),
              onChanged: (v) => _updateField(
                'securitySetting',
                'enablePasswordAuth',
                v,
                reload,
              ),
            ),
            _ToggleRow(
              label: '启用生物识别',
              value: b('enableBiometricAuth'),
              onChanged: (v) => _updateField(
                'securitySetting',
                'enableBiometricAuth',
                v,
                reload,
              ),
            ),
            _ToggleRow(
              label: '回到前台时重新验证',
              value: b('enableAuthOnResume'),
              onChanged: (v) => _updateField(
                'securitySetting',
                'enableAuthOnResume',
                v,
                reload,
              ),
            ),
            _ToggleRow(
              label: '在相册中隐藏图片',
              value: b('hideImagesInAlbum'),
              onChanged: (v) => _updateField(
                'securitySetting',
                'hideImagesInAlbum',
                v,
                reload,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '以上开关与原版字段一一对应并保存到独立数据库。密码/生物识别的验证界面属于设备端能力，当前先完成配置项迁移。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: Colors.white38,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 关于
// ---------------------------------------------------------------------------

class _AboutView extends StatelessWidget {
  const _AboutView({required this.snap});
  final MangaSettingsSnapshot snap;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: '关于漫画模块',
      children: [
        const Text(
          '亨泰之神 · 漫画模块（独立版）',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          '本模块不再依赖设备上安装的 JHenTai，也不读写 JHenTai 的 db.sqlite。'
          '首次启动时如果检测到旧 JHenTai 数据，会一次性复制到本软件自己的应用数据目录；'
          '之后所有登录 Cookie、设置、收藏同步、随机卡池、快速搜索、屏蔽规则、阅读历史和进度都只保存在本软件独立数据库中。'
          '在没有 JHenTai 的设备（例如手机）上，会直接创建全新独立数据库，通过「高级 → 导入数据」导入原版导出的 JHenTaiConfig-*.json 即可迁移。',
          style: TextStyle(fontSize: 12.5, height: 1.6, color: Colors.white70),
        ),
        const SizedBox(height: 14),
        SelectableText(
          '独立数据库位置：\n${snap.dbPath}',
          style: TextStyle(
            fontSize: 11.5,
            height: 1.5,
            color: Colors.white.withValues(alpha: 0.5),
          ),
        ),
        const SizedBox(height: 10),
        SelectableText(
          '当前数据：${snap.randomPools.length} 个随机卡池 · ${snap.config('quickSearch').length} 项快速搜索 · ${snap.blockRules.length} 条屏蔽规则 · ${snap.searchHistoryList.length} 条搜索历史',
          style: TextStyle(
            fontSize: 12,
            color: Colors.white.withValues(alpha: 0.58),
          ),
        ),
      ],
    );
  }
}

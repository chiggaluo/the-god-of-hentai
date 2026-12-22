import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../idj/idj_source.dart';
import '../idj/idj_sources_view.dart';
import 'dickdrainers_view.dart';
import 'western_web.dart';
import 'western_widgets.dart';

/// 第六个板块：「欧美」。
///
/// 左上角固定保留 DickDrainers 与片源；订阅源中开启的站点会以同级标签
/// 排在左侧同一行。Pornhub / 聚合站固定入口已移除（均包含在订阅源中）。
class WesternModule extends ConsumerStatefulWidget {
  const WesternModule({super.key});

  @override
  ConsumerState<WesternModule> createState() => _WesternModuleState();
}

class _WesternModuleState extends ConsumerState<WesternModule> {
  static const _ddKey = 'dd';
  static const _sourcesKey = 'sources';

  String _selectedKey = _ddKey;
  final Set<String> _visitedKeys = {_ddKey};

  @override
  void dispose() {
    unawaited(WesternBridgePool.instance.resetAll());
    super.dispose();
  }

  void _select(String key) {
    if (_selectedKey == key) return;
    setState(() {
      _selectedKey = key;
      _visitedKeys.add(key);
    });
  }

  void _openSubscriptions() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const IdjSourceSettingsScreen(module: 'western'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final idjState = ref.watch(idjSourcesProvider);
    final subscribed = idjState.enabledFor('western');
    final tabs = <({String key, String label, IdjSource? source})>[
      (key: _ddKey, label: 'DickDrainers', source: null),
      (key: _sourcesKey, label: '片源', source: null),
      for (final s in subscribed)
        (key: 'site:${s.id}', label: s.name, source: s),
    ];
    var selectedIndex = tabs.indexWhere((t) => t.key == _selectedKey);
    if (selectedIndex < 0) {
      selectedIndex = tabs.indexWhere((t) => t.key == _sourcesKey);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _selectedKey = _sourcesKey;
          _visitedKeys.add(_sourcesKey);
        });
      });
    }
    if (selectedIndex < 0) selectedIndex = 0;
    final effectiveKey = tabs[selectedIndex].key;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final tab in tabs)
                        WesternTopSwitchButton(
                          label: tab.label,
                          active: effectiveKey == tab.key,
                          onTap: () => _select(tab.key),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _SubscriptionButton(onTap: _openSubscriptions),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: selectedIndex,
            children: [
              for (final tab in tabs)
                if (!_visitedKeys.contains(tab.key) && tab.key != effectiveKey)
                  const SizedBox.shrink()
                else if (tab.key == _ddKey)
                  const DickDrainersView(key: PageStorageKey('western-dd'))
                else if (tab.key == _sourcesKey)
                  const IdjSourcesView(
                    key: PageStorageKey('western-idj-sources'),
                    module: 'western',
                  )
                else
                  IdjSourcesView(
                    key: PageStorageKey('western-sub-${tab.source!.id}'),
                    module: 'western',
                    initialSourceId: tab.source!.id,
                    lockSource: true,
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SubscriptionButton extends StatelessWidget {
  const _SubscriptionButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kWesternPanel,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.subscriptions_outlined, size: 16, color: kWesternAccent),
              SizedBox(width: 5),
              Text(
                '订阅源',
                style: TextStyle(
                  color: kWesternText,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
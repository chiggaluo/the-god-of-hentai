import 'dart:async';

import 'package:flutter/material.dart';

import 'javdb_view.dart';
import '../idj/idj_sources_view.dart';
import 'javlib_view.dart';
import 'jav_web.dart';
import 'missav_web_bridge.dart';
import 'jav_widgets.dart';

/// 第五个板块：「JAV」。
///
/// 左上角切换 JavDB / JavLib / 片源；播放由「片源」中开启的站点驱动，
/// 不再保留固定的 MissAV 子站入口。
class JavModule extends StatefulWidget {
  const JavModule({super.key, this.onOpenHanime});

  /// 兼容旧统一壳调用，MissAV 已移除 Hanime1 站源，此回调不再使用。
  final VoidCallback? onOpenHanime;

  @override
  State<JavModule> createState() => _JavModuleState();
}

class _JavModuleState extends State<JavModule> {
  int _source = 0;
  final Set<int> _visited = {0};

  static const _sources = [
    (label: 'JavDB', icon: Icons.storage_rounded, accent: Color(0xFFFFB454)),
    (
      label: 'JavLib',
      icon: Icons.library_books_rounded,
      accent: Color(0xFF7CC4FF),
    ),
    (label: '片源', icon: Icons.video_library_rounded, accent: Color(0xFFB79CFF)),
  ];

  @override
  void dispose() {
    unawaited(JavLibBridge.instance.reset());
    unawaited(MissAvBridge.instance.reset());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final javDbColumns = javDbDefaultGridColumns(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _sources.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        JavTopSwitchButton(
                          label: _sources[i].label,
                          icon: _sources[i].icon,
                          accent: _sources[i].accent,
                          selected: _source == i,
                          onTap: () => setState(() {
                            _source = i;
                            _visited.add(i);
                          }),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'JavDB $javDbColumns 列 · JavLib 3 列',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.4),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _source,
            children: [
              if (_visited.contains(0))
                const JavDbView(key: PageStorageKey('jav-javdb'))
              else
                const SizedBox.shrink(),
              if (_visited.contains(1))
                const JavLibView(key: PageStorageKey('jav-javlib'))
              else
                const SizedBox.shrink(),
              if (_visited.contains(2))
                const IdjSourcesView(
                  key: PageStorageKey('jav-idj-sources'),
                  module: 'jav',
                )
              else
                const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }
}

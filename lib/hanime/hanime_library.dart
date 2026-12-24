import 'dart:async';

import 'package:flutter/widgets.dart';

import '../local_files.dart';
import '../models.dart';

/// 一条本地播放列表（例如「2D」「3D」）。
/// 作品快照直接保存在列表里，即使取消「我的喜爱」也不会丢。
class HanimePlaylist {
  HanimePlaylist({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    Map<String, Drama>? items,
  }) : items = items ?? <String, Drama>{};

  final String id;
  String name;
  final int createdAt;
  int updatedAt;
  final Map<String, Drama> items;

  factory HanimePlaylist.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <String, Drama>{};
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        try {
          final drama = Drama.fromJson(Map<String, dynamic>.from(raw));
          if (drama.id.isEmpty) continue;
          items[drama.id] = drama;
        } catch (_) {
          // 忽略损坏的单条记录，其余播放列表照常读取。
        }
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return HanimePlaylist(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '播放列表',
      createdAt: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? now,
      items: items,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'items': [for (final drama in items.values) drama.toJson()],
  };
}

/// Hanime1 的本地播放列表存储。
///
/// 「我的喜爱」继续复用原版 LocalStore 的 favorites（本地持久化、无需登录），
/// 这里只额外保存用户创建的播放列表；默认内置「2D」「3D」两个列表。
class HanimeLibraryStore extends ChangeNotifier {
  HanimeLibraryStore._(this._files, this._playlists);

  static const _fileName = 'hanime_playlists.json';

  final LocalFiles _files;
  List<HanimePlaylist> _playlists;
  Future<void> _writes = Future<void>.value();

  List<HanimePlaylist> get playlists => List.unmodifiable(_playlists);

  static Future<HanimeLibraryStore> open(LocalFiles files) async {
    List<HanimePlaylist>? parsed;
    var needsPersist = false;
    try {
      final raw = await files.read(_fileName);
      if (raw is Map) {
        final rows = raw['playlists'];
        if (rows is List) {
          parsed = <HanimePlaylist>[];
          for (final row in rows) {
            if (row is! Map) continue;
            try {
              final playlist = HanimePlaylist.fromJson(
                Map<String, dynamic>.from(row),
              );
              if (playlist.id.isEmpty) continue;
              parsed.add(playlist);
            } catch (_) {}
          }
        }
      } else if (raw is List) {
        parsed = <HanimePlaylist>[];
        for (final row in raw) {
          if (row is! Map) continue;
          try {
            final playlist = HanimePlaylist.fromJson(
              Map<String, dynamic>.from(row),
            );
            if (playlist.id.isEmpty) continue;
            parsed.add(playlist);
          } catch (_) {}
        }
      }
    } catch (_) {
      // 文件损坏或暂时不可读时回到默认列表，后续写入会保留 .bak 备份。
      parsed = null;
    }
    if (parsed == null) {
      needsPersist = true;
      final now = DateTime.now().millisecondsSinceEpoch;
      parsed = [
        HanimePlaylist(
          id: 'default_2d',
          name: '2D',
          createdAt: now,
          updatedAt: now,
        ),
        HanimePlaylist(
          id: 'default_3d',
          name: '3D',
          createdAt: now,
          updatedAt: now,
        ),
      ];
    }
    final store = HanimeLibraryStore._(files, parsed);
    if (needsPersist) await store._write();
    return store;
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _writes = _writes.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<void> _write() => _files.write(_fileName, {
    'version': 1,
    'playlists': [for (final playlist in _playlists) playlist.toJson()],
  });

  HanimePlaylist? byId(String id) {
    for (final playlist in _playlists) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  bool contains(String playlistId, String dramaId) =>
      byId(playlistId)?.items.containsKey(dramaId) ?? false;

  List<String> playlistIdsFor(String dramaId) => [
    for (final playlist in _playlists)
      if (playlist.items.containsKey(dramaId)) playlist.id,
  ];

  String _validName(String raw, {String? exceptId}) {
    final name = raw.trim();
    if (name.isEmpty) throw StateError('播放列表名称不能为空');
    if (name.length > 30) throw StateError('播放列表名称不能超过 30 个字');
    final lower = name.toLowerCase();
    for (final playlist in _playlists) {
      if (playlist.id == exceptId) continue;
      if (playlist.name.trim().toLowerCase() == lower) {
        throw StateError('已有同名播放列表「$name」');
      }
    }
    return name;
  }

  Future<HanimePlaylist> createPlaylist(String rawName) => _serial(() async {
    final name = _validName(rawName);
    final now = DateTime.now().millisecondsSinceEpoch;
    final playlist = HanimePlaylist(
      id: 'p_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      createdAt: now,
      updatedAt: now,
    );
    final next = [..._playlists, playlist];
    final previous = _playlists;
    _playlists = next;
    try {
      await _write();
    } catch (_) {
      _playlists = previous;
      rethrow;
    }
    notifyListeners();
    return playlist;
  });

  Future<void> renamePlaylist(String id, String rawName) => _serial(() async {
    final playlist = byId(id);
    if (playlist == null) throw StateError('播放列表不存在');
    final name = _validName(rawName, exceptId: id);
    final oldName = playlist.name;
    if (oldName == name) return;
    playlist.name = name;
    playlist.updatedAt = DateTime.now().millisecondsSinceEpoch;
    try {
      await _write();
    } catch (_) {
      playlist.name = oldName;
      rethrow;
    }
    notifyListeners();
  });

  Future<void> deletePlaylist(String id) => _serial(() async {
    final index = _playlists.indexWhere((playlist) => playlist.id == id);
    if (index < 0) return;
    final previous = _playlists;
    _playlists = [..._playlists]..removeAt(index);
    try {
      await _write();
    } catch (_) {
      _playlists = previous;
      rethrow;
    }
    notifyListeners();
  });

  Future<bool> setDramaIncluded(
    String playlistId,
    Drama drama, {
    required bool included,
  }) => _serial(() async {
    final playlist = byId(playlistId);
    if (playlist == null) throw StateError('播放列表不存在');
    final oldItem = playlist.items[drama.id];
    final had = oldItem != null;
    if (included) {
      playlist.items[drama.id] = drama;
    } else {
      playlist.items.remove(drama.id);
    }
    if (included == had && !included) return false;
    playlist.updatedAt = DateTime.now().millisecondsSinceEpoch;
    try {
      await _write();
    } catch (_) {
      if (oldItem != null) {
        playlist.items[drama.id] = oldItem;
      } else {
        playlist.items.remove(drama.id);
      }
      rethrow;
    }
    notifyListeners();
    return included;
  });

  Future<bool> toggleDrama(String playlistId, Drama drama) {
    final currently = contains(playlistId, drama.id);
    return setDramaIncluded(playlistId, drama, included: !currently);
  }

  /// 用同步结果创建或整表替换同名播放列表（JavDB 清单 → MissAV 本地清单）。
  ///
  /// 与 [importPlaylistsForTransfer] 的合并策略不同，这里强调“同步”语义：
  /// 同名清单会更新为最新匹配结果，其他自定义播放列表保持不变。
  Future<HanimePlaylist> replacePlaylistItemsByName(
    String rawName,
    Iterable<Drama> dramas,
  ) => _serial(() async {
    var name = rawName.trim();
    if (name.isEmpty) name = 'JavDB 清单';
    if (name.length > 30) name = name.substring(0, 30).trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final incoming = <String, Drama>{
      for (final drama in dramas)
        if (drama.id.trim().isNotEmpty) drama.id: drama,
    };

    HanimePlaylist? target;
    final lower = name.toLowerCase();
    for (final playlist in _playlists) {
      if (playlist.name.trim().toLowerCase() == lower) {
        target = playlist;
        break;
      }
    }

    if (target != null) {
      final oldItems = Map<String, Drama>.from(target.items);
      final oldUpdatedAt = target.updatedAt;
      target.items
        ..clear()
        ..addAll(incoming);
      target.updatedAt = now;
      try {
        await _write();
      } catch (_) {
        target.items
          ..clear()
          ..addAll(oldItems);
        target.updatedAt = oldUpdatedAt;
        rethrow;
      }
      notifyListeners();
      return target;
    }

    final playlist = HanimePlaylist(
      id: 'p_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      createdAt: now,
      updatedAt: now,
      items: incoming,
    );
    final previous = _playlists;
    _playlists = [..._playlists, playlist];
    try {
      await _write();
    } catch (_) {
      _playlists = previous;
      rethrow;
    }
    notifyListeners();
    return playlist;
  });

  Future<void> removeDramaFromPlaylist(String playlistId, String dramaId) =>
      _serial(() async {
        final playlist = byId(playlistId);
        if (playlist == null || !playlist.items.containsKey(dramaId)) return;
        final removed = playlist.items.remove(dramaId)!;
        playlist.updatedAt = DateTime.now().millisecondsSinceEpoch;
        try {
          await _write();
        } catch (_) {
          playlist.items[dramaId] = removed;
          rethrow;
        }
        notifyListeners();
      });

  /// 统一收藏迁移：导出全部播放列表（含 2D / 3D 默认列表）。
  List<Map<String, dynamic>> exportPlaylistsForTransfer() => [
    for (final playlist in _playlists) playlist.toJson(),
  ];

  /// 统一收藏迁移：按 id 或同名合并导入播放列表，保留本机已有条目。
  Future<int> importPlaylistsForTransfer(List<dynamic> rows) =>
      _serial(() async {
        final next = [..._playlists];
        var changed = false;
        var addedPlaylists = 0;
        for (final raw in rows) {
          if (raw is! Map) continue;
          final incoming = HanimePlaylist.fromJson(
            Map<String, dynamic>.from(raw),
          );
          if (incoming.id.isEmpty) continue;
          HanimePlaylist? target;
          for (final playlist in next) {
            if (playlist.id == incoming.id) {
              target = playlist;
              break;
            }
          }
          target ??= next
              .where(
                (playlist) =>
                    playlist.name.trim().toLowerCase() ==
                    incoming.name.trim().toLowerCase(),
              )
              .firstOrNull;
          if (target == null) {
            next.add(incoming);
            addedPlaylists++;
            changed = true;
            continue;
          }
          for (final entry in incoming.items.entries) {
            if (!target.items.containsKey(entry.key)) {
              target.items[entry.key] = entry.value;
              changed = true;
            }
          }
          if (incoming.updatedAt > target.updatedAt) {
            target.updatedAt = incoming.updatedAt;
          }
        }
        if (changed) {
          final previous = _playlists;
          _playlists = next;
          try {
            await _write();
          } catch (_) {
            _playlists = previous;
            rethrow;
          }
          notifyListeners();
        }
        return addedPlaylists;
      });
}

/// 仅包在里番3d 模块内部，详情页/播放页据此切换为「我的喜爱」并显示播放列表入口，
/// 不影响原版「追剧」语义。
class HanimeLibraryScope extends InheritedNotifier<HanimeLibraryStore> {
  const HanimeLibraryScope({
    super.key,
    required HanimeLibraryStore library,
    required super.child,
  }) : super(notifier: library);

  static HanimeLibraryStore? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<HanimeLibraryScope>()
      ?.notifier;
}

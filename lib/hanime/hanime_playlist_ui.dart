import 'package:flutter/material.dart';

import '../app_language.dart';
import '../models.dart';
import 'hanime_library.dart';

enum _PlaylistAction { rename, delete }

String _errorText(Object error) {
  final raw = error.toString();
  if (raw.startsWith('Bad state: ')) return raw.substring(11);
  return raw;
}

void _toast(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// 作品详情页 / 作品菜单打开的「添加到播放列表」面板。
Future<void> showHanimePlaylistSheet(
  BuildContext context, {
  required HanimeLibraryStore library,
  required Drama drama,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _HanimePlaylistSheet(library: library, drama: drama),
  );
}

class _HanimePlaylistSheet extends StatefulWidget {
  const _HanimePlaylistSheet({required this.library, required this.drama});

  final HanimeLibraryStore library;
  final Drama drama;

  @override
  State<_HanimePlaylistSheet> createState() => _HanimePlaylistSheetState();
}

class _HanimePlaylistSheetState extends State<_HanimePlaylistSheet> {
  String? _busyId;

  Future<void> _toggle(HanimePlaylist playlist) async {
    if (_busyId != null) return;
    final included = playlist.items.containsKey(widget.drama.id);
    setState(() => _busyId = playlist.id);
    try {
      await widget.library.setDramaIncluded(
        playlist.id,
        widget.drama,
        included: !included,
      );
    } catch (error) {
      if (mounted) _toast(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _create() async {
    final created = await showCreateHanimePlaylistDialog(
      context,
      widget.library,
    );
    if (created == null || !mounted) return;
    try {
      await widget.library.setDramaIncluded(
        created.id,
        widget.drama,
        included: true,
      );
      if (!mounted) return;
      _toast(context, tr('已新建「{0}」并加入作品', [created.name]));
    } catch (error) {
      if (mounted) _toast(context, _errorText(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ListenableBuilder(
        listenable: widget.library,
        builder: (context, _) {
          final playlists = widget.library.playlists;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.playlist_play_rounded, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tr('添加到播放列表'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('关闭'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                widget.drama.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.48,
                ),
                child: playlists.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          tr('还没有播放列表，点下方按钮新建一个吧。'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: playlists.length,
                        itemBuilder: (context, index) {
                          final playlist = playlists[index];
                          final included = playlist.items.containsKey(
                            widget.drama.id,
                          );
                          final busy = _busyId == playlist.id;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Material(
                              color: included
                                  ? colors.primaryContainer.withValues(
                                      alpha: 0.55,
                                    )
                                  : colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(14),
                              clipBehavior: Clip.antiAlias,
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onSecondaryTap: () => showHanimePlaylistActions(
                                  context,
                                  library: widget.library,
                                  playlist: playlist,
                                ),
                                child: ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.fromLTRB(
                                    12,
                                    2,
                                    4,
                                    2,
                                  ),
                                  leading: busy
                                      ? const SizedBox.square(
                                          dimension: 22,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                          ),
                                        )
                                      : Icon(
                                          included
                                              ? Icons.check_circle_rounded
                                              : Icons
                                                    .radio_button_unchecked_rounded,
                                          color: included
                                              ? colors.primary
                                              : colors.onSurfaceVariant,
                                        ),
                                  title: Text(
                                    playlist.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    included
                                        ? tr('{0} 部作品 · 已加入', [
                                            playlist.items.length,
                                          ])
                                        : tr('{0} 部作品', [
                                            playlist.items.length,
                                          ]),
                                  ),
                                  onTap: busy ? null : () => _toggle(playlist),
                                  onLongPress: () => showHanimePlaylistActions(
                                    context,
                                    library: widget.library,
                                    playlist: playlist,
                                  ),
                                  trailing: IconButton(
                                    tooltip: tr('管理播放列表'),
                                    onPressed: () => showHanimePlaylistActions(
                                      context,
                                      library: widget.library,
                                      playlist: playlist,
                                    ),
                                    icon: const Icon(Icons.more_horiz_rounded),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: _create,
                icon: const Icon(Icons.playlist_add_rounded),
                label: Text(tr('新建播放列表')),
              ),
            ],
          );
        },
      ),
    );
  }
}

Future<HanimePlaylist?> showCreateHanimePlaylistDialog(
  BuildContext context,
  HanimeLibraryStore library,
) async {
  final result = await showDialog<Object?>(
    context: context,
    builder: (_) => _HanimePlaylistNameDialog(library: library),
  );
  return result is HanimePlaylist ? result : null;
}

Future<bool> showRenameHanimePlaylistDialog(
  BuildContext context,
  HanimeLibraryStore library,
  HanimePlaylist playlist,
) async {
  final result = await showDialog<Object?>(
    context: context,
    builder: (_) =>
        _HanimePlaylistNameDialog(library: library, playlist: playlist),
  );
  return result == true;
}

class _HanimePlaylistNameDialog extends StatefulWidget {
  const _HanimePlaylistNameDialog({required this.library, this.playlist});

  final HanimeLibraryStore library;
  final HanimePlaylist? playlist;

  @override
  State<_HanimePlaylistNameDialog> createState() =>
      _HanimePlaylistNameDialogState();
}

class _HanimePlaylistNameDialogState extends State<_HanimePlaylistNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.playlist?.name ?? '',
  );
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      if (widget.playlist == null) {
        final created = await widget.library.createPlaylist(_controller.text);
        if (!mounted) return;
        Navigator.of(context).pop(created);
      } else {
        await widget.library.renamePlaylist(
          widget.playlist!.id,
          _controller.text,
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _errorText(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final create = widget.playlist == null;
    return AlertDialog(
      title: Text(create ? tr('新建播放列表') : tr('重命名播放列表')),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLength: 30,
          enabled: !_busy,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: tr('播放列表名称'),
            hintText: tr('例如：2D、3D、MMD'),
            errorText: _error,
            prefixIcon: const Icon(Icons.playlist_play_rounded),
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(create ? tr('创建') : tr('保存')),
        ),
      ],
    );
  }
}

/// 播放列表的重命名 / 删除菜单，支持鼠标右键和手机长按唤出。
Future<void> showHanimePlaylistActions(
  BuildContext context, {
  required HanimeLibraryStore library,
  required HanimePlaylist playlist,
  VoidCallback? onDeleted,
}) async {
  final action = await showModalBottomSheet<_PlaylistAction>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: Text(
                  playlist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(tr('{0} 部作品', [playlist.items.length])),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(tr('重命名播放列表')),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_PlaylistAction.rename),
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: theme.colorScheme.error,
                ),
                title: Text(
                  tr('删除播放列表'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_PlaylistAction.delete),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  if (action == _PlaylistAction.rename) {
    final renamed = await showRenameHanimePlaylistDialog(
      context,
      library,
      playlist,
    );
    if (renamed && context.mounted) {
      _toast(context, tr('已重命名播放列表'));
    }
    return;
  }
  if (action == _PlaylistAction.delete) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('删除播放列表？')),
        content: Text(
          tr('将删除「{0}」（{1} 部作品）。作品不会从「我的喜爱」中移除。', [
            playlist.name,
            playlist.items.length,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await library.deletePlaylist(playlist.id);
      if (!context.mounted) return;
      onDeleted?.call();
      _toast(context, tr('已删除播放列表「{0}」', [playlist.name]));
    } catch (error) {
      if (context.mounted) _toast(context, _errorText(error));
    }
  }
}

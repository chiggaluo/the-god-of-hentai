import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../hanime/hanime_library.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../theme/motion.dart';
import 'focus_ring.dart';
import 'motion/motion_widgets.dart';

Future<void> _toggle(BuildContext context, LocalStore store, Drama drama) =>
    store.toggleFavorite(drama).catchError((Object failure) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$failure')));
      }
    });

Future<void> quickFollow(
  BuildContext context,
  LocalStore store,
  Drama drama,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final localFavorites = HanimeLibraryScope.maybeOf(context) != null;
  final followed = store.isFavorite(drama.id);
  try {
    await store.toggleFavorite(drama);
  } catch (failure) {
    messenger.showSnackBar(SnackBar(content: Text('$failure')));
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        persist: false,
        content: Text(
          localFavorites
              ? followed
                    ? tr('已从我的喜爱移除「{0}」', [drama.title])
                    : tr('已加入我的喜爱「{0}」', [drama.title])
              : followed
              ? tr('已取消追剧「{0}」', [drama.title])
              : tr('已追剧「{0}」', [drama.title]),
        ),
        action: SnackBarAction(
          label: tr('撤销'),
          onPressed: () => store
              .toggleFavorite(drama)
              .catchError(
                (Object failure) =>
                    messenger.showSnackBar(SnackBar(content: Text('$failure'))),
              ),
        ),
      ),
    );
}

class FollowPill extends StatelessWidget {
  const FollowPill({
    super.key,
    required this.store,
    required this.drama,
    this.height = 40,
    this.radius,
    this.onToggled,
    this.focusNode,
    this.idleLabel,
    this.activeLabel,
    this.idleIcon,
    this.activeIcon,
  });
  final LocalStore store;
  final Drama drama;
  final double height;
  final double? radius;
  final VoidCallback? onToggled;
  final FocusNode? focusNode;
  final String? idleLabel;
  final String? activeLabel;
  final IconData? idleIcon;
  final IconData? activeIcon;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final localFavorites = HanimeLibraryScope.maybeOf(context) != null;
      final followed = store.isFavorite(drama.id);
      final idle = idleLabel ?? (localFavorites ? tr('我的喜爱') : tr('追剧'));
      final active = activeLabel ?? (localFavorites ? tr('已喜爱') : tr('已追剧'));
      final corner = radius ?? height / 2;
      return FocusRing(
        radius: corner,
        child: FilledButton.tonalIcon(
          key: const ValueKey('follow-toggle'),
          focusNode: focusNode,
          onPressed: () {
            _toggle(context, store, drama);
            onToggled?.call();
          },
          style: FilledButton.styleFrom(
            minimumSize: Size(0, height),
            padding: EdgeInsets.fromLTRB(height / 4, 0, height * 0.35, 0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(corner),
            ),
            iconSize: height * 0.45,
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontSize: height >= 44 ? 15 : 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          icon: ToggleIconSwitcher(
            child: Icon(
              followed
                  ? (activeIcon ??
                        (localFavorites
                            ? Icons.favorite_rounded
                            : Icons.bookmark_rounded))
                  : (idleIcon ??
                        (localFavorites
                            ? Icons.favorite_border_rounded
                            : Icons.bookmark_border_rounded)),
              key: ValueKey(followed),
            ),
          ),
          label: Stack(
            alignment: Alignment.center,
            children: [
              Visibility(
                visible: false,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: Text(active),
              ),
              FadeSwitcher(
                duration: Motion.short,
                child: Text(followed ? active : idle, key: ValueKey(followed)),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class FollowIcon extends StatelessWidget {
  const FollowIcon({
    super.key,
    required this.store,
    required this.drama,
    required this.color,
    required this.activeColor,
    this.size = 24,
    this.extent = 48,
  });
  final LocalStore store;
  final Drama drama;
  final Color color;
  final Color activeColor;
  final double size;
  final double extent;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final localFavorites = HanimeLibraryScope.maybeOf(context) != null;
      final followed = store.isFavorite(drama.id);
      return Semantics(
        label: localFavorites
            ? (followed ? tr('已喜爱，轻点取消') : tr('我的喜爱'))
            : (followed ? tr('已追剧，轻点取消') : tr('追剧')),
        button: true,
        excludeSemantics: true,
        child: IconButton(
          key: const ValueKey('follow-toggle'),
          onPressed: () => _toggle(context, store, drama),
          style: IconButton.styleFrom(fixedSize: Size.square(extent)),
          icon: ToggleIconSwitcher(
            child: Icon(
              followed
                  ? (localFavorites
                        ? Icons.favorite_rounded
                        : Icons.bookmark_rounded)
                  : (localFavorites
                        ? Icons.favorite_border_rounded
                        : Icons.bookmark_add_outlined),
              key: ValueKey(followed),
              size: size,
              color: followed ? activeColor : color,
            ),
          ),
        ),
      );
    },
  );
}

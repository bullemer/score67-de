import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One tappable row of the ☰ menu. [value] is what [showMainMenu] returns.
class MenuEntry {
  const MenuEntry(this.value, this.icon, this.label);
  final String value;
  final IconData icon;
  final String label;
}

/// A titled group of rows.
class MenuSection {
  const MenuSection(this.title, this.entries);
  final String title;
  final List<MenuEntry> entries;
}

/// Everything the ☰ menu shows; the console decides which rows exist.
class MainMenuSpec {
  const MainMenuSpec({
    required this.title,
    required this.version,
    required this.closeLabel,
    required this.game,
    required this.navigation,
    required this.update,
    required this.exit,
    this.viewTitle = '',
    this.viewNote = '',
    this.views = const [],
    this.currentView = '',
  });

  final String title;
  final String version;
  final String closeLabel;
  final MenuSection game;
  final MenuSection navigation;
  final MenuEntry update;
  final MenuEntry exit;

  /// Basketball: the console views, one compact row (value, icon, label).
  final String viewTitle;
  final String viewNote;
  final List<MenuEntry> views;
  final String currentView;
}

const _exitColor = Color(0xffffb4ab);

/// The ☰ main menu: a drawer from the left with its own scroll. Closes on a
/// tap outside or Esc; returns the chosen entry's value (null: closed).
Future<String?> showMainMenu(BuildContext context, MainMenuSpec spec) =>
    showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: spec.closeLabel,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => Align(
        alignment: Alignment.centerLeft,
        child: MainMenuDrawer(spec: spec),
      ),
      transitionBuilder: (context, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(-1, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    );

class MainMenuDrawer extends StatelessWidget {
  const MainMenuDrawer({super.key, required this.spec});
  final MainMenuSpec spec;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final grey = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    void pick(String value) => Navigator.of(context).pop(value);

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(
        text.toUpperCase(),
        style: theme.textTheme.labelSmall?.copyWith(
          color: grey,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    Widget row(MenuEntry entry, {Color? color}) => ListTile(
      key: ValueKey('menu-${entry.value}'),
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(entry.icon, color: color),
      title: Text(entry.label, style: TextStyle(color: color, fontSize: 15)),
      onTap: () => pick(entry.value),
    );

    Widget section(MenuSection s) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [heading(s.title), for (final e in s.entries) row(e)],
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          key: const ValueKey('main-menu'),
          elevation: 16,
          color: theme.colorScheme.surfaceContainer,
          child: SizedBox(
            width: math.min(300, size.width * 0.85),
            height: size.height,
            child: SafeArea(
              right: false,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 8),
                children: [
                  // Header: which game, which app version.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                spec.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                spec.version,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: grey,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: spec.closeLabel,
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  if (spec.game.entries.isNotEmpty) ...[
                    const Divider(height: 1),
                    section(spec.game),
                  ],
                  if (spec.views.isNotEmpty) ...[
                    const Divider(height: 1),
                    heading(spec.viewTitle),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          for (final view in spec.views)
                            Expanded(
                              child: _ViewChoice(
                                entry: view,
                                selected: view.value == spec.currentView,
                                onTap: () => pick(view.value),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (spec.viewNote.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                        child: Text(
                          spec.viewNote,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: grey,
                          ),
                        ),
                      ),
                  ],
                  const Divider(height: 1),
                  section(spec.navigation),
                  const Divider(height: 1),
                  const SizedBox(height: 4),
                  row(spec.update),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  row(spec.exit, color: _exitColor),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One of the three view choices: icon over label, the current one filled.
class _ViewChoice extends StatelessWidget {
  const _ViewChoice({
    required this.entry,
    required this.selected,
    required this.onTap,
  });
  final MenuEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? scheme.onSecondaryContainer : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          key: ValueKey('menu-${entry.value}'),
          color: selected ? scheme.secondaryContainer : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? scheme.secondary : scheme.outlineVariant,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
              child: Column(
                children: [
                  Icon(entry.icon, size: 20, color: fg),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      entry.label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        color: fg,
                        fontWeight: selected ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/main_menu.dart';

MainMenuSpec spec({String current = 'view:ball', bool views = true}) =>
    MainMenuSpec(
      title: 'BSV – TOW',
      version: 'v0.48.4 · 05.12.2026 22:53',
      closeLabel: 'menu.close',
      game: const MenuSection('menu.section.game', [
        MenuEntry('teams', Icons.groups_outlined, 'teams.editor'),
        MenuEntry('viewer', Icons.visibility_outlined, 'menu.viewer'),
        MenuEntry('fullscreen', Icons.fullscreen, 'menu.fullscreen'),
      ]),
      viewTitle: 'view.menu',
      viewNote: 'view.default_hint',
      views: [
        if (views) ...const [
          MenuEntry('view:classic', Icons.view_quilt_outlined, 'Klassisch'),
          MenuEntry('view:ball', Icons.sports_basketball_outlined, 'Ball'),
          MenuEntry('view:board', Icons.scoreboard_outlined, 'Anzeigetafel'),
        ],
      ],
      currentView: current,
      navigation: const MenuSection('menu.section.navigation', [
        MenuEntry('start', Icons.home_outlined, 'menu.start'),
        MenuEntry('dashboard', Icons.dashboard_outlined, 'dashboard'),
        MenuEntry('tournament_new', Icons.emoji_events_outlined, 'tn'),
      ]),
      update: const MenuEntry('update', Icons.system_update_alt, 'update'),
      exit: const MenuEntry('exit', Icons.logout, 'menu.exit'),
    );

void main() {
  late List<String?> picked;

  Future<void> open(WidgetTester tester, Size size, MainMenuSpec s) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => IconButton(
              key: const ValueKey('open'),
              onPressed: () async => picked.add(await showMainMenu(context, s)),
              icon: const Icon(Icons.menu),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
  }

  setUp(() => picked = []);

  testWidgets('drawer from the left with sections in order', (tester) async {
    await open(tester, const Size(1440, 900), spec());
    final drawer = tester.getRect(find.byKey(const ValueKey('main-menu')));
    expect(drawer.left, 0);
    expect(drawer.width, 300);
    expect(drawer.height, 900);
    expect(find.text('BSV – TOW'), findsOneWidget);
    expect(find.text('v0.48.4 · 05.12.2026 22:53'), findsOneWidget);
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(y('MENU.SECTION.GAME'), lessThan(y('teams.editor')));
    expect(y('menu.fullscreen'), lessThan(y('VIEW.MENU')));
    expect(y('Anzeigetafel'), lessThan(y('MENU.SECTION.NAVIGATION')));
    expect(y('tn'), lessThan(y('update')));
    expect(y('update'), lessThan(y('menu.exit')));
    await tester.tap(find.byKey(const ValueKey('menu-dashboard')));
    await tester.pumpAndSettle();
    expect(picked, ['dashboard']);
    expect(find.byKey(const ValueKey('main-menu')), findsNothing);
  });

  testWidgets('the view row switches views, the current one marked', (
    tester,
  ) async {
    await open(tester, const Size(844, 390), spec());
    final ball = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('menu-view:ball')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(ball.properties.selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('menu-view:board')));
    await tester.pumpAndSettle();
    expect(picked, ['view:board']);
  });

  testWidgets('no view row outside basketball', (tester) async {
    await open(tester, const Size(844, 390), spec(views: false));
    expect(find.text('VIEW.MENU'), findsNothing);
    expect(find.byKey(const ValueKey('menu-view:ball')), findsNothing);
  });

  testWidgets('Esc and a tap outside close without a choice', (tester) async {
    await open(tester, const Size(1440, 900), spec());
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('main-menu')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(1000, 450));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('main-menu')), findsNothing);
    expect(picked, [null, null]);
  });

  for (final size in const [Size(780, 300), Size(390, 844), Size(844, 390)]) {
    testWidgets('every entry reachable at $size', (tester) async {
      await open(tester, size, spec());
      final drawer = tester.getRect(find.byKey(const ValueKey('main-menu')));
      expect(drawer.width, lessThanOrEqualTo(size.width * 0.85));
      // The last entry, scrolled into view inside the drawer, still works.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('menu-exit')),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const ValueKey('menu-exit')));
      await tester.pumpAndSettle();
      expect(picked, ['exit']);
    });
  }
}

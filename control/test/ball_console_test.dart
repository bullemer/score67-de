import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/ball_console.dart';
import 'package:score67_control/clock_stepper.dart';
import 'package:score67_control/match_console.dart';

Map<String, dynamic> game({String? ball, bool clock = true}) => {
  'sport': 'basketball',
  'phase': 'period_running',
  'period': 2,
  'period_count': 8,
  'period_length_min': 10,
  'foul_mode': 'both',
  'possession': ball,
  'clock': {'enabled': true, 'running': clock},
  'events': <dynamic>[],
  for (final (side, short, numbers) in [
    ('home', 'BSV', ['11', '33']),
    ('away', 'TOW', ['5', '12']),
  ])
    side: {
      'short': short,
      'color': side == 'home' ? '#c8102e' : '#1d4ed8',
      'score': 8,
      'counters': {'team_fouls': 0},
      'on_court': <String>[],
      'squad': [
        for (final n in numbers) {'id': '$side$n', 'number': n, 'name': ''},
      ],
    },
};

void main() {
  late List<String> log;
  // Set to hold the answer to an added player (no reception, refused, ...).
  Completer<bool>? addAnswer;

  Future<void> mount(
    WidgetTester tester,
    Map<String, dynamic> state, {
    bool clockNotStarted = false,
    Size size = const Size(844, 390),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final running = state['clock']['running'] == true;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: BallConsole(
            onAddPlayer: (team, number, name) async {
              log.add('add $team $number $name');
              return addAnswer == null ? true : addAnswer!.future;
            },
            onAdjustClock: (seconds) => log.add('adjust $seconds'),
            onAdjustScore: (team, delta) => log.add('score $team $delta'),
            log: const Text('BSV  Q2 08:45  2 PTS  #11'),
            base: MatchConsole(
              state: state,
              t: (key) => key,
              clock: '08:45',
              period: 'P2/8',
              running: running,
              onStartNext: () async => true,
              onStartClock: () async {
                log.add('clock_start');
                return true;
              },
              onToggleActive: (team, id) => log.add('court $team $id'),
              lineupMax: 5,
              canToggleClock: true,
              clockNotStarted: clockNotStarted,
              canTap: true,
              canWrite: true,
              connected: true,
              sync: const SizedBox(),
              onMenu: (_) => log.add('menu'),
              onToggleClock: () => log.add('toggle'),
              clockEdit: ClockEdit(
                seconds: 8 * 60 + 45,
                max: 600,
                label: 'clock_set',
                format: (s) =>
                    '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}',
              ),
              onUndo: () => log.add('undo'),
              onSubstitutions: (_) {},
              onAction: (action, team, player) =>
                  log.add('$action $team $player'),
              onPossession: (team) => log.add('ball $team'),
              onEditTeam: (_) {},
              onEditPlayer: (_, _) {},
              onScoreTap: (_) {},
              tabs: const [
                ('Feed', SizedBox()),
                ('Teams', SizedBox()),
                ('Periods', SizedBox()),
                ('Stats', SizedBox()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  setUp(() => log = []);

  testWidgets('shows the players of the team with the ball', (tester) async {
    await mount(tester, game(ball: 'away'));
    expect(find.text('5'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('11'), findsNothing);
    // The game flow has its own column and is no longer a tab.
    expect(find.textContaining('2 PTS'), findsOneWidget);
    expect(find.text('console.flow'), findsOneWidget);
    expect(find.text('Feed'), findsNothing);
    expect(find.text('Teams'), findsOneWidget);
  });

  testWidgets('action then player, or player then action', (tester) async {
    await mount(tester, game(ball: 'home'));
    await tester.tap(find.text('ball.made2'));
    await tester.pump();
    await tester.tap(find.text('11'));
    await tester.pump();
    await tester.tap(find.text('33'));
    await tester.pump();
    await tester.tap(find.text('ball.miss3'));
    await tester.pump();
    expect(log, ['2pt home home11', 'miss3 home home33']);
    // Nothing stays armed: a further player tap only selects.
    await tester.tap(find.text('11'));
    await tester.pump();
    expect(log.length, 2);
  });

  testWidgets('"book anyway" holds for one game, not for the next', (
    tester,
  ) async {
    Future<void> basket() async {
      await tester.tap(find.text('ball.made2'));
      await tester.pump();
      await tester.tap(find.text('11'));
      await tester.pump();
    }

    final first = game(ball: 'home', clock: false)..['match_id'] = 'm1';
    await mount(tester, first, clockNotStarted: true);
    await basket();
    expect(log, isEmpty);
    await tester.tap(find.text('console.book_anyway'));
    await tester.pump();
    await basket();
    expect(log, ['2pt home home11', '2pt home home11']);
    // Next game on the board, same period number: asked again.
    final next = game(ball: 'home', clock: false)..['match_id'] = 'm2';
    await mount(tester, next, clockNotStarted: true);
    await basket();
    expect(log.length, 2);
    expect(find.text('console.book_anyway'), findsOneWidget);
  });

  testWidgets('giving the ball starts a stopped clock, also to the same team', (
    tester,
  ) async {
    await mount(tester, game(ball: 'home', clock: false));
    await tester.tap(find.bySemanticsLabel('possession'));
    await tester.pump();
    expect(log, ['ball away', 'clock_start']);
    log.clear();
    await tester.tap(find.text('BSV').first); // inbound by the same team
    await tester.pump();
    expect(log, ['clock_start']);
  });

  testWidgets('a running clock is left alone when the ball changes', (
    tester,
  ) async {
    await mount(tester, game(ball: 'home'));
    await tester.tap(find.bySemanticsLabel('possession'));
    await tester.pump();
    expect(log, ['ball away']);
    await tester.tap(find.text('basketball.stop'));
    expect(log.last, 'toggle');
  });

  testWidgets('fouls and rebounds offer the defending team first', (
    tester,
  ) async {
    await mount(tester, game(ball: 'home'));
    await tester.tap(find.text('console.foul'));
    await tester.pump();
    expect(find.text('5'), findsOneWidget); // TOW defends
    await tester.tap(find.text('5'));
    await tester.pump();
    expect(log, ['foul away away5']);
    expect(find.text('11'), findsOneWidget); // back to the team with the ball
    // A defensive rebound hands the ball over; an offensive one does not.
    await tester.tap(find.text('console.reb'));
    await tester.pump();
    await tester.tap(find.text('12'));
    await tester.pump();
    expect(log.sublist(1), ['reb away away12', 'ball away']);
  });

  testWidgets(
    'bar and action buttons wear the colour of the team with the ball',
    (tester) async {
      Color bar() =>
          (tester
                      .widget<AnimatedContainer>(
                        find.byKey(const ValueKey('ball-header')),
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      Color button(String id) => tester
          .widget<Material>(find.byKey(ValueKey('ball-action-$id')))
          .color!;
      await mount(tester, game(ball: 'away'));
      expect(bar(), const Color(0xff1d4ed8));
      expect(button('2pt'), const Color(0xff1d4ed8));
      await tester.tap(find.text('ball.made2'));
      await tester.pump();
      expect(button('2pt'), Colors.white); // armed
      expect(button('3pt'), const Color(0xff1d4ed8));
      await tester.tap(find.text('ball.made2')); // disarm
      await tester.pump();
      await mount(tester, game(ball: 'home'));
      await tester.pumpAndSettle();
      expect(bar(), const Color(0xffc8102e));
      // Not started or in a break: neutral.
      await mount(tester, {...game(ball: 'home'), 'phase': 'break'});
      await tester.pumpAndSettle();
      expect(bar(), const Color(0xff111827));
      expect(button('2pt'), const Color(0xff1f2937));
    },
  );

  testWidgets('2 and 3 points are on top and larger than the rest', (
    tester,
  ) async {
    await mount(tester, game(ball: 'home'));
    Rect box(String id) =>
        tester.getRect(find.byKey(ValueKey('ball-action-$id')));
    expect(box('2pt').top, lessThan(box('3pt').top));
    expect(box('3pt').top, lessThan(box('ft_hit').top));
    for (final big in ['2pt', '3pt']) {
      expect(box(big).height, greaterThan(box('ft_hit').height));
    }
    // Every points button is wider than its miss button.
    for (final (made, miss) in [
      ('2pt', 'miss2'),
      ('3pt', 'miss3'),
      ('ft_hit', 'ft_miss'),
    ]) {
      expect(box(made).width, greaterThan(box(miss).width));
    }
    // The bar spans the screen; log header and tab row are equally tall.
    expect(
      tester.getSize(find.byKey(const ValueKey('ball-header'))).width,
      844,
    );
  });

  testWidgets('3x3: 1 and 2 points on top, free throws, no 3-pointers', (
    tester,
  ) async {
    await mount(tester, {...game(ball: 'home'), 'variant': '3x3'});
    Rect box(String id) =>
        tester.getRect(find.byKey(ValueKey('ball-action-$id')));
    expect(find.byKey(const ValueKey('ball-action-3pt')), findsNothing);
    expect(find.byKey(const ValueKey('ball-action-miss3')), findsNothing);
    expect(box('1pt').top, lessThan(box('2pt').top));
    expect(box('2pt').top, lessThan(box('ft_hit').top));
    expect(find.text('ball.fg1'), findsOneWidget);
    expect(find.text('ball.ft'), findsOneWidget);
    await tester.tap(find.text('ball.fg1'));
    await tester.pump();
    await tester.tap(find.text('11'));
    await tester.pump();
    await tester.tap(find.text('ball.made2'));
    await tester.pump();
    await tester.tap(find.text('33'));
    await tester.pump();
    await tester.tap(find.text('ball.fg1_miss'));
    await tester.pump();
    await tester.tap(find.text('11'));
    await tester.pump();
    expect(log, ['1pt home home11', '2pt home home33', 'miss1 home home11']);
  });

  testWidgets('the clock is corrected on screen, without a dialog', (
    tester,
  ) async {
    await mount(tester, game(ball: 'home'));
    String preview() =>
        tester.widget<Text>(find.byKey(const ValueKey('clock-preview'))).data!;
    await tester.tap(find.text('08:45'));
    await tester.pump();
    expect(preview(), '08:45');
    await tester.tap(find.byKey(const ValueKey('clock-step-10')));
    await tester.tap(find.byKey(const ValueKey('clock-step-10')));
    await tester.tap(find.byKey(const ValueKey('clock-step--1')));
    await tester.pump();
    expect(preview(), '09:04');
    await tester.tap(find.text('clock.apply'));
    await tester.pump();
    expect(log, ['adjust 19']);
    expect(find.byKey(const ValueKey('clock-preview')), findsNothing);
    // Never beyond the period (here 10 minutes) and never below zero.
    await tester.tap(find.text('08:45'));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const ValueKey('clock-step-60')));
    }
    await tester.pump();
    expect(preview(), '10:00');
    await tester.tap(find.text('cancel'));
    await tester.pump();
    expect(log.length, 1);
  });

  testWidgets('a wrong score is corrected on screen, without a dialog', (
    tester,
  ) async {
    await mount(tester, game(ball: 'home'));
    String preview() =>
        tester.widget<Text>(find.byKey(const ValueKey('score-preview'))).data!;
    await tester.tap(find.text('08').first); // BSV's score
    await tester.pump();
    expect(preview(), '8');
    await tester.tap(find.byKey(const ValueKey('score-step-3')));
    await tester.tap(find.byKey(const ValueKey('score-step--1')));
    await tester.pump();
    expect(preview(), '10');
    await tester.tap(find.text('save'));
    await tester.pump();
    expect(log, ['score home 2']);
    expect(find.byKey(const ValueKey('score-preview')), findsNothing);
    // Never below zero; nothing to save without a change.
    await tester.tap(find.text('08').last); // TOW
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const ValueKey('score-step--3')));
    }
    await tester.pump();
    expect(preview(), '0');
    await tester.tap(find.text('cancel'));
    await tester.pump();
    expect(log.length, 1);
  });

  testWidgets('team card, add player and long press on court', (tester) async {
    await mount(tester, game(ball: 'home'));
    await tester.tap(find.text('console.timeout'));
    await tester.pump();
    await tester.tap(find.text('ball.team'));
    await tester.pump();
    await tester.longPress(find.text('33'));
    await tester.pump();
    await tester.tap(find.text('ball.undo'));
    expect(log, ['timeout home null', 'court home home33', 'undo']);
  });

  testWidgets('players are typed in on the Scoring tab, without a dialog', (
    tester,
  ) async {
    await mount(tester, game(ball: 'away'));
    expect(find.byKey(const ValueKey('ball-add-number')), findsNothing);
    await tester.tap(find.text('ball.add_player'));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('ball-add-number')), '23');
    await tester.enterText(find.byKey(const ValueKey('ball-add-name')), 'Kim');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(log, ['add away 23 Kim']);
    expect(find.byType(Dialog), findsNothing);
    // Cleared and ready for the next player; an empty row adds nobody.
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('ball-add-number')))
          .controller!
          .text,
      '',
    );
    await tester.tap(find.byIcon(Icons.add).last);
    await tester.pump();
    expect(log.length, 1);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.byKey(const ValueKey('ball-add-number')), findsNothing);
  });

  testWidgets('without reception players are queued one after the other', (
    tester,
  ) async {
    addAnswer = Completer<bool>();
    addTearDown(() => addAnswer = null);
    await mount(tester, game(ball: 'away'));
    await tester.tap(find.text('ball.add_player'));
    await tester.pump();
    final number = find.byKey(const ValueKey('ball-add-number'));
    final name = find.byKey(const ValueKey('ball-add-name'));
    String text(Finder f) => tester.widget<TextField>(f).controller!.text;
    await tester.enterText(number, '23');
    // Enter in the number field goes to the name field, nothing is added.
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(tester.widget<TextField>(name).focusNode!.hasFocus, isTrue);
    await tester.enterText(name, 'Kim');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    // The first one is not confirmed yet; the next one can be typed anyway.
    expect(text(number), '');
    expect(tester.widget<TextField>(number).focusNode!.hasFocus, isTrue);
    await tester.enterText(number, '24');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(log, ['add away 23 Kim', 'add away 24 ']);
    // Both refused: the first one typed comes back (the fields were empty).
    addAnswer!.complete(false);
    await tester.pump();
    expect([text(number), text(name)], ['23', 'Kim']);
  });

  testWidgets('team tab and box score get the full width, without the log', (
    tester,
  ) async {
    await mount(tester, game(ball: 'home'));
    expect(find.text('console.flow'), findsOneWidget);
    await tester.tap(find.text('Teams'));
    await tester.pump();
    expect(find.text('console.flow'), findsNothing);
    await tester.tap(find.text('ball.scoring'));
    await tester.pump();
    expect(find.text('console.flow'), findsOneWidget);
  });

  for (final size in const [
    Size(1440, 900),
    Size(1920, 1080),
    Size(844, 390),
  ]) {
    testWidgets('the menu opens from the ball console at $size', (
      tester,
    ) async {
      await mount(tester, game(ball: 'home'), size: size);
      await tester.tap(find.byKey(const ValueKey('ball-menu')));
      await tester.pump();
      expect(log, ['menu']);
      expect(find.byTooltip('menu.title'), findsOneWidget);
    });
  }
}

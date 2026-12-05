import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/final_result.dart';

Map<String, dynamic> game(int home, int away, {List? shootout}) => {
  'home': {
    'name': 'Glühwein Gunners',
    'short': 'GLU',
    'color': '#facc15',
    'score': home,
  },
  'away': {
    'name': 'Santa Slam',
    'short': 'SAN',
    'color': '#1d4ed8',
    'score': away,
  },
  if (shootout != null) 'shootout': {'score': shootout},
};

String t(String key) =>
    {
      'final.winner': 'Sieger: {name}',
      'final.draw': 'Unentschieden',
      'final.end': 'Spiel beenden',
      'back': 'Zurück',
      'shootout.result': '{h}:{a} i. E.',
    }[key] ??
    key;

void main() {
  test('winner by score, then by shootout, else draw', () {
    expect(finalWinner(game(10, 6)), 'home');
    expect(finalWinner(game(5, 9)), 'away');
    expect(finalWinner(game(1, 1, shootout: [3, 4])), 'away');
    expect(finalWinner(game(2, 2)), isNull);
  });

  Future<List<String>> run(
    WidgetTester tester,
    Map<String, dynamic> state,
    String button, {
    String? winner,
  }) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                if (await confirmFinalResult(context, state: state, t: t)) {
                  sent.add('game_end');
                }
              },
              child: const Text('end'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('end'));
    await tester.pumpAndSettle();
    expect(find.text('GLU'), findsOneWidget);
    expect(find.text('SAN'), findsOneWidget);
    expect(
      find.text('${state['home']['score']} : ${state['away']['score']}'),
      findsOneWidget,
    );
    if (winner != null) expect(find.text(winner), findsOneWidget);
    await tester.tap(find.byKey(ValueKey(button)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('final-score')), findsNothing);
    return sent;
  }

  testWidgets('shows score, colours and winner; Zurück sends nothing', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                if (await confirmFinalResult(
                  context,
                  state: game(10, 6),
                  t: t,
                )) {
                  sent.add('game_end');
                }
              },
              child: const Text('end'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('end'));
    await tester.pumpAndSettle();
    expect(find.text('10 : 6'), findsOneWidget);
    expect(find.text('Sieger: Glühwein Gunners'), findsOneWidget);
    final glu = tester.widget<Container>(
      find
          .ancestor(of: find.text('GLU'), matching: find.byType(Container))
          .first,
    );
    expect((glu.decoration as BoxDecoration).color, const Color(0xfffacc15));
    await tester.tap(find.text('Zurück'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
  });

  testWidgets('Spiel beenden confirms exactly once', (tester) async {
    expect(await run(tester, game(5, 9), 'final-end'), ['game_end']);
  });

  testWidgets('draw and shootout are spelled out', (tester) async {
    expect(
      await run(tester, game(2, 2), 'final-back', winner: 'Unentschieden'),
      isEmpty,
    );
    expect(
      await run(
        tester,
        game(1, 1, shootout: [3, 4]),
        'final-end',
        winner: 'Sieger: Santa Slam',
      ),
      ['game_end'],
    );
    expect(find.text('3:4 i. E.'), findsNothing);
  });
}

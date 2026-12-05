import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/box_score.dart';

Map<String, dynamic> p(String id, String number) => {
  'id': id,
  'number': number,
  'name': '',
};

void main() {
  test('log time counts up across periods', () {
    Map<String, dynamic> entry(int period, int clockMs, {int? duration}) => {
      'period': period,
      'period_count': 4,
      'period_length_min': 10,
      'period_duration_ms': duration ?? 600000,
      'clock_ms': clockMs,
    };
    expect(gameClock(basketballGameMs(entry(1, 94300))), '01:34');
    expect(gameClock(basketballGameMs(entry(2, 203000))), '13:23');
    expect(gameClock(basketballGameMs(entry(4, 600000))), '40:00');
    // Overtime periods of 5 minutes follow the 40 minutes of regular time.
    expect(
      gameClock(basketballGameMs(entry(5, 61000, duration: 300000))),
      '41:01',
    );
    expect(gameClock(basketballGameMs(entry(6, 0, duration: 300000))), '45:00');
  });

  test('basketball box score: points, free throws, minutes per period', () {
    var id = 0;
    Map<String, dynamic> e(String type, Map<String, dynamic> data) => {
      'id': ++id,
      'type': type,
      'cancelled': false,
      ...data,
    };
    final state = <String, dynamic>{
      'sport': 'basketball',
      'clock': {'enabled': true},
      'home': {
        'squad': [p('a', '4'), p('b', '5'), p('c', '6')],
      },
      'away': {'squad': []},
      'events': [
        e('lineup', {
          'team': 'home',
          'period': 0,
          'clock_ms': null,
          'entered': [p('a', '4'), p('b', '5')],
          'left': [],
        }),
        e('period_start', {'period': 1, 'clock_ms': 0}),
        e('score', {
          'team': 'home',
          'period': 1,
          'points': 2,
          'player': p('a', '4'),
        }),
        e('score', {
          'team': 'home',
          'period': 1,
          'points': 1,
          'detail': 'free_throw',
          'player': p('a', '4'),
        }),
        e('free_throw_missed', {
          'team': 'home',
          'period': 1,
          'player': p('a', '4'),
        }),
        e('score', {
          'team': 'home',
          'period': 1,
          'points': 3,
          'player': p('b', '5'),
          'corrected': true,
        }),
        e('lineup', {
          'team': 'home',
          'period': 1,
          'clock_ms': 120000,
          'entered': [p('c', '6')],
          'left': [p('b', '5')],
        }),
        e('period_end', {'period': 1, 'clock_ms': 300000}),
        e('period_start', {'period': 2, 'clock_ms': 0}),
        e('score', {
          'team': 'home',
          'period': 2,
          'points': 3,
          'player': p('c', '6'),
        }),
        e('rebound', {'team': 'home', 'period': 2, 'player': p('c', '6')}),
        e('personal_foul', {
          'team': 'home',
          'period': 2,
          'player': p('a', '4'),
        }),
        e('score', {
          'team': 'home',
          'period': 2,
          'points': 2,
          'cancelled': true,
          'player': p('a', '4'),
        }),
      ],
    };
    final all = boxScore(state, 'home', null, 60000);
    final a = all.players[0], b = all.players[1], c = all.players[2];
    expect([a.pts, a.ftm, a.fta, a.two, a.pf], [3, 1, 2, 1, 1]);
    expect(b.pts, 0, reason: 'a corrected basket does not count');
    expect([c.pts, c.three, c.reb], [3, 1, 1]);
    // a: 5:00 in period 1 + 1:00 of the running period 2; b: 2:00; c: 3:00 + 1:00.
    expect([a.ms, b.ms, c.ms], [360000, 120000, 240000]);
    expect(all.total.pts, 6);
    expect(all.minutes, isTrue);
    final second = boxScore(state, 'home', 2, 60000);
    expect(
      [second.players[0].ms, second.players[0].pts, second.players[2].pts],
      [60000, 0, 3],
    );
  });

  test('3x3 box score: 1-point and 2-point baskets apart from free throws', () {
    var id = 0;
    Map<String, dynamic> e(String type, Map<String, dynamic> data) => {
      'id': ++id,
      'type': type,
      'cancelled': false,
      'period': 1,
      'team': 'home',
      'variant': '3x3',
      'player': p('a', '4'),
      ...data,
    };
    final state = <String, dynamic>{
      'sport': 'basketball',
      'variant': '3x3',
      'clock': {'enabled': true},
      'home': {
        'squad': [p('a', '4')],
      },
      'away': {'squad': []},
      'events': [
        e('score', {'points': 1}),
        e('score', {'points': 1}),
        e('one_missed', {}),
        e('score', {'points': 2}),
        e('two_missed', {}),
        e('score', {'points': 1, 'detail': 'free_throw'}),
      ],
    };
    final a = boxScore(state, 'home', null, 0).players.single;
    expect(
      [a.pts, a.one, a.oneAttempts, a.two, a.twoAttempts],
      [5, 2, 3, 1, 2],
    );
    expect([a.ftm, a.fta, a.three], [1, 1, 0]);
    expect(fieldGoalPercent(a), '60%');
  });

  test('football box score: goals and cards, team row for unattributed', () {
    final state = <String, dynamic>{
      'sport': 'football',
      'clock': {'enabled': true},
      'home': {
        'squad': [p('x', '9')],
      },
      'away': {'squad': []},
      'events': [
        {
          'id': 1,
          'type': 'score',
          'team': 'home',
          'period': 1,
          'points': 1,
          'cancelled': false,
          'player': p('x', '9'),
        },
        {
          'id': 2,
          'type': 'score',
          'team': 'home',
          'period': 1,
          'points': 1,
          'cancelled': false,
        },
        {
          'id': 3,
          'type': 'yellow_card',
          'team': 'home',
          'period': 2,
          'cancelled': false,
          'player': p('x', '9'),
        },
      ],
    };
    final box = boxScore(state, 'home', null, 0);
    expect(
      [
        box.players[0].goals,
        box.players[0].yellow,
        box.team.goals,
        box.total.goals,
      ],
      [1, 1, 1, 2],
    );
    expect(box.minutes, isFalse, reason: 'no lineup was used');
  });

  test('an own goal counts for the team, not for the opponent who scored it', () {
    final state = <String, dynamic>{
      'sport': 'football',
      'clock': {'enabled': true},
      'home': {
        'squad': [p('h', '7')],
      },
      'away': {
        'squad': [p('a', '4')],
      },
      'events': [
        {
          'id': 1,
          'type': 'score',
          'team': 'home',
          'detail': 'own_goal',
          'period': 1,
          'points': 1,
          'cancelled': false,
          'player': p('a', '4'),
        },
      ],
    };
    final home = boxScore(state, 'home', null, 0);
    expect([for (final r in home.players) r.id], ['h']);
    expect([home.team.goals, home.total.goals], [1, 1]);
    final away = boxScore(state, 'away', null, 0);
    expect([away.players.single.goals, away.total.goals], [0, 0]);
  });
}

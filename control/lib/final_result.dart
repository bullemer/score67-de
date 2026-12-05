import 'package:flutter/material.dart';

/// 'home', 'away' or null (draw): the higher score, else the penalty shootout.
String? finalWinner(Map state) {
  int score(String team) => (state[team]['score'] as num?)?.toInt() ?? 0;
  final h = score('home'), a = score('away');
  if (h != a) return h > a ? 'home' : 'away';
  final shootout = (state['shootout'] as Map?)?['score'] as List?;
  if (shootout != null && shootout[0] != shootout[1]) {
    return (shootout[0] as num) > (shootout[1] as num) ? 'home' : 'away';
  }
  return null;
}

Color _color(Object? hex) {
  final value = '$hex'.replaceFirst('#', '');
  return value.length == 6
      ? Color(int.parse('ff$value', radix: 16))
      : const Color(0xff64748b);
}

/// The one confirmation before a match ends: the score with the teams' short
/// names in their colours and the winner spelled out, so a game scored for the
/// wrong team all along is caught before it counts. True = end the game.
Future<bool> confirmFinalResult(
  BuildContext context, {
  required Map state,
  required String Function(String) t,
  Widget? details,
}) async {
  Widget side(String team) {
    final color = _color(state[team]['color']);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '${state[team]['short'] ?? ''}',
        style: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w900,
          color: color.computeLuminance() > 0.5 ? Colors.black : Colors.white,
        ),
      ),
    );
  }

  final winner = finalWinner(state);
  final shootout = (state['shootout'] as Map?)?['score'] as List?;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          alignment: Alignment.topCenter,
          insetPadding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    key: const ValueKey('final-score'),
                    children: [
                      side('home'),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          '${state['home']['score']} : ${state['away']['score']}',
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      side('away'),
                    ],
                  ),
                ),
                if (shootout != null)
                  Text(
                    t('shootout.result')
                        .replaceAll('{h}', '${shootout[0]}')
                        .replaceAll('{a}', '${shootout[1]}'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xffb6f36e),
                    ),
                  ),
                const SizedBox(height: 10),
                Text(
                  winner == null
                      ? t('final.draw')
                      : t(
                          'final.winner',
                        ).replaceAll('{name}', '${state[winner]['name']}'),
                  key: const ValueKey('final-winner'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (details != null) ...[const SizedBox(height: 8), details],
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('final-back'),
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('back')),
            ),
            FilledButton(
              key: const ValueKey('final-end'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('final.end')),
            ),
          ],
        ),
      ) ??
      false;
}

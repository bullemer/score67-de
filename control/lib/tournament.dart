import 'dart:async';

import 'package:flutter/material.dart';
import 'basketball_variant.dart';
import 'shot_clock.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

/// Tournaments: one day, one to four groups (everyone plays everyone in their
/// group), then optionally a knockout round up to the final. A tournament is
/// one scoreboard; its games are ordinary games scored with the console
/// (backend/score67/tournament.py).
typedef TournamentApi =
    Future<dynamic> Function(
      String path,
      String method,
      Map<String, dynamic>? body,
    );

String _two(int v) => v.toString().padLeft(2, '0');

/// The server's error code from an ApiError ("ApiError:active_scoreboard_exists").
String apiCode(Object error) =>
    RegExp(r'^ApiError:\s*([a-z_]+)$').firstMatch('$error')?.group(1) ??
    'generic';
String clockOf(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';
String dayOf(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year}';

Color colorOf(String? hex) {
  final value = int.tryParse(
    (hex ?? '#888888').replaceFirst('#', ''),
    radix: 16,
  );
  return Color(0xff000000 | (value ?? 0x888888));
}

Widget _dot(String? hex, {double size = 14}) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(
    color: colorOf(hex),
    shape: BoxShape.circle,
    border: Border.all(color: Colors.white24),
  ),
);

const _running = ['period_running', 'break', 'shootout'];
const _groupNames = 'ABCD';

/// Knockout rounds the server can draw: "groups-teams in the first round"
/// (backend tournament.SEEDS).
const _seeds = {'1-2', '1-4', '1-8', '2-2', '2-4', '2-8', '4-4', '4-8'};

/// Can this knockout round (teams in its first round) be drawn from the groups?
bool _knockoutPossible(int groups, List<int> sizes, int k) =>
    k == 0 ||
    (_seeds.contains('$groups-$k') &&
        sizes.isNotEmpty &&
        k ~/ groups <= sizes.reduce((a, b) => a < b ? a : b));

/// A game for third place: the semi-final losers, or with only a final the
/// next two of the table (one group of 4+) or both runners-up (two groups).
bool _thirdPossible(int groups, List<int> sizes, int k) =>
    _knockoutPossible(groups, sizes, k) &&
    (k >= 4 || (k == 2 && (groups == 2 || (groups == 1 && sizes[0] >= 4))));

/// Saved teams shown before "show all" (the rest is found with the search).
const _savedShown = 12;
const _colors = [
  '#c8102e',
  '#1d4ed8',
  '#16a34a',
  '#facc15',
  '#f97316',
  '#7c3aed',
  '#111827',
  '#ffffff',
];

/// − value + with a label, for minutes and counts.
class _Stepper extends StatelessWidget {
  final String label;
  final int value, min, max;
  final ValueChanged<int> onChanged;
  final String? suffix;
  const _Stepper({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.suffix,
  });
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: Color(0xffb5c2d4))),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '−',
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove),
          ),
          SizedBox(
            width: 56,
            child: Text(
              '$value${suffix ?? ''}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: '+',
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    ],
  );
}

/// /tournament/new: name, sport, start, format and teams on one page; the
/// schedule is made by the server and can be reordered afterwards.
class TournamentCreatePage extends StatefulWidget {
  final TournamentApi api;
  final String Function(String) t;
  final void Function(String) navigate;
  final String language;
  final void Function(String slug, String pin) savePin;
  final DateTime Function() clock;
  const TournamentCreatePage({
    super.key,
    required this.api,
    required this.t,
    required this.navigate,
    required this.language,
    required this.savePin,
    this.clock = DateTime.now,
  });
  @override
  State<TournamentCreatePage> createState() => _TournamentCreatePageState();
}

class _TournamentCreatePageState extends State<TournamentCreatePage> {
  final name = TextEditingController(), newTeam = TextEditingController();
  final newTeamFocus = FocusNode();
  String sport = 'football', newColor = _colors.first, error = '';
  // Basketball play mode of every game: '5x5' or '3x3'.
  String variant = '5x5';

  /// Shot clock of every game (basketball; off by default).
  ShotClockConfig shot = const ShotClockConfig();
  late DateTime start;
  // One running game time by default (e.g. 10 minutes), no break between games.
  int periods = 1, minutes = 10, breakMinutes = 0;

  /// Groups (1–4) and teams in the first knockout round (0 = none, 2 = final,
  /// 4 = semi-finals, 8 = quarter-finals).
  int groups = 1, knockout = 0;
  bool thirdPlace = false, showAllSaved = false;
  final search = TextEditingController();
  bool busy = false;
  List<Map<String, dynamic>> saved = [];

  /// This browser's (or account's) current tournaments, shown on top so an
  /// existing one is found here, not created a second time.
  List<Map<String, dynamic>> mine = [];

  /// The tournament's teams: {saved_team_id?, name, color}.
  final teams = <Map<String, dynamic>>[];
  String t(String key) => widget.t(key);

  @override
  void initState() {
    super.initState();
    final now = widget.clock();
    // The next full half hour today.
    final next = now.add(Duration(minutes: 30 - now.minute % 30));
    start = DateTime(next.year, next.month, next.day, next.hour, next.minute);
    name.text =
        '${t('tournament.default_name')} ${_two(now.day)}.${_two(now.month)}.';
    loadSaved();
    loadMine();
  }

  Future<void> loadMine() async {
    try {
      final result = await widget.api('/api/dashboard', 'GET', null);
      final list = [
        for (final b in result['boards'] as List)
          if (b['tournament'] != null && b['tournament']['archived'] != true)
            {'slug': b['slug'], ...Map<String, dynamic>.from(b['tournament'])},
      ];
      if (mounted) setState(() => mine = list);
    } catch (_) {}
  }

  @override
  void dispose() {
    name.dispose();
    newTeam.dispose();
    search.dispose();
    newTeamFocus.dispose();
    super.dispose();
  }

  Future<void> loadSaved() async {
    try {
      final result = await widget.api('/api/teams?sport=$sport', 'GET', null);
      if (mounted) {
        setState(
          () =>
              saved = List<Map<String, dynamic>>.from(result['teams'] as List),
        );
      }
    } catch (_) {}
  }

  /// A team's group: chosen, or spread in turn (A, B, A, B, ...).
  int groupOf(int i) =>
      groups == 1 ? 0 : (teams[i]['group'] as int? ?? i % groups);
  List<int> get groupSizes {
    final sizes = List.filled(groups, 0);
    for (var i = 0; i < teams.length; i++) {
      sizes[groupOf(i)]++;
    }
    return sizes;
  }

  bool get groupsOk => groupSizes.every((n) => n >= (groups == 1 ? 3 : 2));
  bool knockoutOk(int k) => _knockoutPossible(groups, groupSizes, k);

  void setGroups(int value) => setState(() {
    groups = value;
    for (final team in teams) {
      team.remove('group');
    }
    fixKnockout();
  });

  /// Keeps the knockout choice possible after teams or groups change.
  void fixKnockout() {
    if (!knockoutOk(knockout)) knockout = 0;
    if (!_thirdPossible(groups, groupSizes, knockout)) thirdPlace = false;
  }

  int get knockoutGames =>
      knockout == 0 ? 0 : knockout - 1 + (thirdPlace ? 1 : 0);
  int get gameCount =>
      groupSizes.fold(0, (sum, n) => sum + n * (n - 1) ~/ 2) + knockoutGames;
  DateTime get end => start.add(
    Duration(
      minutes: gameCount * (periods * minutes + breakMinutes) - breakMinutes,
    ),
  );

  bool chosen(Map saved) => teams.any((t) => t['saved_team_id'] == saved['id']);

  void toggle(Map<String, dynamic> team) => setState(() {
    if (chosen(team)) {
      teams.removeWhere((t) => t['saved_team_id'] == team['id']);
    } else if (teams.length < 16) {
      teams.add({
        'saved_team_id': team['id'],
        'name': team['name'],
        'color': team['color'],
      });
    }
    fixKnockout();
  });

  /// Saved teams to show as chips: the search's hits, otherwise the chosen
  /// ones first and the first few others (all after "show all").
  List<Map<String, dynamic>> get shownSaved {
    final query = search.text.trim().toLowerCase();
    if (query.isNotEmpty) {
      return [
        for (final team in saved)
          if ((team['name'] as String).toLowerCase().contains(query) ||
              ((team['short'] as String?) ?? '').toLowerCase().contains(query))
            team,
      ];
    }
    final ordered = [...saved.where(chosen), ...saved.where((s) => !chosen(s))];
    return showAllSaved || ordered.length <= _savedShown
        ? ordered
        : ordered.sublist(0, _savedShown);
  }

  void addTeam() {
    final value = newTeam.text.trim();
    if (value.isEmpty) return;
    if (teams.any(
      (t) => (t['name'] as String).toLowerCase() == value.toLowerCase(),
    )) {
      setState(() => error = 'duplicate_team');
      return;
    }
    final known = saved.where(
      (s) => (s['name'] as String).toLowerCase() == value.toLowerCase(),
    );
    setState(() {
      error = '';
      if (known.isNotEmpty) {
        toggle(known.first);
      } else if (teams.length < 16) {
        teams.add({'name': value, 'color': newColor});
        // Next colour for the next team.
        newColor = _colors[(_colors.indexOf(newColor) + 1) % _colors.length];
      }
      fixKnockout();
      newTeam.clear();
    });
  }

  Future<void> pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: start,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(
        () => start = DateTime(
          picked.year,
          picked.month,
          picked.day,
          start.hour,
          start.minute,
        ),
      );
    }
  }

  Future<void> pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
    );
    if (picked != null) {
      setState(
        () => start = DateTime(
          start.year,
          start.month,
          start.day,
          picked.hour,
          picked.minute,
        ),
      );
    }
  }

  Future<void> create() async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final result = await widget.api('/api/tournaments', 'POST', {
        'name': name.text.trim(),
        'sport': sport,
        if (sport == 'basketball') 'basketball_variant': variant,
        if (sport == 'basketball' && shot.enabled) 'shot_clock': shot.toJson(),
        'language': widget.language,
        'starts_at': start.millisecondsSinceEpoch,
        'periods': periods,
        'minutes': minutes,
        'break_minutes': breakMinutes,
        'tz': start.timeZoneOffset.inMinutes,
        'groups': groups,
        'knockout': knockout,
        'third_place': thirdPlace,
        'teams': [
          for (final (i, team) in teams.indexed)
            {
              if (team['saved_team_id'] != null)
                'saved_team_id': team['saved_team_id']
              else ...{
                'name': team['name'],
                'color': team['color'],
              },
              if (groups > 1) 'group': groupOf(i),
            },
        ],
      });
      widget.savePin(result['slug'], result['pin']);
      widget.navigate('/s/${result['slug']}/tournament');
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = apiCode(e);
        });
      }
    }
  }

  Widget heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (mine.isNotEmpty) ...[
        Text(
          t('tournament.list'),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        for (final m in mine)
          Card(
            child: ListTile(
              key: ValueKey('mine-${m['slug']}'),
              leading: const Icon(Icons.emoji_events_outlined),
              title: Text(m['name']),
              subtitle: Text(
                '${dayOf(DateTime.fromMillisecondsSinceEpoch(m['starts_at']))} · ${m['teams']} ${t('tournament.teams')} · ${m['played'] ?? 0}/${m['games']} ${t('tournament.played')}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => widget.navigate('/s/${m['slug']}/tournament'),
            ),
          ),
        const SizedBox(height: 24),
      ],
      Text(
        t('tournament.new'),
        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      Text(
        t('tournament.new.note'),
        style: const TextStyle(color: Color(0xffb5c2d4)),
      ),
      const SizedBox(height: 18),
      TextField(
        key: const ValueKey('tournament-name'),
        controller: name,
        maxLength: 80,
        decoration: InputDecoration(labelText: t('tournament.name')),
        onChanged: (_) => setState(() {}),
      ),
      SegmentedButton<String>(
        segments: [
          ButtonSegment(value: 'football', label: Text(t('football'))),
          ButtonSegment(value: 'basketball', label: Text(t('basketball'))),
        ],
        selected: {sport},
        onSelectionChanged: (v) {
          setState(() {
            sport = v.first;
            variant = '5x5';
            if (sport != 'basketball' && periods > 2) periods = 2;
            // Saved teams belong to one sport.
            teams.removeWhere((t) => t['saved_team_id'] != null);
          });
          loadSaved();
        },
      ),
      if (sport == 'basketball') ...[
        const SizedBox(height: 8),
        BasketballVariantChoice(
          value: variant,
          t: t,
          onChanged: (v) => setState(() {
            variant = v;
            shot = ShotClockConfig.defaults(v, enabled: shot.enabled);
            // 3x3 plays one period of 10 minutes.
            if (v == '3x3') {
              periods = threeByThreePeriods;
              minutes = threeByThreeMinutes;
            }
          }),
        ),
        ShotClockSetup(
          value: shot,
          t: t,
          onChanged: (v) => setState(() => shot = v),
        ),
      ],
      heading(t('tournament.when')),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: pickDate,
            icon: const Icon(Icons.event),
            label: Text(dayOf(start)),
          ),
          OutlinedButton.icon(
            key: const ValueKey('tournament-time'),
            onPressed: pickTime,
            icon: const Icon(Icons.schedule),
            label: Text(clockOf(start)),
          ),
        ],
      ),
      heading(t('tournament.format')),
      // One running game time (no halves) is the usual tournament format.
      SegmentedButton<int>(
        key: const ValueKey('tournament-periods'),
        segments: [
          ButtonSegment(value: 1, label: Text(t('tournament.format.single'))),
          ButtonSegment(value: 2, label: Text(t('tournament.format.halves'))),
          if (sport == 'basketball') ...[
            ButtonSegment(
              value: 4,
              label: Text(t('tournament.format.quarters')),
            ),
            ButtonSegment(
              value: 8,
              label: Text(t('tournament.format.eighths')),
            ),
          ],
        ],
        selected: {periods},
        onSelectionChanged: (v) => setState(() => periods = v.first),
      ),
      if (sport == 'basketball' && variant != '3x3')
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              // Common basketball formats in one tap (youth: 8 × 5).
              for (final format in const [
                [4, 10],
                [4, 12],
                [8, 5],
                [2, 20],
              ])
                ChoiceChip(
                  key: ValueKey('tournament-format-${format[0]}x${format[1]}'),
                  label: Text('${format[0]} × ${format[1]}'),
                  selected: periods == format[0] && minutes == format[1],
                  onSelected: (_) => setState(() {
                    periods = format[0];
                    minutes = format[1];
                  }),
                ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 24,
        runSpacing: 8,
        children: [
          _Stepper(
            label: t(
              periods == 1
                  ? 'tournament.minutes_game'
                  : periods == 2
                  ? 'tournament.minutes'
                  : periods == 4
                  ? 'tournament.minutes_quarter'
                  : 'tournament.minutes_period',
            ),
            value: minutes,
            min: 1,
            max: 60,
            suffix: "'",
            onChanged: (v) => setState(() => minutes = v),
          ),
          _Stepper(
            label: t('tournament.break'),
            value: breakMinutes,
            min: 0,
            max: 60,
            suffix: "'",
            onChanged: (v) => setState(() => breakMinutes = v),
          ),
        ],
      ),
      heading(t('tournament.groups')),
      SegmentedButton<int>(
        key: const ValueKey('tournament-groups'),
        segments: [
          for (final n in [1, 2, 3, 4])
            ButtonSegment(value: n, label: Text('$n')),
        ],
        selected: {groups},
        onSelectionChanged: (v) => setGroups(v.first),
      ),
      if (groups > 1)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            t('tournament.groups.note'),
            style: const TextStyle(color: Color(0xffb5c2d4)),
          ),
        ),
      heading(t('tournament.knockout')),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final k in [0, 2, 4, 8])
            ChoiceChip(
              key: ValueKey('knockout-$k'),
              label: Text(t('tournament.knockout.$k')),
              selected: knockout == k,
              onSelected: knockoutOk(k)
                  ? (_) => setState(() {
                      knockout = k;
                      fixKnockout();
                    })
                  : null,
            ),
        ],
      ),
      if (knockout > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            t(
              'tournament.knockout.note',
            ).replaceAll('{n}', '${knockout ~/ groups}'),
            style: const TextStyle(color: Color(0xffb5c2d4)),
          ),
        ),
      if (knockout > 0)
        SwitchListTile(
          key: const ValueKey('tournament-third'),
          contentPadding: EdgeInsets.zero,
          title: Text(t('tournament.third_place')),
          value: thirdPlace,
          onChanged: _thirdPossible(groups, groupSizes, knockout)
              ? (v) => setState(() => thirdPlace = v)
              : null,
        ),
      heading('${t('tournament.teams_title')} (${teams.length})'),
      if (saved.isNotEmpty) ...[
        Text(
          t('tournament.saved_teams'),
          style: const TextStyle(color: Color(0xffb5c2d4)),
        ),
        // Many saved teams: find one by name instead of scrolling the chips.
        if (saved.length > 8)
          TextField(
            key: const ValueKey('tournament-search'),
            controller: search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText: t('tournament.search_teams'),
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: t('remove'),
                      onPressed: () => setState(search.clear),
                      icon: const Icon(Icons.clear),
                    ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final team in shownSaved)
              FilterChip(
                avatar: _dot(team['color']),
                label: Text(team['name']),
                selected: chosen(team),
                onSelected: (_) => toggle(team),
              ),
            if (search.text.trim().isEmpty &&
                !showAllSaved &&
                saved.length > _savedShown)
              ActionChip(
                key: const ValueKey('tournament-show-all'),
                avatar: const Icon(Icons.expand_more, size: 18),
                label: Text(
                  t('tournament.show_all').replaceAll('{n}', '${saved.length}'),
                ),
                onPressed: () => setState(() => showAllSaved = true),
              ),
          ],
        ),
        if (search.text.trim().isNotEmpty && shownSaved.isEmpty)
          Text(
            t('tournament.no_match'),
            style: const TextStyle(color: Color(0xffb5c2d4)),
          ),
        const SizedBox(height: 12),
      ],
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('tournament-new-team'),
              controller: newTeam,
              focusNode: newTeamFocus,
              maxLength: 60,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: t('tournament.add_team'),
                counterText: '',
              ),
              // Keeps the field focused (onSubmitted would unfocus it first):
              // the next team can be typed right away.
              onEditingComplete: addTeam,
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('tournament-add-team'),
            onPressed: teams.length < 16 ? addTeam : null,
            child: const Icon(Icons.add),
          ),
        ],
      ),
      Wrap(
        children: [
          for (final c in _colors)
            IconButton(
              tooltip: c,
              onPressed: () => setState(() => newColor = c),
              icon: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: colorOf(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: c == newColor
                        ? const Color(0xffb6f36e)
                        : Colors.white24,
                    width: c == newColor ? 3 : 1,
                  ),
                ),
              ),
            ),
        ],
      ),
      for (final (i, team) in teams.indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              _dot(team['color'], size: 20),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${i + 1}. ${team['name']}',
                      style: const TextStyle(fontSize: 16),
                    ),
                    Text(
                      t(
                        team['saved_team_id'] != null
                            ? 'tournament.from_saved'
                            : 'tournament.will_be_saved',
                      ),
                      style: const TextStyle(
                        color: Color(0xffb5c2d4),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              // Tap: next group.
              if (groups > 1)
                ActionChip(
                  key: ValueKey('team-group-$i'),
                  tooltip: t('tournament.group'),
                  label: Text(
                    _groupNames[groupOf(i)],
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  onPressed: () => setState(() {
                    team['group'] = (groupOf(i) + 1) % groups;
                    fixKnockout();
                  }),
                ),
              IconButton(
                tooltip: t('remove'),
                onPressed: () => setState(() {
                  teams.removeAt(i);
                  fixKnockout();
                }),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      const SizedBox(height: 16),
      if (teams.length >= 3 && !groupsOk)
        Text(
          t('error.group_too_small'),
          style: const TextStyle(color: Color(0xffffb4ab)),
        )
      else if (teams.length >= 3)
        Text(
          t('tournament.summary')
              .replaceAll('{teams}', '${teams.length}')
              .replaceAll('{games}', '$gameCount')
              .replaceAll('{start}', clockOf(start))
              .replaceAll('{end}', clockOf(end)),
          style: const TextStyle(fontSize: 16, color: Color(0xffb6f36e)),
        )
      else
        Text(
          t('tournament.min_teams'),
          style: const TextStyle(color: Color(0xffb5c2d4)),
        ),
      if (error.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            t('error.$error'),
            style: const TextStyle(color: Color(0xffffb4ab)),
          ),
        ),
      const SizedBox(height: 16),
      FilledButton(
        key: const ValueKey('tournament-create'),
        onPressed:
            busy || teams.length < 3 || !groupsOk || name.text.trim().isEmpty
            ? null
            : create,
        child: Text(t('tournament.create')),
      ),
      const SizedBox(height: 40),
    ],
  );
}

/// `/s/<slug>/tournament`: what is on now, the schedule (drag to reorder, tap
/// for result or start), the standings and sharing (WhatsApp, LED panels).
class TournamentPage extends StatefulWidget {
  final String slug;
  final TournamentApi api;
  final String Function(String) t;
  final void Function(String) navigate;
  final void Function(String url) openLink;
  final Duration refreshEvery;

  /// The PIN kept by the browser that created the tournament (null elsewhere).
  final String? pin;
  const TournamentPage({
    super.key,
    required this.slug,
    required this.api,
    required this.t,
    required this.navigate,
    required this.openLink,
    this.refreshEvery = const Duration(seconds: 5),
    this.pin,
  });
  @override
  State<TournamentPage> createState() => _TournamentPageState();
}

class _TournamentPageState extends State<TournamentPage> {
  /// Other open games of this browser that keep a tournament game from
  /// starting (one unfinished scoreboard per browser), and the game to start.
  List<Map<String, dynamic>> blockers = [];
  Map? pendingStart;
  Map<String, dynamic>? data;
  String tab = 'schedule', error = '', note = '';
  String? open; // match id of the game whose actions are shown
  bool busy = false;
  Timer? timer;
  final home = TextEditingController(), away = TextEditingController();
  String t(String key) => widget.t(key);
  String get base => '/api/s/${widget.slug}/tournament';

  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(widget.refreshEvery, (_) {
      if (!busy) load();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    home.dispose();
    away.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final result = await widget.api(base, 'GET', null);
      if (mounted) {
        setState(() {
          data = Map<String, dynamic>.from(result);
          if (error == 'network') error = '';
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'network');
    }
  }

  Future<void> send(
    String path,
    String method,
    Map<String, dynamic> body, {
    String? done,
  }) async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final result = await widget.api(path, method, body);
      if (!mounted) return;
      setState(() {
        if (result is Map && result['games'] != null) {
          data = Map<String, dynamic>.from(result);
        }
        note = done ?? '';
      });
    } catch (e) {
      if (mounted) {
        setState(() => error = apiCode(e));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List get games => data?['games'] as List? ?? [];
  Map teamOf(String? id) => (data?['teams'] as List).firstWhere(
    (t) => t['id'] == id,
    orElse: () => {'name': '?', 'color': '#888888'},
  );

  /// A side of a game: its team, or where it comes from while that is open
  /// ("1. Gruppe A", "Sieger HF 1").
  Map sideOf(Map g, int i) {
    final id = g[i == 0 ? 'home' : 'away'] as String?;
    if (id != null) return teamOf(id);
    final slots = g['slots'] as List?;
    return {
      'name': slots == null ? '?' : slots[i],
      'color': '#64748b',
      'open': true,
    };
  }

  bool teamsKnown(Map g) => g['home'] != null && g['away'] != null;
  String match(Map g) => '${sideOf(g, 0)['name']} – ${sideOf(g, 1)['name']}';

  /// "Gruppe A", "Halbfinale 1", "Finale"; empty with only one group.
  String stageOf(Map g) {
    final stage = g['stage'] as String? ?? 'group';
    if (stage == 'group') {
      return g['group'] == null ? '' : '${t('tournament.group')} ${g['group']}';
    }
    final several = games.where((x) => x['stage'] == stage).length > 1;
    return '${t('tournament.stage.$stage')}${several ? ' ${g['number']}' : ''}';
  }

  /// Make a game the board's current one and open the console on it.
  /// The page may be older than the game (players typed in on another
  /// phone): a refused start loads the tournament and tries once more.
  Future<void> startGame(Map g, {bool retried = false}) async {
    if (g['active'] == true) {
      widget.navigate('/s/${widget.slug}/control');
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await widget.api(
        '/api/s/${widget.slug}/matches/${g['match_id']}/commands',
        'POST',
        {
          'command_id': const Uuid().v4(),
          'expected_revision': g['revision'],
          'action': 'activate',
          'data': {},
        },
      );
      widget.navigate('/s/${widget.slug}/control');
    } catch (e) {
      if (mounted) {
        final code = apiCode(e);
        if (code == 'state_changed' && !retried) {
          await load();
          final fresh = games
              .where((x) => x['match_id'] == g['match_id'])
              .firstOrNull;
          if (fresh != null && mounted) {
            return startGame(fresh as Map, retried: true);
          }
        }
        setState(() {
          busy = false;
          error = code;
        });
        if (code == 'active_scoreboard_exists') await findBlockers(g);
        await load();
      }
    }
  }

  Future<void> findBlockers(Map g) async {
    try {
      final result = await widget.api('/api/active-games?all=1', 'GET', null);
      final open = [
        for (final game in result['games'] as List)
          if (game['slug'] != widget.slug) Map<String, dynamic>.from(game),
      ];
      if (mounted) {
        setState(() {
          blockers = open;
          pendingStart = g;
          if (open.isNotEmpty) error = '';
        });
      }
    } catch (_) {}
  }

  /// The blocking game was never started: away with it, then start ours.
  Future<void> trashBlocker(Map b) async {
    setState(() => busy = true);
    try {
      await widget.api(
        '/api/s/${b['slug']}/matches/${b['match_id']}/commands',
        'POST',
        {
          'command_id': const Uuid().v4(),
          'expected_revision': b['revision'],
          'action': 'trash',
          'data': {},
        },
      );
      final next = pendingStart;
      setState(() {
        busy = false;
        blockers = blockers.where((x) => x['slug'] != b['slug']).toList();
      });
      await load();
      Map? fresh;
      for (final x in games) {
        if (x['match_id'] == next?['match_id']) fresh = x as Map;
      }
      if (blockers.isEmpty && fresh != null) await startGame(fresh);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = apiCode(e);
        });
      }
    }
  }

  /// Knockout games that need the organiser: ended level without a winner,
  /// or played before a group correction gave their places to other teams.
  List<Map> get attention => games
      .cast<Map>()
      .where((g) => g['undecided'] == true || g['conflict'] != null)
      .toList();

  String conflictNote(Map g) {
    final teams = (g['conflict'] as List).join(' – ');
    return t(
      g['manual'] == true
          ? 'tournament.conflict_manual'
          : 'tournament.conflict_played',
    ).replaceAll('{teams}', teams);
  }

  Widget attentionCard() => Card(
    key: const ValueKey('tournament-attention'),
    color: const Color(0xff3a2a16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('tournament.attention'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          for (final g in attention) ...[
            const SizedBox(height: 8),
            Text(
              '${stageOf(g)}: ${match(g)}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (g['undecided'] == true) Text(t('tournament.undecided')),
            if (g['conflict'] != null) Text(conflictNote(g)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: ValueKey('attention-${g['match_id']}'),
                onPressed: () {
                  setState(() => tab = 'schedule');
                  if (open != g['match_id']) toggleOpen(g);
                },
                child: Text(t('tournament.attention_open')),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget blockerCard() => Card(
    key: const ValueKey('tournament-blockers'),
    color: const Color(0xff3a2a16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('tournament.blocked'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final b in blockers) ...[
            Text(
              '${b['home']} – ${b['away']} · ${t(b['phase'] == 'pre_game' ? 'tournament.blocked.not_started' : 'tournament.blocked.running')}',
              style: const TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (b['phase'] == 'pre_game')
                  FilledButton.icon(
                    key: ValueKey('trash-${b['slug']}'),
                    onPressed: busy ? null : () => trashBlocker(b),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(t('tournament.blocked.trash_start')),
                  ),
                OutlinedButton.icon(
                  onPressed: () => widget.navigate('/s/${b['slug']}/control'),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(t('tournament.blocked.open')),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Text(
            t('tournament.blocked.note'),
            style: const TextStyle(color: Color(0xffb5c2d4), fontSize: 13),
          ),
        ],
      ),
    ),
  );

  Future<void> reorder(int from, int to) async {
    final order = [for (final g in games) g['match_id'] as String];
    if (to > from) to -= 1;
    order.insert(to, order.removeAt(from));
    // Shown at once; the server sends the new times back.
    setState(() {
      final list = List.of(games);
      list.insert(to, list.removeAt(from));
      data = {...data!, 'games': list};
    });
    await send(base, 'PUT', {'order': order});
  }

  Future<void> changeStart() async {
    final start = DateTime.fromMillisecondsSinceEpoch(data!['starts_at']);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
    );
    if (picked == null) return;
    final next = DateTime(
      start.year,
      start.month,
      start.day,
      picked.hour,
      picked.minute,
    );
    await send(base, 'PUT', {'starts_at': next.millisecondsSinceEpoch});
  }

  void toggleOpen(Map g) => setState(() {
    open = open == g['match_id'] ? null : g['match_id'];
    final r = g['result'] as List?;
    home.text = r == null ? '' : '${r[0]}';
    away.text = r == null ? '' : '${r[1]}';
    note = '';
  });

  Future<void> saveResult(Map g) async {
    final h = int.tryParse(home.text.trim()),
        a = int.tryParse(away.text.trim());
    if (h == null || a == null) {
      setState(() => error = 'invalid_value');
      return;
    }
    await send('$base/result', 'PUT', {
      'match_id': g['match_id'],
      'home': h,
      'away': a,
    }, done: t('tournament.result_saved'));
  }

  String status(Map g) {
    if (_running.contains(g['phase'])) return t('tournament.status.live');
    if (g['undecided'] == true) return t('tournament.status.undecided');
    if (g['manual'] == true) return t('tournament.status.manual');
    if (g['result'] != null) return t('tournament.status.done');
    return t('tournament.status.open');
  }

  Widget nowCard() {
    final live = games.where((g) => _running.contains(g['phase'])).toList();
    final open = games
        .where((g) => g['result'] == null && !_running.contains(g['phase']))
        .toList();
    // Knockout games whose teams are still open wait for the games before.
    final upcoming = open.where((g) => teamsKnown(g as Map)).toList();
    final g = live.isNotEmpty
        ? live.first
        : (upcoming.isNotEmpty ? upcoming.first : null);
    if (g == null && open.isNotEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            t('tournament.teams_open'),
            style: const TextStyle(fontSize: 16),
          ),
        ),
      );
    }
    if (g == null) {
      // All played: the next steps are the standings and putting it away.
      final admin = data!['admin'] == true,
          archived = data!['archived'] == true;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t('tournament.all_done'),
                style: const TextStyle(fontSize: 18),
              ),
              podium(),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('done-table'),
                    onPressed: () => setState(() => tab = 'table'),
                    icon: const Icon(Icons.leaderboard),
                    label: Text(t('tournament.table')),
                  ),
                  if (admin && !archived)
                    OutlinedButton.icon(
                      key: const ValueKey('done-archive'),
                      onPressed: busy
                          ? null
                          : () => send(base, 'PUT', {
                              'archived': true,
                            }, done: t('tournament.archived_note')),
                      icon: const Icon(Icons.archive_outlined),
                      label: Text(t('tournament.archive')),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final isLive = live.isNotEmpty;
    final score = g['score'] as List?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              [
                isLive
                    ? t('tournament.now_playing')
                    : '${t('tournament.next_game')} · ${clockOf(DateTime.fromMillisecondsSinceEpoch(g['scheduled_at']))}',
                if (stageOf(g).isNotEmpty) stageOf(g),
              ].join(' · '),
              style: TextStyle(
                color: isLive
                    ? const Color(0xffff6b6b)
                    : const Color(0xffb6f36e),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _dot(sideOf(g, 0)['color']),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    match(g),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _dot(sideOf(g, 1)['color']),
                if (isLive && score != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(
                      '${score[0]}:${score[1]}',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (data!['admin'] == true)
              FilledButton.icon(
                key: const ValueKey('tournament-now'),
                onPressed: busy ? null : () => startGame(g),
                icon: Icon(
                  isLive || g['active'] == true
                      ? Icons.sports_score
                      : Icons.play_arrow,
                ),
                label: Text(
                  isLive || g['active'] == true
                      ? t('tournament.open_console')
                      : t('tournament.start_game'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget gameTile(int i, Map g) {
    final admin = data!['admin'] == true;
    final when = clockOf(
      DateTime.fromMillisecondsSinceEpoch(g['scheduled_at']),
    );
    final r = g['result'] as List?, score = g['score'] as List?;
    final live = _running.contains(g['phase']);
    final pens = g['shootout'] as List?;
    final shown = r != null
        ? '${r[0]}:${r[1]}${pens == null ? '' : ' (${t('shootout.result').replaceAll('{h}', '${pens[0]}').replaceAll('{a}', '${pens[1]}')})'}'
        : live && score != null
        ? '${score[0]}:${score[1]}'
        : '';
    final expanded = open == g['match_id'];
    return Container(
      key: ValueKey(g['match_id']),
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: live ? const Color(0xff1b2938) : const Color(0xff151e2a),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          ListTile(
            onTap: admin ? () => toggleOpen(g) : null,
            leading: admin
                ? ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_indicator),
                  )
                : null,
            title: Text(
              match(g),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              [
                '${i + 1}.',
                when,
                if (stageOf(g).isNotEmpty) stageOf(g),
                status(g),
              ].join(' · '),
              style: (g['stage'] ?? 'group') == 'group'
                  ? null
                  : const TextStyle(color: Color(0xfffacc15)),
            ),
            trailing: Text(
              shown,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: live ? const Color(0xffff6b6b) : null,
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (g['undecided'] == true)
                    Text(
                      t('tournament.undecided'),
                      style: const TextStyle(color: Color(0xfffacc15)),
                    ),
                  if (g['conflict'] != null)
                    Text(
                      conflictNote(g),
                      style: const TextStyle(color: Color(0xfffacc15)),
                    ),
                  if (!teamsKnown(g))
                    Text(
                      t('tournament.teams_open'),
                      style: const TextStyle(color: Color(0xffb5c2d4)),
                    )
                  else ...[
                    if (g['phase'] != 'finished')
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => startGame(g),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(
                          g['active'] == true || live
                              ? t('tournament.open_console')
                              : t('tournament.start_game'),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      t('tournament.enter_result'),
                      style: const TextStyle(color: Color(0xffb5c2d4)),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: ValueKey('result-home-${g['match_id']}'),
                            controller: home,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            maxLength: 3,
                            textAlign: TextAlign.center,
                            decoration: InputDecoration(
                              labelText: sideOf(g, 0)['name'],
                              counterText: '',
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text(':', style: TextStyle(fontSize: 24)),
                        ),
                        Expanded(
                          child: TextField(
                            key: ValueKey('result-away-${g['match_id']}'),
                            controller: away,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            maxLength: 3,
                            textAlign: TextAlign.center,
                            decoration: InputDecoration(
                              labelText: sideOf(g, 1)['name'],
                              counterText: '',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          key: ValueKey('result-save-${g['match_id']}'),
                          onPressed: busy ? null : () => saveResult(g),
                          child: Text(t('tournament.save_result')),
                        ),
                        if (g['manual'] == true)
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => send(
                                    '$base/result',
                                    'PUT',
                                    {'match_id': g['match_id']},
                                    done: t('tournament.result_removed'),
                                  ),
                            child: Text(t('tournament.remove_result')),
                          ),
                      ],
                    ),
                    if (g['manual'] == true)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          t('tournament.manual_note'),
                          style: const TextStyle(
                            color: Color(0xffb5c2d4),
                            fontSize: 13,
                          ),
                        ),
                      ),
                    if ((g['stage'] ?? 'group') != 'group')
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          t('tournament.ko_note'),
                          style: const TextStyle(
                            color: Color(0xffb5c2d4),
                            fontSize: 13,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Teams per group, as the knockout rules need them.
  List<int> get groupSizes {
    final settings = data!['settings'] as Map? ?? {};
    final groups = settings['groups'] as int? ?? 1;
    final sizes = List.filled(groups, 0);
    for (final team in data!['teams'] as List) {
      final i = groups == 1 ? 0 : _groupNames.indexOf(team['group'] ?? 'A');
      if (i >= 0 && i < groups) sizes[i]++;
    }
    return sizes;
  }

  /// The knockout round, changeable until its first game started or got a result.
  Widget knockoutSection() {
    final settings = data!['settings'] as Map? ?? {};
    final groups = settings['groups'] as int? ?? 1;
    final knockout = settings['knockout'] as int? ?? 0;
    final third = settings['third_place'] == true;
    final sizes = groupSizes;
    final started = games.any(
      (g) =>
          (g['stage'] ?? 'group') != 'group' &&
          (g['manual'] == true ||
              !['pre_game', 'missing'].contains(g['phase'])),
    );
    final editable = !started && !busy && data!['archived'] != true;
    void change(int k, bool third) => send(base, 'PUT', {
      'knockout': k,
      'third_place': third && _thirdPossible(groups, sizes, k),
    });
    return Padding(
      key: const ValueKey('tournament-knockout-edit'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('tournament.knockout'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final k in [0, 2, 4, 8])
                ChoiceChip(
                  key: ValueKey('edit-knockout-$k'),
                  label: Text(t('tournament.knockout.$k')),
                  selected: knockout == k,
                  onSelected:
                      editable &&
                          knockout != k &&
                          _knockoutPossible(groups, sizes, k)
                      ? (_) => change(k, third)
                      : null,
                ),
            ],
          ),
          SwitchListTile(
            key: const ValueKey('edit-third'),
            contentPadding: EdgeInsets.zero,
            title: Text(t('tournament.third_place')),
            value: third,
            onChanged: editable && _thirdPossible(groups, sizes, knockout)
                ? (v) => change(knockout, v)
                : null,
          ),
          Text(
            t(
              started
                  ? 'tournament.knockout.started'
                  : 'tournament.knockout.edit_note',
            ),
            style: const TextStyle(color: Color(0xffb5c2d4), fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget schedule() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (data!['admin'] == true)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                t('tournament.reorder_hint'),
                style: const TextStyle(color: Color(0xffb5c2d4)),
              ),
              TextButton.icon(
                onPressed: busy ? null : changeStart,
                icon: const Icon(Icons.schedule),
                label: Text(
                  '${t('tournament.start_at')} ${clockOf(DateTime.fromMillisecondsSinceEpoch(data!['starts_at']))}',
                ),
              ),
            ],
          ),
        ),
      ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorder: (from, to) =>
            data!['admin'] == true ? reorder(from, to) : null,
        children: [for (final (i, g) in games.indexed) gameTile(i, g)],
      ),
      if (data!['admin'] == true) knockoutSection(),
    ],
  );

  /// Winner, runner-up and third once the final is decided.
  Widget podium() {
    final places = (data!['podium'] as List?) ?? [];
    if (places.isEmpty) return const SizedBox.shrink();
    const medals = ['🥇', '🥈', '🥉'];
    return Padding(
      key: const ValueKey('tournament-podium'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, id) in places.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${medals[i]} ${teamOf(id)['name']}',
                style: TextStyle(
                  fontSize: i == 0 ? 24 : 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Standings of every group, one table each.
  Widget table() {
    final groups =
        (data!['groups'] as List?) ??
        [
          {'name': '', 'table': data!['table']},
        ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // All played: the card on top shows the winners already.
        if (games.any((g) => g['result'] == null)) podium(),
        for (final group in groups) ...[
          if ((group['name'] as String).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 4),
              child: Text(
                '${t('tournament.group')} ${group['name']}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Color(0xffb6f36e),
                ),
              ),
            ),
          groupTable(group['table'] as List),
        ],
      ],
    );
  }

  Widget groupTable(List rows) {
    const header = TextStyle(color: Color(0xffb5c2d4), fontSize: 13);
    Widget cell(
      Object text, {
      bool bold = false,
      TextStyle? style,
      TextAlign align = TextAlign.right,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      child: Text(
        '$text',
        textAlign: align,
        style: style ?? TextStyle(fontWeight: bold ? FontWeight.w800 : null),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 360),
        child: Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: const TableBorder(
            horizontalInside: BorderSide(color: Color(0xff344154)),
          ),
          children: [
            TableRow(
              children: [
                cell('#', style: header),
                cell(
                  t('tournament.col.team'),
                  style: header,
                  align: TextAlign.left,
                ),
                for (final key in [
                  'played',
                  'won',
                  'drawn',
                  'lost',
                  'goals',
                  'diff',
                  'points',
                ])
                  cell(t('tournament.col.$key'), style: header),
              ],
            ),
            for (final r in rows)
              TableRow(
                children: [
                  cell(r['rank']),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _dot(r['color']),
                      const SizedBox(width: 8),
                      cell(r['name'], bold: true, align: TextAlign.left),
                    ],
                  ),
                  cell(r['played']),
                  cell(r['won']),
                  cell(r['drawn']),
                  cell(r['lost']),
                  cell('${r['for']}:${r['against']}'),
                  cell(r['diff'] > 0 ? '+${r['diff']}' : r['diff']),
                  cell(
                    r['points'],
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Color(0xffb6f36e),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget share() {
    final texts = Map<String, dynamic>.from(data!['share'] ?? {});
    final link = data!['link'] as String;
    Widget whatsapp(String key, String label) => FilledButton.icon(
      key: ValueKey('share-$key'),
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xff25d366),
        foregroundColor: const Color(0xff08240f),
      ),
      onPressed: texts[key] == null
          ? null
          : () => widget.openLink(
              'https://wa.me/?text=${Uri.encodeComponent(texts[key])}',
            ),
      icon: const Icon(Icons.chat),
      label: Text(label),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t('tournament.share.whatsapp'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        whatsapp('table', t('tournament.share.table')),
        const SizedBox(height: 8),
        whatsapp('next', t('tournament.share.next')),
        const SizedBox(height: 8),
        whatsapp('schedule', t('tournament.share.schedule')),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link));
                if (mounted) setState(() => note = t('tournament.link_copied'));
              },
              icon: const Icon(Icons.link),
              label: Text(t('tournament.copy_link')),
            ),
            OutlinedButton.icon(
              onPressed: () => widget.openLink(link),
              icon: const Icon(Icons.open_in_new),
              label: Text(t('tournament.open_public')),
            ),
          ],
        ),
        if (data!['private'] == true)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              t('tournament.private_note'),
              style: const TextStyle(color: Color(0xffffb4ab)),
            ),
          ),
        const SizedBox(height: 24),
        Text(
          t('tournament.led.title'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          t('tournament.led.note'),
          style: const TextStyle(color: Color(0xffb5c2d4)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('led-table'),
              onPressed: busy
                  ? null
                  : () => send('$base/led', 'POST', {
                      'show': 'table',
                    }, done: t('tournament.led.sent')),
              icon: const Icon(Icons.leaderboard),
              label: Text(t('tournament.led.table')),
            ),
            OutlinedButton.icon(
              key: const ValueKey('led-next'),
              onPressed: busy
                  ? null
                  : () => send('$base/led', 'POST', {
                      'show': 'next',
                    }, done: t('tournament.led.sent')),
              icon: const Icon(Icons.skip_next),
              label: Text(t('tournament.led.next')),
            ),
          ],
        ),
        const SizedBox(height: 24),
        // The tournament is stored on the server; controlling it is tied to
        // this browser. The PIN (or an e-mail sign-in) brings it to others.
        Text(
          t('tournament.devices.title'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        if (widget.pin != null && widget.pin!.isNotEmpty)
          Text(
            '${t('tournament.devices.pin')} ${widget.pin!.substring(0, 3)} ${widget.pin!.substring(3)}',
            key: const ValueKey('tournament-pin'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
        Text(
          t('tournament.devices.note'),
          style: const TextStyle(color: Color(0xffb5c2d4)),
        ),
        const SizedBox(height: 24),
        OutlinedButton.icon(
          key: const ValueKey('tournament-archive'),
          onPressed: busy
              ? null
              : () => send(
                  base,
                  'PUT',
                  {'archived': data!['archived'] != true},
                  done: t(
                    data!['archived'] == true
                        ? 'tournament.restored'
                        : 'tournament.archived_note',
                  ),
                ),
          icon: Icon(
            data!['archived'] == true
                ? Icons.unarchive_outlined
                : Icons.archive_outlined,
          ),
          label: Text(
            t(
              data!['archived'] == true
                  ? 'tournament.restore'
                  : 'tournament.archive',
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (data == null) {
      return error.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : Text(
              t('error.$error'),
              style: const TextStyle(color: Color(0xffffb4ab)),
            );
    }
    final admin = data!['admin'] == true;
    final start = DateTime.fromMillisecondsSinceEpoch(data!['starts_at']);
    final played = games.where((g) => g['result'] != null).length;
    final archived = data!['archived'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          data!['name'],
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          '${t(data!['sport'])}${data!['settings']?['variant'] == '3x3' ? ' ${t('basketball.variant.3x3')}' : ''} · ${dayOf(start)} · ${clockOf(start)} · ${(data!['teams'] as List).length} ${t('tournament.teams')} · $played/${games.length} ${t('tournament.played')}${archived ? ' · ${t('tournament.archived')}' : ''}',
          style: const TextStyle(color: Color(0xffb5c2d4)),
        ),
        const SizedBox(height: 12),
        if (!admin)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(t('tournament.viewer_note')),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () => widget.navigate(
                      '/s/${widget.slug}/control?then=tournament',
                    ),
                    child: Text(t('tournament.take_over')),
                  ),
                ],
              ),
            ),
          ),
        if (blockers.isNotEmpty) blockerCard(),
        if (admin && attention.isNotEmpty) attentionCard(),
        nowCard(),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(
              value: 'schedule',
              icon: const Icon(Icons.list),
              label: Text(t('tournament.schedule')),
            ),
            ButtonSegment(
              value: 'table',
              icon: const Icon(Icons.leaderboard),
              label: Text(t('tournament.table')),
            ),
            if (admin)
              ButtonSegment(
                value: 'share',
                icon: const Icon(Icons.share),
                label: Text(t('tournament.share')),
              ),
          ],
          selected: {tab},
          onSelectionChanged: (v) => setState(() => tab = v.first),
        ),
        const SizedBox(height: 12),
        if (error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              t('error.$error'),
              style: const TextStyle(color: Color(0xffffb4ab)),
            ),
          ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(note, style: const TextStyle(color: Color(0xffb6f36e))),
          ),
        if (tab == 'schedule')
          schedule()
        else if (tab == 'table')
          table()
        else
          share(),
        const SizedBox(height: 40),
      ],
    );
  }
}

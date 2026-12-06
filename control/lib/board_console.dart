import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'clock_stepper.dart';
import 'match_console.dart';
import 'shot_clock.dart';

/// Basketball "Anzeigetafel": the scoreboard as the hall sees it, with big
/// digits, and large buttons below (portrait) or beside it (landscape).
///
/// Team-level scoring only (+1/−1 per tap), Start/Pause, shot clock resets,
/// team fouls, possession, timeouts and buzzers. Tapping the game clock opens
/// the clock stepper, tapping the shot clock a ±1 s stepper.
///
/// Reads its game data and callbacks from [base], the classic console's
/// configuration, so all three views behave the same towards the server.
class BoardConsole extends StatefulWidget {
  final MatchConsole base;

  /// Server time now (ms), for the running shot clock.
  final int Function() now;

  /// Game clock time left in the period (ms), for the shot clock rule.
  final int Function() gameRemainingMs;

  /// Changes [team]'s score by [delta] (team level, no player).
  final void Function(String team, int delta) onAdjustScore;

  /// Adds (+1) or removes (−1) a team foul of [team].
  final void Function(String team, int delta) onAdjustFoul;

  /// Sends a shot clock command (shot_reset / shot_adjust).
  final void Function(String action, Map<String, dynamic> data) onShot;

  /// Sounds a buzzer on this phone.
  final void Function(BuzzerSound sound) onBuzzer;

  /// Tap on the period number: ends the period (asks first); null = not now.
  final VoidCallback? onEndPeriod;
  const BoardConsole({
    super.key,
    required this.base,
    required this.now,
    required this.gameRemainingMs,
    required this.onAdjustScore,
    required this.onAdjustFoul,
    required this.onShot,
    required this.onBuzzer,
    this.onEndPeriod,
  });

  @override
  State<BoardConsole> createState() => BoardConsoleState();
}

class BoardConsoleState extends State<BoardConsole> {
  /// Game clock correction being prepared (seconds), null = closed.
  int? clockDelta;

  /// Shot clock correction being prepared (seconds), null = closed.
  int? shotDelta;

  /// The classic console's tab opened below the buttons (null = closed).
  int? tab;

  MatchConsole get c => widget.base;
  Map<String, dynamic> get s => c.state;
  String t(String key) => c.t(key);

  static const black = Color(0xff05070b),
      panel = Color(0xff111827),
      yellow = Color(0xfffde047),
      red = Color(0xffef4444),
      amber = Color(0xfff59e0b),
      green = Color(0xff22c55e),
      grey = Color(0xff4b5563),
      blue = Color(0xff2563eb),
      digitFallback = Color(0xff60a5fa);

  @override
  void didUpdateWidget(BoardConsole oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.base.state['match_id'] != s['match_id'] ||
        oldWidget.base.state['period'] != s['period']) {
      clockDelta = null;
      shotDelta = null;
    }
  }

  /// Opens (or closes) the game clock stepper, e.g. from the Period tab.
  void openClock() {
    if (c.clockEdit == null || !c.canWrite) return;
    setState(() {
      shotDelta = null;
      clockDelta = clockDelta == null ? 0 : null;
    });
  }

  /// Shot clock reset and correction: only while a period is played and its
  /// time has not run out (the server refuses them otherwise).
  bool get shotEditable =>
      ShotClock.of(s) != null && c.canTap && clockPhase(s) && !c.periodOver;

  void openShot() {
    if (!shotEditable) return;
    setState(() {
      clockDelta = null;
      shotDelta = shotDelta == null ? 0 : null;
    });
  }

  ShotClock? get shot => ShotClock.of(s);
  bool get shotShown =>
      shotClockShown(s, widget.now(), widget.gameRemainingMs());

  /// A team's score colour: its own colour, unless too dark to read on black.
  Color teamDigits(String team) {
    try {
      final color = hexColor('${s[team]['color']}');
      return color.computeLuminance() < .06 ? digitFallback : color;
    } catch (_) {
      return digitFallback;
    }
  }

  Widget digits(String text, Color color, {Key? key, double size = 64}) =>
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          key: key,
          style: TextStyle(
            color: color,
            fontSize: size,
            height: 1,
            fontWeight: FontWeight.w900,
            fontFamily: 'monospace',
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );

  Widget caption(String text, {Color color = Colors.white}) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      text.toUpperCase(),
      maxLines: 1,
      style: TextStyle(
        color: color,
        fontSize: 15,
        fontWeight: FontWeight.w800,
        letterSpacing: 1,
      ),
    ),
  );

  int fouls(String team) =>
      ((s[team]['counters']?['team_fouls'] ?? 0) as num).toInt();

  /// Timeouts left (FIBA allowance window) or, without a standard quota,
  /// the ones taken.
  String timeoutText(String team) {
    final (used, allowed) = timeoutWindow(s, team);
    return allowed == null ? '$used' : '${(allowed - used).clamp(0, 9)}';
  }

  bool get foulsCounted => s['foul_mode'] != 'off';

  String get phaseText {
    final phase = s['phase'];
    if (phase == 'finished') return t('board.finished');
    if (c.periodOver) return t('board.period_over');
    if (c.running) return c.period;
    if (phase == 'period_running') return t('board.paused');
    return t('board.press_start');
  }

  // ---------------------------------------------------------------- display

  /// The team's short name; tapping it edits the team (name, short name,
  /// colour) like in the classic console.
  Widget teamName(String team) {
    final name = '${s[team]['short'] ?? ''}'.isNotEmpty
        ? '${s[team]['short']}'
        : '${s[team]['name']}';
    return Semantics(
      button: c.canWrite,
      label: '${t('team.edit')}: $name',
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey('board-team-$team'),
        behavior: HitTestBehavior.opaque,
        onTap: c.canWrite ? () => c.onEditTeam(team) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: caption(name)),
              if (c.canWrite)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.edit, size: 13, color: Colors.white38),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget teamColumn(String team) {
    final score = ((s[team]['score'] ?? 0) as num).toInt();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        teamName(team),
        digits(
          score.toString().padLeft(2, '0'),
          teamDigits(team),
          key: ValueKey('board-score-$team'),
          size: 72,
        ),
      ],
    );
  }

  Widget arrow(String team) {
    final active = s['possession'] == team;
    final home = team == 'home';
    return IconButton(
      key: ValueKey('board-arrow-$team'),
      tooltip: '${t('possession')} ${home ? t('home') : t('away')}',
      onPressed: c.canTap ? () => c.onPossession(team) : null,
      icon: Icon(
        home ? Icons.arrow_left : Icons.arrow_right,
        size: 40,
        color: active ? red : red.withValues(alpha: .25),
      ),
    );
  }

  Widget counter(String label, String value, {Key? key}) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      caption(label, color: Colors.white70),
      digits(value, amber, key: key, size: 40),
    ],
  );

  Widget display() {
    final shown = shotShown;
    return Container(
      color: black,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          topBar(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(flex: 3, child: teamColumn('home')),
              Expanded(
                flex: 4,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    caption(phaseText, color: green),
                    GestureDetector(
                      key: const ValueKey('board-clock'),
                      onTap: c.clockEdit != null && c.canWrite
                          ? openClock
                          : null,
                      child: digits(c.clock, yellow, size: 64),
                    ),
                  ],
                ),
              ),
              Expanded(flex: 3, child: teamColumn('away')),
            ],
          ),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: foulsCounted
                    ? counter(
                        t('board.fouls'),
                        '${fouls('home')}',
                        key: const ValueKey('board-fouls-home'),
                      )
                    : const SizedBox(),
              ),
              arrow('home'),
              Expanded(
                flex: 3,
                child: shown
                    ? GestureDetector(
                        key: const ValueKey('board-shot'),
                        onTap: shotEditable ? openShot : null,
                        child: ShotDigits(
                          shot: shot!,
                          now: widget.now,
                          builder: (text) => digits(
                            text,
                            red,
                            key: const ValueKey('board-shot-digits'),
                            size: 64,
                          ),
                        ),
                      )
                    : const SizedBox(height: 64),
              ),
              arrow('away'),
              Expanded(
                flex: 3,
                child: foulsCounted
                    ? counter(
                        t('board.fouls'),
                        '${fouls('away')}',
                        key: const ValueKey('board-fouls-away'),
                      )
                    : const SizedBox(),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: counter(
                  t('board.timeouts'),
                  timeoutText('home'),
                  key: const ValueKey('board-timeouts-home'),
                ),
              ),
              Expanded(
                child: Tooltip(
                  message: widget.onEndPeriod == null ? '' : t('period_end'),
                  child: InkWell(
                    key: const ValueKey('board-period'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: widget.onEndPeriod,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        caption(t('board.period'), color: Colors.white70),
                        digits('${s['period'] ?? 0}', digitFallback, size: 40),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: counter(
                  t('board.timeouts'),
                  timeoutText('away'),
                  key: const ValueKey('board-timeouts-away'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget topBar() => Row(
    children: [
      Builder(
        builder: (context) => IconButton(
          key: const ValueKey('board-menu'),
          tooltip: t('menu.title'),
          onPressed: () => c.onMenu(context),
          icon: const Icon(Icons.menu, color: Colors.white70),
        ),
      ),
      c.sync,
      const Spacer(),
      if (c.onUndo != null)
        IconButton(
          tooltip: t('undo'),
          onPressed: c.onUndo,
          icon: const Icon(Icons.undo, color: Colors.white70),
        ),
      if (c.onSkipPeriod != null)
        IconButton(
          key: const ValueKey('board-skip'),
          tooltip: c.skipEndsGame ? t('game_end') : t('period_end'),
          onPressed: c.onSkipPeriod,
          icon: Icon(
            c.skipEndsGame ? Icons.flag : Icons.skip_next,
            color: Colors.white70,
          ),
        ),
    ],
  );

  // --------------------------------------------------------------- controls

  Widget button(
    String label, {
    required Key key,
    required Color color,
    VoidCallback? onPressed,
    Color foreground = Colors.white,
    double height = 60,
    double fontSize = 22,
  }) => Padding(
    padding: const EdgeInsets.all(3),
    child: SizedBox(
      height: height,
      child: FilledButton(
        key: key,
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: foreground,
          disabledBackgroundColor: color.withValues(alpha: .35),
          disabledForegroundColor: foreground.withValues(alpha: .45),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: onPressed,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w900),
          ),
        ),
      ),
    ),
  );

  int score(String team) => ((s[team]['score'] ?? 0) as num).toInt();

  Widget scoreButton(String team, int delta) => button(
    delta > 0 ? '+1' : '−1',
    key: ValueKey('board-score-${delta > 0 ? 'plus' : 'minus'}-$team'),
    color: Colors.white,
    foreground: blue,
    fontSize: 28,
    onPressed: c.canTap && (delta > 0 || score(team) > 0)
        ? () => widget.onAdjustScore(team, delta)
        : null,
  );

  Widget foulButton(String team, int delta) => button(
    delta > 0 ? '+F' : '−F',
    key: ValueKey('board-foul-${delta > 0 ? 'plus' : 'minus'}-$team'),
    color: blue,
    onPressed:
        c.canTap &&
            foulsCounted &&
            s['phase'] == 'period_running' &&
            (delta > 0 || fouls(team) > 0)
        ? () => widget.onAdjustFoul(team, delta)
        : null,
  );

  /// Kurz / Lang / Horn: sounds a buzzer on this phone.
  Widget buzzerRow() => Row(
    children: [
      for (final (sound, label) in [
        (BuzzerSound.short, t('buzzer.short')),
        (BuzzerSound.long, t('buzzer.long')),
        (BuzzerSound.horn, t('buzzer.horn')),
      ])
        Expanded(
          child: button(
            label,
            key: ValueKey('board-buzzer-${sound.name}'),
            color: const Color(0xff7e22ce),
            height: 52,
            fontSize: 18,
            onPressed: () => widget.onBuzzer(sound),
          ),
        ),
    ],
  );

  Widget controls({bool buzzers = true}) {
    final sc = shot;
    final startEnabled = c.canToggleClock && !c.running;
    final pauseEnabled = c.canToggleClock && c.running;
    final shotEnabled = sc != null && shotEditable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(flex: 2, child: scoreButton('home', 1)),
            Expanded(
              flex: 4,
              child: button(
                c.periodOver ? t('board.end_period') : t('board.start'),
                key: const ValueKey('board-start'),
                color: green,
                onPressed: startEnabled || c.periodOver
                    ? c.onToggleClock
                    : null,
              ),
            ),
            Expanded(flex: 2, child: scoreButton('away', 1)),
          ],
        ),
        Row(
          children: [
            Expanded(flex: 2, child: scoreButton('home', -1)),
            Expanded(
              flex: 4,
              child: button(
                t('board.pause'),
                key: const ValueKey('board-pause'),
                color: grey,
                onPressed: pauseEnabled && !c.periodOver
                    ? c.onToggleClock
                    : null,
              ),
            ),
            Expanded(flex: 2, child: scoreButton('away', -1)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 2,
              child: Column(
                children: [foulButton('home', 1), foulButton('home', -1)],
              ),
            ),
            if (sc != null) ...[
              Expanded(
                flex: 2,
                child: button(
                  'RESET\n${sc.fullS}',
                  key: ValueKey('board-shot-reset-${sc.fullS}'),
                  color: red,
                  height: 126,
                  fontSize: 26,
                  onPressed: shotEnabled
                      ? () => widget.onShot('shot_reset', {'seconds': sc.fullS})
                      : null,
                ),
              ),
              if (sc.shortS != sc.fullS)
                Expanded(
                  flex: 2,
                  child: button(
                    'RESET\n${sc.shortS}',
                    key: ValueKey('board-shot-reset-${sc.shortS}'),
                    color: red.withValues(alpha: .85),
                    height: 126,
                    fontSize: 26,
                    onPressed: shotEnabled
                        ? () => widget.onShot('shot_reset', {
                            'seconds': sc.shortS,
                          })
                        : null,
                  ),
                ),
            ] else
              const Spacer(flex: 4),
            Expanded(
              flex: 2,
              child: Column(
                children: [foulButton('away', 1), foulButton('away', -1)],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final team in ['home', 'away'])
              Expanded(
                child: button(
                  team == 'home'
                      ? '◀ ${t('board.home')}'
                      : '${t('board.away')} ▶',
                  key: ValueKey('board-possession-$team'),
                  color: s['possession'] == team ? blue : panel,
                  onPressed: c.canTap ? () => c.onPossession(team) : null,
                ),
              ),
          ],
        ),
        Row(
          children: [
            for (final team in ['home', 'away'])
              Expanded(
                child: button(
                  '${t('board.timeout')} ${team == 'home' ? t('board.home') : t('board.away')}',
                  key: ValueKey('board-timeout-$team'),
                  color: team == 'home'
                      ? const Color(0xff9a5a12)
                      : const Color(0xff8e1d4a),
                  fontSize: 18,
                  onPressed: c.canTap && clockPhase(s)
                      ? () => c.onAction('timeout', team, null)
                      : null,
                ),
              ),
          ],
        ),
        if (buzzers) ...[const SizedBox(height: 6), buzzerRow()],
      ],
    );
  }

  /// The game clock stepper, the shot clock stepper, or the buttons.
  Widget controlArea({bool buzzers = true, bool tabs = true}) {
    final edit = c.clockEdit;
    if (clockDelta != null && edit != null) {
      return SizedBox(
        height: 300,
        child: ClockStepper(
          label: edit.label,
          preview: edit.preview(clockDelta!),
          onStep: (by) =>
              setState(() => clockDelta = edit.step(clockDelta!, by)),
          onCancel: () => setState(() => clockDelta = null),
          onApply: clockDelta == 0 || !c.canWrite
              ? null
              : () {
                  c.onAdjustClock?.call(clockDelta!);
                  setState(() => clockDelta = null);
                },
          cancelText: t('cancel'),
          applyText: t('save'),
        ),
      );
    }
    final sc = shot;
    if (shotDelta != null && sc != null) {
      final current = ShotClock.shownSeconds(sc.remainingAt(widget.now()));
      final target = (current + shotDelta!).clamp(0, sc.fullS);
      return Container(
        color: const Color(0xff151e2a),
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: caption(t('shot.set'), color: Colors.white70)),
            Row(
              children: [
                Expanded(
                  child: button(
                    '−1 s',
                    key: const ValueKey('shot-step-minus'),
                    color: panel,
                    onPressed: target > 0
                        ? () => setState(() => shotDelta = shotDelta! - 1)
                        : null,
                  ),
                ),
                Expanded(
                  child: Center(
                    child: digits(
                      '$target',
                      red,
                      key: const ValueKey('shot-preview'),
                      size: 56,
                    ),
                  ),
                ),
                Expanded(
                  child: button(
                    '+1 s',
                    key: const ValueKey('shot-step-plus'),
                    color: panel,
                    onPressed: target < sc.fullS
                        ? () => setState(() => shotDelta = shotDelta! + 1)
                        : null,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: OutlinedButton(
                      onPressed: () => setState(() => shotDelta = null),
                      child: Text(t('cancel')),
                    ),
                  ),
                ),
                Expanded(
                  child: button(
                    t('save'),
                    key: const ValueKey('shot-apply'),
                    color: green,
                    foreground: Colors.black,
                    height: 44,
                    fontSize: 17,
                    onPressed: target == current
                        ? null
                        : () {
                            widget.onShot('shot_adjust', {
                              'seconds': target - current,
                            });
                            setState(() => shotDelta = null);
                          },
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        controls(buzzers: buzzers),
        if (tabs) ...[const SizedBox(height: 8), moreTabs()],
      ],
    );
  }

  /// Everything else (team, period, sharing, LED, box score, settings): the
  /// classic console's tabs, opened one at a time below the buttons.
  Widget moreTabs() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      tabChips(),
      if (tabOpen)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SizedBox(height: 560, child: c.tabs[tab!].$2),
        ),
    ],
  );

  bool get tabOpen => tab != null && tab! < c.tabs.length;

  Widget tabChips() => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final (i, (label, _)) in c.tabs.indexed)
        ChoiceChip(
          key: ValueKey('board-tab-$i'),
          label: Text(label),
          selected: tab == i,
          onSelected: (_) => setState(() => tab = tab == i ? null : i),
        ),
    ],
  );

  /// Landscape: the tab chips (and the opened tab) replace the display
  /// while "Mehr" is on.
  bool more = false;

  /// Landscape, left part: the display scaled to fill the whole height, or
  /// (with "Mehr") the tab chips and the opened tab in its place.
  Widget landscapeDisplay() {
    if (more) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          topBar(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final (i, (label, _)) in c.tabs.indexed)
                  ChoiceChip(
                    key: ValueKey('board-tab-$i'),
                    label: Text(label),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    selected: tab == i,
                    onSelected: (_) =>
                        setState(() => tab = tab == i ? null : i),
                  ),
              ],
            ),
          ),
          Expanded(
            child: tabOpen
                ? Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: c.tabs[tab!].$2,
                  )
                : const SizedBox(),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, area) => SizedBox.expand(
        child: FittedBox(
          key: const ValueKey('board-display-fit'),
          child: SizedBox(
            // The display is about 250 px high whatever its width: a box of
            // the area's proportions scales to fill it (phone and tablet).
            width: (area.maxWidth * 250 / math.max(area.maxHeight, 1)).clamp(
              math.min(300.0, area.maxWidth),
              math.max(area.maxWidth, 300.0),
            ),
            child: display(),
          ),
        ),
      ),
    );
  }

  /// Landscape, right part: every game button in a grid whose rows share the
  /// height, so all fit without scrolling even on a low phone screen.
  Widget landscapeButtons(double height) {
    final sc = shot;
    final startEnabled = c.canToggleClock && !c.running;
    final pauseEnabled = c.canToggleClock && c.running;
    final shotEnabled = sc != null && shotEditable;
    const rows = 5;
    final cell = (height / rows - 6).clamp(34.0, 130.0);
    final font = (cell * .4).clamp(13.0, 34.0);
    Widget b(
      String label, {
      required Key key,
      required Color color,
      VoidCallback? onPressed,
      Color foreground = Colors.white,
      double? size,
    }) => button(
      label,
      key: key,
      color: color,
      foreground: foreground,
      onPressed: onPressed,
      height: cell,
      fontSize: size ?? font,
    );
    Widget score(String team, int delta) => b(
      delta > 0 ? '+1' : '−1',
      key: ValueKey('board-score-${delta > 0 ? 'plus' : 'minus'}-$team'),
      color: Colors.white,
      foreground: blue,
      size: font * 1.2,
      onPressed: c.canTap && (delta > 0 || this.score(team) > 0)
          ? () => widget.onAdjustScore(team, delta)
          : null,
    );
    Widget foul(String team, int delta) => b(
      delta > 0 ? '+F' : '−F',
      key: ValueKey('board-foul-${delta > 0 ? 'plus' : 'minus'}-$team'),
      color: blue,
      onPressed:
          c.canTap &&
              foulsCounted &&
              s['phase'] == 'period_running' &&
              (delta > 0 || fouls(team) > 0)
          ? () => widget.onAdjustFoul(team, delta)
          : null,
    );
    Widget possession(String team) => b(
      team == 'home' ? '◀ ${t('board.home')}' : '${t('board.away')} ▶',
      key: ValueKey('board-possession-$team'),
      color: s['possession'] == team ? blue : panel,
      onPressed: c.canTap ? () => c.onPossession(team) : null,
    );
    Widget timeout(String team) => b(
      '${t('board.timeout')}\n${team == 'home' ? t('board.home') : t('board.away')}',
      key: ValueKey('board-timeout-$team'),
      color: team == 'home' ? const Color(0xff9a5a12) : const Color(0xff8e1d4a),
      size: font * .8,
      onPressed: c.canTap && clockPhase(s)
          ? () => c.onAction('timeout', team, null)
          : null,
    );
    Widget reset(int seconds, {double alpha = 1}) => b(
      'RESET $seconds',
      key: ValueKey('board-shot-reset-$seconds'),
      color: red.withValues(alpha: alpha),
      onPressed: shotEnabled
          ? () => widget.onShot('shot_reset', {'seconds': seconds})
          : null,
    );
    Widget row(List<(int, Widget)> cells) => Row(
      children: [for (final (flex, w) in cells) Expanded(flex: flex, child: w)],
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        row([
          (1, score('home', 1)),
          (
            1,
            b(
              c.periodOver ? t('board.end_period') : t('board.start'),
              key: const ValueKey('board-start'),
              color: green,
              onPressed: startEnabled || c.periodOver ? c.onToggleClock : null,
            ),
          ),
          (
            1,
            b(
              t('board.pause'),
              key: const ValueKey('board-pause'),
              color: grey,
              onPressed: pauseEnabled && !c.periodOver ? c.onToggleClock : null,
            ),
          ),
          (1, score('away', 1)),
        ]),
        row([
          (1, score('home', -1)),
          if (sc == null) ...[
            (1, possession('home')),
            (1, possession('away')),
          ] else if (sc.shortS != sc.fullS) ...[
            (1, reset(sc.fullS)),
            (1, reset(sc.shortS, alpha: .85)),
          ] else
            (2, reset(sc.fullS)),
          (1, score('away', -1)),
        ]),
        row([
          (1, foul('home', 1)),
          (1, foul('home', -1)),
          (1, foul('away', -1)),
          (1, foul('away', 1)),
        ]),
        row([
          if (sc != null) (1, possession('home')),
          (1, timeout('home')),
          (1, timeout('away')),
          if (sc != null) (1, possession('away')),
        ]),
        row([
          for (final (sound, label) in [
            (BuzzerSound.short, t('buzzer.short')),
            (BuzzerSound.long, t('buzzer.long')),
            (BuzzerSound.horn, t('buzzer.horn')),
          ])
            (
              1,
              b(
                label,
                key: ValueKey('board-buzzer-${sound.name}'),
                color: const Color(0xff7e22ce),
                size: font * .85,
                onPressed: () => widget.onBuzzer(sound),
              ),
            ),
          (
            1,
            b(
              more ? '✕ ${t('board.more')}' : '${t('board.more')} …',
              key: const ValueKey('board-more'),
              color: more ? blue : panel,
              size: font * .85,
              onPressed: () => setState(() => more = !more),
            ),
          ),
        ]),
      ],
    );
  }

  /// Landscape: the display (about 55 % of the width) beside the buttons, or
  /// one of the clock steppers in place of the buttons.
  Widget landscape(BoxConstraints box) {
    final steppers = clockDelta != null || shotDelta != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: box.maxWidth * .55, child: landscapeDisplay()),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: steppers
                ? LayoutBuilder(
                    builder: (context, right) => SingleChildScrollView(
                      key: const ValueKey('board-controls'),
                      child: clockDelta != null
                          ? SizedBox(
                              height: math.max(right.maxHeight, 240),
                              child: controlArea(buzzers: false, tabs: false),
                            )
                          : controlArea(buzzers: false, tabs: false),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, right) => KeyedSubtree(
                      key: const ValueKey('board-controls'),
                      child: landscapeButtons(right.maxHeight),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: consoleBackground,
    child: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth > box.maxHeight) return landscape(box);
          return SingleChildScrollView(
            key: const ValueKey('board-controls'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                display(),
                Padding(padding: const EdgeInsets.all(4), child: controlArea()),
              ],
            ),
          );
        },
      ),
    ),
  );
}

/// The shot clock digits. The console repaints every 200 ms; in the last
/// seconds of a running shot clock this widget alone repaints every 100 ms so
/// the tenths count down smoothly.
class ShotDigits extends StatefulWidget {
  final ShotClock shot;
  final int Function() now;
  final Widget Function(String text) builder;
  const ShotDigits({
    super.key,
    required this.shot,
    required this.now,
    required this.builder,
  });

  @override
  State<ShotDigits> createState() => _ShotDigitsState();
}

class _ShotDigitsState extends State<ShotDigits> {
  Timer? timer;

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.shot.remainingAt(widget.now());
    final fast = widget.shot.running && left > 0 && left < 5500;
    if (fast && timer == null) {
      timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (mounted) setState(() {});
      });
    } else if (!fast && timer != null) {
      timer!.cancel();
      timer = null;
    }
    return widget.builder(ShotClock.shownText(left));
  }
}

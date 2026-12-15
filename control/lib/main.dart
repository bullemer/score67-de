import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'input_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'account.dart';
import 'saved_teams.dart';
import 'ball_console.dart';
import 'board_console.dart';
import 'buzzer.dart';
import 'console_view.dart';
import 'main_menu.dart';
import 'shot_clock.dart';
import 'app_settings.dart';
import 'dashboard.dart';
import 'active_games.dart';
import 'chat.dart';
import 'device_link.dart';
import 'dates.dart';
import 'squad.dart';
import 'match_console.dart';
import 'basketball_variant.dart';
import 'team_editor.dart';
import 'displays.dart';
import 'board_displays.dart';
import 'led_messages.dart';
import 'tennis.dart';
import 'logo_picker.dart';
import 'fixture_import.dart';
import 'location_frame.dart';
import 'box_score.dart';
import 'led_display.dart';
import 'clock_stepper.dart';
import 'command_queue.dart';
import 'tournament.dart';
import 'final_result.dart';
import 'package:web/web.dart' as web;
import 'package:web_socket_channel/web_socket_channel.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final release = jsonDecode(
    await rootBundle.loadString('assets/release.json'),
  );
  // FastAPI owns the public routes; /app/ is only the static asset prefix.
  setUrlStrategy(null);
  runApp(Score67(releaseLabel: localReleaseLabel(release)));
}

/// "v0.19.1 · 02.10.2026 12:59" in the browser's time zone (stamped in UTC).
String localReleaseLabel(Map<String, dynamic> release) {
  final built = DateTime.tryParse(release['built_at'] ?? '')?.toLocal();
  if (built == null) return release['label'] ?? '';
  return 'v${release['version']} · ${europeanDate(built)} ${europeanTime(built)}';
}

class ApiError implements Exception {
  final String code;
  ApiError(this.code);
  @override
  String toString() => 'ApiError:$code';
}

class Score67 extends StatefulWidget {
  final String releaseLabel;
  const Score67({super.key, required this.releaseLabel});
  @override
  State<Score67> createState() => _Score67State();
}

class _Score67State extends State<Score67> {
  final navigator = GlobalKey<NavigatorState>();
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final stopwatch = Stopwatch()..start();
  Map<String, dynamic> words = {}, state = {};
  Map<String, dynamic>? draftLocation;
  String? activeDeviceSlug;
  String lang = 'en', slug = '', error = '';
  bool dashboardPage = false, loginPage = false, appSettingsPage = false;
  // /tournament/new and /s/<slug>/tournament (tournament.dart).
  bool tournamentNewPage = false;
  String tournamentSlug = '';
  String loginToken = '';
  String? deviceConnectCode;

  /// The live match console; tennis also supports portrait.
  bool get liveConsole =>
      ready &&
      admin &&
      !dashboardPage &&
      slug.isNotEmpty &&
      state['match_id'] != null;
  int defaultPeriods = 2, defaultMinutes = 45;
  // Basketball has its own default format (e.g. 8 × 5 for youth games).
  int basketballPeriods = 4, basketballMinutes = 10;
  (int, int) defaultFormat(String sport) => sport == 'basketball'
      ? (basketballPeriods, basketballMinutes)
      : (defaultPeriods, defaultMinutes);

  /// Puts a sport's default format into the create form.
  void applyDefaultFormat(String sport) {
    final (count, length) = defaultFormat(sport);
    draftPeriods = count;
    draftMinutes = length;
  }

  // Create form: football defaults to 2 × 45, basketball to 4 × 10.
  String draftSport = 'football';
  // Basketball play mode of a new game: '5x5' or '3x3'.
  String draftVariant = '5x5';

  /// Shot clock of the game being created (basketball; off by default).
  ShotClockConfig draftShot = const ShotClockConfig();
  final draftTennis = <String, dynamic>{
    'category': 'women',
    'best_of': 3,
    'mode': 'detailed',
    'final_tiebreak': 7,
    'deciding': 'set',
  };
  final periodsInput = TextEditingController(text: '2');
  final minutesInput = TextEditingController(text: '45');
  // Players on the pitch/court at once (youth formats: 4 or 5; 5, 7, 9 or 11).
  final lineupInput = TextEditingController(text: '11');
  int get draftLineup => (int.tryParse(lineupInput.text) ?? 11).clamp(
    1,
    draftSport == 'basketball' ? 5 : 11,
  );
  int get draftPeriods => (int.tryParse(periodsInput.text) ?? 2).clamp(1, 12);
  int get draftMinutes => (int.tryParse(minutesInput.text) ?? 45).clamp(1, 120);
  set draftPeriods(int value) => periodsInput.text = '$value';
  set draftMinutes(int value) => minutesInput.text = '$value';
  bool get tennis => state['sport'] == 'tennis';
  bool get basketball => state['sport'] == 'basketball';

  /// Players on court/pitch at once: the game's setting, else the maximum.
  int get lineupSize => (state['lineup_size'] as int?) ?? (basketball ? 5 : 11);
  int get periodLengthMs =>
      ((state['period'] > state['period_count']
              ? state['overtime_length_min'] ?? 5
              : state['period_length_min'])
          as int) *
      60000;
  bool ready = false,
      admin = false,
      busy = false,
      connected = false,
      polling = false,
      refreshQueued = false,
          // False until the server answered who we are: a failed check on a bad
          // connection must not turn the scorer into a spectator for good.
          adminKnown =
          false,
      queueRestored = false;
  Completer<void>? pollDone;
  int serverAt = 0, anchorAt = 0, reconnectMs = 500, ticks = 0;
  // `state` is what the UI shows: the last server state plus queued taps.
  Map<String, dynamic> serverState = {};
  final List<Map<String, dynamic>> queue = [];
  final completers = <String, Completer<Map<String, dynamic>?>>{};
  web.WakeLockSentinel? wakeLock;
  bool landscapeRequested = false;

  /// Players entered on a full upright page: far more rows fit above the keyboard.
  bool teamPageOpen = false;

  /// Team Editor from the ☰ menu: saved teams, edited in landscape.
  bool teamsOpen = false;
  // Bluetooth LED displays driven directly by this phone (Android Chrome).
  List<LedConfig> ledConfigs = loadLedConfigs();
  final ledSent = <int, String>{};
  int ledTicks = 0;
  final consoleKey = GlobalKey<MatchConsoleState>();
  final ballKey = GlobalKey<BallConsoleState>();
  final boardKey = GlobalKey<BoardConsoleState>();

  // Settings, the drawer and the portrait shortcut all select the same view.
  final viewPreference = ConsoleViewPreference(
    read: (key) => web.window.localStorage.getItem(key),
    write: (key, value) => web.window.localStorage.setItem(key, value),
  );
  ConsoleView get consoleView => viewPreference.view;
  bool get classicConsole => consoleView == ConsoleView.classic;
  bool get boardView => basketball && consoleView == ConsoleView.board;

  void selectConsoleView(ConsoleView view) {
    setState(() => viewPreference.select(view));
    followOrientation();
  }

  // A cached controller can resume without initState after browser Back.
  // Refresh on return, never switch the controls under a scorer mid-tap.
  late final restoreView = ((web.Event _) {
    if (!mounted || web.document.visibilityState != 'visible') return;
    final previous = consoleView;
    viewPreference.restore();
    if (previous != consoleView && basketball) {
      setState(() {});
      followOrientation();
    }
  }).toJS;

  /// The scoreboard view may be held upright: release a landscape lock from
  /// another console; the other consoles lock again on the next tap.
  void followOrientation() {
    if (boardView) {
      try {
        web.window.screen.orientation.unlock();
      } catch (_) {}
    } else {
      landscapeRequested = false;
    }
  }

  /// Automatic buzzers of this phone (shot clock and period end).
  BuzzerSettings buzzer = savedBuzzer();
  static const buzzerKey = 'score67-buzzer';
  static BuzzerSettings savedBuzzer() {
    try {
      return BuzzerSettings.decode(web.window.localStorage.getItem(buzzerKey));
    } catch (_) {
      return const BuzzerSettings();
    }
  }

  void setBuzzer(BuzzerSettings value) {
    setState(() => buzzer = value);
    try {
      web.window.localStorage.setItem(buzzerKey, value.encode());
    } catch (_) {}
  }

  final buzzerWatch = BuzzerWatch();

  /// Sounds the automatic buzzers when the shot clock or the game clock runs
  /// out on this controller (called with every screen refresh).
  void checkBuzzers() {
    if (!admin || !basketball || state['match_id'] == null) return;
    final key = '${state['match_id']}:${state['period']}';
    final clockOn =
        state['clock']['enabled'] == true && state['phase'] == 'period_running';
    final gameLeft = clockOn ? periodLengthMs - elapsed() : 0;
    final shot = ShotClock.of(state);
    if (shot != null) {
      final expired = buzzerWatch.expired(
        'shot:$key',
        shot.remainingAt(now),
        shot.running,
      );
      if (expired &&
          buzzer.enabled &&
          buzzer.shotEnd != null &&
          shotClockShown(state, now, gameLeft + 1000)) {
        playBuzzer(buzzer.shotEnd!);
      }
    }
    if (clockOn) {
      final expired = buzzerWatch.expired(
        'game:$key',
        gameLeft,
        state['clock']['running'] == true,
      );
      if (expired && buzzer.enabled && buzzer.periodEnd != null) {
        playBuzzer(buzzer.periodEnd!);
      }
    }
  }

  Timer? refreshTimer, renderTimer, reconnectTimer, pingTimer;

  /// When the live connection last brought a message (stopwatch ms).
  int heardAt = 0;
  WebSocketChannel? channel;
  StreamSubscription? subscription;
  final pinInput = TextEditingController();
  final deviceName = TextEditingController(text: 'Browser');
  final draftDescription = TextEditingController();
  final draftStream = TextEditingController();
  // Optional nickname shown as "created by"; remembered for the next game.
  final draftCreator = TextEditingController(text: savedNickname());
  DateTime? draftStart;
  // Taken over from a fussball.de / basketball-bund.net game link (optional).
  Map<String, dynamic>? draftFixture;
  final draftTeams = {
    for (final key in ['home', 'away', 'home_short', 'away_short'])
      key: TextEditingController(),
  };

  /// Fills the create form from a looked-up game; everything stays editable.
  void applyFixture(Map<String, dynamic> f) => setState(() {
    draftFixture = f;
    if (draftSport != f['sport']) {
      draftSport = f['sport'];
      draftVariant = '5x5'; // league games are regular 5 on 5
      applyDefaultFormat(draftSport);
      lineupInput.text = draftSport == 'basketball' ? '5' : '11';
    }
    final format = f['format'];
    if (format != null) {
      draftPeriods = format['period_count'];
      draftMinutes = format['period_length_min'];
      if (format['lineup_size'] != null) {
        lineupInput.text = '${format['lineup_size']}';
      }
    }
    for (final team in ['home', 'away']) {
      final name = (f[team]['name'] as String);
      draftTeams[team]!.text = name.length > 60 ? name.substring(0, 60) : name;
      draftTeams['${team}_short']!.text = f[team]['short'] ?? '';
    }
    if (draftDescription.text.trim().isEmpty) {
      draftDescription.text = f['description'] ?? '';
    }
    final int? kickoff = f['kickoff'];
    draftStart =
        kickoff != null && kickoff > DateTime.now().millisecondsSinceEpoch
        ? DateTime.fromMillisecondsSinceEpoch(kickoff)
        : null;
    if (f['location'] != null && draftLocation == null) {
      draftLocation = Map<String, dynamic>.from(f['location']);
    }
  });

  String t(String key) =>
      (words[key] ?? words['error.generic'] ?? key).toString();
  Uri uri(String path) => Uri.parse('${web.window.location.origin}$path');
  bool get canWrite => admin && connected && !busy && queue.isEmpty;
  bool get canTap => admin && !busy && state['match_id'] != null;
  int get now => serverAt + stopwatch.elapsedMilliseconds - anchorAt;
  List<dynamic> get events => state['events'] ?? [];

  @override
  void initState() {
    super.initState();
    final url = Uri.parse(web.window.location.href);
    dashboardPage = url.path == '/dashboard';
    appSettingsPage = url.path == '/settings';
    loginPage = url.path == '/login';
    tournamentNewPage = url.path == '/tournament/new';
    loginToken = Uri.splitQueryString(url.fragment)['t'] ?? '';
    if (dashboardPage && url.fragment.startsWith('connect=')) {
      deviceConnectCode = connectCode(url.fragment);
      // The code is a credential: keep it out of the address bar and history.
      web.window.history.replaceState(
        null,
        '',
        url.removeFragment().toString(),
      );
    }
    try {
      final preferences = jsonDecode(
        web.window.localStorage.getItem('score67-settings') ?? '{}',
      );
      defaultPeriods = (preferences['periods'] as int? ?? 2).clamp(1, 12);
      defaultMinutes = (preferences['minutes'] as int? ?? 45).clamp(1, 120);
      basketballPeriods = (preferences['basketball_periods'] as int? ?? 4)
          .clamp(1, 12);
      basketballMinutes = (preferences['basketball_minutes'] as int? ?? 10)
          .clamp(1, 120);
      // The create form starts with the saved football format.
      draftPeriods = defaultPeriods;
      draftMinutes = defaultMinutes;
    } catch (_) {}
    final segments = url.pathSegments;
    if (segments.length == 3 &&
        segments[0] == 's' &&
        segments[2] == 'control') {
      slug = segments[1];
    }
    if (segments.length == 3 &&
        segments[0] == 's' &&
        segments[2] == 'tournament') {
      tournamentSlug = segments[1];
    }
    String? saved;
    try {
      saved = web.window.localStorage.getItem('score67-language');
    } catch (_) {}
    final language =
        url.queryParameters['lang'] ?? saved ?? web.window.navigator.language;
    lang = language.startsWith('de') ? 'de' : 'en';
    // Reload, closed tab, phone switching apps: the queue is saved at once,
    // so players typed a moment ago survive.
    web.window.addEventListener(
      'pagehide',
      ((web.Event _) => teamFlush()).toJS,
    );
    web.window.addEventListener('pageshow', restoreView);
    web.document.addEventListener('visibilitychange', restoreView);
    initialize();
  }

  Future<dynamic> api(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
  }) async {
    final request = http.Request(method, uri(path));
    if (method != 'GET') {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body ?? {});
    }
    final client = http.Client();
    try {
      final streamed = await client
          .send(request)
          .timeout(const Duration(seconds: 8));
      final response = await http.Response.fromStream(
        streamed,
      ).timeout(const Duration(seconds: 8));
      final data = jsonDecode(response.body);
      if (response.statusCode >= 400) {
        throw ApiError(data['error'] ?? 'generic');
      }
      return data;
    } finally {
      client.close();
    }
  }

  Future<void> initialize() async {
    try {
      words = Map<String, dynamic>.from(await api('/i18n/$lang.json'));
      if (slug.isNotEmpty) {
        if (error == 'network') error = '';
        await refresh();
        await checkAdmin();
        connect();
        refreshTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
          ticks++;
          unawaited(keepAwake());
          if (!connected || !adminKnown || ticks % 7 == 0) {
            await refresh();
            if (admin || !adminKnown) await checkAdmin();
          }
        });
        renderTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
          if (mounted) setState(() {});
          if (mounted) checkBuzzers();
          sendLed();
        });
      }
    } catch (_) {
      error = 'network';
      // Texts could not be loaded (bad reception, server restarting): nothing
      // runs yet, so try again instead of leaving a dead page.
      if (mounted && refreshTimer == null) {
        Timer(const Duration(seconds: 2), () {
          if (mounted && refreshTimer == null) initialize();
        });
      }
    }
    if (mounted) setState(() => ready = true);
  }

  final teamFlush = TeamEditorFlush();

  void navigate(String path) {
    teamFlush(); // a full page load: queue unsaved players first
    final url = Uri.parse(path);
    web.window.location.assign(
      url
          .replace(queryParameters: {...url.queryParameters, 'lang': lang})
          .toString(),
    );
  }

  void updateLanguageUrl(String value) {
    final url = Uri.parse(web.window.location.href);
    web.window.history.replaceState(
      null,
      '',
      url
          .replace(queryParameters: {...url.queryParameters, 'lang': value})
          .toString(),
    );
  }

  /// Defaults for new games, kept in this browser (the /settings page).
  Future<bool> saveDefaults(int p, int m, int bp, int bm) async {
    try {
      web.window.localStorage.setItem(
        'score67-settings',
        jsonEncode({
          'periods': p,
          'minutes': m,
          'basketball_periods': bp,
          'basketball_minutes': bm,
        }),
      );
    } catch (_) {}
    if (!mounted) return false;
    setState(() {
      defaultPeriods = p;
      defaultMinutes = m;
      basketballPeriods = bp;
      basketballMinutes = bm;
      applyDefaultFormat(draftSport);
    });
    notify(t('saved'));
    return true;
  }

  /// Sends the current frame to each connected Bluetooth display when it
  /// changes (clock: once per second) and every 5 s as a heartbeat.
  void sendLed() {
    if (++ledTicks % 10 == 0) ledConfigs = loadLedConfigs();
    if (ledConfigs.isEmpty || !Ble.supported || state['match_id'] == null) {
      return;
    }
    for (var slot = 0; slot < ledConfigs.length; slot++) {
      if (Ble.status(slot) != 'connected') continue;
      final frame = ledFrame(
        ledConfigs[slot],
        state,
        clockText(),
        periodLabel(),
      );
      if (frame != ledSent[slot] || ledTicks % 25 == 0) {
        ledSent[slot] = frame;
        unawaited(Ble.write(slot, frame));
      }
    }
  }

  /// Header icon: connected LED displays; a tap connects the next one.
  Widget bleIndicator() {
    if (ledConfigs.isEmpty || !Ble.supported) return const SizedBox.shrink();
    final connected = [
      for (var slot = 0; slot < ledConfigs.length; slot++)
        Ble.status(slot) == 'connected',
    ];
    final count = connected.where((c) => c).length;
    final all = count == ledConfigs.length;
    return IconButton(
      tooltip: t('ble.title'),
      onPressed: all
          ? openDisplays
          : () async {
              final slot = connected.indexOf(false);
              try {
                await Ble.connect(slot);
                ledSent.remove(slot);
              } catch (_) {}
              if (mounted) setState(() {});
            },
      icon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            all ? Icons.bluetooth_connected : Icons.bluetooth,
            color: all
                ? const Color(0xff22c55e)
                : count > 0
                ? Colors.orange
                : Colors.white54,
          ),
          Text(
            '$count/${ledConfigs.length}',
            style: const TextStyle(fontSize: 13),
          ),
        ],
      ),
    );
  }

  /// Global settings → Anzeigetafeln: pair devices and choose their board.
  Future<void> openDisplays() async {
    await showDialog<void>(
      context: navigator.currentContext!,
      builder: (context) => DisplaysDialog(
        api: (path, method, body) => api(path, method: method, body: body),
        t: t,
      ),
    );
    ledConfigs = loadLedConfigs();
    ledSent.clear();
    if (mounted) setState(() {});
  }

  Future<void> switchLanguage() async {
    final next = lang == 'de' ? 'en' : 'de';
    try {
      final data = await api('/i18n/$next.json');
      try {
        web.window.localStorage.setItem('score67-language', next);
      } catch (_) {}
      if (mounted) {
        setState(() {
          lang = next;
          words = Map<String, dynamic>.from(data);
        });
        updateLanguageUrl(next);
      }
    } catch (_) {
      notify(t('error.network'));
    }
  }

  void accept(Map<String, dynamic> data, [int latency = 0]) {
    final previous = serverState;
    if (previous.isNotEmpty && data['server_now'] < previous['server_now']) {
      return;
    }
    if (previous.isNotEmpty &&
        data['match_id'] == previous['match_id'] &&
        data['revision'] < previous['revision']) {
      return;
    }
    serverState = data;
    state = optimisticState(serverState, queue);
    serverAt = data['server_now'] + latency;
    anchorAt = stopwatch.elapsedMilliseconds;
    connected = true;
    if (mounted) setState(() {});
    if (queue.isNotEmpty && !sending) unawaited(pump());
  }

  String get queueKey => 'score67-queue:$slug';

  void queueChanged() {
    try {
      web.window.localStorage.setItem(queueKey, jsonEncode(queue));
    } catch (_) {}
    if (serverState.isNotEmpty) state = optimisticState(serverState, queue);
    if (mounted) setState(() {});
  }

  /// Taps recorded before a reload or crash are replayed with their original
  /// command IDs, so the server never counts them twice.
  void restoreQueue() {
    if (queueRestored) return;
    queueRestored = true;
    try {
      final saved = jsonDecode(
        web.window.localStorage.getItem(queueKey) ?? '[]',
      );
      queue
        ..clear()
        ..addAll([
          for (final item in saved as List)
            if (item is Map && queueable('${item['action']}'))
              Map<String, dynamic>.from(item),
        ]);
    } catch (_) {}
    if (serverState.isNotEmpty) state = optimisticState(serverState, queue);
  }

  /// Full screen plus orientation lock (Android browsers). Browsers without
  /// support (iPhone Safari) fall back to the rotate screen in portrait.
  Future<void> lockLandscape() async {
    landscapeRequested = true;
    try {
      if (web.document.fullscreenElement == null) {
        await web.document.documentElement!.requestFullscreen().toDart;
      }
      // The scoreboard view works upright too: no orientation lock.
      if (teamPageOpen || boardView) return;
      await web.window.screen.orientation.lock('landscape').toDart;
    } catch (_) {}
  }

  /// Browsers that can show the page full screen (not iPhone Safari): the
  /// menu offers "Vollbild" so the address bar does not eat the height.
  bool get fullscreenSupported {
    try {
      return web.document.fullscreenEnabled;
    } catch (_) {
      return false;
    }
  }

  bool get fullscreen {
    try {
      return web.document.fullscreenElement != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> toggleFullscreen() async {
    try {
      if (fullscreen) {
        await web.document.exitFullscreen().toDart;
      } else {
        await web.document.documentElement!.requestFullscreen().toDart;
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  /// Only a phone held upright gets the rotate screen. A desktop window or a
  /// tablet that is taller than wide cannot be turned: it shows the console.
  bool phonePortrait(BuildContext context) =>
      needsRotation(MediaQuery.sizeOf(context));

  Widget rotateView() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
    child: Column(
      children: [
        // The main menu stays reachable without turning the phone.
        Align(
          alignment: Alignment.centerLeft,
          child: Builder(
            builder: (context) => IconButton(
              key: const ValueKey('rotate-menu'),
              tooltip: t('menu.title'),
              onPressed: () => openMenu(context),
              icon: const Icon(Icons.menu),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Icon(Icons.screen_rotation, size: 96, color: Color(0xffb6f36e)),
        const SizedBox(height: 24),
        Text(
          t('basketball.rotate'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20),
        ),
        const SizedBox(height: 24),
        action(t('landscape.enter'), lockLandscape, primary: true),
        const SizedBox(height: 12),
        action(t('team.enter_players'), openTeamPage),
        if (basketball) ...[
          const SizedBox(height: 12),
          // The scoreboard view works upright: no need to turn the phone.
          action(
            t('view.board_upright'),
            () => selectConsoleView(ConsoleView.board),
          ),
        ],
      ],
    ),
  );

  Future<void> keepAwake() async {
    if (!admin || slug.isEmpty || web.document.visibilityState != 'visible') {
      return;
    }
    if (wakeLock != null && !wakeLock!.released) return;
    try {
      wakeLock = await web.window.navigator.wakeLock.request('screen').toDart;
    } catch (_) {
      // Unsupported browsers and denied requests keep the normal screen timeout.
    }
  }

  /// [fresh]: the caller needs state from after this moment. A poll that is
  /// already under way may predate it, so wait for that one and ask again.
  /// Whether the last poll brought server state.
  bool pollOk = false;

  /// Loads the state; true when it arrived (fresh: a poll started after the call).
  Future<bool> refresh({bool fresh = false}) async {
    if (polling) {
      if (!fresh) return pollOk;
      await pollDone?.future;
      if (polling) {
        // A queued poll started meanwhile; it is new enough.
        await pollDone?.future;
        return pollOk;
      }
    }
    polling = true;
    final done = pollDone = Completer<void>();
    final start = stopwatch.elapsedMilliseconds;
    pollOk = false;
    try {
      accept(
        Map<String, dynamic>.from(
          await api('/api/s/$slug/${admin ? 'control-state' : 'state'}'),
        ),
        (stopwatch.elapsedMilliseconds - start) ~/ 2,
      );
      pollOk = true;
    } on ApiError catch (e) {
      connected = false;
      error = e.code;
    } catch (_) {
      connected = false;
    }
    polling = false;
    done.complete();
    if (refreshQueued && mounted) {
      refreshQueued = false;
      unawaited(refresh());
    }
    if (mounted) setState(() {});
    return pollOk;
  }

  bool followed = false;

  /// My LED panels that follow the console switch to this game (once per visit).
  void followDisplays() {
    if (followed || slug.isEmpty) return;
    followed = true;
    unawaited(
      api(
        '/api/s/$slug/displays/follow',
        method: 'POST',
        body: {},
      ).catchError((_) => null),
    );
  }

  Future<void> checkAdmin() async {
    final was = admin;
    try {
      await api('/api/s/$slug/admins');
      admin = true;
      adminKnown = true;
      followDisplays();
    } on ApiError catch (e) {
      if (e.code == 'admin_required') {
        admin = false;
        adminKnown = true;
      }
    } catch (_) {
      connected = false;
    }
    if (admin && !was) {
      // Taps from before a reload come back first, then the controller's
      // state; accepting it sends them on.
      restoreQueue();
      await refresh(fresh: true);
    }
    if (mounted) setState(() {});
  }

  void connect() {
    if (!mounted) return;
    final url = uri(
      '/ws/s/$slug',
    ).replace(scheme: web.window.location.protocol == 'https:' ? 'wss' : 'ws');
    final socket = channel = WebSocketChannel.connect(url);
    heardAt = stopwatch.elapsedMilliseconds;
    var gone = false;
    void lost() {
      if (gone) return;
      gone = true;
      pingTimer?.cancel();
      if (!mounted) return;
      setState(() => connected = false);
      reconnectTimer = Timer(Duration(milliseconds: reconnectMs), connect);
      reconnectMs = (reconnectMs * 2).clamp(500, 5000);
    }

    // A connection that died without closing (the phone changed networks, a
    // mobile network dropped it while idle) would never report anything
    // again. The server answers "ping" with the state; silence means: reconnect.
    pingTimer?.cancel();
    pingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (stopwatch.elapsedMilliseconds - heardAt > 40000) {
        // Closing a dead socket may take long: reconnect at once.
        unawaited(subscription?.cancel());
        unawaited(socket.sink.close());
        lost();
        return;
      }
      try {
        socket.sink.add('ping');
      } catch (_) {}
    });
    subscription = socket.stream.listen(
      (data) {
        heardAt = stopwatch.elapsedMilliseconds;
        reconnectMs = 500;
        if (admin) {
          // The answer to a ping with nothing new needs no full reload.
          final pushed = jsonDecode(data);
          if (pushed is Map &&
              pushed['match_id'] == serverState['match_id'] &&
              pushed['revision'] == serverState['revision']) {
            return;
          }
          if (polling) {
            refreshQueued = true;
          } else {
            refresh();
          }
        } else {
          accept(Map<String, dynamic>.from(jsonDecode(data)));
        }
      },
      onError: (_) {},
      onDone: lost,
    );
  }

  void notify(String message) => messenger.currentState
    ?..hideCurrentSnackBar() // one at a time: they cover the bottom buttons
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<bool> confirm(String message) async =>
      await showDialog<bool>(
        context: navigator.currentContext!,
        builder: (context) => AlertDialog(
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('confirm')),
            ),
          ],
        ),
      ) ??
      false;

  Future<bool> command(String action, [Map<String, dynamic>? data]) async {
    final ok = await commandEvent(action, data) != null;
    // A tournament game that just ended: back to the tournament, where the
    // standings are updated and the next game is ready to start.
    if (ok &&
        mounted &&
        state['tournament'] == true &&
        state['phase'] == 'finished' &&
        action != 'new_match') {
      navigate('/s/$slug/tournament');
    }
    return ok;
  }

  /// After the final whistle: a new game on this board, or in a tournament
  /// the way back to it (a rematch there would not belong to the tournament).
  Widget afterFinalAction({bool primary = false}) => state['tournament'] == true
      ? action(
          t('tournament.back'),
          () => navigate('/s/$slug/tournament'),
          primary: true,
        )
      : action(
          t('new_match'),
          canWrite
              ? () async {
                  if (await confirm(t('new.confirm'))) {
                    await command('new_match');
                  }
                }
              : null,
          primary: primary,
        );

  /// Queues a command and completes with its recorded event once the server
  /// confirms it, or null when it was rejected. Taps never wait for each other.
  Future<Map<String, dynamic>?> commandEvent(
    String action, [
    Map<String, dynamic>? data,
  ]) {
    if (!(tappable(action) ? canTap : canWrite)) return Future.value(null);
    // Browsers only play sound after a tap: the automatic buzzers need it.
    unlockBuzzer();
    if (action == 'clock_stop') {
      // The clock stops where the scorer saw it, however late the tap arrives.
      data = {...?data, 'elapsed_ms': elapsed()};
    }
    final id = const Uuid().v4();
    final completer = Completer<Map<String, dynamic>?>();
    completers[id] = completer;
    queue.add({
      'command_id': id,
      'match_id': state['match_id'],
      'action': action,
      'data': data ?? {},
      // Kept locally (not sent): when the tap happened, for the shown clock.
      'at': now,
    });
    error = '';
    queueChanged();
    unawaited(pump());
    return completer.future;
  }

  /// Sends the queued taps one at a time, in order (see [CommandPump]).
  late final sender = CommandPump(
    queue: queue,
    alive: () => mounted,
    revision: () => serverState['revision'],
    send: (item) async {
      try {
        return Map<String, dynamic>.from(
          await api(
            '/api/s/$slug/matches/${item['match_id']}/commands',
            method: 'POST',
            body: {
              for (final key in [
                'command_id',
                'expected_revision',
                'action',
                'data',
              ])
                key: item[key],
            },
          ),
        );
      } on ApiError catch (e) {
        throw CommandRejected(e.code);
      }
    },
    applied: (item, result) {
      final applied = (result['events'] as List? ?? [])
          .where((e) => e['command_id'] == item['command_id'])
          .firstOrNull;
      accept(result);
      queueChanged();
      completers
          .remove(item['command_id'])
          ?.complete(
            applied == null
                ? <String, dynamic>{}
                : Map<String, dynamic>.from(applied),
          );
    },
    rejected: (item, code) {
      queueChanged();
      completers.remove(item['command_id'])?.complete(null);
      error = code;
      notify(t('error.$code'));
      if (code == 'admin_required') admin = false;
    },
    fresh: () => refresh(fresh: true),
    changed: queueChanged,
    offline: () {
      if (mounted) setState(() => connected = false);
    },
    idle: () {
      if (mounted) setState(() {});
    },
  );
  bool get sending => sender.sending;
  Future<void> pump() => sender.run();

  Widget syncBadge() {
    final waiting = queue.length;
    if (connected && waiting == 0) return const SizedBox.shrink();
    return Tooltip(
      message: t(connected ? 'sync.pending' : 'sync.offline'),
      child: Chip(
        visualDensity: VisualDensity.compact,
        backgroundColor: connected
            ? const Color(0xff3a3216)
            : const Color(0xff4a1d1d),
        avatar: Icon(
          connected ? Icons.sync : Icons.cloud_off,
          size: 16,
          color: Colors.orange,
        ),
        label: Text(
          waiting == 0 ? t('sync.offline_short') : '$waiting',
          style: const TextStyle(fontSize: 13),
        ),
      ),
    );
  }

  Future<void> create() async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final result = await api(
        '/api/scoreboards',
        method: 'POST',
        body: {
          'sport': draftSport,
          'language': lang,
          if (draftSport == 'tennis')
            for (final entry in draftTennis.entries)
              'tennis_${entry.key}': entry.value
          else ...{
            'period_count': draftPeriods,
            'period_length_min': draftMinutes,
            'lineup_size': draftLineup,
            if (draftSport == 'basketball') 'basketball_variant': draftVariant,
            if (draftSport == 'basketball' && draftShot.enabled)
              'shot_clock': draftShot.toJson(),
          },
          'location': draftLocation,
          'description': draftDescription.text.trim().isEmpty
              ? null
              : draftDescription.text.trim(),
          'scheduled_at': draftStart?.millisecondsSinceEpoch,
          if (draftCreator.text.trim().isNotEmpty)
            'creator': draftCreator.text.trim(),
          'stream_url': draftStream.text.trim().isEmpty
              ? null
              : draftStream.text.trim(),
          if (draftSport == 'tennis')
            for (final entry in draftTeams.entries)
              if (entry.value.text.trim().isNotEmpty)
                entry.key: entry.value.text.trim(),
          if (draftFixture != null) ...{
            for (final entry in draftTeams.entries)
              if (entry.value.text.trim().isNotEmpty)
                entry.key: entry.value.text.trim(),
            'fixture': draftFixture,
            'fixture_logos': draftFixture!['use_logos'] == true,
          },
        },
      );
      // Straight to the console; the PIN is in game settings and links in Sharing.
      savePin(result['slug'], result['pin']);
      saveNickname(draftCreator.text.trim());
      web.window.location.assign('/s/${result['slug']}/control?lang=$lang');
      return;
    } on ApiError catch (e) {
      error = e.code;
    } catch (_) {
      error = 'network';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> claim() async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await api(
        '/api/s/$slug/admin/claim',
        method: 'POST',
        body: {'pin': pinInput.text, 'label': deviceName.text},
      );
      pinInput.clear();
      admin = true;
      adminKnown = true;
      // Came from a tournament ("Mit PIN übernehmen"): back to it, now in charge.
      if (Uri.base.queryParameters['then'] == 'tournament') {
        navigate('/s/$slug/tournament');
        return;
      }
      restoreQueue();
      await refresh(fresh: true);
    } on ApiError catch (e) {
      error = e.code;
    } catch (_) {
      error = 'network';
    }
    if (mounted) setState(() => busy = false);
  }

  String periodLabel([Map<String, dynamic>? value]) {
    final s = value ?? state;
    final period = s['period'] ?? 0, count = s['period_count'];
    if (period > count && (s['sport'] ?? state['sport']) == 'basketball') {
      return 'OT${period - count}';
    }
    if (s['phase'] == 'shootout') return t('shootout.short');
    if (period > count) {
      return t('extra_time').replaceAll('{n}', '${period - count}');
    }
    if (period == 0 || count == 1) return '';
    if (s['sport'] == 'tennis') return '${t('tennis.set')} $period';
    if (count == 2) return t('half').replaceAll('{n}', '$period');
    if (count == 4) return t('quarter').replaceAll('{n}', '$period');
    return '$period/$count';
  }

  /// Spelled-out period for buttons and the game flow: "2. Viertel",
  /// "1. Halbzeit", "Periode 5/8", "Verlängerung 1".
  String periodName(int period) {
    if (tennis) return '${t('tennis.set')} $period';
    final count = state['period_count'] as int;
    if (period > count && basketball) {
      return t('period.name.ot').replaceAll('{n}', '${period - count}');
    }
    if (period > count) {
      return t('period.name.et').replaceAll('{n}', '${period - count}');
    }
    if (count == 1) return t('period.name.game');
    final key = count == 2
        ? 'period.name.half'
        : count == 4
        ? 'period.name.quarter'
        : 'period.name.generic';
    return t(key).replaceAll('{n}', '$period').replaceAll('{count}', '$count');
  }

  int elapsed() {
    final c = state['clock'];
    return (c['elapsed_ms'] as num).round() +
        (c['running'] == true
            ? (now - (c['started_at'] as num).round()).clamp(0, 86400000)
            : 0);
  }

  /// Football: where a period starts on the running clock. Extra time
  /// follows regular time, so after 2 × 45 its halves start at 90:00 and
  /// 105:00.
  int periodStartMs(int period, {int? count, int? regularMin, int? extraMin}) {
    count ??= state['period_count'] as int;
    regularMin ??= state['period_length_min'] as int;
    extraMin ??= (state['overtime_length_min'] ?? 15) as int;
    final regular = (period - 1).clamp(0, count) * regularMin;
    final extra = (period - 1 - count).clamp(0, 2) * extraMin;
    return (regular + extra) * 60000;
  }

  /// The shootout score ("4:3"), or '' without a shootout.
  String shootoutScore() {
    final score = state['shootout']?['score'] as List?;
    return score == null ? '' : '${score[0]}:${score[1]}';
  }

  String clockText() {
    if (state['phase'] == 'shootout') return shootoutScore();
    if (state['clock']['enabled'] != true) return '';
    final length = periodLengthMs;
    if (basketball) return mmss((length - elapsed()).clamp(0, length));
    final start = periodStartMs(state['period'] as int);
    final e = elapsed();
    if (e > length) {
      return '${(start + length) ~/ 60000}+${((e - length) / 60000).ceil()}';
    }
    final seconds = (start + e) ~/ 1000;
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  String mmss(int ms) {
    final seconds = (ms / 1000).ceil();
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Future<void> copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    notify(t('copied'));
  }

  Widget action(String label, VoidCallback? callback, {bool primary = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: primary
            ? FilledButton(onPressed: callback, child: Text(label))
            : OutlinedButton(onPressed: callback, child: Text(label)),
      );

  Widget field(
    String label,
    TextEditingController controller, {
    bool numeric = false,
    int? maxLength,
    ValueChanged<String>? onSubmitted,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: TextField(
      controller: controller,
      maxLength: maxLength,
      onSubmitted: onSubmitted,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget section(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 18),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xff151e2a),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        ...children,
      ],
    ),
  );

  Future<void> manageAccess() async {
    List<dynamic> devices;
    try {
      devices = await api('/api/s/$slug/admins');
    } catch (_) {
      notify(t('error.network'));
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: navigator.currentContext!,
      builder: (context) => AlertDialog(
        title: Text(t('links')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...linkWidgets(),
                const Divider(),
                Text(t('admins')),
                ...devices.map(
                  (d) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(d['label']),
                    subtitle: d['current'] ? Text(t('current')) : null,
                    trailing: IconButton(
                      tooltip: t('revoke'),
                      icon: const Icon(Icons.link_off),
                      onPressed: () async {
                        if (!await confirm(t('revoke.confirm'))) return;
                        try {
                          await api(
                            '/api/s/$slug/admins/${d['id']}',
                            method: 'DELETE',
                          );
                          await checkAdmin();
                          if (context.mounted) Navigator.pop(context);
                        } catch (_) {
                          notify(t('error.generic'));
                        }
                      },
                    ),
                  ),
                ),
                action(t('pin.rotate'), () async {
                  if (!await confirm(t('pin.rotate.confirm'))) return;
                  try {
                    final r = await api('/api/s/$slug/pin', method: 'POST');
                    if (context.mounted) Navigator.pop(context);
                    savePin(slug, r['pin']);
                    setState(() {});
                  } catch (_) {
                    notify(t('error.network'));
                  }
                }),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel')),
          ),
        ],
      ),
    );
  }

  String get spectatorUrl =>
      uri('/s/$slug').replace(queryParameters: {'lang': lang}).toString();

  /// System share sheet; false where the browser has none.
  Future<bool> shareUrl(String url) async {
    final data = web.ShareData(url: url);
    try {
      if (!web.window.navigator.canShare(data)) return false;
      await web.window.navigator.share(data).toDart;
    } catch (_) {
      /* Cancelled or unsupported. */
    }
    return true;
  }

  Future<void> nativeShare() async {
    final data = web.ShareData(title: t('spectator'), url: spectatorUrl);
    bool supported = false;
    try {
      supported = web.window.navigator.canShare(data);
    } catch (_) {}
    if (!supported) {
      await copy(spectatorUrl);
      return;
    }
    try {
      await web.window.navigator.share(data).toDart;
    } catch (_) {
      /* The share sheet can be cancelled. */
    }
  }

  Widget shareActions() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      OutlinedButton(
        onPressed: () => web.window.open(
          'https://wa.me/?text=${Uri.encodeComponent(spectatorUrl)}',
          '_blank',
          'noopener,noreferrer',
        ),
        child: const Text('WhatsApp'),
      ),
      OutlinedButton(
        onPressed: () => web.window.open(
          'https://www.facebook.com/sharer/sharer.php?u=${Uri.encodeComponent(spectatorUrl)}',
          '_blank',
          'noopener,noreferrer',
        ),
        child: const Text('Facebook'),
      ),
      OutlinedButton(
        onPressed: () => copy(spectatorUrl),
        child: Text(t('share.copy')),
      ),
      OutlinedButton(onPressed: nativeShare, child: Text(t('share.more'))),
    ],
  );

  bool get isPrivate => state['private'] == true;

  /// The OBS link carries the overlay key so it keeps working while private.
  String get overlayPath => state['overlay_key'] == null
      ? '/s/$slug/overlay'
      : '/s/$slug/overlay?k=${state['overlay_key']}';

  Future<void> setPrivate(bool value) async {
    try {
      await api(
        '/api/s/$slug/privacy',
        method: 'PUT',
        body: {'private': value},
      );
      await refresh();
    } catch (_) {
      notify(t('error.network'));
    }
  }

  List<Widget> linkWidgets() => [
    if (isPrivate)
      Text(t('privacy.note'), style: const TextStyle(color: Colors.orange))
    else ...[
      Text(t('share.spectator')),
      const SizedBox(height: 8),
      shareActions(),
    ],
    const SizedBox(height: 20),
    for (final entry in {
      if (!isPrivate) 'spectator': '/s/$slug',
      'overlay.link': overlayPath,
      'control': '/s/$slug/control',
    }.entries)
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t(entry.key)),
            const SizedBox(height: 4),
            SelectableText(
              uri(entry.value).toString(),
              style: const TextStyle(fontSize: 14),
            ),
            action(t('copy'), () => copy(uri(entry.value).toString())),
          ],
        ),
      ),
    Text(t('obs.note'), style: const TextStyle(color: Color(0xffb1bfd0))),
  ];

  Future<void> editLocation() async {
    Map<String, dynamic>? current = draftLocation;
    if (slug.isNotEmpty) {
      try {
        final result = await api('/api/s/$slug/location');
        current = result['location'] == null
            ? null
            : Map<String, dynamic>.from(result['location']);
      } catch (_) {
        notify(t('error.network'));
        return;
      }
    }
    if (!mounted) return;
    web.HTMLIFrameElement? frame;
    BuildContext? dialogContext;
    bool saving = false;
    Future<void> handleMessage(web.MessageEvent event) async {
      if (event.origin != web.window.location.origin ||
          frame == null ||
          event.source != frame!.contentWindow) {
        return;
      }
      final data = event.data.dartify();
      if (data is! Map) return;
      if (data['type'] == 'score67-location-ready') {
        frame!.contentWindow!.postMessage(
          {'type': 'score67-location-init', 'location': current}.jsify(),
          web.window.location.origin.toJS,
        );
      } else if (data['type'] == 'score67-location-save' && !saving) {
        saving = true;
        final chosen = data['location'] == null
            ? null
            : Map<String, dynamic>.from(data['location']);
        try {
          if (slug.isEmpty) {
            setState(() => draftLocation = chosen);
          } else {
            await api(
              '/api/s/$slug/location',
              method: 'PUT',
              body: {'location': chosen},
            );
            await refresh();
          }
          if (dialogContext != null && dialogContext!.mounted) {
            Navigator.pop(dialogContext!);
          }
          notify(t('saved'));
        } catch (_) {
          notify(t('error.network'));
        } finally {
          saving = false;
        }
      }
    }

    final listener = ((web.MessageEvent event) {
      unawaited(handleMessage(event));
    }).toJS;
    web.window.addEventListener('message', listener);
    try {
      await showDialog<void>(
        context: navigator.currentContext!,
        builder: (context) {
          dialogContext = context;
          return Dialog(
            insetPadding: const EdgeInsets.all(12),
            child: SizedBox(
              width: 650,
              height: 760,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            t('location.title'),
                            style: const TextStyle(fontSize: 20),
                          ),
                        ),
                        IconButton(
                          tooltip: t('close'),
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: HtmlElementView.fromTagName(
                      tagName: 'iframe',
                      onElementCreated: (element) {
                        frame = element as web.HTMLIFrameElement;
                        frame!.title = t('location.title');
                        frame!.allow = 'geolocation';
                        frame!.style.border = '0';
                        frame!.style.width = '100%';
                        frame!.style.height = '100%';
                        frame!.src = '/location-picker?lang=$lang';
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      web.window.removeEventListener('message', listener);
    }
  }

  String dateLabel(int milliseconds) {
    return europeanDateTime(
      DateTime.fromMillisecondsSinceEpoch(milliseconds),
      lang,
    );
  }

  Future<DateTime?> chooseStart(DateTime? current) async {
    final now = DateTime.now();
    final initial = current ?? now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: navigator.currentContext!,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5, 12, 31),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: navigator.currentContext!,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return null;
    final chosen = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (!chosen.isAfter(DateTime.now())) {
      notify(t('error.schedule_future'));
      return null;
    }
    return chosen;
  }

  Future<void> editDescription() async {
    final input = TextEditingController(text: state['description'] ?? '');
    final stream = TextEditingController(text: state['stream_url'] ?? '');
    final creator = TextEditingController(text: state['creator'] ?? '');
    final saved = await showDialog<bool>(
      context: navigator.currentContext!,
      builder: (context) => InputDialog(
        title: Text(t('description.edit')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            // The outlined label sticks out above the first field.
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: input,
                  autofocus: true,
                  maxLength: 300,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: t('description'),
                    hintText: t('description.hint'),
                    helperText: t('description.private'),
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: stream,
                  maxLength: 300,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: t('stream.label'),
                    hintText: 'https://youtube.com/live/…',
                    helperText: t('stream.hint'),
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: creator,
                  maxLength: 40,
                  decoration: InputDecoration(
                    labelText: t('creator.label'),
                    helperText: t('creator.hint'),
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('save')),
          ),
        ],
      ),
    );
    final (text, link, nickname) = (
      input.text.trim(),
      stream.text.trim(),
      creator.text.trim(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
    stream.dispose();
    creator.dispose();
    if (saved != true) return;
    try {
      await api(
        '/api/s/$slug/description',
        method: 'PUT',
        body: {
          'description': text.isEmpty ? null : text,
          'creator': nickname.isEmpty ? null : nickname,
        },
      );
      await api(
        '/api/s/$slug/stream',
        method: 'PUT',
        body: {'stream_url': link.isEmpty ? null : link},
      );
      await refresh();
    } on ApiError catch (e) {
      notify(t('error.${e.code}'));
      await refresh();
    } catch (_) {
      notify(t('error.network'));
    }
  }

  /// Private game facts for controllers: description, creation and start time.
  Widget matchInfo() {
    const muted = TextStyle(fontSize: 14, color: Color(0xffb5c2d4));
    final description = (state['description'] ?? '') as String;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (description.isNotEmpty)
                Text(description, style: const TextStyle(fontSize: 16)),
              if ((state['stream_url'] ?? '').isNotEmpty)
                Text(
                  '▶ ${state['stream_url']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xffff8b8b),
                  ),
                ),
              if (state['created_at'] != null)
                Text(
                  '${t('created')}: ${dateLabel(state['created_at'])}',
                  style: muted,
                ),
              if ((state['creator'] ?? '').isNotEmpty)
                Text(
                  t('creator.by').replaceAll('{name}', state['creator']),
                  style: muted,
                ),
              if (state['scheduled_at'] != null)
                Text(
                  '${t('scheduled')}: ${dateLabel(state['scheduled_at'])}',
                  style: muted,
                ),
              if (state['fixture'] != null)
                FixtureFacts(
                  fixture: state['fixture'],
                  t: t,
                  open: (url) => web.window.open(url, '_blank'),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: t('description.edit'),
          icon: const Icon(Icons.edit_note),
          onPressed: admin && connected ? editDescription : null,
        ),
      ],
    );
  }

  /// − value + around a typeable number, clamped to [low, high].
  Widget numberStepper(
    String label,
    TextEditingController input,
    int low,
    int high, {
    String suffix = '',
  }) {
    final value = (int.tryParse(input.text) ?? low).clamp(low, high);
    void set(int next) => setState(() => input.text = '$next');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          IconButton.outlined(
            tooltip: '−',
            onPressed: value > low ? () => set(value - 1) : null,
            icon: const Icon(Icons.remove),
          ),
          SizedBox(
            width: 80,
            child: TextField(
              controller: input,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              maxLength: 3,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                suffixText: suffix,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onTapOutside: (_) {
                FocusManager.instance.primaryFocus?.unfocus();
                set(value);
              },
            ),
          ),
          IconButton.outlined(
            tooltip: '+',
            onPressed: value < high ? () => set(value + 1) : null,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }

  Widget createView() => activeDeviceSlug != null
      ? section(t('create'), [
          Text(t('error.active_scoreboard_exists')),
          action(
            t('resume.controller'),
            () => navigate('/s/$activeDeviceSlug/control'),
            primary: true,
          ),
          action(t('dashboard'), () => navigate('/dashboard')),
        ])
      : createForm();

  Widget createForm() => section(t('create'), [
    if (draftSport != 'tennis')
      FixtureImport(
        api: (path, method, body) => api(path, method: method, body: body),
        t: t,
        enabled: !busy,
        onLoaded: applyFixture,
        open: (url) => web.window.open(url, '_blank'),
      ),
    Wrap(
      spacing: 12,
      children: [
        for (final sport in ['football', 'basketball', 'tennis'])
          ChoiceChip(
            label: Text(t(sport)),
            selected: draftSport == sport,
            onSelected: busy
                ? null
                : (_) => setState(() {
                    draftSport = sport;
                    draftVariant = '5x5';
                    applyDefaultFormat(sport);
                    lineupInput.text = sport == 'basketball' ? '5' : '11';
                  }),
          ),
      ],
    ),
    const SizedBox(height: 12),
    if (draftSport == 'tennis')
      TennisFormat(
        value: draftTennis,
        t: t,
        enabled: !busy,
        onChanged: (k, v) => setState(() => draftTennis[k] = v),
      )
    else ...[
      if (draftSport == 'basketball') ...[
        BasketballVariantChoice(
          value: draftVariant,
          t: t,
          onChanged: busy
              ? null
              : (variant) => setState(() {
                  draftVariant = variant;
                  draftShot = ShotClockConfig.defaults(
                    variant,
                    enabled: draftShot.enabled,
                  );
                  if (variant == '3x3') {
                    draftPeriods = threeByThreePeriods;
                    draftMinutes = threeByThreeMinutes;
                    lineupInput.text = '$threeByThreeLineup';
                  } else {
                    applyDefaultFormat('basketball');
                    lineupInput.text = '5';
                  }
                }),
        ),
        ShotClockSetup(
          value: draftShot,
          t: t,
          onChanged: busy ? null : (v) => setState(() => draftShot = v),
        ),
        const SizedBox(height: 12),
      ],
      numberStepper(t('period_count'), periodsInput, 1, 12),
      numberStepper(t('period_length'), minutesInput, 1, 120),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final format
              in draftSport == 'basketball' && draftVariant == '3x3'
                  ? const [
                      [1, 10],
                      [1, 12],
                      [2, 7],
                    ]
                  : draftSport == 'basketball'
                  ? const [
                      [4, 10],
                      [4, 12],
                      [8, 5],
                      [2, 20],
                    ]
                  : const [
                      [2, 45],
                      [2, 40],
                      [2, 35],
                      [2, 30],
                      [2, 20],
                      [1, 10],
                    ])
            ChoiceChip(
              label: Text('${format[0]} × ${format[1]}'),
              selected: draftPeriods == format[0] && draftMinutes == format[1],
              onSelected: (_) => setState(() {
                draftPeriods = format[0];
                draftMinutes = format[1];
              }),
            ),
        ],
      ),
      Text(
        '$draftPeriods × $draftMinutes min = ${draftPeriods * draftMinutes} min',
        style: const TextStyle(color: Color(0xffb6f36e)),
      ),
      if (draftSport == 'basketball') Text(t('basketball.pilot')),
      const SizedBox(height: 12),
      numberStepper(
        t('lineup_size'),
        lineupInput,
        1,
        draftSport == 'basketball' ? 5 : 11,
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final size
              in draftSport == 'basketball' && draftVariant == '3x3'
                  ? const [3]
                  : draftSport == 'basketball'
                  ? const [4, 5]
                  : const [5, 7, 9, 11])
            ChoiceChip(
              label: Text('$size'),
              selected: draftLineup == size,
              onSelected: (_) => setState(() => lineupInput.text = '$size'),
            ),
        ],
      ),
      Text(t('lineup_size.note')),
    ],
    const SizedBox(height: 12),
    if (draftFixture == null && draftSport != 'tennis') Text(t('create.note')),
    if (draftFixture != null || draftSport == 'tennis')
      for (final team in ['home', 'away'])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: draftTeams[team],
                  maxLength: 60,
                  decoration: InputDecoration(
                    labelText: t(
                      draftSport == 'tennis' ? 'tennis.$team' : team,
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 84,
                child: TextField(
                  controller: draftTeams['${team}_short'],
                  maxLength: 3,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: t('fixture.short'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ),
    const SizedBox(height: 16),
    TextField(
      controller: draftCreator,
      maxLength: 40,
      decoration: InputDecoration(
        labelText: t('creator.label'),
        helperText: t('creator.hint'),
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 4),
    TextField(
      controller: draftDescription,
      maxLength: 300,
      minLines: 1,
      maxLines: 3,
      decoration: InputDecoration(
        labelText: t('description'),
        hintText: t('description.hint'),
        helperText: t('description.private'),
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 4),
    TextField(
      controller: draftStream,
      maxLength: 300,
      keyboardType: TextInputType.url,
      decoration: InputDecoration(
        labelText: t('stream.label'),
        hintText: 'https://youtube.com/live/…',
        helperText: t('stream.hint'),
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    Text(
      '${t('scheduled')}: ${draftStart == null ? t('game.unscheduled') : dateLabel(draftStart!.millisecondsSinceEpoch)}',
    ),
    if (draftStart == null)
      Text(
        t('schedule.hint'),
        style: const TextStyle(fontSize: 14, color: Color(0xfffbbf24)),
      ),
    Wrap(
      spacing: 8,
      children: [
        action(
          t('schedule.choose'),
          busy
              ? null
              : () async {
                  final chosen = await chooseStart(draftStart);
                  if (chosen != null) setState(() => draftStart = chosen);
                },
        ),
        if (draftStart != null)
          action(
            t('schedule.clear'),
            busy ? null : () => setState(() => draftStart = null),
          ),
      ],
    ),
    const SizedBox(height: 16),
    Text(t('location.optional')),
    if (draftLocation != null)
      Text(
        '${draftLocation!['label']} · ${draftLocation!['lat']}, ${draftLocation!['lng']}',
      ),
    if (draftLocation != null)
      Text(
        t(
          draftLocation!['visible'] == true
              ? 'location.visible'
              : 'location.private',
        ),
      ),
    action(t('location.choose'), busy ? null : editLocation),
    action(t('create'), busy ? null : create, primary: true),
  ]);

  Widget claimView() => section(t('claim'), [
    // Enter in the PIN field unlocks, like the button.
    field(
      t('pin'),
      pinInput,
      numeric: true,
      maxLength: 6,
      onSubmitted: (_) {
        if (!busy && connected) claim();
      },
    ),
    field(t('device'), deviceName, maxLength: 60),
    action(t('claim'), busy || !connected ? null : claim, primary: true),
    const Divider(height: 32),
    Text(t('claim.forgot')),
    const SizedBox(height: 8),
    Text(t('claim.device')),
    const SizedBox(height: 10),
    AccountPanel(
      api: (path, method, body) => api(path, method: method, body: body),
      t: t,
      language: lang,
      intro: false,
    ),
  ]);

  Color teamColor(String value) =>
      Color(int.parse(value.replaceFirst('#', 'ff'), radix: 16));

  Future<void> editTeam(String team) async {
    if (!canWrite) return;
    final match = state['match_id'];
    Object? look() => [
      for (final key in ['name', 'short', 'color']) state[team][key],
    ];
    final before = look();
    final name = TextEditingController(text: state[team]['name']);
    final short = TextEditingController(text: state[team]['short']);
    final hex = TextEditingController(text: state[team]['color']);
    String selected = state[team]['color'];
    bool shortEdited = false;
    const palette = [
      '#c8102e',
      '#ef4444',
      '#f97316',
      '#facc15',
      '#16a34a',
      '#14b8a6',
      '#1d4ed8',
      '#38bdf8',
      '#7c3aed',
      '#ec4899',
      '#ffffff',
      '#111827',
    ];
    await showDialog<void>(
      context: navigator.currentContext!,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => InputDialog(
          title: Text(t('team.edit')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              // The outlined label sticks out above the first field.
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: name,
                    autofocus: true,
                    maxLength: 60,
                    decoration: InputDecoration(
                      labelText: t('name'),
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (value) {
                      if (!shortEdited) {
                        short.text = value
                            .trim()
                            .replaceAll(RegExp(r'\s+'), '')
                            .toUpperCase()
                            .characters
                            .take(3)
                            .toString();
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: short,
                    maxLength: 3,
                    onChanged: (_) => shortEdited = true,
                    decoration: InputDecoration(
                      labelText: t('short'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(t('team.color')),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: palette
                        .map(
                          (value) => SizedBox(
                            width: 56,
                            height: 56,
                            child: Tooltip(
                              message: value,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: teamColor(value),
                                  padding: EdgeInsets.zero,
                                  side: BorderSide(
                                    color: selected == value
                                        ? const Color(0xffb6f36e)
                                        : const Color(0xff69788c),
                                    width: selected == value ? 3 : 1,
                                  ),
                                ),
                                onPressed: () => update(() {
                                  selected = value;
                                  hex.text = value;
                                }),
                                child: selected == value
                                    ? Icon(
                                        Icons.check,
                                        color:
                                            teamColor(
                                                  value,
                                                ).computeLuminance() >
                                                .179
                                            ? Colors.black
                                            : Colors.white,
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: hex,
                    maxLength: 7,
                    decoration: InputDecoration(
                      labelText: t('team.hex'),
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (value) {
                      if (RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
                        update(() => selected = value.toLowerCase());
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (!canWrite) {
                  notify(t('offline'));
                  return;
                }
                if (!unchanged(match, before, look())) {
                  notify(t('error.state_changed'));
                  Navigator.pop(context);
                  return;
                }
                if (name.text.trim().isEmpty ||
                    short.text.trim().isEmpty ||
                    !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex.text)) {
                  notify(t('error.invalid_value'));
                  return;
                }
                final data = {
                  team: {
                    'name': name.text.trim(),
                    'short': short.text.trim(),
                    'color': hex.text.toLowerCase(),
                  },
                };
                Navigator.pop(context);
                command('settings', data);
              },
              child: Text(t('save')),
            ),
          ],
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    name.dispose();
    short.dispose();
    hex.dispose();
  }

  /// What a dialog is about to change is still as it was when it opened.
  /// Taps, the clock and a second scorer move the revision on all the time;
  /// only a change to the same thing (or another game) drops the choice.
  bool unchanged(Object? match, Object? before, Object? now) =>
      state['match_id'] == match && jsonEncode(before) == jsonEncode(now);

  String playerLabel(dynamic player) => [
    if ((player['number'] ?? '').isNotEmpty) '#${player['number']}',
    if ((player['name'] ?? '').isNotEmpty) player['name'],
  ].join(' ');

  Future<void> editSquad(String team) async {
    final match = state['match_id'], before = state[team]['squad'];
    final players = await showDialog<List<Map<String, dynamic>>>(
      context: navigator.currentContext!,
      builder: (context) => SquadDialog(
        teamName: state[team]['name'],
        requireNumber: basketball,
        players: state[team]['squad'] ?? [],
        t: t,
      ),
    );
    if (players == null || !mounted) return;
    if (!unchanged(match, before, state[team]['squad'])) {
      notify(t('error.state_changed'));
      return;
    }
    await command('squad', {'team': team, 'players': players});
  }

  Future<void> playerAction(
    String action,
    String team, {
    dynamic event,
    int points = 1,
  }) async {
    if (event == null) {
      // Count immediately; selecting or dismissing a player must never delay the score.
      final recorded = await commandEvent(action, {
        'team': team,
        if (action == 'score') 'points': points,
      });
      if (recorded != null &&
          recorded['id'] != null &&
          (state[team]['squad'] as List? ?? []).isNotEmpty) {
        await playerAction(action, team, event: recorded);
      }
      return;
    }
    final personal = action == 'personal_foul';
    final numberInput = personal ? TextEditingController() : null;
    final players =
        (personal ? state[team]['personal_fouls'] : state[team]['squad'])
            as List? ??
        [];
    final match = state['match_id'];
    // The entry the player is added to (still there, not undone meanwhile).
    Object? entry() => events
        .where((e) => e['id'] == event['id'] && e['cancelled'] != true)
        .map((e) => e['player'])
        .toList();
    final before = entry();
    final selected = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (context) => SimpleDialog(
        title: Text('${t('assign_player')} · ${state[team]['name']}'),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(t('player.recorded')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(t(personal ? 'foul.unknown' : 'player.none')),
            ),
          ),
          for (final player in players)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, player['id']),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(playerLabel(player)),
              ),
            ),
          if (personal)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: TextField(
                controller: numberInput,
                maxLength: 3,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: t('player.number')),
              ),
            ),
          if (personal)
            SimpleDialogOption(
              onPressed: () {
                final value = numberInput!.text.trim();
                if (!RegExp(r'^[0-9]{1,3}$').hasMatch(value)) {
                  notify(t('foul.number_error'));
                  return;
                }
                Navigator.pop(context, 'number:$value');
              },
              child: Text(t('foul.assign_number')),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close')),
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    numberInput?.dispose();
    if (selected == null || !mounted) return;
    if ((before as List).isEmpty || !unchanged(match, before, entry())) {
      notify(t('error.state_changed'));
      return;
    }
    if (selected.isEmpty && event['player'] == null) return;
    await command(personal ? 'assign_foul_player' : 'assign_player', {
      'team': team,
      if (personal && selected.startsWith('number:'))
        'player_number': selected.substring(7)
      else
        'player_id': selected.isEmpty ? null : selected,
      'event_id': event['id'],
    });
  }

  bool get basketballClockRunning =>
      state['clock']['running'] == true && elapsed() < periodLengthMs;

  /// The clock as the stepper sets it (null while it cannot be set): the
  /// time left in basketball, the time played in this period in football
  /// (up to 30 minutes of added time).
  ClockEdit? get clockEdit {
    if (tennis ||
        state['phase'] != 'period_running' ||
        state['clock']['enabled'] != true) {
      return null;
    }
    final length = periodLengthMs ~/ 1000;
    String two(int n) => n.toString().padLeft(2, '0');
    String plain(int seconds) => '${two(seconds ~/ 60)}:${two(seconds % 60)}';
    if (basketball) {
      return ClockEdit(
        seconds: ((periodLengthMs - elapsed()).clamp(0, periodLengthMs) / 1000)
            .ceil(),
        max: length,
        label: t('clock_set'),
        format: plain,
      );
    }
    final start = periodStartMs(state['period'] as int) ~/ 1000;
    return ClockEdit(
      seconds: elapsed() ~/ 1000,
      max: length + 30 * 60,
      label: t('clock.set_football'),
      // Added time as "45+02:30", like the minute shown on the console.
      format: (seconds) => seconds > length
          ? '${(start + length) ~/ 60}+${plain(seconds - length)}'
          : plain(start + seconds),
    );
  }

  /// Opens the clock stepper of the console in use.
  void openClock() => switch (basketball ? consoleView : ConsoleView.classic) {
    ConsoleView.ball => ballKey.currentState?.openClock(),
    ConsoleView.board => boardKey.currentState?.openClock(),
    ConsoleView.classic => consoleKey.currentState?.openClock(),
  };

  Widget basketballHeader() {
    final running = basketballClockRunning;
    final canToggle =
        canWrite &&
        state['phase'] == 'period_running' &&
        state['clock']['enabled'] == true &&
        elapsed() < periodLengthMs;
    return Row(
      children: [
        Icon(
          connected ? Icons.wifi : Icons.wifi_off,
          size: 18,
          color: connected ? const Color(0xffb6f36e) : Colors.orange,
        ),
        const SizedBox(width: 8),
        Text(
          periodLabel(),
          style: const TextStyle(fontSize: 15, color: Color(0xffb6f36e)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onTap: canWrite && clockEdit != null ? openClock : null,
            child: Text(
              clockText(),
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        syncBadge(),
        const SizedBox(width: 4),
        SizedBox(
          width: 116,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size(100, 48),
              backgroundColor: running
                  ? const Color(0xffdc2626)
                  : const Color(0xffb6f36e),
              foregroundColor: running ? Colors.white : Colors.black,
            ),
            onPressed: canToggle
                ? () => command(running ? 'clock_stop' : 'clock_start')
                : null,
            icon: Icon(running ? Icons.stop : Icons.play_arrow),
            label: Text(t(running ? 'basketball.stop' : 'basketball.play')),
          ),
        ),
      ],
    );
  }

  Widget periodScores() {
    final home = state['home']['period_scores'] as List? ?? [];
    final away = state['away']['period_scores'] as List? ?? [];
    if (home.isEmpty) return const SizedBox.shrink();
    final count = state['period_count'] as int;
    String heading(int index) => index >= count
        ? 'OT${index - count + 1}'
        : count == 4
        ? 'Q${index + 1}'
        : '${index + 1}';
    TableRow line(String label, List values, {bool bold = false}) => TableRow(
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        for (final value in values)
          Text(
            '$value',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w700 : null,
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Table(
        defaultColumnWidth: const FixedColumnWidth(40),
        columnWidths: const {0: FixedColumnWidth(64)},
        children: [
          line('', [for (var i = 0; i < home.length; i++) heading(i)]),
          line(state['home']['short'], home, bold: true),
          line(state['away']['short'], away, bold: true),
        ],
      ),
    );
  }

  /// Live basketball in landscape replaces the whole page with the console.
  bool console(BuildContext context) =>
      liveConsole &&
      (tennis ||
          boardView ||
          MediaQuery.orientationOf(context) == Orientation.landscape);

  Widget tennisSettings() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      settingsCard(t('settings.format'), [
        TennisFormat(
          value: Map<String, dynamic>.from(state['tennis']),
          t: t,
          enabled: canWrite && state['phase'] == 'pre_game',
          onChanged: (k, v) => command('settings', {'tennis_$k': v}),
        ),
        if (state['phase'] != 'pre_game') Text(t('tennis.format_locked')),
      ]),
      for (final side in ['home', 'away'])
        action(
          '${t('tennis.$side')}: ${state[side]['name']}',
          canWrite ? () => editTeam(side) : null,
        ),
      settingsCard(t('settings.led_connection'), [boardDisplaysPanel()]),
      settingsCard(t('settings.access'), [accessSettings()]),
      if (state['phase'] != 'finished')
        action(t('game_end'), canWrite ? endTennis : null),
      if (state['phase'] != 'finished') cancelGameButton(),
      if (state['phase'] == 'finished')
        action(
          t('new_match'),
          canWrite
              ? () async {
                  if (await confirm(t('new.confirm'))) {
                    await command('new_match');
                  }
                }
              : null,
        ),
    ],
  );

  Widget chatPanel() => GameChat(
    key: ValueKey('chat:$slug'),
    slug: slug,
    t: t,
    api: (path, method, body) => api(path, method: method, body: body),
  );

  Widget tennisConsole() => DefaultTabController(
    length: 6,
    child: Column(
      children: [
        Row(
          children: [
            Builder(
              builder: (context) => IconButton(
                icon: const Icon(Icons.menu),
                tooltip: t('menu.title'),
                onPressed: () => openMenu(context),
              ),
            ),
            const Expanded(
              child: Text(
                'SCORE67 · Tennis',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            syncBadge(),
          ],
        ),
        TabBar(
          isScrollable: true,
          tabs: [
            Tab(text: t('tennis.match')),
            Tab(text: t('chat.title')),
            const Tab(text: 'LED'),
            Tab(text: t('console.sharing')),
            Tab(text: t('console.settings')),
            Tab(text: t('console.flow')),
          ],
        ),
        if (error.isNotEmpty)
          Text(t('error.$error'), style: const TextStyle(color: Colors.orange)),
        Expanded(
          child: TabBarView(
            children: [
              TennisScorePanel(
                state: state,
                t: t,
                command: (a, d) => command(a, d),
                enabled: canWrite,
                onUndo: canWrite && events.any((e) => e['cancelled'] == false)
                    ? undoVisible
                    : null,
                onEditHome: canWrite ? () => editTeam('home') : null,
                onEditAway: canWrite ? () => editTeam('away') : null,
              ),
              chatPanel(),
              ledPanel(),
              sharingPanel(),
              tennisSettings(),
              gameFlow(),
            ],
          ),
        ),
      ],
    ),
  );

  /// Ending a tennis match by hand: a retirement or walkover has a winner,
  /// an abandoned match has none.
  Future<void> endTennis() async {
    final choice = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (context) => SimpleDialog(
        title: Text(t('tennis.retire_question')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(t('tennis.end_confirm')),
          ),
          for (final side in ['home', 'away'])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, side),
              child: Text(
                '${state[side]['name']} · ${t('tennis.winner')}',
                style: const TextStyle(fontSize: 18),
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'none'),
            child: Text(t('tennis.no_winner')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel')),
          ),
        ],
      ),
    );
    if (choice == null) return;
    await command('game_end', choice == 'none' ? {} : {'winner': choice});
  }

  Widget basketballConsole() {
    if (tennis) return tennisConsole();
    final phase = state['phase'];
    final last = events.where((e) => e['cancelled'] == false).lastOrNull;
    final running = basketball && basketballClockRunning;
    // Football: the clock runs continuously; Play starts the next half. It
    // can be paused for an interruption (injury, thunderstorm).
    final footballClock =
        !basketball &&
        phase == 'period_running' &&
        state['clock']['enabled'] == true;
    final footballRuns = footballClock && state['clock']['running'] == true;
    final finalBreak =
        phase == 'break' && state['period'] >= state['period_count'];
    final String? nextPeriod =
        phase == 'pre_game' || (phase == 'break' && !finalBreak)
        ? 'period_start'
        : finalBreak && state['home']['score'] == state['away']['score']
        ? 'overtime_start'
        : null;
    final periodOver =
        basketball &&
        phase == 'period_running' &&
        state['clock']['enabled'] == true &&
        elapsed() >= periodLengthMs;
    final count = state['period_count'] as int, period = state['period'] as int;
    // Football after a draw: the break after regular time or extra time
    // (Play offers extra time, the shootout or the end), the break between
    // the halves of extra time (Play starts the second one), the shootout.
    final drawBreak =
        !basketball &&
        phase == 'break' &&
        (period == count || period == count + 2);
    final extraTimeBreak =
        !basketball && phase == 'break' && period == count + 1;
    final shootout = phase == 'shootout';
    // Between periods the console already shows the next one, ready for Play.
    final upcoming =
        (basketball ? nextPeriod != null : false) ||
        extraTimeBreak ||
        (!basketball &&
            (phase == 'pre_game' || phase == 'break') &&
            state['period'] < state['period_count']);
    final nextNumber = (state['period'] as int) + 1;
    final nextMinutes =
        (nextNumber > (state['period_count'] as int)
                ? state['overtime_length_min'] ?? 5
                : state['period_length_min'])
            as int;
    final kickOff =
        !basketball &&
        (phase == 'pre_game' || phase == 'break') &&
        state['period'] < state['period_count'];
    // The period an entry would open before kickoff or in a break.
    final opening = basketball
        ? nextPeriod
        : kickOff
        ? 'period_start'
        : extraTimeBreak
        ? 'overtime_start'
        : null;
    final tied = state['home']['score'] == state['away']['score'];
    final lastPeriod =
        (state['period'] as int) >= (state['period_count'] as int);
    // ⏭ ends a period whose clock was stopped (or never started) before 0:00;
    // in the last period, and after it when not tied, it ends the match.
    final canSkip =
        canWrite &&
        ((phase == 'period_running' &&
                (!basketball || (!running && !periodOver))) ||
            (basketball && finalBreak && !tied) ||
            drawBreak ||
            shootout);
    // Football: ending regular time or extra time only ends the match when
    // someone leads; a draw asks how to go on.
    final footballEnds =
        drawBreak ||
        shootout ||
        (phase == 'period_running' &&
            (period == count || period == count + 2) &&
            !tied);
    final ballView = basketball && !classicConsole;
    final console = MatchConsole(
      key: ballView ? null : consoleKey,
      state: state,
      t: t,
      clock: upcoming && phase != 'pre_game'
          ? basketball
                ? mmss(nextMinutes * 60000)
                : mmss(periodStartMs(nextNumber))
          : clockText(),
      period: upcoming
          ? periodLabel({...state, 'period': nextNumber})
          : periodLabel().isEmpty
          ? '–'
          : periodLabel(),
      periodOver: periodOver,
      nextPeriod: opening == null ? null : periodName(nextNumber),
      endedPeriod: (state['period'] as int) == 0
          ? null
          : periodName(state['period'] as int),
      currentPeriod: periodName(state['period'] as int),
      // Prepared (Play not pressed yet): the clock still shows the full period.
      clockNotStarted:
          basketball &&
          phase == 'period_running' &&
          state['clock']['enabled'] == true &&
          !running &&
          elapsed() == 0,
      onStartClock: () => command('clock_start'),
      // Starting a forgotten period also starts its clock, like Play.
      onStartNext: () async {
        if (opening == null) return true;
        if (!await command(opening)) return false;
        return !basketball || state['clock']['enabled'] != true
            ? true
            : command('clock_start');
      },
      onSkipPeriod: canSkip ? endPeriod : null,
      skipEndsGame: basketball ? lastPeriod && !tied : footballEnds,
      onToggleActive: toggleActive,
      lineupMax: lineupSize,
      running: running || footballRuns,
      clockPaused: footballClock && !footballRuns,
      // Start/Stop also works behind taps that are still on their way.
      canToggleClock: basketball
          ? (canWrite || (canTap && phase == 'period_running')) &&
                state['clock']['enabled'] == true &&
                (phase == 'period_running' || nextPeriod != null)
          : (canWrite && (kickOff || extraTimeBreak || drawBreak)) ||
                (canTap && footballClock),
      canTap: canTap,
      canWrite: canWrite,
      connected: connected,
      sync: Row(
        mainAxisSize: MainAxisSize.min,
        children: [bleIndicator(), syncBadge()],
      ),
      onMenu: openMenu,
      onToggleClock: periodOver
          ? endPeriod
          : basketball
          ? () async {
              // Play also opens the next period (or overtime), then starts the clock.
              if (phase != 'period_running' && !await command(nextPeriod!)) {
                return;
              }
              await command(running ? 'clock_stop' : 'clock_start');
            }
          : footballClock
          ? () => command(footballRuns ? 'clock_stop' : 'clock_start')
          : drawBreak
          ? () => drawChoice(running: false)
          : () => command(opening!),
      onShootoutKick: (scored) => command('shootout_kick', {'scored': scored}),
      clockEdit: clockEdit,
      onAdjustClock: (seconds) => command('clock_adjust', {'seconds': seconds}),
      onUndo: last != null && canWrite ? undoVisible : null,
      onSubstitutions: editLineup,
      onAction: consoleAction,
      onPossession: (team) => command('possession', {'team': team}),
      onEditTeam: (team) {
        if (canWrite) editTeam(team);
      },
      onEditPlayer: editPlayer,
      onScoreTap: adjustScore,
      tabs: [
        (t('console.flow'), gameFlow()),
        (t('console.team'), teamTab()),
        (
          t('console.period'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              periodJump(),
              Expanded(child: periodPanel()),
            ],
          ),
        ),
        (t('chat.title'), chatPanel()),
        (t('console.sharing'), sharingPanel()),
        ('LED', ledPanel()),
        (
          t('console.box_score'),
          BoxScorePanel(
            state: state,
            t: t,
            periodLabel: (p) {
              final label = periodLabel({...state, 'period': p});
              return label.isEmpty ? '$p' : label;
            },
            elapsed: elapsed,
          ),
        ),
        (t('console.settings_tab'), settingsTab()),
      ],
    );
    if (basketball && consoleView == ConsoleView.board) {
      return BoardConsole(
        key: boardKey,
        base: console,
        now: () => now,
        gameRemainingMs: () =>
            (periodLengthMs - elapsed()).clamp(0, periodLengthMs),
        onAdjustScore: (team, delta) =>
            command('score_adjust', {'team': team, 'delta': delta}),
        onAdjustFoul: (team, delta) {
          if (delta > 0) {
            consoleAction('foul', team, null);
          } else {
            command(
              state['foul_mode'] == 'team'
                  ? 'team_foul_correction'
                  : 'personal_foul_correction',
              {'team': team},
            );
          }
        },
        onShot: (action, data) => command(action, data),
        onEndPeriod:
            canWrite &&
                (phase == 'period_running' ||
                    (finalBreak &&
                        state['home']['score'] != state['away']['score']))
            ? endPeriodAsked
            : null,
        onBuzzer: (sound) {
          unlockBuzzer();
          playBuzzer(sound);
        },
      );
    }
    if (!ballView) return console;
    return BallConsole(
      key: ballKey,
      base: console,
      onAddPlayer: (team, number, name) => command('squad', {
        'team': team,
        'players': [
          for (final p in state[team]['squad'] as List? ?? [])
            Map<String, dynamic>.from(p),
          {'id': const Uuid().v4(), 'number': number, 'name': name},
        ],
      }),
      onAdjustClock: (seconds) => command('clock_adjust', {'seconds': seconds}),
      onAdjustScore: (team, delta) =>
          command('score_adjust', {'team': team, 'delta': delta}),
      log: gameFlow(compact: true),
    );
  }

  /// Ends the running period. The last one (and a final break that is not
  /// tied) ends the match after the final result is confirmed; a tied last
  /// basketball period leads to overtime instead, a tied football game asks
  /// for extra time, a penalty shootout or the end.
  Future<void> endPeriod() async {
    final period = state['period'] as int, count = state['period_count'] as int;
    final last = period >= count;
    final tied = state['home']['score'] == state['away']['score'];
    if (state['phase'] == 'break' || state['phase'] == 'shootout') {
      if (await confirmFinal()) await command('game_end');
      return;
    }
    if (basketball) {
      // The server ends the match after the last period unless tied.
      if (last && !tied && !await confirmFinal()) return;
      await command('period_end');
    } else if (!last || period == count + 1) {
      await command('period_end'); // a half, or the first half of extra time
    } else if (tied) {
      await drawChoice(running: true);
    } else if (await confirmFinal()) {
      await command('game_end');
    }
  }

  /// Scoreboard view: a tap on the period number ends the period after a
  /// question. The last period with a leader (and the break after it) ends
  /// the match: the final result dialog asks then instead.
  Future<void> endPeriodAsked() async {
    final period = state['period'] as int, count = state['period_count'] as int;
    final tied = state['home']['score'] == state['away']['score'];
    if (state['phase'] != 'period_running' || (period >= count && !tied)) {
      return endPeriod();
    }
    final name = periodName(period);
    final clockOn = state['clock']['enabled'] == true;
    final left = clockOn
        ? (periodLengthMs - elapsed()).clamp(0, periodLengthMs)
        : 0;
    final ok = await showDialog<bool>(
      context: navigator.currentContext!,
      builder: (context) => AlertDialog(
        key: const ValueKey('end-period-dialog'),
        title: Text(t('board.end_period_q').replaceAll('{period}', name)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${state['home']['name']}  ${state['home']['score']} : ${state['away']['score']}  ${state['away']['name']}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            if (clockOn && left > 0) ...[
              const SizedBox(height: 10),
              Text(
                t(
                  basketballClockRunning
                      ? 'board.end_period_running'
                      : 'board.end_period_left',
                ).replaceAll('{time}', mmss(left)),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('end-period-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('cancel')),
          ),
          FilledButton(
            key: const ValueKey('end-period-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('board.end_period_yes').replaceAll('{period}', name)),
          ),
        ],
      ),
    );
    // The state may have moved on while the question was open.
    if (ok != true ||
        !mounted ||
        state['phase'] != 'period_running' ||
        state['period'] != period) {
      return;
    }
    await endPeriod();
  }

  /// Extra time per half: 15 min after 2 × 45, about a third of a youth half.
  int get extraTimeDefault =>
      ((state['period_length_min'] as int) / 3).round().clamp(5, 15);

  /// A football draw at the end of regular time or extra time: extra time
  /// (after regular time only), a penalty shootout, or the end as a draw.
  /// `running`: the period is still running and ends first.
  Future<void> drawChoice({required bool running}) async {
    final period = state['period'] as int, count = state['period_count'] as int;
    final lengths = {extraTimeDefault, 15, 10, 5}.toList();
    final choice = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (context) => InputDialog(
        scrollable: true,
        title: Text(t('draw.title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${state['home']['name']}  ${state['home']['score']} : ${state['away']['score']}  ${state['away']['name']}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            if (period == count) ...[
              const SizedBox(height: 14),
              Text(t('extra_time.choose')),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final minutes in lengths)
                    (minutes == extraTimeDefault
                        ? FilledButton.new
                        : OutlinedButton.new)(
                      onPressed: () => Navigator.pop(context, 'extra:$minutes'),
                      child: Text('${t('extra_time.start')} 2 × $minutes'),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Text(t('shootout.first')),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final team in ['home', 'away'])
                  FilledButton.tonal(
                    onPressed: () => Navigator.pop(context, 'shootout:$team'),
                    child: Text(
                      '${t('shootout.start')} · ${state[team]['name']}',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: () => Navigator.pop(context, 'end'),
              child: Text(t('draw.end')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel')),
          ),
        ],
      ),
    );
    if (choice == null) return;
    if (choice == 'end') {
      await command('game_end');
      return;
    }
    if (running && !await command('period_end')) return;
    final [kind, value] = choice.split(':');
    if (kind == 'extra') {
      await command('overtime_start', {'length_min': int.parse(value)});
    } else {
      await command('shootout_start', {'first': value});
    }
  }

  /// The match's end: score, teams in their colours and the winner (and the
  /// per-period scores) to confirm.
  Future<bool> confirmFinal() => confirmFinalResult(
    navigator.currentContext!,
    state: state,
    t: t,
    details: periodScores(),
  );

  /// A player tapped without an action: on court or back to the bench.
  void toggleActive(String team, String playerId) {
    final court = [...(state[team]['on_court'] as List? ?? []).cast<String>()];
    court.contains(playerId) ? court.remove(playerId) : court.add(playerId);
    command('lineup', {'team': team, 'player_ids': court});
  }

  /// Action first, then a player; a team tile records for the team only.
  void consoleAction(String action, String team, String? playerId) {
    final player = {'player_id': ?playerId};
    switch (action) {
      case 'goal':
        command('score', {'team': team, 'points': 1, ...player});
      case 'own_goal':
        // Tapped on the player who put it into the own net: the goal counts
        // for the other team.
        command('score', {
          'team': team == 'home' ? 'away' : 'home',
          'points': 1,
          'detail': 'own_goal',
          ...player,
        });
      case 'penalty_goal':
        command('score', {
          'team': team,
          'points': 1,
          'detail': 'penalty',
          ...player,
        });
      case 'yellow' || 'red':
        command('${action}_card', {'team': team, ...player});
      case 'penalty' || 'free_kick':
        command(action, {'team': team, ...player});
      case 'foul' when !basketball:
        command('foul', {'team': team, ...player});
      case 'ft' || '1pt' || '2pt' || '3pt':
        // '1pt' is a 3x3 basket from inside the arc (no free throw).
        final points = {'ft': 1, '1pt': 1, '2pt': 2, '3pt': 3}[action]!;
        command('score', {'team': team, 'points': points, ...player});
      case 'foul':
        if (state['foul_mode'] == 'team') {
          command('team_foul', {'team': team});
        } else {
          command('personal_foul', {'team': team, ...player});
        }
      case 'tech':
        command('technical_foul', {'team': team, ...player});
      case 'unsp':
        command('technical_foul', {
          'team': team,
          'kind': 'unsportsmanlike',
          ...player,
        });
      case 'reb':
        command('rebound', {'team': team, ...player});
      case 'ft_hit':
        command('score', {
          'team': team,
          'points': 1,
          'detail': 'free_throw',
          ...player,
        });
      case 'ft_miss':
        command('free_throw_missed', {'team': team, ...player});
      case 'miss1':
        command('one_missed', {'team': team, ...player});
      case 'miss2':
        command('two_missed', {'team': team, ...player});
      case 'miss3':
        command('three_missed', {'team': team, ...player});
      case 'ast':
        command('assist', {'team': team, ...player});
      case 'timeout':
        command('timeout', {'team': team});
    }
  }

  String eventStamp(dynamic e) {
    if ('${e['type']}'.startsWith('shootout')) return t('shootout.short');
    final label = periodLabel(Map<String, dynamic>.from(e));
    if (e['clock_ms'] == null || (e['period'] ?? 0) == 0) return label;
    if (!basketball) {
      // Football: the started match minute, e.g. 23′, 45+2′ or 107′.
      final period = e['period'] as int, count = e['period_count'] as int;
      final extra = period > count;
      final length = extra
          ? (e['period_duration_ms'] as num).round()
          : (e['period_length_min'] as int) * 60000;
      final start = periodStartMs(
        period,
        count: count,
        regularMin: e['period_length_min'] as int,
        extraMin: extra ? length ~/ 60000 : null,
      );
      final ms = e['clock_ms'] as num;
      return ms > length
          ? '${(start + length) ~/ 60000}+${((ms - length) / 60000).ceil()}′'
          : '${(start + ms) ~/ 60000 + 1}′';
    }
    // Basketball: the game time played so far, counting up across periods
    // (01:34 in the first quarter, 13:23 in the second of 4 × 10), although
    // the game clock itself counts down.
    return gameClock(basketballGameMs(e));
  }

  String flowWhat(dynamic e) {
    String players(List? list) =>
        (list ?? []).map((p) => playerLabel(p)).join(', ');
    switch (e['type']) {
      case 'tennis_point':
        return t('tennis.add_point');
      case 'tennis_game':
        return t('tennis.add_game');
      case 'tennis_set':
        return t('tennis.enter_set');
      case 'tennis_server':
        return t('tennis.serving');
      case 'score' when !basketball:
        return '${t('console.goal_short')}${e['detail'] == 'penalty'
            ? ' (${t('console.penalty_short')})'
            : e['detail'] == 'own_goal'
            ? ' (${t('console.own_goal_short')})'
            : ''}';
      case 'yellow_card' when e['second_yellow'] == true:
        return t('console.yellow_red_short');
      case 'game_end' when e['retired'] == true:
        return '${t('game_end')} · ${t('tennis.retired')}';
      // A record of what happened, not the button's "Spiel beenden".
      case 'game_end':
        return t('flow.final');
      case 'score_correction' when !basketball:
        return t('score_correction');
      case 'foul':
        return t('console.foul_short');
      case 'free_kick':
        return t('console.free_kick_short');
      case 'free_throw_missed':
        return t('console.ft_missed');
      case 'one_missed':
        return t('ball.flow_miss1');
      case 'two_missed':
        return t('ball.flow_miss2');
      case 'three_missed':
        return t('ball.flow_miss3');
      case 'score_adjust':
        return '${t('console.admin_adjust')} ${e['points'] > 0 ? '+' : ''}${e['points']}';
      case 'penalty':
        return t('console.penalty_short');
      case 'score':
        // A 3x3 basket from inside the arc is 1 point without being a free throw.
        return e['points'] == 1 &&
                (e['variant'] != '3x3' || e['detail'] == 'free_throw')
            ? t('console.ft_made')
            : '${e['points']} PTS';
      case 'score_correction':
        return '${e['points']} PTS';
      case 'lineup':
        return '${t('console.subs_short')} ↑ ${players(e['entered'])}${(e['left'] as List? ?? []).isEmpty ? '' : ' ↓ ${players(e['left'])}'}';
      case 'personal_foul':
        return t('console.foul_short');
      case 'technical_foul':
        return t(
          e['kind'] == 'unsportsmanlike'
              ? 'console.unsp_short'
              : 'console.tech_short',
        );
      case 'team_foul':
        return t('console.team_foul_short');
      case 'timeout':
        return t('console.timeout_short');
      case 'possession':
        return '${t('possession')} ${e['team'] == null ? '–' : state[e['team']]['short']}';
      case 'period_start' || 'overtime_start':
        return t(
          'flow.period_started',
        ).replaceAll('{p}', periodName((e['period'] ?? 1) as int));
      case 'period_set':
        return t(
          'flow.period_set',
        ).replaceAll('{p}', periodName((e['period'] ?? 1) as int));
      case 'period_end':
        return t(
          'flow.period_ended',
        ).replaceAll('{p}', periodName((e['period'] ?? 1) as int));
      case 'shootout_kick':
        return t(
          e['scored'] == true ? 'shootout.kick_scored' : 'shootout.kick_missed',
        );
      default:
        return t(e['type']);
    }
  }

  /// Admin correction of a wrong score; logged as its own game-flow entry.
  Future<void> adjustScore(String team) async {
    final current = state[team]['score'] as int;
    final input = TextEditingController(text: '$current');
    final match = state['match_id'];
    final target = await showDialog<int>(
      context: navigator.currentContext!,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final value = int.tryParse(input.text.trim());
          void step(int by) => update(() {
            input.text = '${((value ?? current) + by).clamp(0, 999)}';
          });
          return InputDialog(
            scrollable: true,
            title: Text('${t('score.adjust')} · ${state[team]['name']}'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.outlined(
                        onPressed: () => step(-1),
                        icon: const Icon(Icons.remove),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 96,
                        child: TextField(
                          controller: input,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          maxLength: 3,
                          style: const TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w900,
                          ),
                          decoration: const InputDecoration(
                            counterText: '',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => update(() {}),
                        ),
                      ),
                      const SizedBox(width: 12),
                      IconButton.outlined(
                        onPressed: () => step(1),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    value == null || value == current
                        ? t('score.adjust_note')
                        : '${t('console.admin_adjust')} ${value > current ? '+' : ''}${value - current}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('cancel')),
              ),
              FilledButton(
                onPressed: value == null || value < 0 || value == current
                    ? null
                    : () => Navigator.pop(context, value),
                child: Text(t('save')),
              ),
            ],
          );
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
    if (target == null || !mounted) return;
    if (state['match_id'] != match) {
      notify(t('error.state_changed'));
      return;
    }
    // The score asked for counts: points scored meanwhile are not added again.
    final delta = target - (state[team]['score'] as int);
    if (delta == 0) return;
    await command('score_adjust', {'team': team, 'delta': delta});
  }

  /// Change one player's number or name (double-tap on a console tile).
  Future<void> editPlayer(String team, String playerId) async {
    if (!canWrite) return;
    final squad = [
      for (final p in state[team]['squad'] as List? ?? [])
        Map<String, dynamic>.from(p),
    ];
    // An empty id adds a new player (the "+ Player" card).
    final adding = playerId.isEmpty;
    final player = adding
        ? <String, dynamic>{'id': const Uuid().v4(), 'number': '', 'name': ''}
        : squad.where((p) => p['id'] == playerId).firstOrNull;
    if (player == null) return;
    if (adding) squad.add(player);
    final number = TextEditingController(text: player['number']);
    final name = TextEditingController(text: player['name']);
    final match = state['match_id'];
    Object? entry() => (state[team]['squad'] as List? ?? [])
        .where((p) => p['id'] == playerId)
        .toList();
    final before = entry();
    final ok = await showDialog<bool>(
      context: navigator.currentContext!,
      builder: (context) => InputDialog(
        scrollable: true,
        title: Text(
          '${t(adding ? 'player.add' : 'player.edit')} · ${state[team]['short']}',
        ),
        content: SizedBox(
          width: 360,
          child: Row(
            children: [
              SizedBox(
                width: 80,
                child: TextField(
                  controller: number,
                  maxLength: 3,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: t('player.number'),
                    counterText: '',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 60,
                  decoration: InputDecoration(
                    labelText: t('player.name'),
                    counterText: '',
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => Navigator.pop(context, true),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('save')),
          ),
        ],
      ),
    );
    final values = (number.text.trim(), name.text.trim());
    await Future<void>.delayed(const Duration(milliseconds: 300));
    number.dispose();
    name.dispose();
    if (ok != true || !mounted) return;
    if (adding && values.$1.isEmpty && values.$2.isEmpty) return;
    if (state['match_id'] != match ||
        (!adding && !unchanged(match, before, entry()))) {
      notify(t('error.state_changed'));
      return;
    }
    // The game went on meanwhile (ball, points, other players): change the
    // squad as it is now.
    squad
      ..clear()
      ..addAll([
        for (final p in state[team]['squad'] as List? ?? [])
          p['id'] == player['id'] ? player : Map<String, dynamic>.from(p),
        if (adding) player,
      ]);
    player
      ..['number'] = values.$1
      ..['name'] = values.$2;
    // Server validation reports duplicates, missing basketball numbers etc.
    await command('squad', {'team': team, 'players': squad});
  }

  Future<void> openTeamPage() async {
    teamPageOpen = true;
    landscapeRequested = false;
    setState(() {});
    try {
      web.window.screen.orientation.unlock();
      await web.window.screen.orientation.lock('portrait').toDart;
    } catch (_) {}
  }

  void closeTeamPage() {
    setState(() => teamPageOpen = false);
    if (liveConsole && !tennis) unawaited(lockLandscape());
  }

  Widget teamPage() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Material(
        color: const Color(0xff0b1018),
        child: Row(
          children: [
            IconButton(
              tooltip: t('back'),
              icon: const Icon(Icons.arrow_back),
              onPressed: closeTeamPage,
            ),
            Expanded(
              child: Text(
                t('team.enter_players'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
      Expanded(child: teamTab(page: true)),
    ],
  );

  Future<bool> applySavedTeam(String team, Map<String, dynamic> saved) async {
    final current = state[team]['squad'] as List? ?? [];
    final players = <Map<String, dynamic>>[];
    for (final p in saved['players'] as List) {
      final number = p['number'] as String;
      final known = number.isEmpty
          ? null
          : current.where((c) => c['number'] == number).firstOrNull;
      players.add({
        // A number already in this game keeps its statistics.
        'id': known?['id'] ?? const Uuid().v4(),
        'number': number,
        'name': p['name'],
      });
    }
    if (!await command('settings', {
      team: {
        'name': saved['name'],
        'short': saved['short'],
        'color': saved['color'],
      },
    })) {
      return false;
    }
    return command('squad', {'team': team, 'players': players});
  }

  Widget teamTab({bool page = false}) => TeamEditor(
    state: state,
    t: t,
    // Squad and lineup are queued like taps (offline too, see command_queue).
    enabled: canTap,
    online: canWrite,
    api: tennis
        ? null
        : (path, method, body) => api(path, method: method, body: body),
    onApply: tennis ? null : applySavedTeam,
    onPortrait: page ? null : openTeamPage,
    flush: teamFlush,
    onSave: (team, players, onCourt) async {
      String roster(List list) => [
        for (final p in list) '${p['id']}|${p['number']}|${p['name']}',
      ].join(',');
      // Squad first: the lineup may only name players in the saved squad.
      if (roster(players) != roster(state[team]['squad'] as List? ?? []) &&
          !await command('squad', {'team': team, 'players': players})) {
        return false;
      }
      // The server may keep an older id for a number already used in fouls.
      final squad = state[team]['squad'] as List? ?? [];
      final numberOf = {for (final p in players) p['id']: p['number']};
      final ids = <String>[
        for (final id in onCourt)
          squad.firstWhere(
                (p) =>
                    p['id'] == id ||
                    ((numberOf[id] ?? '') != '' && p['number'] == numberOf[id]),
                orElse: () => {'id': id},
              )['id']
              as String,
      ];
      final current = {...(state[team]['on_court'] as List? ?? [])};
      if (current.length == ids.length && current.containsAll(ids)) return true;
      return command('lineup', {'team': team, 'player_ids': ids});
    },
  );

  /// Clock toggles and team/match setup stay recorded (undo, history) but
  /// are not shown in the game flow. Substitutions during play are shown.
  static const hiddenInFlow = {
    'clock_start',
    'clock_stop',
    'clock_set',
    'clock_adjust',
    // Shot clock resets happen every possession: kept out of the game flow.
    'shot_reset',
    'shot_adjust',
    'shot_clock',
    'squad',
    'settings',
    'overlay',
  };
  bool visibleInFlow(dynamic e) =>
      !hiddenInFlow.contains(e['type']) &&
      !(e['type'] == 'lineup' && (e['period'] ?? 0) == 0);

  static const removableTallies = {
    'score',
    'personal_foul',
    'technical_foul',
    'team_foul',
    'timeout',
    'red_card',
    'yellow_card',
    'foul',
    'free_kick',
    'penalty',
    'free_throw_missed',
    'one_missed',
    'two_missed',
    'three_missed',
    'rebound',
    'assist',
  };

  /// Undo what the game flow shows last. A hidden clock entry after it is
  /// left alone: a tally is removed by correction instead.
  Future<void> undoVisible() async {
    final active = events.where((e) => e['cancelled'] == false).toList();
    if (active.isEmpty) return;
    final visible = active
        .where(
          (e) =>
              visibleInFlow(e) &&
              e['corrected'] != true &&
              !(e['type'] as String).endsWith('_correction'),
        )
        .lastOrNull;
    if (visible == null || identical(visible, active.last)) {
      await command('undo', {'event_id': active.last['id']});
    } else if (removableTallies.contains(visible['type'])) {
      await command('${visible['type']}_correction', {
        'team': visible['team'],
        'event_id': visible['id'],
      });
    } else {
      await command('undo', {'event_id': active.last['id']});
    }
  }

  /// An entry keeps the player as booked. A name typed in later (many start
  /// with numbers only) is taken from the squad as it is now.
  dynamic named(dynamic player) {
    if ('${player['name'] ?? ''}'.isNotEmpty) return player;
    for (final team in ['home', 'away']) {
      for (final p in state[team]?['squad'] as List? ?? []) {
        if (p['id'] == player['id']) return {...player, 'name': p['name']};
      }
    }
    return player;
  }

  String flowLine(dynamic e) {
    final team = e['team'];
    final player = e['player'];
    return [
      if (team != null && e['type'] != 'possession') state[team]['short'],
      eventStamp(e),
      flowWhat(e),
      if (player != null) playerLabel(named(player)),
    ].where((part) => '$part'.isNotEmpty).join('  ');
  }

  /// [compact]: the narrow log column of the ball-possession console.
  Widget gameFlow({bool compact = false}) {
    final list = events.reversed.where(visibleInFlow).toList();
    if (list.isEmpty) {
      return Center(child: Text(t('log.empty')));
    }
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (context, index) {
        final e = list[index];
        final inactive = e['cancelled'] == true || e['corrected'] == true;
        final line = flowLine(e);
        return InkWell(
          onTap: inactive ? null : () => eventMenu(e),
          child: Padding(
            padding: compact
                ? const EdgeInsets.symmetric(horizontal: 8, vertical: 5)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              line,
              style: TextStyle(
                fontSize: compact ? 13 : 17,
                color: inactive ? Colors.grey : null,
                decoration: inactive ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        );
      },
    );
  }

  /// Remove a recorded entry or give it to another player.
  Future<void> eventMenu(dynamic e) async {
    const removable = {
      'score',
      'personal_foul',
      'technical_foul',
      'team_foul',
      'timeout',
      'red_card',
      'yellow_card',
      'foul',
      'free_kick',
      'penalty',
      'free_throw_missed',
      'one_missed',
      'two_missed',
      'three_missed',
      'rebound',
      'assist',
    };
    const assignable = {
      'score',
      'personal_foul',
      'red_card',
      'yellow_card',
      'foul',
      'free_kick',
      'penalty',
      'free_throw_missed',
      'one_missed',
      'two_missed',
      'three_missed',
      'rebound',
      'assist',
    };
    final type = e['type'] as String;
    final choice = await showModalBottomSheet<String>(
      context: navigator.currentContext!,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(flowWhat(e)), subtitle: Text(eventStamp(e))),
            if (removable.contains(type))
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(t('console.remove')),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
            if (assignable.contains(type) &&
                (state[e['team']]['squad'] as List? ?? []).isNotEmpty)
              ListTile(
                leading: const Icon(Icons.person),
                title: Text(t('assign_player')),
                onTap: () => Navigator.pop(context, 'assign'),
              ),
          ],
        ),
      ),
    );
    if (choice == 'remove') {
      await command('${type}_correction', {
        'team': e['team'],
        'event_id': e['id'],
      });
    } else if (choice == 'assign') {
      await playerAction(type, e['team'], event: e);
    }
  }

  Future<void> cancelGame() async {
    if (!canWrite ||
        state['match_id'] == null ||
        state['phase'] == 'finished') {
      return;
    }
    final matchId = state['match_id'];
    if (!await confirm(t('game.cancel.confirm')) || !mounted) return;
    if (state['match_id'] != matchId || state['phase'] == 'finished') {
      notify(t('error.state_changed'));
      return;
    }
    if (await command('trash') && mounted) navigate('/dashboard');
  }

  Widget cancelGameButton() => OutlinedButton.icon(
    icon: const Icon(Icons.delete_outline),
    label: Text(t('game.cancel')),
    onPressed: canWrite ? cancelGame : null,
  );

  Widget footballPeriodPanel() {
    final phase = state['phase'];
    final last = state['period'] >= state['period_count'];
    final period = state['period'] as int, count = state['period_count'] as int;
    final tied = state['home']['score'] == state['away']['score'];
    // Regular time or extra time over without a winner.
    final decisive = period == count || period == count + 2;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Center(
          child: Text(
            t(
              phase == 'break' && state['period_count'] == 2
                  ? 'halftime'
                  : phase,
            ),
            style: const TextStyle(
              color: Color(0xffb6f36e),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if ((phase == 'pre_game' || phase == 'break') && !last)
          action(
            t(
              'period.start_named',
            ).replaceAll('{p}', periodName((state['period'] as int) + 1)),
            canWrite ? () => command('period_start') : null,
            primary: true,
          ),
        if (phase == 'break' && period == count + 1)
          action(
            t('period.start_named').replaceAll('{p}', periodName(count + 2)),
            canWrite ? () => command('overtime_start') : null,
            primary: true,
          ),
        if (phase == 'break' && decisive)
          action(
            t('draw.title'),
            canWrite ? () => drawChoice(running: false) : null,
            primary: true,
          ),
        if (phase == 'period_running' && (!last || period == count + 1))
          HoldAction(
            label:
                '${t('period.end_named').replaceAll('{p}', periodName(state['period'] as int))} · ${t('hold')}',
            enabled: canWrite,
            onActivate: () => command('period_end'),
          ),
        if (phase == 'period_running' && decisive && tied)
          HoldAction(
            label:
                '${t('period.end_named').replaceAll('{p}', periodName(period))} · ${t('hold')}',
            enabled: canWrite,
            onActivate: () => drawChoice(running: true),
          ),
        if (phase != 'finished')
          HoldAction(
            label: '${t('game_end')} · ${t('hold')}',
            enabled: canWrite,
            onActivate: () async {
              if (await confirmFinal()) {
                await command('game_end');
              }
            },
          ),
        if (phase != 'finished') cancelGameButton(),
        if (phase == 'finished') afterFinalAction(primary: true),
        if (state['clock']['enabled'] == true && phase == 'period_running')
          action(t('clock.set_football'), canWrite ? openClock : null),
      ],
    );
  }

  /// Started or ended a period by mistake: go straight to the right one.
  /// Undo can only take back the very last entry.
  Widget periodJump() {
    if (tennis || state['phase'] == 'shootout' || state['shootout'] != null) {
      return const SizedBox.shrink();
    }
    final current = state['period'] as int,
        count = state['period_count'] as int;
    final last = current > count ? current : count;
    final running = state['phase'] == 'period_running';
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Row(
        children: [
          Text(t('period.jump')),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var p = 1; p <= last; p++)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(periodLabelFor(p)),
                        selected: p == current && state['phase'] != 'pre_game',
                        onSelected: canWrite && !(p == current && running)
                            ? (_) => command('period_set', {'period': p})
                            : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String periodLabelFor(int p) {
    final label = periodLabel({...state, 'period': p});
    return label.isEmpty ? '$p' : label;
  }

  Widget periodPanel() {
    if (!basketball) return footballPeriodPanel();
    final phase = state['phase'];
    final finalBreak =
        phase == 'break' && state['period'] >= state['period_count'];
    final tied = state['home']['score'] == state['away']['score'];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Center(child: periodScores()),
        if (phase == 'pre_game' || (phase == 'break' && !finalBreak))
          action(
            t(
              'period.prepare_named',
            ).replaceAll('{p}', periodName((state['period'] as int) + 1)),
            canWrite ? () => command('period_start') : null,
            primary: true,
          ),
        if (finalBreak && tied)
          action(
            t('overtime_start'),
            canWrite ? () => command('overtime_start') : null,
            primary: true,
          ),
        if (phase == 'period_running')
          HoldAction(
            label:
                '${t('period.end_named').replaceAll('{p}', periodName(state['period'] as int))} · ${t('hold')}',
            enabled: canWrite,
            onActivate: endPeriod,
          ),
        if (phase != 'finished')
          action(
            t('game_end'),
            canWrite
                ? () async {
                    if (await confirmFinal()) {
                      await command('game_end');
                    }
                  }
                : null,
            primary: finalBreak && !tied,
          ),
        if (phase != 'finished') cancelGameButton(),
        if (phase == 'finished') afterFinalAction(primary: true),
        if (state['clock']['enabled'] == true && phase == 'period_running')
          action(t('clock_set'), canWrite ? openClock : null),
      ],
    );
  }

  /// The PIN is stored hashed on the server; only the creating (or rotating)
  /// device keeps a copy so it can be shown again here.
  String get pinKey => 'score67-pin:$slug';
  String? get storedPin {
    try {
      return web.window.localStorage.getItem(pinKey);
    } catch (_) {
      return null;
    }
  }

  static String savedNickname() {
    try {
      return web.window.localStorage.getItem('score67-nickname') ?? '';
    } catch (_) {
      return '';
    }
  }

  void saveNickname(String value) {
    try {
      web.window.localStorage.setItem('score67-nickname', value);
    } catch (_) {}
  }

  String? pinOf(String board) {
    try {
      return web.window.localStorage.getItem('score67-pin:$board');
    } catch (_) {
      return null;
    }
  }

  void savePin(String board, String value) {
    try {
      web.window.localStorage.setItem('score67-pin:$board', value);
    } catch (_) {}
  }

  Widget sharingPanel() =>
      ListView(padding: const EdgeInsets.all(12), children: linkWidgets());

  Widget accessSettings() {
    final known = storedPin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('privacy.private')),
          subtitle: Text(
            t(isPrivate ? 'privacy.private_on' : 'privacy.private_off'),
          ),
          value: isPrivate,
          onChanged: admin && connected ? setPrivate : null,
        ),
        const Divider(height: 20),
        Text(t('pin'), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (known != null) ...[
          SelectableText(
            known,
            style: const TextStyle(
              fontSize: 24,
              letterSpacing: 8,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(t('sharing.pin_note'), style: const TextStyle(fontSize: 14)),
          action(t('copy'), () => copy(known)),
        ] else
          Text(t('sharing.pin_unknown'), style: const TextStyle(fontSize: 14)),
        action(t('pin.rotate'), canWrite ? rotatePin : null),
        action(t('admins'), manageAccess),
        const Divider(height: 28),
        OwnerPanel(
          api: (path, method, body) => api(path, method: method, body: body),
          t: t,
          slug: slug,
          language: lang,
          enabled: admin && connected,
        ),
      ],
    );
  }

  Widget boardDisplaysPanel() => BoardDisplaysPanel(
    api: (path, method, body) => api(path, method: method, body: body),
    t: t,
    slug: slug,
    enabled: admin && connected,
    onSettings: () => navigate('/settings'),
  );

  Widget ledPanel() => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      boardDisplaysPanel(),
      const Divider(height: 28),
      Text(
        t('ledmsg.title'),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      LedMessagePanel(
        api: (path, method, body) => api(path, method: method, body: body),
        t: t,
        slug: slug,
        homeShort: '${state['home']['short'] ?? ''}',
        awayShort: '${state['away']['short'] ?? ''}',
        enabled: canWrite,
      ),
      const Divider(height: 28),
      ExpansionTile(
        title: Text(t('display.manage')),
        children: [
          DisplaysDialog(
            api: (path, method, body) => api(path, method: method, body: body),
            t: t,
            inline: true,
          ),
        ],
      ),
    ],
  );

  Future<void> rotatePin() async {
    if (!await confirm(t('pin.rotate.confirm'))) return;
    try {
      final r = await api('/api/s/$slug/pin', method: 'POST');
      savePin(slug, r['pin']);
      if (mounted) setState(() {});
    } catch (_) {
      notify(t('error.network'));
    }
  }

  // Settings tab: every game setting inline (no dialogs). Drafts follow the
  // game until edited; a section with unsaved edits keeps them (Save/Reset).
  final setPeriods = TextEditingController(),
      setMinutes = TextEditingController(),
      setLineup = TextEditingController(),
      setSeconds = TextEditingController(text: '0'),
      setDelay = TextEditingController(),
      setDescription = TextEditingController(),
      setStream = TextEditingController();
  final setName = {
        'home': TextEditingController(),
        'away': TextEditingController(),
      },
      setShort = {
        'home': TextEditingController(),
        'away': TextEditingController(),
      };
  final setColor = <String, String>{};
  bool setClock = true;
  String settingsSeen = '';
  Map<String, Object?> formatSynced = {}, teamsSynced = {}, textsSynced = {};
  bool showMap = false;
  Map<String, dynamic>? mapLocation;
  String? venueLabel;

  Map<String, Object?> formatDraft() => {
    'count': setPeriods.text,
    'minutes': setMinutes.text,
    'lineup': setLineup.text,
    'clock': setClock,
    'delay': setDelay.text,
  };
  Map<String, Object?> teamsDraft() => {
    for (final team in ['home', 'away']) ...{
      '$team.name': setName[team]!.text,
      '$team.short': setShort[team]!.text,
      '$team.color': setColor[team],
    },
  };
  Map<String, Object?> textsDraft() => {
    'description': setDescription.text,
    'stream': setStream.text,
  };
  bool same(Map a, Map b) =>
      a.length == b.length && a.keys.every((k) => a[k] == b[k]);

  /// Loads the game's values into every section that has no unsaved edits.
  void syncSettings({bool force = false}) {
    final seen = '${state['match_id']}:${state['revision']}';
    if (!force && seen == settingsSeen) return;
    settingsSeen = seen;
    if (force || formatSynced.isEmpty || same(formatDraft(), formatSynced)) {
      setPeriods.text = '${state['period_count']}';
      setMinutes.text = '${state['period_length_min']}';
      setLineup.text = '$lineupSize';
      setClock = state['clock']['enabled'] == true;
      setDelay.text = '${state['overlay']['delay_ms']}';
      formatSynced = formatDraft();
    }
    if (force || teamsSynced.isEmpty || same(teamsDraft(), teamsSynced)) {
      for (final team in ['home', 'away']) {
        setName[team]!.text = state[team]['name'];
        setShort[team]!.text = state[team]['short'];
        setColor[team] = state[team]['color'];
      }
      teamsSynced = teamsDraft();
    }
    if (force || textsSynced.isEmpty || same(textsDraft(), textsSynced)) {
      setDescription.text = state['description'] ?? '';
      setStream.text = state['stream_url'] ?? '';
      textsSynced = textsDraft();
    }
  }

  Widget settingsCard(
    String title,
    List<Widget> children, {
    bool dirty = false,
    VoidCallback? onSave,
    VoidCallback? onReset,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xff111a26),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: dirty ? const Color(0xffb6f36e) : const Color(0xff2a3647),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          dirty ? '$title •' : title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        ...children,
        if (onSave != null)
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: dirty && canWrite ? onSave : null,
                child: Text(t('save')),
              ),
              if (dirty)
                TextButton(onPressed: onReset, child: Text(t('reset'))),
            ],
          ),
      ],
    ),
  );

  Future<void> saveFormat() async {
    final c = int.tryParse(setPeriods.text),
        l = int.tryParse(setMinutes.text),
        n = int.tryParse(setLineup.text),
        d = int.tryParse(setDelay.text),
        e = int.tryParse(setSeconds.text);
    if (c == null || l == null || n == null || d == null || e == null) {
      notify(t('error.invalid_value'));
      return;
    }
    final payload = <String, dynamic>{
      'period_count': c,
      'period_length_min': l,
      'lineup_size': n,
    };
    if (setClock != (state['clock']['enabled'] == true)) {
      payload['clock_enabled'] = setClock;
      if (setClock) payload['clock_elapsed_ms'] = e * 1000;
    }
    final draft = formatDraft();
    if (await command('settings', payload) &&
        (d == state['overlay']['delay_ms'] ||
            await command('overlay', {'delay_ms': d}))) {
      formatSynced = draft;
      syncSettings(force: true);
      if (mounted) setState(() {});
    }
  }

  Future<void> saveTeams() async {
    final payload = <String, dynamic>{
      for (final team in ['home', 'away'])
        team: {
          'name': setName[team]!.text,
          'short': setShort[team]!.text,
          'color': setColor[team],
        },
    };
    final draft = teamsDraft();
    if (await command('settings', payload)) {
      teamsSynced = draft;
      syncSettings(force: true);
      if (mounted) setState(() {});
    }
  }

  Future<void> saveTexts() async {
    final (text, link) = (setDescription.text.trim(), setStream.text.trim());
    try {
      await api(
        '/api/s/$slug/description',
        method: 'PUT',
        body: {'description': text.isEmpty ? null : text},
      );
      await api(
        '/api/s/$slug/stream',
        method: 'PUT',
        body: {'stream_url': link.isEmpty ? null : link},
      );
      textsSynced = textsDraft();
      await refresh();
      notify(t('saved'));
    } on ApiError catch (e) {
      notify(t('error.${e.code}'));
    } catch (_) {
      notify(t('error.network'));
    }
  }

  Future<void> toggleMap() async {
    if (showMap) {
      setState(() => showMap = false);
      return;
    }
    try {
      final result = await api('/api/s/$slug/location');
      mapLocation = result['location'] == null
          ? null
          : Map<String, dynamic>.from(result['location']);
      if (mounted) setState(() => showMap = true);
    } catch (_) {
      notify(t('error.network'));
    }
  }

  /// Last console tab: this game's settings, and the way to the app's own
  /// settings (language, LED boards, defaults), so the ☰ menu has none.
  Widget settingsTab() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: settingsPanel()),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
        child: OutlinedButton.icon(
          key: const ValueKey('app-settings'),
          onPressed: () => navigate('/settings'),
          icon: const Icon(Icons.settings_outlined),
          label: Text(t('console.app_settings')),
        ),
      ),
    ],
  );

  Widget settingsPanel() {
    if (tennis) return tennisSettings();
    syncSettings();
    final formatDirty = !same(formatDraft(), formatSynced);
    final teamsDirty = !same(teamsDraft(), teamsSynced);
    final textsDirty = !same(textsDraft(), textsSynced);
    const palette = [
      '#c8102e',
      '#ef4444',
      '#f97316',
      '#facc15',
      '#16a34a',
      '#14b8a6',
      '#1d4ed8',
      '#38bdf8',
      '#7c3aed',
      '#ec4899',
      '#ffffff',
      '#111827',
    ];
    void edited() => setState(() {});
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        matchInfo(),
        const SizedBox(height: 8),
        settingsCard(t('settings.access'), [accessSettings()]),
        settingsCard(t('settings.led_connection'), [boardDisplaysPanel()]),
        settingsCard(
          t('settings.format'),
          [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final format
                    in basketball
                        ? const [
                            [4, 10],
                            [4, 12],
                            [8, 5],
                            [2, 20],
                          ]
                        : const [
                            [2, 45],
                            [2, 40],
                            [2, 35],
                            [2, 30],
                            [2, 20],
                            [1, 10],
                          ])
                  ChoiceChip(
                    label: Text('${format[0]} × ${format[1]}'),
                    selected:
                        setPeriods.text == '${format[0]}' &&
                        setMinutes.text == '${format[1]}',
                    onSelected: (_) => setState(() {
                      setPeriods.text = '${format[0]}';
                      setMinutes.text = '${format[1]}';
                    }),
                  ),
              ],
            ),
            numberStepper(t('period_count'), setPeriods, 1, 12),
            numberStepper(t('period_length'), setMinutes, 1, 120),
            numberStepper(t('lineup_size'), setLineup, 1, basketball ? 5 : 11),
            Wrap(
              spacing: 8,
              children: [
                for (final size
                    in basketball ? const [4, 5] : const [5, 7, 9, 11])
                  ChoiceChip(
                    label: Text('$size'),
                    selected: setLineup.text == '$size',
                    onSelected: (_) => setState(() => setLineup.text = '$size'),
                  ),
              ],
            ),
            Text(
              t('lineup_size.note'),
              style: const TextStyle(fontSize: 13, color: Color(0xffb5c2d4)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t('clock_enabled')),
              value: setClock,
              onChanged: (v) => setState(() => setClock = v),
            ),
            if (setClock &&
                state['clock']['enabled'] != true &&
                state['phase'] == 'period_running')
              field(t('clock_elapsed'), setSeconds, numeric: true),
            field(t('delay'), setDelay, numeric: true),
          ],
          dirty: formatDirty,
          onSave: saveFormat,
          onReset: () => setState(() => syncSettings(force: true)),
        ),
        if (basketball) ...[
          settingsCard(t('view.default'), [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final view in ConsoleView.values)
                  ChoiceChip(
                    key: ValueKey('default-view-${view.name}'),
                    label: Text(t('view.${view.name}')),
                    selected: consoleView == view,
                    onSelected: (_) => selectConsoleView(view),
                  ),
              ],
            ),
            Text(
              t('view.default.note'),
              style: const TextStyle(fontSize: 13, color: Color(0xffb5c2d4)),
            ),
          ]),
          settingsCard(t('shot.title'), [
            ShotClockSetup(
              key: const ValueKey('settings-shot-clock'),
              value: () {
                final shot = ShotClock.of(state);
                return shot == null
                    ? ShotClockConfig.defaults(
                        isThreeByThree(state) ? '3x3' : '5x5',
                      )
                    : ShotClockConfig(
                        enabled: true,
                        fullS: shot.fullS,
                        shortS: shot.shortS,
                      );
              }(),
              t: t,
              onChanged: canTap
                  ? (v) => command('shot_clock', {
                      'enabled': v.enabled,
                      'full_s': v.fullS,
                      'short_s': v.shortS,
                    })
                  : null,
            ),
          ]),
          settingsCard(t('buzzer.title'), [
            SwitchListTile(
              key: const ValueKey('buzzer-enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(t('buzzer.enabled')),
              subtitle: Text(
                t('buzzer.enabled.note'),
                style: const TextStyle(color: Color(0xffb5c2d4)),
              ),
              value: buzzer.enabled,
              onChanged: (v) => setBuzzer(buzzer.copyWith(enabled: v)),
            ),
            for (final (label, value, set) in [
              (
                t('buzzer.shot_end'),
                buzzer.shotEnd,
                (BuzzerSound? v) => buzzer.copyWith(shotEnd: () => v),
              ),
              (
                t('buzzer.period_end'),
                buzzer.periodEnd,
                (BuzzerSound? v) => buzzer.copyWith(periodEnd: () => v),
              ),
            ]) ...[
              const SizedBox(height: 6),
              Text(label),
              Wrap(
                spacing: 6,
                children: [
                  for (final sound in <BuzzerSound?>[
                    null,
                    ...BuzzerSound.values,
                  ])
                    ChoiceChip(
                      label: Text(
                        sound == null
                            ? t('buzzer.off')
                            : t('buzzer.${sound.name}'),
                      ),
                      selected: value == sound,
                      onSelected: buzzer.enabled
                          ? (_) {
                              setBuzzer(set(sound));
                              if (sound != null) {
                                unlockBuzzer();
                                playBuzzer(sound);
                              }
                            }
                          : null,
                    ),
                ],
              ),
            ],
          ]),
        ],
        if (basketball)
          settingsCard(t('foul.mode'), [
            Wrap(
              spacing: 8,
              children: [
                for (final mode in ['team', 'personal', 'both', 'off'])
                  ChoiceChip(
                    label: Text(t('foul.mode.$mode')),
                    selected: state['foul_mode'] == mode,
                    onSelected: canWrite
                        ? (_) => command('settings', {'foul_mode': mode})
                        : null,
                  ),
              ],
            ),
          ]),
        settingsCard(
          t('settings.teams'),
          [
            for (final team in ['home', 'away']) ...[
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: setName[team],
                      maxLength: 60,
                      onChanged: (_) => edited(),
                      decoration: InputDecoration(
                        labelText: '${t(team)} · ${t('name')}',
                        counterText: '',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 84,
                    child: TextField(
                      controller: setShort[team],
                      maxLength: 3,
                      textCapitalization: TextCapitalization.characters,
                      onChanged: (_) => edited(),
                      decoration: InputDecoration(
                        labelText: t('short'),
                        counterText: '',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final color in palette)
                    InkWell(
                      onTap: () => setState(() => setColor[team] = color),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: hexColor(color),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: setColor[team] == color
                                ? const Color(0xffb6f36e)
                                : Colors.white24,
                            width: setColor[team] == color ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
          ],
          dirty: teamsDirty,
          onSave: saveTeams,
          onReset: () => setState(() => syncSettings(force: true)),
        ),
        settingsCard(t('overlay'), [
          Wrap(
            spacing: 8,
            children: [
              for (final entry in {
                'small': 'scoreboard',
                'big': 'score_big',
                'hidden': 'hidden',
              }.entries)
                ChoiceChip(
                  label: Text(t(entry.key)),
                  selected: state['overlay']['view'] == entry.value,
                  onSelected: canWrite
                      ? (_) => command('overlay', {
                          'view': entry.value,
                          'auto_big': false,
                        })
                      : null,
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t('auto_big')),
            value: state['overlay']['auto_big'] == true,
            onChanged: canWrite
                ? (v) => command('overlay', {'auto_big': v})
                : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t('right')),
            value: state['overlay']['position'] == 'top_right',
            onChanged: canWrite
                ? (v) => command('overlay', {
                    'position': v ? 'top_right' : 'top_left',
                  })
                : null,
          ),
        ]),
        settingsCard(
          t('description.edit'),
          [
            TextField(
              controller: setDescription,
              maxLength: 300,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => edited(),
              decoration: InputDecoration(
                labelText: t('description'),
                hintText: t('description.hint'),
                helperText: t('description.private'),
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: setStream,
              maxLength: 300,
              keyboardType: TextInputType.url,
              onChanged: (_) => edited(),
              decoration: InputDecoration(
                labelText: t('stream.label'),
                hintText: 'https://youtube.com/live/…',
                helperText: t('stream.hint'),
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
          dirty: textsDirty,
          onSave: saveTexts,
          onReset: () => setState(() => syncSettings(force: true)),
        ),
        settingsCard(t('location.title'), [
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: admin && connected ? toggleMap : null,
              icon: Icon(showMap ? Icons.expand_less : Icons.map_outlined),
              label: Text(t(showMap ? 'close' : 'location.edit_map')),
            ),
          ),
          if (showMap) ...[
            const SizedBox(height: 8),
            LocationFrame(
              current: mapLocation,
              lang: lang,
              title: t('location.title'),
              onSave: (chosen) async {
                try {
                  await api(
                    '/api/s/$slug/location',
                    method: 'PUT',
                    body: {'location': chosen},
                  );
                  await refresh();
                  notify(t('saved'));
                  if (mounted) setState(() => showMap = false);
                  return true;
                } catch (_) {
                  notify(t('error.network'));
                  return false;
                }
              },
            ),
          ],
        ]),
        Wrap(
          spacing: 12,
          children: [
            Text(widget.releaseLabel, style: const TextStyle(fontSize: 12)),
            for (final (label, path) in const [
              ('Impressum', '/impressum'),
              ('Datenschutz', '/datenschutz'),
              ('GitHub', 'https://github.com/bullemer/score67-de'),
            ])
              InkWell(
                onTap: () => web.window.open(path, '_blank'),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  void updateApp() {
    if (busy || sending || queue.isNotEmpty) {
      notify(t('update.pending'));
      return;
    }
    final current = Uri.parse(web.window.location.href);
    web.window.location.assign(
      Uri(
        path: '/update',
        queryParameters: {
          'return':
              '${current.path}${current.hasQuery ? '?${current.query}' : ''}${current.hasFragment ? '#${current.fragment}' : ''}',
          'lang': lang,
        },
      ).toString(),
    );
  }

  Future<void> openMenu(BuildContext buttonContext) async {
    String team(String side) =>
        '${(state[side] as Map?)?['name'] ?? ''}'.trim();
    final title = [
      team('home'),
      team('away'),
    ].where((n) => n.isNotEmpty).join(' – ');
    final choice = await showMainMenu(
      buttonContext,
      MainMenuSpec(
        title: title.isEmpty ? 'SCORE67' : title,
        version: widget.releaseLabel,
        closeLabel: t('menu.close'),
        // Other controls live in the console tabs (Team, Sharing, LED,
        // settings) and the 🏁 button.
        game: MenuSection(t('menu.section.game'), [
          if (admin && !tennis)
            MenuEntry('teams', Icons.groups_outlined, t('teams.editor')),
          MenuEntry('viewer', Icons.visibility_outlined, t('menu.viewer')),
          if (fullscreenSupported)
            fullscreen
                ? MenuEntry(
                    'fullscreen',
                    Icons.fullscreen_exit,
                    t('menu.fullscreen_exit'),
                  )
                : MenuEntry(
                    'fullscreen',
                    Icons.fullscreen,
                    t('menu.fullscreen'),
                  ),
        ]),
        viewTitle: t('view.menu'),
        viewNote: t('view.default_hint'),
        views: [
          if (basketball && admin)
            for (final (view, icon) in [
              (ConsoleView.classic, Icons.view_quilt_outlined),
              (ConsoleView.ball, Icons.sports_basketball_outlined),
              (ConsoleView.board, Icons.scoreboard_outlined),
            ])
              MenuEntry(
                'view:${view.name}',
                icon,
                t('view.short.${view.name}'),
              ),
        ],
        currentView: 'view:${consoleView.name}',
        navigation: MenuSection(t('menu.section.navigation'), [
          MenuEntry('start', Icons.home_outlined, t('menu.start')),
          MenuEntry('dashboard', Icons.dashboard_outlined, t('dashboard')),
          state['tournament'] == true
              ? MenuEntry(
                  'tournament',
                  Icons.emoji_events_outlined,
                  t('tournament.title'),
                )
              : MenuEntry(
                  'tournament_new',
                  Icons.emoji_events_outlined,
                  t('tournament.new'),
                ),
        ]),
        update: MenuEntry(
          'update',
          Icons.system_update_alt,
          [
            t('update.title'),
            widget.releaseLabel.split(' ').first,
          ].where((part) => part.isNotEmpty).join(' · '),
        ),
        exit: MenuEntry('exit', Icons.logout, t('menu.exit')),
      ),
    );
    if (!mounted || choice == null) return;
    final [kind, ...] = choice.split(':');
    switch (kind) {
      case 'tournament':
        navigate('/s/$slug/tournament');
      case 'tournament_new':
        navigate('/tournament/new');
      case 'view':
        selectConsoleView(ConsoleView.values.byName(choice.split(':')[1]));
      case 'teams':
        setState(() => teamsOpen = true);
      case 'fullscreen':
        await toggleFullscreen();
      case 'update':
        updateApp();
      case 'start':
        navigate('/');
      case 'dashboard':
        navigate('/dashboard');
      case 'viewer':
        // A new tab: the Controller stays open next to the Viewer.
        web.window.open('/s/$slug?lang=$lang', '_blank');
      case 'exit':
        // Leaving keeps the game open (resume from "My scoreboards"); a
        // running basketball clock is stopped first so it does not run on.
        if (basketball && basketballClockRunning) {
          if (!await command('clock_stop')) return;
        }
        navigate('/');
    }
  }

  /// Choose the players on court (5 basketball, 11 football); the console
  /// shows only them.
  Future<void> editLineup(String team) async {
    final squad = [
      for (final p in state[team]['squad'] as List? ?? [])
        Map<String, dynamic>.from(p),
    ];
    if (squad.isEmpty) {
      await editSquad(team);
      return;
    }
    squad.sort(
      (a, b) => (int.tryParse(a['number'] ?? '') ?? 999).compareTo(
        int.tryParse(b['number'] ?? '') ?? 999,
      ),
    );
    final selected = {
      ...(state[team]['on_court'] as List? ?? []).cast<String>(),
    };
    final limit = lineupSize;
    final match = state['match_id'], before = state[team]['on_court'];
    final result = await showDialog<List<String>>(
      context: navigator.currentContext!,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            '${t('console.lineup')} · ${state[team]['name']} (${selected.length}/$limit)',
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in squad)
                    FilterChip(
                      label: Text(
                        playerLabel(p),
                        style: const TextStyle(fontSize: 18),
                      ),
                      selected: selected.contains(p['id']),
                      onSelected: (on) => update(() {
                        if (!on) {
                          selected.remove(p['id']);
                        } else if (selected.length < limit) {
                          selected.add(p['id']);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                editSquad(team);
              },
              child: Text(t('squad')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected.toList()),
              child: Text(t('save')),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (!unchanged(match, before, state[team]['on_court'])) {
      notify(t('error.state_changed'));
      return;
    }
    await command('lineup', {'team': team, 'player_ids': result});
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    scaffoldMessengerKey: messenger,
    debugShowCheckedModeBanner: false,
    title: 'Score67',
    // English uses the British locale: day-first date picker, weeks
    // starting Monday and a 24-hour time picker (European defaults).
    locale: lang == 'en' ? const Locale('en', 'GB') : Locale(lang),
    supportedLocales: const [Locale('de'), Locale('en', 'GB'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xff0b1018),
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xffb6f36e),
        brightness: Brightness.dark,
        primary: const Color(0xffb6f36e),
        onPrimary: const Color(0xff15200b),
        surface: const Color(0xff151e2a),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(56, 56),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(56, 56),
          textStyle: const TextStyle(fontSize: 16),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(minimumSize: const Size(56, 56)),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xff0b1018),
        surfaceTintColor: Colors.transparent,
      ),
    ),
    builder: (context, child) => ActiveGames(
      showBanner: slug.isEmpty,
      api: (path) => api(path),
      label: t('resume.controller'),
      navigate: navigate,
      onGamesChanged: (games) {
        final next = games.isEmpty ? null : games.first['slug'] as String;
        if (mounted && next != activeDeviceSlug) {
          setState(() => activeDeviceSlug = next);
        }
      },
      child: child!,
    ),
    home: Builder(
      builder: (context) => Listener(
        // Fullscreen and orientation lock need a user gesture: use the first tap.
        onPointerUp: (_) {
          if (liveConsole && !tennis && !landscapeRequested && !teamPageOpen) {
            unawaited(lockLandscape());
          }
        },
        child: Scaffold(
          bottomNavigationBar: liveConsole
              ? null
              : SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      children: [
                        Text(
                          widget.releaseLabel,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xffb5c2d4),
                          ),
                        ),
                        // Legal pages must be reachable from every page.
                        for (final (label, path) in const [
                          ('Impressum', '/impressum'),
                          ('Datenschutz', '/datenschutz'),
                          ('GitHub', 'https://github.com/bullemer/score67-de'),
                        ])
                          InkWell(
                            onTap: () => web.window.location.assign(path),
                            child: Text(
                              label,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xffb5c2d4),
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
          appBar:
              console(context) || ((teamPageOpen || teamsOpen) && liveConsole)
              ? null
              : AppBar(
                  leading: IconButton(
                    tooltip: t('back'),
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () =>
                        navigate(dashboardPage ? '/' : '/dashboard'),
                  ),
                  title: liveConsole && basketball
                      ? basketballHeader()
                      : const Text(
                          'SCORE67',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1,
                          ),
                        ),
                  actions: liveConsole
                      ? []
                      : [
                          if (admin && slug.isNotEmpty) syncBadge(),
                          IconButton(
                            tooltip: t('app.settings'),
                            icon: const Icon(Icons.settings_outlined),
                            onPressed: ready && !appSettingsPage
                                ? () => navigate('/settings')
                                : null,
                          ),
                          TextButton(
                            onPressed: ready ? switchLanguage : null,
                            child: Text(lang == 'de' ? 'EN' : 'DE'),
                          ),
                          const SizedBox(width: 12),
                        ],
                ),
          body: teamsOpen && liveConsole
              ? SafeArea(
                  child: SavedTeamsPage(
                    t: t,
                    api: (path, method, body) =>
                        api(path, method: method, body: body),
                    sport: basketball ? 'basketball' : 'football',
                    onClose: () => setState(() => teamsOpen = false),
                  ),
                )
              : teamPageOpen && liveConsole
              ? SafeArea(child: teamPage())
              : console(context)
              ? SafeArea(child: basketballConsole())
              : SafeArea(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: basketball && admin ? 1400 : 760,
                      ),
                      child: !ready
                          ? const Center(child: CircularProgressIndicator())
                          : ListView(
                              padding: EdgeInsets.all(
                                basketball && admin ? 8 : 20,
                              ),
                              children: [
                                if (error.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 18),
                                    child: Text(
                                      t('error.$error'),
                                      style: const TextStyle(
                                        color: Color(0xffffb4ab),
                                      ),
                                    ),
                                  ),
                                if (appSettingsPage)
                                  AppSettingsPage(
                                    api: (path, method, body) =>
                                        api(path, method: method, body: body),
                                    t: t,
                                    lang: lang,
                                    periods: defaultPeriods,
                                    minutes: defaultMinutes,
                                    basketballPeriods: basketballPeriods,
                                    basketballMinutes: basketballMinutes,
                                    onLanguage: (_) => switchLanguage(),
                                    onDefaults: saveDefaults,
                                  )
                                else if (loginPage)
                                  LoginConfirm(
                                    api: (path, method, body) =>
                                        api(path, method: method, body: body),
                                    t: t,
                                    token: loginToken,
                                    navigate: navigate,
                                  )
                                else if (tournamentNewPage)
                                  TournamentCreatePage(
                                    api: (path, method, body) =>
                                        api(path, method: method, body: body),
                                    t: t,
                                    navigate: navigate,
                                    language: lang,
                                    savePin: savePin,
                                  )
                                else if (tournamentSlug.isNotEmpty)
                                  TournamentPage(
                                    slug: tournamentSlug,
                                    api: (path, method, body) =>
                                        api(path, method: method, body: body),
                                    t: t,
                                    navigate: navigate,
                                    openLink: (url) =>
                                        web.window.open(url, '_blank'),
                                    pin: pinOf(tournamentSlug),
                                  )
                                else if (dashboardPage)
                                  Dashboard(
                                    language: lang,
                                    api: (path, method, body) =>
                                        api(path, method: method, body: body),
                                    t: t,
                                    navigate: navigate,
                                    periods: defaultPeriods,
                                    minutes: defaultMinutes,
                                    basketballPeriods: basketballPeriods,
                                    basketballMinutes: basketballMinutes,
                                    pickLogo: pickLogo,
                                    openLink: (url) =>
                                        web.window.open(url, '_blank'),
                                    origin: web.window.location.origin,
                                    connectCode: deviceConnectCode,
                                    share: shareUrl,
                                  )
                                else if (slug.isEmpty)
                                  createView()
                                else if (state.isEmpty)
                                  section(t('connecting'), [
                                    action(t('retry'), refresh),
                                  ])
                                else if (!admin)
                                  claimView()
                                else if (state['match_id'] == null)
                                  section(t('no_match'), [
                                    action(
                                      t('dashboard'),
                                      () => navigate('/dashboard'),
                                      primary: true,
                                    ),
                                  ])
                                else if (liveConsole &&
                                    !boardView &&
                                    phonePortrait(context))
                                  rotateView()
                                else
                                  basketballConsole(),
                              ],
                            ),
                    ),
                  ),
                ),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    web.window.removeEventListener('pageshow', restoreView);
    web.document.removeEventListener('visibilitychange', restoreView);
    refreshTimer?.cancel();
    renderTimer?.cancel();
    reconnectTimer?.cancel();
    pingTimer?.cancel();
    sender.retryTimer?.cancel();
    unawaited(wakeLock?.release().toDart);
    subscription?.cancel();
    channel?.sink.close();
    pinInput.dispose();
    deviceName.dispose();
    draftDescription.dispose();
    draftCreator.dispose();
    for (final c in draftTeams.values) {
      c.dispose();
    }
    draftStream.dispose();
    periodsInput.dispose();
    minutesInput.dispose();
    super.dispose();
  }
}

class HoldAction extends StatelessWidget {
  final String label;
  final bool enabled;
  final VoidCallback onActivate;
  const HoldAction({
    super.key,
    required this.label,
    required this.enabled,
    required this.onActivate,
  });
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: enabled,
    label: label,
    onTap: enabled ? onActivate : null,
    child: Focus(
      onKeyEvent: (_, event) {
        if (enabled &&
            event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: RawGestureDetector(
        gestures: {
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: const Duration(seconds: 1),
                ),
                (instance) =>
                    instance.onLongPress = enabled ? onActivate : null,
              ),
        },
        child: Container(
          padding: const EdgeInsets.all(20),
          constraints: const BoxConstraints(minHeight: 64),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: enabled ? const Color(0xffb6f36e) : const Color(0xff354132),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xff15200b),
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    ),
  );
}

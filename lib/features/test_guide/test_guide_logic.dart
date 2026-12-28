import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/i18n/app_words.dart';

/// Voice test guide (owner 2026-12-05): the printed test sheet INSIDE the app.
///
/// The scripts come from the server (`GET /api/test-scripts`, backend/app/services/test_runs.py), so a new batch or a
/// corrected step needs no new build. A run is kept on the phone under a key that is NOT account-scoped, because the
/// sign-in test signs the tester out in the middle; results are sent (`POST /api/test-runs`) whenever a session exists.

const askodoxTestGuideRunKey = 'askodox.testguide.run.v1';
const askodoxTestGuideScriptsKey = 'askodox.testguide.scripts.v1';

@immutable
class AskodoxTestStep {
  const AskodoxTestStep({required this.te, required this.en, this.target = ''});
  final String te;
  final String en;

  /// The widget key the bar lights up (`x*` = prefix); empty = nothing to light up.
  final String target;

  String say(bool te) => te ? this.te : askodoxInWords(en);

  static AskodoxTestStep fromJson(Map<String, Object?> j) =>
      AskodoxTestStep(te: '${j['te'] ?? ''}', en: '${j['en'] ?? ''}', target: '${j['target'] ?? ''}');
}

@immutable
class AskodoxTestCase {
  const AskodoxTestCase(
      {required this.no,
      required this.titleTe,
      required this.titleEn,
      required this.whyTe,
      required this.whyEn,
      required this.steps,
      required this.expectTe,
      required this.expectEn,
      this.whoTe = '',
      this.needsTe = ''});
  final int no;
  final String titleTe;
  final String titleEn;
  final String whyTe;
  final String whyEn;
  final String whoTe;
  final String needsTe;
  final List<AskodoxTestStep> steps;
  final List<String> expectTe;
  final List<String> expectEn;

  String title(bool te) => te ? titleTe : askodoxInWords(titleEn);
  String why(bool te) => te ? whyTe : askodoxInWords(whyEn);
  List<String> expect(bool te) => te ? expectTe : askodoxInWords(expectEn);

  static List<String> _lines(Object? v) => v is List ? [for (final x in v) '$x'] : const [];

  static AskodoxTestCase fromJson(Map<String, Object?> j) => AskodoxTestCase(
        no: (j['no'] as num?)?.toInt() ?? 0,
        titleTe: '${j['title_te'] ?? ''}',
        titleEn: '${j['title_en'] ?? ''}',
        whyTe: '${j['why_te'] ?? ''}',
        whyEn: '${j['why_en'] ?? ''}',
        whoTe: '${j['who_te'] ?? ''}',
        needsTe: '${j['needs_te'] ?? ''}',
        steps: [
          for (final s in (j['steps'] is List ? j['steps'] as List : const []))
            if (s is Map) AskodoxTestStep.fromJson(s.cast<String, Object?>())
        ],
        expectTe: _lines(j['expect_te']),
        expectEn: _lines(j['expect_en']),
      );
}

@immutable
class AskodoxTestBatch {
  const AskodoxTestBatch({required this.id, required this.titleTe, required this.titleEn, required this.tests});
  final String id;
  final String titleTe;
  final String titleEn;
  final List<AskodoxTestCase> tests;

  String title(bool te) => te ? titleTe : askodoxInWords(titleEn);

  static List<AskodoxTestBatch> listFromJson(Object? data) {
    final batches = data is Map ? data['batches'] : null;
    if (batches is! List) return const [];
    return [
      for (final b in batches)
        if (b is Map)
          AskodoxTestBatch(
            id: '${b['id'] ?? ''}',
            titleTe: '${b['title_te'] ?? ''}',
            titleEn: '${b['title_en'] ?? ''}',
            tests: [
              for (final t in (b['tests'] is List ? b['tests'] as List : const []))
                if (t is Map) AskodoxTestCase.fromJson(t.cast<String, Object?>())
            ],
          )
    ].where((b) => b.id.isNotEmpty && b.tests.isNotEmpty).toList();
  }
}

/// Where the tester is inside one test.
enum AskodoxTestPhase { intro, steps, verdict }

@immutable
class AskodoxTestNote {
  const AskodoxTestNote({required this.step, required this.text, required this.screen, required this.at});
  final int step;
  final String text;
  final String screen;
  final String at;

  Map<String, Object?> toJson() => {'step': step, 'text': text, 'screen': screen, 'at': at};
  static AskodoxTestNote fromJson(Map<String, Object?> j) => AskodoxTestNote(
      step: (j['step'] as num?)?.toInt() ?? 0, text: '${j['text'] ?? ''}', screen: '${j['screen'] ?? ''}', at: '${j['at'] ?? ''}');
}

@immutable
class AskodoxTestResult {
  const AskodoxTestResult(
      {required this.no, required this.result, required this.seconds, required this.notes, this.at = '', this.sent = false});
  final int no;

  /// pass / fail / skip
  final String result;
  final int seconds;
  final List<AskodoxTestNote> notes;
  final String at;
  final bool sent;

  AskodoxTestResult copyWith({bool? sent}) =>
      AskodoxTestResult(no: no, result: result, seconds: seconds, notes: notes, at: at, sent: sent ?? this.sent);

  Map<String, Object?> toJson() =>
      {'no': no, 'result': result, 'seconds': seconds, 'at': at, 'sent': sent, 'notes': [for (final n in notes) n.toJson()]};

  /// What the server takes (no local "sent" flag).
  Map<String, Object?> toServer() =>
      {'no': no, 'result': result, 'seconds': seconds, 'at': at, 'notes': [for (final n in notes) n.toJson()]};

  static AskodoxTestResult fromJson(Map<String, Object?> j) => AskodoxTestResult(
        no: (j['no'] as num?)?.toInt() ?? 0,
        result: '${j['result'] ?? 'skip'}',
        seconds: (j['seconds'] as num?)?.toInt() ?? 0,
        at: '${j['at'] ?? ''}',
        sent: j['sent'] == true,
        notes: [
          for (final n in (j['notes'] is List ? j['notes'] as List : const []))
            if (n is Map) AskodoxTestNote.fromJson(n.cast<String, Object?>())
        ],
      );
}

/// One run of one batch on this phone.
@immutable
class AskodoxTestRun {
  const AskodoxTestRun({
    required this.runId,
    required this.batch,
    required this.testerName,
    required this.phoneModel,
    required this.android,
    required this.network,
    this.index = 0,
    this.step = 0,
    this.phase = AskodoxTestPhase.intro,
    this.testStartedAt,
    this.notes = const [],
    this.results = const [],
    this.collapsed = false,
  });

  final String runId;
  final AskodoxTestBatch batch;
  final String testerName;
  final String phoneModel;
  final String android;
  final String network;

  /// Index of the current test in [batch].
  final int index;

  /// Index of the current step inside the current test.
  final int step;
  final AskodoxTestPhase phase;
  final DateTime? testStartedAt;

  /// "Not like this" notes of the CURRENT test (they move into its result at Pass / Fail).
  final List<AskodoxTestNote> notes;
  final List<AskodoxTestResult> results;
  final bool collapsed;

  bool get finished => index >= batch.tests.length;
  AskodoxTestCase? get test => finished ? null : batch.tests[index];
  AskodoxTestStep? get currentStep {
    final t = test;
    if (t == null || phase != AskodoxTestPhase.steps || t.steps.isEmpty) return null;
    return t.steps[step.clamp(0, t.steps.length - 1)];
  }

  int get passed => results.where((r) => r.result == 'pass').length;
  int get failed => results.where((r) => r.result == 'fail').length;
  List<AskodoxTestResult> get unsent => results.where((r) => !r.sent).toList();

  AskodoxTestRun copyWith({
    int? index,
    int? step,
    AskodoxTestPhase? phase,
    DateTime? testStartedAt,
    bool clearStart = false,
    List<AskodoxTestNote>? notes,
    List<AskodoxTestResult>? results,
    bool? collapsed,
  }) =>
      AskodoxTestRun(
        runId: runId,
        batch: batch,
        testerName: testerName,
        phoneModel: phoneModel,
        android: android,
        network: network,
        index: index ?? this.index,
        step: step ?? this.step,
        phase: phase ?? this.phase,
        testStartedAt: clearStart ? null : (testStartedAt ?? this.testStartedAt),
        notes: notes ?? this.notes,
        results: results ?? this.results,
        collapsed: collapsed ?? this.collapsed,
      );

  Map<String, Object?> toJson(Map<String, Object?> scripts) => {
        'run_id': runId,
        'batch_id': batch.id,
        'scripts': scripts,
        'tester_name': testerName,
        'phone_model': phoneModel,
        'android': android,
        'network': network,
        'index': index,
        'step': step,
        'phase': phase.name,
        'test_started_at': testStartedAt?.toIso8601String(),
        'notes': [for (final n in notes) n.toJson()],
        'results': [for (final r in results) r.toJson()],
        'collapsed': collapsed,
      };

  static AskodoxTestRun? fromJson(Map<String, Object?> j) {
    final batches = AskodoxTestBatch.listFromJson(j['scripts']);
    final batch = batches.where((b) => b.id == '${j['batch_id']}').firstOrNull;
    if (batch == null) return null;
    return AskodoxTestRun(
      runId: '${j['run_id'] ?? ''}',
      batch: batch,
      testerName: '${j['tester_name'] ?? ''}',
      phoneModel: '${j['phone_model'] ?? ''}',
      android: '${j['android'] ?? ''}',
      network: '${j['network'] ?? ''}',
      index: (j['index'] as num?)?.toInt() ?? 0,
      step: (j['step'] as num?)?.toInt() ?? 0,
      phase: AskodoxTestPhase.values.where((p) => p.name == j['phase']).firstOrNull ?? AskodoxTestPhase.intro,
      testStartedAt: DateTime.tryParse('${j['test_started_at'] ?? ''}'),
      notes: [
        for (final n in (j['notes'] is List ? j['notes'] as List : const []))
          if (n is Map) AskodoxTestNote.fromJson(n.cast<String, Object?>())
      ],
      results: [
        for (final r in (j['results'] is List ? j['results'] as List : const []))
          if (r is Map) AskodoxTestResult.fromJson(r.cast<String, Object?>())
      ],
      collapsed: j['collapsed'] == true,
    );
  }
}

/// Pure moves of a run (tested in test/features/test_guide/test_guide_logic_test.dart).
class AskodoxTestMoves {
  const AskodoxTestMoves._();

  /// Intro -> steps (the clock of this test starts); a test without steps goes straight to the verdict.
  static AskodoxTestRun begin(AskodoxTestRun run, DateTime now) {
    final t = run.test;
    if (t == null) return run;
    return run.copyWith(
        phase: t.steps.isEmpty ? AskodoxTestPhase.verdict : AskodoxTestPhase.steps, step: 0, testStartedAt: now);
  }

  /// "Done" on a step -> the next step, or the verdict after the last one.
  static AskodoxTestRun next(AskodoxTestRun run) {
    final t = run.test;
    if (t == null || run.phase != AskodoxTestPhase.steps) return run;
    return run.step + 1 >= t.steps.length
        ? run.copyWith(phase: AskodoxTestPhase.verdict)
        : run.copyWith(step: run.step + 1);
  }

  /// One step back (a tester tapped Done too early).
  static AskodoxTestRun back(AskodoxTestRun run) {
    if (run.phase == AskodoxTestPhase.verdict) {
      final last = (run.test?.steps.length ?? 1) - 1;
      return run.copyWith(phase: AskodoxTestPhase.steps, step: last < 0 ? 0 : last);
    }
    if (run.phase == AskodoxTestPhase.steps && run.step > 0) return run.copyWith(step: run.step - 1);
    return run;
  }

  static AskodoxTestRun note(AskodoxTestRun run, String text, {required String screen, required DateTime now}) {
    final clean = text.trim();
    if (clean.isEmpty || run.test == null) return run;
    return run.copyWith(notes: [
      ...run.notes,
      AskodoxTestNote(step: run.phase == AskodoxTestPhase.steps ? run.step + 1 : 0, text: clean, screen: screen,
          at: now.toIso8601String()),
    ]);
  }

  /// Pass / Fail / Skip -> the result is kept and the next test's intro opens.
  static AskodoxTestRun verdict(AskodoxTestRun run, String result, DateTime now) {
    final t = run.test;
    if (t == null || !const ['pass', 'fail', 'skip'].contains(result)) return run;
    final started = run.testStartedAt;
    final seconds = started == null ? 0 : now.difference(started).inSeconds.clamp(0, 24 * 3600);
    final kept = AskodoxTestResult(
        no: t.no, result: result, seconds: seconds, notes: run.notes, at: now.toIso8601String());
    return run.copyWith(
      results: [...run.results.where((r) => r.no != t.no), kept],
      notes: const [],
      index: run.index + 1,
      step: 0,
      phase: AskodoxTestPhase.intro,
      clearStart: true,
    );
  }

  /// The results that were sent are marked so they are not sent again (a newer answer for the same test is).
  static AskodoxTestRun markSent(AskodoxTestRun run, List<AskodoxTestResult> sent) => run.copyWith(results: [
        for (final r in run.results) sent.any((s) => s.no == r.no && s.at == r.at) ? r.copyWith(sent: true) : r
      ]);
}

/// Android version words from the phone's SDK number.
String askodoxAndroidName(int? sdk) => switch (sdk) {
      null => '',
      >= 36 => '16',
      35 => '15',
      34 => '14',
      33 => '13',
      32 => '12L',
      31 => '12',
      30 => '11',
      29 => '10',
      28 => '9',
      27 => '8.1',
      26 => '8',
      _ => 'SDK $sdk',
    };

/// Who may run the guide on this number (staff or a tester a staff member added).
@immutable
class AskodoxTesterInfo {
  const AskodoxTesterInfo({this.allowed = false, this.staff = false, this.known = false});
  final bool allowed;
  final bool staff;

  /// The server answered (false while loading / signed out).
  final bool known;
}

class AskodoxTestGuideController extends StateNotifier<AskodoxTestRun?> {
  AskodoxTestGuideController(this._api) : super(null) {
    unawaited(_restore());
  }

  final SignedApiClient _api;
  Map<String, Object?> _scripts = const {};
  bool _sending = false;

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(askodoxTestGuideRunKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final data = decoded.cast<String, Object?>();
      _scripts = (data['scripts'] is Map) ? (data['scripts'] as Map).cast<String, Object?>() : const {};
      final run = AskodoxTestRun.fromJson(data);
      if (mounted && run != null) {
        state = run;
        unawaited(sendPending());
      }
    } catch (_) {}
  }

  /// The batches from the server (last good copy on the phone when the server is not reachable).
  Future<List<AskodoxTestBatch>> loadBatches() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final result = await _api.get<Map<String, Object?>>('/api/test-scripts');
      if (result is ApiSuccess<Map<String, Object?>>) {
        _scripts = result.data;
        await prefs.setString(askodoxTestGuideScriptsKey, jsonEncode(result.data));
      }
    } catch (_) {}
    if (_scripts.isEmpty) {
      final cached = prefs.getString(askodoxTestGuideScriptsKey);
      if (cached != null) {
        final decoded = jsonDecode(cached);
        if (decoded is Map) _scripts = decoded.cast<String, Object?>();
      }
    }
    return AskodoxTestBatch.listFromJson(_scripts);
  }

  Future<AskodoxTesterInfo> testerInfo() async {
    if (!_api.signedIn) return const AskodoxTesterInfo();
    try {
      final result = await _api.get<Map<String, Object?>>('/api/me/tester');
      if (result is ApiSuccess<Map<String, Object?>>) {
        return AskodoxTesterInfo(
            allowed: result.data['allowed'] == true, staff: result.data['staff'] == true, known: true);
      }
    } catch (_) {}
    return const AskodoxTesterInfo();
  }

  void start(AskodoxTestBatch batch,
      {required String testerName, required String phoneModel, required String android, required String network}) {
    final id = 'run-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    _set(AskodoxTestRun(
        runId: id, batch: batch, testerName: testerName, phoneModel: phoneModel, android: android, network: network));
  }

  void begin() => _apply((r) => AskodoxTestMoves.begin(r, DateTime.now()));
  void next() => _apply(AskodoxTestMoves.next);
  void back() => _apply(AskodoxTestMoves.back);
  void note(String text, String screen) => _apply((r) => AskodoxTestMoves.note(r, text, screen: screen, now: DateTime.now()));
  void collapse(bool on) => _apply((r) => r.copyWith(collapsed: on));

  void verdict(String result) {
    _apply((r) => AskodoxTestMoves.verdict(r, result, DateTime.now()));
    unawaited(sendPending());
  }

  /// Ends the run on this phone (results already sent stay on the server).
  Future<void> stop() async {
    await sendPending();
    if (!mounted) return;
    state = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(askodoxTestGuideRunKey);
    } catch (_) {}
  }

  /// Sends every result not sent yet (after the sign-in test the session may be new).
  Future<bool> sendPending() async {
    final run = state;
    if (run == null || _sending || !_api.signedIn) return false;
    final pending = run.unsent;
    if (pending.isEmpty) return true;
    _sending = true;
    try {
      var version = '';
      try {
        version = (await PackageInfo.fromPlatform()).buildNumber;
      } catch (_) {}
      final result = await _api.post<Map<String, Object?>>('/api/test-runs', body: {
        'run_id': run.runId,
        'batch': run.batch.id,
        'tester_name': run.testerName,
        'phone_model': run.phoneModel,
        'android': run.android,
        'network': run.network,
        'app_version': version,
        'results': [for (final r in pending) r.toServer()],
      });
      if (result is ApiSuccess<Map<String, Object?>> && mounted && state?.runId == run.runId) {
        _set(AskodoxTestMoves.markSent(state!, pending));
        return true;
      }
    } catch (_) {
    } finally {
      _sending = false;
    }
    return false;
  }

  void _apply(AskodoxTestRun Function(AskodoxTestRun) move) {
    final run = state;
    if (run != null) _set(move(run));
  }

  void _set(AskodoxTestRun run) {
    state = run;
    unawaited(_save(run));
  }

  Future<void> _save(AskodoxTestRun run) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(askodoxTestGuideRunKey, jsonEncode(run.toJson(_scripts)));
    } catch (_) {}
  }
}

final askodoxTestGuideProvider = StateNotifierProvider<AskodoxTestGuideController, AskodoxTestRun?>((ref) {
  final controller = AskodoxTestGuideController(ref.watch(askodoxSignedApiProvider));
  return controller;
});

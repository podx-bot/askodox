import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart' show askodoxErrorLanguage;
import 'package:podx/core/update/patch_status.dart';
import 'package:podx/core/update/start_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A start that never gets to its first page is noticed, told, and after three in a row there is a way out
/// (full audit 2026-12-28, STAY-07).
void main() {
  late Directory folder;
  late List<String> told;
  late DateTime now;
  final patches = AskodoxPatchWatcher.instance;
  final guards = <AskodoxStartGuard>[];

  setUp(() {
    folder = Directory.systemTemp.createTempSync('start_guard');
    told = [];
    now = DateTime(2026, 12, 28, 9);
    SharedPreferences.setMockInitialValues({});
    patches.resetForTest();
  });
  tearDown(() {
    askodoxPatchSource = AskodoxShorebirdPatchSource.new;
    askodoxErrorLanguage = 'en';
    folder.deleteSync(recursive: true);
  });

  AskodoxStartGuard guard() {
    final it = AskodoxStartGuard(folder: folder, report: (line) async => told.add(line), clock: () => now);
    guards.add(it);
    return it;
  }

  Map<String, Object?> kept() => jsonDecode(File('${folder.path}/askodox_start.v1').readAsStringSync()) as Map<String, Object?>;

  /// Opens the app the way main() does; the errors it catches go no further than this test.
  Future<AskodoxStartGuard> open(WidgetTester tester, Widget page) async {
    final flutter = FlutterError.onError;
    final other = PlatformDispatcher.instance.onError;
    final g = guard()..run(() => runApp(page));
    addTearDown(() {
      FlutterError.onError = flutter;
      PlatformDispatcher.instance.onError = other;
    });
    FlutterError.onError = flutter;
    PlatformDispatcher.instance.onError = other;
    await tester.pump();
    return g;
  }

  Future<void> close(WidgetTester tester) async {
    for (final g in guards) {
      g.dispose();
    }
    guards.clear();
    await tester.pumpWidget(const SizedBox());
  }

  const app = MaterialApp(home: Scaffold(body: Text('Home')));
  const blank = SizedBox();

  testWidgets('a good start: counted before the app opens, zero again when a page stands', (tester) async {
    final g = await open(tester, app);
    expect(kept()['failed'], 1);
    now = now.add(const Duration(seconds: 4));
    g.look();
    expect(kept()['failed'], 1);
    now = now.add(const Duration(seconds: 5));
    g.look();
    expect(kept()['failed'], 0);
    expect(told, isEmpty);
    await close(tester);
  });

  testWidgets('left early: with a page it was a good start; at once and without one it says nothing', (tester) async {
    var g = await open(tester, app);
    now = now.add(const Duration(seconds: 2));
    g.left();
    expect(kept()['failed'], 0);
    await close(tester);
    g = await open(tester, blank);
    now = now.add(const Duration(seconds: 2));
    g.left();
    expect(kept()['failed'], 0);
    await close(tester);
    // Somebody who looks at a white screen for ten seconds and gives up: that counts.
    g = await open(tester, blank);
    now = now.add(const Duration(seconds: 10));
    g.left();
    expect(kept()['failed'], 1);
    await close(tester);
  });

  testWidgets('no page at all: told to the server with the first thing that broke', (tester) async {
    final flutter = FlutterError.onError;
    FlutterError.onError = (_) {};
    final g = guard()..run(() => runApp(blank));
    FlutterError.reportError(const FlutterErrorDetails(exception: 'Bad state: no shop\nat line 12'));
    FlutterError.onError = flutter;
    now = now.add(const Duration(seconds: 20));
    g.look();
    expect(told, isEmpty, reason: 'a slow phone gets its time');
    now = now.add(const Duration(seconds: 21));
    g.look();
    expect(told.single, 'no page after 40 s, 1 in a row, patch ?: Bad state: no shop');
    expect(kept()['failed'], 1);
    expect(kept()['error'], 'Bad state: no shop');
    await close(tester);
  });

  testWidgets('left before a slow phone had its first page: behind another app no page can come, so nothing is told', (tester) async {
    void life(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
    final g = await open(tester, blank);
    now = now.add(const Duration(seconds: 6));
    life(const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    now = now.add(const Duration(minutes: 10));
    g.look();
    expect(told, isEmpty, reason: 'three such phones would tell the owner to take a good patch back');
    // Back: the wait for the page begins again.
    life(const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    now = now.add(const Duration(seconds: 20));
    g.look();
    expect(told, isEmpty);
    now = now.add(const Duration(seconds: 21));
    g.look();
    expect(told, hasLength(1));
    await close(tester);
  });

  testWidgets('three in a row: a plain page, the server is told, "Open again" opens the app', (tester) async {
    askodoxPatchSource = () => _Patches(cur: 15);
    for (var i = 0; i < 3; i++) {
      await open(tester, blank); // stands still, then the person closes it
      await close(tester);
    }
    expect(kept()['failed'], 3);
    var opened = 0;
    final g = guard()..run(() => opened++);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(opened, 0);
    expect(find.byKey(const Key('askodoxStartAgainTitle')), findsOneWidget);
    expect(told.single, startsWith('did not start, 3 in a row, patch 15'));
    expect(kept()['patch'], '15');
    await tester.tap(find.byKey(const Key('askodoxStartAgainTry')));
    expect(opened, 1);
    expect(kept()['failed'], 4, reason: 'it is counted again until it starts well');
    g.dispose();
    await close(tester);
  });

  testWidgets('a small phone with large letters: the way out can always be reached', (tester) async {
    File('${folder.path}/askodox_start.v1').writeAsStringSync('{"failed":3,"lang":"te"}');
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, app);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('askodoxStartAgainTry')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxStartAgainTry')));
    await tester.pump();
    expect(find.text('Home'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the repair came: "Update now" ends the app and the new patch starts from zero', (tester) async {
    File('${folder.path}/askodox_start.v1').writeAsStringSync('{"failed":3,"patch":"15","lang":"te"}');
    askodoxPatchSource = () => _Patches(cur: 15, status: 'outdated', after: 16);
    var ended = 0;
    final end = askodoxPatchRestartNow;
    askodoxPatchRestartNow = () => ended++;
    addTearDown(() => askodoxPatchRestartNow = end);
    guard().run(() => fail('not yet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('ASKODOX సరిగ్గా తెరుచుకోలేదు'), findsOneWidget, reason: 'the language the app last had');
    await tester.tap(find.byKey(const Key('askodoxStartAgainUpdate')));
    expect(ended, 1);
    expect(kept()['failed'], 0);
    await close(tester);
  });

  testWidgets('another patch than the one that failed is already in: the app opens by itself', (tester) async {
    File('${folder.path}/askodox_start.v1').writeAsStringSync('{"failed":3,"patch":"15"}');
    askodoxPatchSource = () => _Patches(cur: 16);
    var opened = 0;
    final g = guard()..run(() => opened++);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(opened, 1);
    expect(kept()['failed'], 1);
    expect(told, isEmpty);
    g.dispose();
    await close(tester);
  });

  testWidgets('a damaged file or no folder never stops the app', (tester) async {
    File('${folder.path}/askodox_start.v1').writeAsStringSync('{"failed":');
    var opened = 0;
    guard().run(() => opened++);
    guards.add(AskodoxStartGuard(folder: Directory('${folder.path}/gone'))..run(() => opened++));
    expect(opened, 2);
    await close(tester);
  });

  test('a patch taken back on the server: the person is asked to open the app again, at most twice', () async {
    SharedPreferences.setMockInitialValues({askodoxPatchSeenKey: 15});
    await patches.start(_Patches(cur: 15, next: 14, status: 'restart'));
    expect(patches.view.value.stage, AskodoxPatchStage.ready);
    expect(patches.view.value.patch, isNull, reason: 'an older number would only confuse');
    patches.resetForTest();
    await patches.start(_Patches(cur: 15, status: 'restart')); // back to the app as it came from the store
    expect(patches.view.value.stage, AskodoxPatchStage.ready);
    patches.resetForTest();
    await patches.start(_Patches(cur: 15, status: 'restart'));
    expect(patches.view.value.stage, AskodoxPatchStage.none);
  });
}

class _Patches implements AskodoxPatchSource {
  _Patches({this.cur, int? next, this.status = 'up_to_date', this.after}) : nxt = next;
  final int? cur, after;
  final String status;
  int? nxt;
  @override
  bool get available => true;
  @override
  Future<int?> current() async => cur;
  @override
  Future<int?> next() async => nxt;
  @override
  Future<String> check() async => status;
  @override
  Future<void> download() async => nxt = after;
}

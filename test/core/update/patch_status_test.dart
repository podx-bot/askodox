import 'package:podx/core/update/patch_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSource implements AskodoxPatchSource {
  _FakeSource({this.cur, this.nxt, this.status = 'up_to_date', this.on = true});
  int? cur;
  int? nxt;
  String status;
  bool on;
  int downloads = 0;

  @override
  bool get available => on;
  @override
  Future<int?> current() async => cur;
  @override
  Future<int?> next() async => nxt;
  @override
  Future<String> check() async => status;
  @override
  Future<void> download() async {
    downloads++;
    nxt = (cur ?? 0) + 1;
  }
}

void main() {
  final w = AskodoxPatchWatcher.instance;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    w.resetForTest();
  });

  test('not a Shorebird build: nothing is shown', () async {
    await w.start(_FakeSource(on: false, status: 'outdated'));
    expect(w.view.value.stage, AskodoxPatchStage.none);
  });

  test('a new patch is downloaded, then the strip asks to open the app again', () async {
    final s = _FakeSource(cur: 1, status: 'outdated');
    SharedPreferences.setMockInitialValues({askodoxPatchSeenKey: 1});
    await w.start(s);
    expect(s.downloads, 1);
    expect(w.view.value.stage, AskodoxPatchStage.ready);
    expect(w.view.value.patch, 2);
    expect(askodoxPatchLine(w.view.value, te: true), contains('ప్యాచ్ 2'));
  });

  test('after the restart the new patch number is said once', () async {
    SharedPreferences.setMockInitialValues({askodoxPatchSeenKey: 1});
    await w.start(_FakeSource(cur: 2));
    expect(w.view.value.stage, AskodoxPatchStage.installed);
    expect(w.view.value.patch, 2);
    w.resetForTest();
    await w.start(_FakeSource(cur: 2));
    expect(w.view.value.stage, AskodoxPatchStage.none);
  });

  test('already downloaded by itself: ready at once', () async {
    SharedPreferences.setMockInitialValues({askodoxPatchSeenKey: 2});
    await w.start(_FakeSource(cur: 2, nxt: 3, status: 'restart'));
    expect(w.view.value.stage, AskodoxPatchStage.ready);
    expect(w.view.value.patch, 3);
  });

  testWidgets('the strip shows above the page and closes', (tester) async {
    w.view.value = const AskodoxPatchView(AskodoxPatchStage.ready, patch: 3);
    await tester.pumpWidget(const MaterialApp(home: AskodoxPatchBanner(child: Text('page'))));
    expect(find.byKey(const ValueKey('askodoxPatchBanner')), findsOneWidget);
    expect(find.text('page'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxPatchBannerClose')));
    await tester.pump();
    expect(find.byKey(const ValueKey('askodoxPatchBanner')), findsNothing);
    expect(find.text('page'), findsOneWidget);
  });

  test('the running patch is never asked for again, and one patch is asked at most twice', () async {
    SharedPreferences.setMockInitialValues({askodoxPatchSeenKey: 2});
    await w.start(_FakeSource(cur: 2, nxt: 2, status: 'restart'));
    expect(w.view.value.stage, AskodoxPatchStage.none);
    for (var i = 0; i < 2; i++) {
      w.resetForTest();
      await w.start(_FakeSource(cur: 1, nxt: 2, status: 'restart'));
      expect(w.view.value.stage, AskodoxPatchStage.ready);
    }
    w.resetForTest();
    await w.start(_FakeSource(cur: 1, nxt: 2, status: 'restart'));
    expect(w.view.value.stage, AskodoxPatchStage.none);
  });

  testWidgets('a ready patch has one Update-now button that ends the process', (tester) async {
    var ended = 0;
    askodoxPatchRestartNow = () => ended++;
    w.view.value = const AskodoxPatchView(AskodoxPatchStage.ready, patch: 2);
    await tester.pumpWidget(const MaterialApp(home: AskodoxPatchBanner(child: Text('page'))));
    await tester.tap(find.byKey(const ValueKey('askodoxPatchRestartNow')));
    expect(ended, 1);
    w.view.value = const AskodoxPatchView(AskodoxPatchStage.installed, patch: 2);
    await tester.pump();
    expect(find.byKey(const ValueKey('askodoxPatchRestartNow')), findsNothing);
    w.hide();
    await tester.pump(const Duration(seconds: 11));
  });
}

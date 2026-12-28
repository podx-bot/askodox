import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/camera_eyes/camera_eyes_screen.dart';
import 'package:podx/features/camera_eyes/eyes_camera_phone.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_plan.dart';
import 'package:podx/features/camera_eyes/eyes_plan_card.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart';
import 'package:podx/features/camera_eyes/eyes_spots.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_eyes/eyes_sync.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Camera audit 2026-12-29: a button says what it does, one "no" ends one thing, and there is always a way out.
// Made-up data only.

Finder _k(String key) => find.byKey(ValueKey(key));

Widget _app(_Api api, Widget home) => ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp(home: home),
    );

Future<void> _until(WidgetTester tester, bool Function() ok) => tester.runAsync(() async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.runAsync(() async {
    await tester.ensureVisible(_k(key));
    await tester.pump();
    await tester.tap(_k(key));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await tester.pump();
}

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 4200);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() {
    AskodoxEyesBookStore.forget();
    AskodoxEyesSession.instance.reset();
    AskodoxTeachBook.instance.reset();
  });
  tearDown(AskodoxEyesSession.instance.reset);

  testWidgets('another shop is being watched: start here, or leave it alone and go back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _tall(tester);
    var stopped = 0;
    final s = AskodoxEyesSession.instance..holdFor('b1', () => Object());
    s.bind(stop: () async => stopped++, pause: () async {}, resume: () async {});
    s.set(running: true, ownCamera: true);
    await tester.pumpWidget(_app(_Api((_, __, ___) => {}), const Scaffold(body: Text('before'))));
    tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: SingleChildScrollView(child: AskodoxEyesCameraPhone(businessId: 'b2', plan: {})))));
    await tester.pumpAndSettle();
    expect(find.text('Start for this shop'), findsOneWidget);
    await tester.tap(find.text('Let it watch there'));
    await tester.pumpAndSettle();
    expect(find.text('before'), findsOneWidget);
    expect(stopped, 0);
    expect(s.running, isTrue, reason: 'the other shop is still watched');
  });

  testWidgets('"are these spots right?" has yes and draw again; with none drawn, one button says none here', (tester) async {
    const spot = AskodoxEyesSpot(id: 's1', place: 'staff', box: AskodoxEyesBox(0.3, 0.3, 0.6, 0.6), ref: [1, 2, 3]);
    SharedPreferences.setMockInitialValues({
      askodoxEyesPhonePrefs: jsonEncode({
        'b1': const AskodoxEyesPhone(secret: 's', cams: [
          AskodoxEyesCam(no: 1, place: 'door', line: AskodoxEyesLine(0.1, 0.5, 0.9, 0.5), spots: [spot])
        ]).toJson()
      }),
    });
    _tall(tester);
    const plan = {
      'places': [
        {'key': 'door', 'te': 'తలుపు', 'en': 'Door', 'pieces': ['line']},
        {'key': 'staff', 'te': 'స్టాఫ్', 'en': 'Staff', 'pieces': ['dwell']},
      ],
    };
    await tester.pumpWidget(_app(_Api((_, __, ___) => {}),
        const Scaffold(body: SingleChildScrollView(child: AskodoxEyesCameraPhone(businessId: 'b1', plan: plan, on: 'oldPhone')))));
    await _until(tester, () => find.byType(LinearProgressIndicator).evaluate().isNotEmpty); // it looks for old phones
    await _until(tester, () => _k('askodoxEyesHelpers-no').evaluate().isNotEmpty);
    await _tap(tester, 'askodoxEyesHelpers-no');
    expect(find.descendant(of: _k('askodoxEyesCam-1-no'), matching: find.text('Not this camera')), findsOneWidget);
    await _tap(tester, 'askodoxEyesCam-1-yes');
    expect(find.textContaining('Are these spots right?'), findsOneWidget);
    expect(_k('askodoxEyesSpots-1-yes'), findsOneWidget);
    expect(_k('askodoxEyesSpots-1-no'), findsNothing, reason: 'yes and no did the same');
    await _tap(tester, 'askodoxEyesSpots-1-edit');
    expect(_k('askodoxEyesSpots-1-yes'), findsNothing);
    expect(find.descendant(of: _k('askodoxEyesSpots-1-no'), matching: find.text('None on this camera')), findsOneWidget);
    await _tap(tester, 'askodoxEyesSpots-1-no');
    expect(_k('askodoxEyesSpots-1'), findsNothing, reason: 'on to the next step');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one no ends this arrival only; its own button ends them all; a wrong count is only an offer', (tester) async {
    final today = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 10);
    String id(int h) => '${today}T0$h:00:00.000Z';
    final key = askodoxEyesNewKey();
    SharedPreferences.setMockInitialValues({
      askodoxEyesKeyPrefs: jsonEncode({
        'b1': {'key': key, 'kid': askodoxEyesKid(key)}
      }),
    });
    final sealed = <String>[];
    await tester.runAsync(() async {
      for (final (i, (h, kg)) in const [(1, 40.0), (2, 42.0), (3, 41.0), (4, 400.0)].indexed) {
        sealed.add(await askodoxEyesSeal({
          't': 'arrival', 'at': id(h), 'last': id(h), 'kg': kg, 'trips': 2, 'weighings': 1, 'crossed': 2, 'item': 'chicken', 'per_trip': 10,
        }, keyB64: key, businessId: 'b1', seq: i + 1));
      }
    });
    final api = _Api((m, path, body) {
      if (path.endsWith('/camera-eyes/plan')) return {'kind': 'meat_fish', 'places': [], 'night': {'from': '22:00', 'to': '06:00'}};
      if (path.contains('/camera-eyes/relay')) {
        return {
          'boxes': [for (final (i, b) in sealed.indexed) {'seq': i + 1, 'box': b}],
          'last': sealed.length,
          'more': false,
        };
      }
      if (path.contains('/camera-eyes/alerts')) return {'alerts': [], 'quiet_tonight': false};
      return <String, Object?>{};
    });
    _tall(tester);
    await tester.pumpWidget(_app(api, const AskodoxCameraEyesScreen(businessId: 'b1')));
    await _until(tester, () => _k('askodoxEyesArrival-${id(4)}').evaluate().isNotEmpty);
    Finder within(int h, String words) => find.descendant(of: _k('askodoxEyesArrival-${id(h)}'), matching: find.text(words));

    // 400 kg for 20 birds: not a lot to approve, an offer; "later" keeps it for the next time
    expect(within(4, 'Open'), findsOneWidget);
    expect(within(4, 'Yes'), findsNothing);
    await _tap(tester, 'askodoxEyesArrival-${id(4)}-no');
    expect(_k('askodoxEyesArrival-${id(4)}'), findsNothing);
    var book = (await tester.runAsync(() => AskodoxEyesBookStore.load('b1')))!;
    expect(book.arrival(id(4))!.answer, isEmpty);

    await _tap(tester, 'askodoxEyesArrival-${id(3)}-edit');
    expect(within(3, 'Back'), findsOneWidget);
    await _tap(tester, 'askodoxEyesArrival-${id(3)}-no');
    expect(within(3, 'No'), findsOneWidget, reason: 'back at the question, nothing answered');

    await _tap(tester, 'askodoxEyesArrival-${id(3)}-no');
    expect(_k('askodoxEyesArrival-${id(3)}'), findsNothing);
    expect(_k('askodoxEyesArrival-${id(2)}'), findsOneWidget, reason: 'the others still ask');
    book = (await tester.runAsync(() => AskodoxEyesBookStore.load('b1')))!;
    expect((book.arrivalsOff, book.arrival(id(3))!.answer), (false, 'no'));

    await _tap(tester, 'askodoxEyesArrivalsOff-${id(2)}');
    expect(book.arrivalsOff, isTrue);
    expect(_k('askodoxEyesArrival-${id(1)}'), findsNothing);
    await _tap(tester, 'askodoxEyesArrivalsOn');
    expect(_k('askodoxEyesArrival-${id(1)}'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the plan: no guess = only the jobs and "not this camera"; no plan = I will tell you', (tester) async {
    _tall(tester);
    final options = askodoxEyesPlanOptions([
      {'key': 'gate_count', 'te': 'గేట్ లెక్క', 'en': 'Gate count', 'place': 'door', 'mark': 'line', 'runs': 'eyes'}
    ]);
    const row = AskodoxEyesPlanRow(no: 2, asked: true);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      AskodoxEyesPlanEdit(row: row, at: 0, count: 1, options: options, te: true, onRow: (_) {}, onDone: (_) {}),
      AskodoxEyesPlanCard(rows: const [row], pictures: const {}, te: true, onYes: () {}, onEdit: () {}, onNo: () {}),
    ]))));
    expect(_k('askodoxEyesPlanEdit-2-edit'), findsNothing);
    expect(find.text('ఈ కెమెరా వద్దు'), findsOneWidget);
    expect(find.text('నేను చెప్తాను'), findsOneWidget);
    expect(find.textContaining('సరిచెయ్యి'), findsNothing);
  });
}

class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async =>
      ApiSuccess(reply(method, path.split('?').first, body) as T);

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

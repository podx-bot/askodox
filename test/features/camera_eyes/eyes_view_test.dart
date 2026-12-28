import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_plan.dart';
import 'package:podx/features/camera_eyes/eyes_view.dart';

// The view talk (owner 2026-12-25, docs/designs/camera-teamwork): what the camera sees from where it stands, whether the
// wanted work fits there, and where to stand the phone. Made-up data only.

final _jobs = askodoxEyesPlanOptions([
  {'key': 'scale_sale', 'te': 'అమ్మే కాటా', 'en': 'Selling scale', 'way': 'scale', 'place': 'counter_scale', 'runs': 'eyes'},
  {'key': 'gate_count', 'te': 'గేట్ లెక్క', 'en': 'People in and out', 'way': 'line', 'place': 'door', 'runs': 'eyes'},
]);

AskodoxEyesView _view(Map<String, Object?> more) => AskodoxEyesView.from({
      'read': true,
      'sees': [
        {'te': 'కాటా', 'en': 'Scale'},
        {'te': 'గల్లా', 'en': 'Cash box'}
      ],
      'can': [
        {'te': 'కస్టమర్ రావడం', 'en': 'Customers coming'}
      ],
      'cannot': [
        {'te': 'కాటా అంకెలు', 'en': 'Scale digits'}
      ],
      ...more
    })!;

Future<List<String>> _show(WidgetTester tester, AskodoxEyesView? view,
    {bool showing = false, bool looking = false, String note = '', bool te = true, bool job = true}) async {
  final did = <String>[];
  tester.view.physicalSize = const Size(360, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: SingleChildScrollView(
              child: AskodoxEyesViewCard(
    view: view,
    te: te,
    showing: showing,
    looking: looking,
    note: note,
    jobs: _jobs,
    job: job ? _jobs.first : null,
    preview: const SizedBox(height: 40),
    onJob: (o) => did.add(o.key),
    onKeep: () => did.add('keep'),
    onShow: () => did.add('show'),
    onOther: () => did.add('other'),
    onAgain: () => did.add('again'),
    onBack: () => did.add('back'),
  )))));
  return did;
}

void main() {
  test('nothing read is no view, never a general word', () {
    expect(AskodoxEyesView.from(const {}), isNull);
    expect(AskodoxEyesView.from(const {'read': false, 'sees': []}), isNull);
  });

  test('looks again only when the phone was moved and stands still, and not for ever', () {
    final a = List.filled(100, 50), b = List.filled(100, 200);
    final person = [for (var i = 0; i < 100; i++) i < 20 ? 200 : 50];
    var now = DateTime(2026, 12, 25, 18);
    DateTime later() => now = now.add(const Duration(seconds: 5));
    final w = AskodoxEyesViewWatch()..looked(a, now);
    expect(w.due(a, later()), isFalse);
    expect(w.due(a, later()), isFalse, reason: 'the same view');
    expect(w.due(person, later()), isFalse);
    expect(w.due(person, later()), isFalse, reason: 'somebody standing there is not another view');
    expect(w.due(b, later()), isFalse, reason: 'still moving');
    expect(w.due(b, later()), isTrue);
    w.looked(b, now);
    expect(w.due(b, later()), isFalse);
    for (var i = w.looks; i < askodoxEyesViewLooks; i++) {
      w.looked(b, now);
    }
    w.due(a, later());
    expect(w.due(a, later()), isFalse, reason: 'the most looks of one setup');
  });

  test('which way to move, in one line', () {
    expect(askodoxEyesViewMove(_view({'fits': false, 'found': true, 'moves': ['closer', 'left'], 'stand': 'above'}), true),
        'కొంచెం కిందికి, కొంచెం ఎడమకి జరపండి.', reason: 'above the counter, closer is lower');
    expect(askodoxEyesViewMove(_view({'fits': false, 'found': false, 'stand': 'near'}), false), contains('scale digits'));
    expect(askodoxEyesViewMove(_view({'fits': false, 'found': true, 'moves': const []}), false), contains('not clearly'));
    expect(askodoxEyesViewSay(_view({'fits': null}), true), contains('కాటా, గల్లా'));
  });

  testWidgets('first it says what it sees, can and cannot, then asks what he wants to know', (tester) async {
    final did = await _show(tester, _view({'fits': null}), job: false);
    expect(find.text('కాటా, గల్లా'), findsOneWidget);
    expect(find.text('కస్టమర్ రావడం'), findsOneWidget);
    expect(find.text('కాటా అంకెలు'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxEyesViewAsk')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesViewJob-gate_count')));
    await tester.tap(find.byKey(const ValueKey('askodoxEyesView-yes')));
    expect(did, ['gate_count', 'keep']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('not from here: shall I show? then the drawing and the way to move', (tester) async {
    final wrong = _view({'fits': false, 'found': true, 'moves': ['closer'], 'stand': 'near'});
    var did = await _show(tester, wrong);
    expect(find.byKey(const ValueKey('askodoxEyesStandPicture-near')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesView-yes')));
    await tester.tap(find.byKey(const ValueKey('askodoxEyesView-edit')));
    await tester.tap(find.byKey(const ValueKey('askodoxEyesView-no')));
    expect(did, ['show', 'other', 'keep']);
    expect([for (final w in ['చూపించు', 'వేరే పని', 'ఇలాగే ఉంచు']) find.text(w).evaluate().length], [1, 1, 1]);
    did = await _show(tester, wrong, showing: true);
    expect(find.byKey(const ValueKey('askodoxEyesStandPicture-near')), findsOneWidget);
    expect(find.text('కొంచెం దగ్గరగా జరపండి.'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxEyesViewWrong')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesView-yes')));
    expect(did, ['keep']);
  });

  testWidgets('right place, and no answer from the AI: he can always go on', (tester) async {
    for (final te in [true, false]) {
      var did = await _show(tester, _view({'fits': true, 'found': true, 'stand': 'high'}), te: te, showing: true);
      expect(find.byKey(const ValueKey('askodoxEyesViewRight')), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxEyesStandPicture-high')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('askodoxEyesView-yes')));
      expect(did, ['keep']);
      did = await _show(tester, null, te: te);
      await tester.tap(find.byKey(const ValueKey('askodoxEyesView-yes')));
      await tester.tap(find.byKey(const ValueKey('askodoxEyesViewAgain')));
      expect(did, ['keep', 'again']);
    }
  });

  testWidgets('a look on its way, or one that failed, is never the old answer passed off as new', (tester) async {
    final v = _view({'fits': false, 'found': true, 'moves': ['closer'], 'stand': 'near'});
    var did = await _show(tester, v, showing: true, looking: true);
    expect(find.byKey(const ValueKey('askodoxEyesViewLooking')), findsOneWidget);
    await _show(tester, v, showing: true, note: 'నెట్ రాలేదు');
    expect(find.byKey(const ValueKey('askodoxEyesViewNote')), findsOneWidget);
    did = await _show(tester, null, looking: true);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesView-yes')));
    expect(did, ['keep'], reason: 'slow net never holds the setup');
    expect(find.text('ఇలాగే ముందుకు'), findsOneWidget);
    expect(find.text('వెనక్కి'), findsOneWidget);
    expect(find.text('అవును'), findsNothing, reason: 'nothing to approve while it looks');
  });

  testWidgets('the three drawings draw', (tester) async {
    for (final s in ['above', 'near', 'high']) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AskodoxEyesStandPicture(stand: s, te: true))));
      expect(find.byKey(ValueKey('askodoxEyesStandPicture-$s')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

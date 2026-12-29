import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/trips/domain/trip_logic.dart';
import 'package:podx/features/trips/presentation/trip_card.dart';

/// Owner 2026-12-28 (docs/designs/four-videos/night_ride.md): a ride at night, on the phone.
class _Repo implements AskodoxPosRepository {
  _Repo(this.card);
  Map<String, Object?> card;
  final calls = <String>[];
  bool feeFirst = false;

  @override
  Future<Map<String, Object?>> dispatchTrip(String jobId, {required bool te}) async => card;

  @override
  Future<Map<String, Object?>> dispatchCancel(String jobId,
      {required bool te, String reason = '', bool acceptFee = false, String why = ''}) async {
    calls.add('cancel:$why:$acceptFee');
    if (feeFirst && !acceptFee) {
      throw const AskodoxPosException('conflict', '', 'fee', {'amount': 25, 'message_te': 'డ్రైవర్ బయలుదేరారు'});
    }
    return card = {...card, 'cancelled': true, 'cancellable': false};
  }

  @override
  Future<Map<String, Object?>> dispatchNoShare(String jobId, {required bool te}) async {
    calls.add('noshare');
    return card = {...card}..remove('share_offer');
  }

  @override
  Future<Map<String, Object?>> dispatchEnded(String jobId, String answer, {required bool te}) async {
    calls.add('ended:$answer');
    card = {...card, 'ended_ask': answer};
    if (answer == 'out') card = {...card, 'sos': false}..remove('ended_ask');
    return card;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

const _live = <String, Object?>{'job_id': 'j1', 'status': 'PARTNER_ACCEPTED', 'step': 1, 'live': true, 'sos': true, 'cancellable': true, 'ask_why': true};

Future<_Repo> _open(WidgetTester tester, Map<String, Object?> card, {Map<String, Object?>? health, bool feeFirst = false}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  const device = MethodChannel('com.askodox.app/device');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (c) async => c.method == 'deviceHealth' ? health : true);
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null));
  final repo = _Repo(card)..feeFirst = feeFirst;
  await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxTripCard(card: card, te: true))))));
  await tester.pump();
  await tester.pump();
  return repo;
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  test('the phone is about to stop only at 15 or less, off the charger, and when it said so', () {
    expect(askodoxPhoneRunsOut({'batteryPercent': 15, 'charging': false}), 15);
    expect(askodoxPhoneRunsOut({'batteryPercent': 16}), isNull);
    expect(askodoxPhoneRunsOut({'batteryPercent': 9, 'charging': true}), isNull);
    expect(askodoxPhoneRunsOut(const {}), isNull);
    expect(askodoxPhoneRunsOut({'batteryPercent': -1}), isNull);
  });

  test('when the ride is offered to family', () {
    expect(askodoxShareOffer({..._live, 'share_offer': 'night'}, null), 'night');
    expect(askodoxShareOffer({..._live, 'share_offer': 'night'}, 8), 'battery');
    expect(askodoxShareOffer({..._live, 'share_offer': 'battery'}, null), '', reason: 'by day with a full phone nothing is said');
    expect(askodoxShareOffer({..._live, 'share_offer': 'night', 'sharing': true}, 8), '');
    expect(askodoxShareOffer(_live, 8), '', reason: 'the server did not allow it (an answer was given, or an older server)');
  });

  test('the pace', () {
    expect(askodoxTripPace(_live), askodoxTripPollLive);
    expect(askodoxTripPace({'status': 'DELIVERED'}), const Duration(minutes: 1));
    expect(askodoxTripPace({'status': 'DELIVERED', 'ended_ask': 'open'}), askodoxTripPollIdle);
  });

  testWidgets('at night it is offered once and "not needed" ends it', (tester) async {
    final repo = await _open(tester, {..._live, 'share_offer': 'night'});
    expect(find.textContaining('రాత్రి ప్రయాణం'), findsOneWidget);
    await _tap(tester, 'askodoxRideOfferNo');
    expect(repo.calls, ['noshare']);
    expect(find.byKey(const Key('askodoxRideOffer')), findsNothing);
    expect(find.byKey(const Key('askodoxRideShare')), findsOneWidget, reason: 'the way to send it stays');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('by day only a phone that is about to stop is told', (tester) async {
    await _open(tester, {..._live, 'share_offer': 'battery'}, health: {'batteryPercent': 12, 'charging': false});
    expect(find.textContaining('12%'), findsOneWidget);
    expect(find.textContaining('డ్రైవర్ ఫోన్ నుంచి'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, {..._live, 'share_offer': 'battery'}, health: {'batteryPercent': 80, 'charging': false});
    expect(find.byKey(const Key('askodoxRideOffer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancel: one sheet with the fee on it, and keeping the ride writes nothing', (tester) async {
    final repo = await _open(tester, {..._live, 'cancel_fee': 25});
    await _tap(tester, 'askodoxTripCancel');
    expect(find.byKey(const Key('askodoxTripWhyFee')), findsOneWidget);
    await _tap(tester, 'askodoxTripWhy-keep');
    expect(repo.calls, isEmpty);
    await _tap(tester, 'askodoxTripCancel');
    await _tap(tester, 'askodoxTripWhy-late');
    expect(repo.calls, ['cancel:late:true']);
    expect(find.textContaining('రద్దు చేశారు'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancel: the driver asked for it = one warning, then the server decides on the fee', (tester) async {
    final repo = await _open(tester, {..._live, 'cancel_fee': 25}, feeFirst: true);
    await _tap(tester, 'askodoxTripCancel');
    await _tap(tester, 'askodoxTripWhy-driver_asked');
    expect(repo.calls, isEmpty);
    expect(find.textContaining('ఈ బండి ఎక్కకండి'), findsOneWidget);
    expect(find.textContaining('112'), findsWidgets);
    await _tap(tester, 'askodoxTripWhy-driverYes');
    expect(repo.calls, ['cancel:driver_asked:false']);
    await _tap(tester, 'askodoxTripCancelFeeYes');
    expect(repo.calls.last, 'cancel:driver_asked:true');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('before anybody accepted, cancel stays one tap', (tester) async {
    final repo = await _open(tester, {'job_id': 'j1', 'status': 'PARTNER_SEARCH', 'step': 0, 'cancellable': true, 'ask_why': false});
    await _tap(tester, 'askodoxTripCancel');
    expect(repo.calls, ['cancel::false']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('did you get down? stars wait for the answer; still in it keeps SOS', (tester) async {
    final repo = await _open(tester, const {'job_id': 'j1', 'status': 'DELIVERED', 'step': 4, 'rate': true, 'sos': true, 'ended_ask': 'open'});
    expect(find.byKey(const ValueKey('askodoxTripStar-5')), findsNothing);
    await _tap(tester, 'askodoxRideEndIn');
    expect(find.textContaining('ఇంకా బండిలోనే ఉన్నారు'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxRideSos-j1')), findsOneWidget);
    await _tap(tester, 'askodoxRideEndOut');
    expect(repo.calls, ['ended:in', 'ended:out']);
    expect(find.byKey(const ValueKey('askodoxTripStar-5')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

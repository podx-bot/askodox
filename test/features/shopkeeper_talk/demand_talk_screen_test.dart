import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/shopkeeper_talk/demo_talk_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Something needed now (owner 2026-12-25): the same page as the hospital, the people of the job come from the server.
class _Askodox extends MockApiClient {
  final sent = <(String, Map<String, Object?>)>[];
  final answers = <Map<String, Object?>>[];

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    sent.add((path, (body! as Map).cast<String, Object?>()));
    return ApiSuccess<T>(answers.removeAt(0) as T);
  }
}

Map<String, Object?> _answer(String reply, {String side = 'customer', List<(String, String)> sides = const [('customer', 'Customer'), ('worker', 'Worker'), ('office', 'Agency')], bool open = false, Map<String, Object?>? guide}) {
  final paper = {
    'which': 'slip', 'id': 'slip', 'title': 'Ride slip', 'place': 'ASKODOX', 'state': 'open', 'note': 'Nothing is paid before.',
    'rows': [
      {'left': 'Fare', 'right': '₹55 to ₹80'},
    ],
  };
  return {
    'talk_id': 'd1', 'reply': reply, 'side': side, 'quiet': false, 'paper': open ? paper : null, 'papers': [if (open) paper], 'guide': guide, 'stage': '', 'place': 'ASKODOX',
    'sides': [for (final (id, words) in sides) {'id': id, 'words': words}],
  };
}

void main() {
  for (final width in [320.0, 360.0, 412.0]) {
    testWidgets('a job from the need to the one who comes, $width wide', (tester) async {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
      final api = _Askodox()
        ..answers.addAll([
          _answer('Good evening! What do you need?'),
          _answer('Look at the slip.', open: true),
          _answer('I am asking the people near you.', guide: {'side': 'worker', 'time': false, 'words': 'See the offer as: Driver'}, sides: [('customer', 'Customer'), ('worker', 'Driver'), ('office', 'Agency')]),
          _answer('Bus stand to the station, 5 km.', side: 'worker', sides: [('customer', 'Customer'), ('worker', 'Driver'), ('office', 'Agency')]),
        ]);
      await tester.binding.setSurfaceSize(Size(width, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
          ProviderScope(overrides: [askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 'tok'))], child: const MaterialApp(home: AskodoxDemoTalkScreen(demand: true))));
      await tester.pumpAndSettle();
      expect(api.sent.single.$1, '/api/me/demand-talk');
      expect(api.sent.single.$2['side'], 'customer');
      expect(find.byKey(const Key('askodoxCareSide-worker')), findsOneWidget);
      expect(find.byKey(const Key('askodoxCareSide-shop')), findsNothing); // no shop in a ride
      expect(find.byKey(const Key('askodoxCarePhoto')), findsNothing);
      await tester.enterText(find.byKey(const Key('askodoxCareBox')), 'A bike to the station');
      await tester.tap(find.byKey(const Key('askodoxCareSend')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('askodoxCareYes')));
      await tester.tap(find.byKey(const Key('askodoxCareYes')));
      await tester.pumpAndSettle();
      expect(api.sent.last.$2['yes'], true);
      expect(find.text('Driver'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxCareNext')));
      await tester.pumpAndSettle();
      expect(api.sent.last.$2['side'], 'worker');
      expect(find.text('Bus stand to the station, 5 km.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // The keyboard on a short phone: the talk keeps its room.
      await tester.binding.setSurfaceSize(Size(width, 568));
      tester.view.viewInsets = FakeViewPadding(bottom: 260 * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxDemoDemand')), findsNothing);
      expect(find.byKey(const Key('askodoxCareBox')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('askodoxCareList'))).height, greaterThan(100));
      expect(tester.takeException(), isNull);
    });
  }
}

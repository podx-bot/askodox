import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/shop_rating_screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Full audit 2026-12-28: a review our staff took away and its writer changed waits for our person. The writer is told that
/// only he sees it; nobody else's review ever carries the line.
class _Api implements ApiClient {
  _Api(this.reviews);
  final List<Object?> reviews;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async => ApiSuccess(<String, Object?>{
        'business': {'id': 'b1', 'name': 'Test Kirana'},
        'profile': <String, Object?>{},
        'rating': <String, Object?>{},
        'reviews': reviews,
      } as T);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  Future<void> open(WidgetTester tester, List<Object?> reviews, {bool te = true}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(_Api(reviews), authToken: 't'))],
        child: MaterialApp(
            locale: Locale(te ? 'te' : 'en'),
            supportedLocales: const [Locale('en'), Locale('te')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const AskodoxShopPageScreen(businessId: 'b1'))));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Map<String, Object?> review(String id, {bool mine = false, bool waits = false, bool removed = false}) => {
        'id': id, 'stars': 2, 'text': 'Short weight', 'name': 'Ravi', 'mine': mine, 'waits': waits, 'removed': removed,
        'at': '2026-12-28T05:00:00+00:00', 'reply': '', 'photos': <Object?>[],
      };

  testWidgets('the writer is told that his changed review waits for our person', (tester) async {
    await open(tester, [review('r1', mine: true, waits: true), review('r2')]);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxReviewWaits-r1'))).data, contains('మీకు మాత్రమే'));
    expect(find.byKey(const Key('askodoxReviewWaits-r2')), findsNothing);
  });

  testWidgets('the writer is told that a review was taken away, and what he can do', (tester) async {
    await open(tester, [review('r1', mine: true, removed: true)], te: false);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxReviewWaits-r1'))).data, contains('If you change it'));
  });

  testWidgets('an ordinary review has no such line, also from an older server', (tester) async {
    await open(tester, [review('r1', mine: true), {...review('r2', mine: true)}..remove('waits')..remove('removed')]);
    expect(find.text('Short weight'), findsNWidgets(2));
    expect(find.byKey(const Key('askodoxReviewWaits-r1')), findsNothing);
    expect(find.byKey(const Key('askodoxReviewWaits-r2')), findsNothing);
  });
}

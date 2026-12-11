import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart' show apiClientProvider;
import 'package:podx/features/guide/ask_everywhere.dart';
import 'package:podx/features/guide/guide_sheet.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/desk_menu_steps_screens.dart';
import 'package:podx/shared/widgets/askodox_fill_bar.dart' show AskodoxFillField;
import 'package:podx/shared/widgets/page_boxes.dart';

/// Owner 2026-12-08 phone: "ఆ బాక్స్ ఫిల్ చేయండి" got "say it in the chat" -- people do not know what to say. One tap
/// fills the page from what ASKODOX knows, offers choices for the rest, and the person only says yes / no / stop.
class _Api implements ApiClient {
  _Api([this.reply]);
  final Object? reply;
  final bodies = <Object?>[];

  Future<ApiResult<T>> _go<T>(String path, Object? body) async {
    bodies.add(body);
    final Object reply = this.reply ?? {
      'values': {'shop': 'Sri Chicken'},
      'intent': 'fill_for_me',
      'guesses': {
        'hours': ['6 AM - 9 PM', '8 AM - 8 PM']
      },
      'from_records': ['shop'],
    };
    return ApiSuccess(reply as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go(path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go(path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go(path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

void main() {
  testWidgets('one tap fills from records, a choice fills the rest, no / stop put the boxes back', (tester) async {
    final shop = TextEditingController();
    final hours = TextEditingController();
    final owner = Object();
    final owner2 = Object();
    AskodoxPageBoxes.add(owner, AskodoxFillField('shop', 'Shop name', controller: shop));
    AskodoxPageBoxes.add(owner2, AskodoxFillField('hours', 'Shop hours', controller: hours));
    addTearDown(() {
      AskodoxPageBoxes.remove(owner);
      AskodoxPageBoxes.remove(owner2);
    });
    final api = _Api();
    final spoken = <String>[];
    var guideAsked = false;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        askodoxGuideSpeakerProvider.overrideWithValue((text, language) async => spoken.add(text)),
        askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async => spoken.add(text)),
        askodoxGuideAnswererProvider.overrideWithValue((q, s, st, g, l) async {
          guideAsked = true;
          return 'ask in the chat';
        }),
      ],
      child: const MaterialApp(
          home: Scaffold(body: AskodoxAskSheet(help: null, path: '/mode', te: false))),
    ));
    await tester.pump();
    expect(find.byKey(const Key('askodoxAskFillForMe')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAskFillForMe')));
    await tester.pumpAndSettle();
    final sent = api.bodies.first as Map;
    expect(sent['want'], 'fill');
    expect(shop.text, 'Sri Chicken');
    expect(find.byKey(const Key('askodoxAskFilled')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAskGuess-hours-6 AM - 9 PM')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAskUnknown')), findsNothing);
    expect(guideAsked, isFalse, reason: 'a fill request never ends in "ask in the chat"');
    expect(spoken.single, contains('Sri Chicken'));

    await tester.tap(find.byKey(const Key('askodoxAskGuess-hours-6 AM - 9 PM')));
    await tester.pump();
    expect(hours.text, '6 AM - 9 PM');
    await tester.tap(find.byKey(const Key('askodoxAskFilledNo')));
    await tester.pump();
    expect(shop.text, '');
    expect(hours.text, '');
  });

  test('a box nothing could fill is named plainly, never sent to the chat', () {
    expect(askodoxAskUnknownLine(['Shop name'], false), allOf(contains('Shop name'), contains('mic')));
    expect(askodoxAskUnknownLine(['షాప్ పేరు'], true), contains('మైక్'));
    expect(askodoxAskUnknownLine(['x'], true).contains('చాట్'), isFalse);
  });

  test('menu names without rates: one yes puts other shops\' usual rate only where none was given', () {
    final out = askodoxDeskMenuUseGuesses([
      {'name': 'Chicken', 'price_paise': 0, 'suggested_price_paise': 24000},
      {'name': 'Mutton', 'price_paise': 80000, 'suggested_price_paise': 70000},
      {'name': 'Liver', 'price_paise': 0},
    ]);
    expect([for (final m in out) m['price_paise']], [24000, 80000, 0]);
    expect(askodoxDeskMenuSavable(out[0]), isTrue);
    expect(askodoxDeskMenuSavable(out[2]), isFalse);
  });

  test('one box: the eye gets what to write, the person\'s own value first, then choices', () async {
    final api = _Api({
      'values': {'box': 'Sri Chicken'},
      'guesses': {
        'box': ['Sri Chicken', 'Manohar Chicken Center']
      },
      'hints': {'box': 'Board name, 2-4 words. Example: Sri Chicken'},
    });
    final help = await askodoxBoxHelp(AskodoxPosRepository(api, authToken: 't'), 'Shop name', TextInputType.text, 'en');
    expect(help.hint, contains('2-4 words'));
    expect(help.chips, ['Sri Chicken', 'Manohar Chicken Center']);
    expect((api.bodies.single as Map)['want'], 'fill');
    final none = await askodoxBoxHelp(AskodoxPosRepository(api, authToken: 't'), '', TextInputType.text, 'en');
    expect(none.chips, isEmpty);
  });
}

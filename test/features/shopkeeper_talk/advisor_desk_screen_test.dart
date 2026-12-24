import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/shopkeeper_talk/advisor_desk_screen.dart';
import 'package:podx/features/shopkeeper_talk/shopkeeper_talk_screen.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Desk extends MockApiClient {
  final calls = <String>[];
  Map<String, Object?>? desk;
  final papers = <Map<String, Object?>>[];
  final leads = <Map<String, Object?>>[];
  final talk = <Map<String, Object?>>[];

  Map<String, Object?> get _all => {
        'joined': desk != null,
        'desk': desk,
        'topics': const [
          {'id': 'insurance'},
          {'id': 'credit_card'},
        ],
        'papers': papers,
        'leads': leads,
      };

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess<T>(_all as T);

  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    calls.add('put');
    desk = (body! as Map).cast<String, Object?>();
    if ('${desk!['line']}'.contains('broker')) {
      desk = null;
      return ApiError<T>(const ApiFailure(ApiFailureType.server, statusCode: 400));
    }
    return ApiSuccess<T>(_all as T);
  }

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    final said = (body! as Map).cast<String, Object?>();
    if (path == '/api/me/shopkeeper-talk') {
      if (said['enter'] == true) return ApiSuccess<T>({'talk_id': 't', 'reply': 'Hello', 'my_desk': true} as T);
      calls.add('${said['text']} ${said['card'] ?? '-'} ${said['yes'] ?? '-'}');
      return ApiSuccess<T>(talk.removeAt(0) as T);
    }
    calls.add(path);
    if (path.endsWith('/papers')) papers.add({'id': 'p1', 'name': said['name']});
    if (path.contains('/leads/')) {
      leads[0] = {...leads[0], 'status': said['outcome'], 'phone': ''};
    }
    return ApiSuccess<T>(_all as T);
  }
}

class _Files implements AskodoxMediaPicker {
  @override
  Future<List<ChatAttachment>> pick(String source) async =>
      [ChatAttachment(name: 'POS.pdf', bytes: Uint8List.fromList(utf8.encode('%PDF-1')), mimeType: 'application/pdf')];
}

void main() {
  Future<void> pump(WidgetTester tester, _Desk api, Widget home) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    await tester.binding.setSurfaceSize(const Size(360, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 'tok')),
        askodoxMediaPickerProvider.overrideWithValue(_Files()),
      ],
      child: MaterialApp(home: home),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('he joins in his own name and keeps his paper', (tester) async {
    final api = _Desk();
    await pump(tester, api, const AskodoxAdvisorDeskScreen());
    await tester.enterText(find.byKey(const Key('askodoxDeskName')), 'Manohar');
    await tester.enterText(find.byKey(const Key('askodoxDeskLine')), 'licensed broker');
    await tester.tap(find.byKey(const Key('askodoxDeskSave')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('askodoxDeskNote'))).data, contains('certificate'));
    await tester.enterText(find.byKey(const Key('askodoxDeskLine')), 'PBPartners POSP');
    await tester.tap(find.byKey(const Key('askodoxDeskSave')));
    await tester.pumpAndSettle();
    expect(api.desk!['topics'], ['insurance', 'credit_card']);
    expect(find.text('New leads'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskAddPaper')));
    await tester.pumpAndSettle();
    expect(find.text('POS.pdf'), findsOneWidget);
  });

  testWidgets('a lead shows what the customer agreed to, and goes when it is closed', (tester) async {
    final api = _Desk()
      ..desk = {'name': 'Manohar', 'line': '', 'topics': ['insurance'], 'offers': '', 'open': true}
      ..leads.add({
        'id': 'l1', 'topic': 'insurance', 'status': 'new', 'tries': 0, 'phone': '9000000002',
        'facts': {'need': 'Health insurance', 'budget': 'under 20,000'},
      });
    await pump(tester, api, const AskodoxAdvisorDeskScreen());
    expect(find.text('under 20,000'), findsOneWidget);
    expect(find.textContaining('9000000002'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxLeadEnd-closed-l1')));
    await tester.pumpAndSettle();
    expect(api.calls, isEmpty); // it wipes the number, so it asks first
    await tester.tap(find.byKey(const Key('askodoxLeadWipeYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxLead-l1')), findsNothing);
    expect(find.textContaining('Closed (in 90 days): 1'), findsOneWidget);
  });

  testWidgets('in the talk the card asks once, and only the newest card can be answered', (tester) async {
    final lead = {'to': 'Manohar', 'line': 'PBPartners POSP', 'real': true, 'state': 'open', 'id': 'c1', 'facts': {'need': 'Health insurance', 'people': 'four'}};
    final api = _Desk()
      ..talk.addAll([
        {'talk_id': 't', 'reply': 'See the card.', 'lead': lead},
        {'talk_id': 't', 'reply': 'He will call you.', 'lead': {...lead, 'state': 'sent'}},
      ]);
    await pump(tester, api, const AskodoxShopkeeperTalkScreen());
    expect(find.byKey(const Key('askodoxTalkMyDesk')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxTalkBox')), 'ask him to call');
    await tester.tap(find.byKey(const Key('askodoxTalkSend')));
    await tester.pumpAndSettle();
    expect(find.text('Shall I give these to Manohar?'), findsOneWidget);
    expect(find.textContaining('Your phone number goes too'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTalkLeadYes')));
    await tester.pumpAndSettle();
    expect(api.calls, ['ask him to call - -', 'Yes c1 true']);
    expect(find.byKey(const Key('askodoxTalkLeadDone')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTalkLeadYes')), findsNothing);
  });
}

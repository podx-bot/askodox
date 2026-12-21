import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/people_steps_screens.dart';

/// Owner plan 2026-11-24 steps 3-6: the authority's team page `/pos/:id/team`. Tester advice 25 (owner 2026-12-11): the
/// old page is gone; finding / asking workers, a person's sheet, orders and the registration live in the 3-step page
/// (made-up data only). The worker's own page `/me/work` is test/features/steps/my_work_steps_test.dart.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};
  final log = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    log.add('$method $path');
    final out = reply(method, path, body);
    if (out is ApiFailure) return ApiError(out);
    return ApiSuccess(out as T);
  }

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

Future<void> _pump(WidgetTester tester, _Api api, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: child),
  ));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
}

const _types = [
  {'key': 'delivery', 'en': 'Delivery', 'te': 'డెలివరీ', 'price_paise': 4000},
  {'key': 'cook', 'en': 'Cook', 'te': 'వంటవాళ్ళు'},
];

const _owner = {
  'id': 's1',
  'name': 'Lakshmi Caterers',
  'my_role': 'owner',
  'permissions': ['view', 'sell', 'members', 'settings'],
};

Map<String, Object?> _authority({bool canBrowse = true, List<Object?> team = const []}) => {
      'authority': canBrowse
          ? {'kind': 'gst', 'gstin': '37AAAAA0000A1Z5', 'address': 'Vuyyuru', 'agency': 0, 'assigned_money': 'cash'}
          : null,
      'can_browse': canBrowse,
      'work_types': _types,
      'team': team,
      'adding_note': 'ఈ వ్యక్తి మీ తరపున పని చేస్తారు. · This person works on your behalf.',
      'udyam_help': 'Udyam registration is free.',
    };

const _kiran = {
  'user': 'u1',
  'name': 'Kiran',
  'status': 'joined',
  'jobs': 4,
  'phone': '9000000000',
  'work_types': [
    {'key': 'house_help', 'en': 'House help / maid', 'te': 'ఇంటి పని'},
  ],
  'checks': <String, Object?>{},
  'suggested_checks': [
    {'key': 'police_verification', 'en': 'Police verification', 'te': 'పోలీస్ వెరిఫికేషన్'},
  ],
};

void main() {
  testWidgets('find workers (no old page): 1 who, no phone on cards -> 2 ask them (no / yes) -> 3 asked', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/workforce/cards')) {
        return {
          'cards': [
            {'user': 'u9', 'name': 'Raju', 'work_types': [_types.first], 'town': 'Vuyyuru', 'jobs': 3, 'rating': 4.6},
          ],
        };
      }
      if (path.endsWith('/workforce/orders')) return {'orders': []};
      if (path.endsWith('/workforce/invite')) return {'invited': true};
      if (path.endsWith('/workforce')) return _authority();
      return _owner;
    });
    await _pump(tester, api, const AskodoxTeamStepsScreen(businessId: 's1'));
    await tester.tap(find.byKey(const Key('askodoxTeamStepsFind')));
    await _settle(tester);
    expect(find.byKey(const Key('askodoxTeamStepsFind1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxWorkerCard-u9')), findsOneWidget);
    expect(find.textContaining('94000'), findsNothing);

    await tester.tap(find.byKey(const Key('askodoxWorkerCard-u9')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTeamStepsFind2')), findsOneWidget);
    expect(find.text('This person works on your behalf.'), findsOneWidget);
    // సరిచెయ్యి = choose someone else: nothing is sent.
    await tester.tap(find.byKey(const Key('askodoxTeamStepsInviteEdit')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTeamStepsFind1')), findsOneWidget);
    expect(api.calls.containsKey('POST /api/pos/businesses/s1/workforce/invite'), isFalse);

    await tester.tap(find.byKey(const Key('askodoxWorkerCard-u9')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('askodoxTeamStepsAsks')), 'Night shift');
    await tester.tap(find.byKey(const Key('askodoxWorkerInvite-u9')));
    await _settle(tester);
    expect(api.calls['POST /api/pos/businesses/s1/workforce/invite'], {'worker': 'u9', 'asks': 'Night shift'});
    expect(find.byKey(const Key('askodoxTeamStepsFind3')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('small shop: Find explains GST / Udyam; the owner registers in 3 steps and Save waits for yes', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/workforce')) return _authority(canBrowse: false);
      return _owner;
    });
    await _pump(tester, api, const AskodoxTeamStepsScreen(businessId: 's1'));
    // No orders chip for a shop that cannot be booked yet.
    expect(find.byKey(const Key('askodoxTeamStepsTabOrders')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsFind')));
    await _settle(tester);
    expect(find.byKey(const Key('askodoxTeamStepsGate')), findsOneWidget);
    expect(api.log.where((c) => c.endsWith('/workforce/cards')), isEmpty);

    await tester.tap(find.byKey(const Key('askodoxTeamStepsGateRegister')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTeamStepsReg1')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxAuthorityGst')), '37aaaaa0000a1z5');
    await tester.enterText(find.byKey(const Key('askodoxAuthorityAddress')), 'Main road, Vuyyuru');
    await tester.tap(find.byKey(const Key('askodoxTeamStepsRegNext1')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTeamStepsReg2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAuthorityMoney-upi')));
    await tester.tap(find.byKey(const Key('askodoxAuthorityAgency')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxTeamStepsRegNext2')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTeamStepsReg3')), findsOneWidget);
    expect(find.text('40'), findsOneWidget); // the saved delivery price
    await tester.enterText(find.byKey(const Key('askodoxAuthorityPrice-cook')), '500');

    // Save asks first; సరిచెయ్యి = keep changing (nothing saved).
    await tester.tap(find.byKey(const Key('askodoxAuthoritySave')));
    await _settle(tester);
    expect(find.textContaining('Cook: ₹500'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAuthoritySaveEdit')));
    await _settle(tester);
    expect(api.calls.containsKey('PUT /api/pos/businesses/s1/workforce'), isFalse);
    expect(find.byKey(const Key('askodoxTeamStepsReg3')), findsOneWidget);

    await tester.tap(find.byKey(const Key('askodoxAuthoritySave')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxAuthoritySaveYes')));
    await _settle(tester);
    expect(api.calls['PUT /api/pos/businesses/s1/workforce'], {
      'gstin': '37AAAAA0000A1Z5',
      'udyam': '',
      'address': 'Main road, Vuyyuru',
      'agency': true,
      'assigned_money': 'upi',
      'prices': {'delivery': 4000, 'cook': 50000},
    });
    expect(find.byKey(const Key('askodoxTeamSteps')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a person: ticks, documents by their code (view only), posting, remove = yes / no / stop', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/workforce/orders')) return {'orders': []};
      if (path.endsWith('/workforce/postings') && method == 'GET') {
        return {
          'month': '2026-12',
          'postings': [
            {'id': 'p1', 'worker': 'u1', 'name': 'Kiran', 'site': 'Sri Ram Apartments', 'shift': 'night', 'days_present': ['2026-12-01', '2026-12-02']},
          ],
        };
      }
      if (path.endsWith('/workforce/postings')) return {'id': 'p2'};
      if (path.endsWith('/checks')) return {'checks': body};
      if (path.endsWith('/team/u1/docs')) return {'docs': [], 'view_only': true};
      if (path.endsWith('/team/u1/remove')) return {'status': 'removed'};
      if (path.endsWith('/workforce')) return _authority(team: [_kiran]);
      return _owner;
    });
    await _pump(tester, api, const AskodoxTeamStepsScreen(businessId: 's1'));
    expect(find.byKey(const Key('askodoxTeamStepsRow-u1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('askodoxTeamStepsRow-u1')));
    await _settle(tester);
    expect(find.byKey(const Key('askodoxTeamStepsCall-u1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTeamPosting-p1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTeamCheck-u1-police_verification')));
    await _settle(tester);
    expect(api.calls['PUT /api/pos/businesses/s1/workforce/team/u1/checks'], {
      'checks': {'police_verification': true},
    });

    // Documents: only with the worker's one-time code, then a view-only page.
    await tester.tap(find.byKey(const Key('askodoxTeamDocs-u1')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('askodoxTeamDocsCode')), '123456');
    await tester.tap(find.byKey(const Key('askodoxTeamDocsView')));
    await _settle(tester);
    expect(api.calls['POST /api/pos/businesses/s1/workforce/team/u1/docs'], {'code': '123456'});
    expect(find.byKey(const Key('askodoxTeamDocsPage')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxStepBack')).last);
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the page's way back takes longer than a sheet
    expect(find.byKey(const Key('askodoxTeamDocsPage')), findsNothing);

    // Monthly posting.
    await tester.tap(find.byKey(const Key('askodoxTeamStepsRow-u1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTeamPost-u1')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('askodoxTeamPostSite')), 'Sri Ram Apartments');
    await tester.tap(find.byKey(const Key('askodoxStepToggle-night')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxTeamPostSave')));
    await _settle(tester);
    expect(api.calls['POST /api/pos/businesses/s1/workforce/postings'],
        {'worker': 'u1', 'site': 'Sri Ram Apartments', 'shift': 'night'});

    // Remove: కాదు (the old Stop key lives on it) = nothing changes; yes = removed.
    await tester.tap(find.byKey(const Key('askodoxTeamStepsRow-u1')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('askodoxTeamRemove-u1')));
    await tester.tap(find.byKey(const Key('askodoxTeamRemove-u1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTeamRemoveStop')));
    await _settle(tester);
    expect(api.calls.containsKey('POST /api/pos/businesses/s1/workforce/team/u1/remove'), isFalse);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsRow-u1')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('askodoxTeamRemove-u1')));
    await tester.tap(find.byKey(const Key('askodoxTeamRemove-u1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTeamRemoveYes')));
    await _settle(tester);
    expect(api.calls.containsKey('POST /api/pos/businesses/s1/workforce/team/u1/remove'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('orders: give one to a team member (home work asks once), write what you paid = yes / no / stop', (tester) async {
    var homeAsked = false;
    final api = _Api((method, path, body) {
      if (path.endsWith('/workforce/orders')) {
        return {
          'orders': [
            {'id': 'o1', 'label': '#12', 'work_en': 'House help / maid', 'work_te': 'ఇంటి పని', 'place': 'Vuyyuru', 'status': 'open', 'price_paise': 50000, 'complaints': []},
            {'id': 'o2', 'label': '#11', 'work_en': 'Cook', 'work_te': 'వంటవాళ్ళు', 'status': 'done', 'worker_name': 'Kiran', 'share_paise': 0, 'complaints': []},
          ],
        };
      }
      if (path.endsWith('/workforce/postings')) return {'postings': []};
      if (path.endsWith('/orders/o1/assign')) {
        if ((body as Map)['money'] != 'confirm_home') {
          homeAsked = true;
          return const ApiFailure(ApiFailureType.duplicate,
              statusCode: 409, message: 'Send anyway?', cause: '{"detail": {"code": "home_entry"}}');
        }
        return {'id': 'o1', 'status': 'assigned'};
      }
      if (path.endsWith('/orders/o2/share')) return {'id': 'o2'};
      if (path.endsWith('/workforce')) return _authority(team: [_kiran]);
      return _owner;
    });
    await _pump(tester, api, const AskodoxTeamStepsScreen(businessId: 's1'));
    await tester.tap(find.byKey(const Key('askodoxTeamStepsTabOrders')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxAuthorityOrder-o1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('askodoxAuthorityOrder-o1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsAssign-u1')));
    await _settle(tester);
    expect(homeAsked, isTrue);
    expect(find.byKey(const Key('askodoxTeamStepsHomeYes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsHomeYes')));
    await _settle(tester);
    expect(api.calls['POST /api/pos/businesses/s1/workforce/orders/o1/assign'], {'worker': 'u1', 'money': 'confirm_home'});

    // Done order: write what you paid -> amount -> yes / no / stop.
    await tester.tap(find.byKey(const Key('askodoxAuthorityOrder-o2')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsShare')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxStepKey-3')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxStepKey-00')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxStepAmountOk')));
    await _settle(tester);
    expect(find.textContaining('₹300'), findsWidgets);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsShareStop')));
    await _settle(tester);
    expect(api.calls.containsKey('POST /api/pos/businesses/s1/workforce/orders/o2/share'), isFalse);

    await tester.tap(find.byKey(const Key('askodoxAuthorityOrder-o2')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsShare')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxStepKey-3')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxStepKey-00')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxStepAmountOk')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTeamStepsShareYes')));
    await _settle(tester);
    expect(api.calls['POST /api/pos/businesses/s1/workforce/orders/o2/share'], {'paise': 30000});
    expect(tester.takeException(), isNull);
  });

  testWidgets('staff without the people permission: no ticks, documents or remove on a person', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/workforce/orders')) return {'orders': []};
      if (path.endsWith('/workforce/postings')) return {'postings': []};
      if (path.endsWith('/workforce')) return _authority(team: [_kiran]);
      return {'id': 's1', 'my_role': 'cashier', 'permissions': ['view', 'sell']};
    });
    await _pump(tester, api, const AskodoxTeamStepsScreen(businessId: 's1'));
    await tester.tap(find.byKey(const Key('askodoxTeamStepsRow-u1')));
    await _settle(tester);
    expect(find.byKey(const Key('askodoxTeamStepsCall-u1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTeamDocs-u1')), findsNothing);
    expect(find.byKey(const Key('askodoxTeamCheck-u1-police_verification')), findsNothing);
    expect(find.byKey(const Key('askodoxTeamRemove-u1')), findsNothing);
    // The registration is the owner's (⋮ is empty for staff).
    expect(find.byKey(const Key('askodoxStepMore')), findsNothing);
  });
}

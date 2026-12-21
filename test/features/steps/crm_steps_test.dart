import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/growth/data/growth_repository.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/pos_routes.dart';
import 'package:podx/features/steps/presentation/crm_steps_screens.dart';
import 'package:podx/features/steps/presentation/people_steps_screens.dart';

/// Owner 2026-11-24: the CRM in 3 pieces; tester advice 25 (2026-12-11): the old tabbed CRM page and the old lead page
/// are gone, their parts live here (made-up data only).
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};
  final gets = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) {
    gets.add('$path?${options.query.entries.map((e) => '${e.key}=${e.value}').join('&')}');
    return _go('GET', path.split('?').first, null);
  }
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
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

/// A shop's requests inside ASKODOX (only `leads` is used by the CRM page).
class _Growth implements GrowthRepository {
  _Growth(this.items);
  final List<AskodoxLead> items;

  @override
  Future<List<AskodoxLead>> leads() async => items;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(WidgetTester tester, _Api api, Widget child, {List<AskodoxLead> requests = const []}) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (c, s) => child),
    GoRoute(path: '/pos/:id/crm/lead/:lid', builder: (c, s) => Text('lead ${s.pathParameters['lid']}', key: const Key('openedLead'))),
    GoRoute(
        path: '/pos/:id/crm/complaint/:cid',
        builder: (c, s) => Text('complaint ${s.pathParameters['cid']}', key: const Key('openedComplaint'))),
    GoRoute(path: '/pos/:id/sale', builder: (c, s) => const Text('sale', key: Key('openedSale'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      growthRepositoryProvider.overrideWithValue(_Growth(requests)),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

AskodoxJson _lead({String stage = 'contacted', List<Object?> quotations = const []}) => {
      'id': 'lead1',
      'name': 'Ravi',
      'kind': 'lead',
      'source': 'walk_in',
      'need': 'Dining table',
      'stage': stage,
      'version': 3,
      'value_paise': 2500000,
      'customer_id': null,
      'lost_reason': stage == 'lost' ? 'Price' : '',
      'assigned_to': {'me': true, 'last4': '0001'},
      'followups': [],
      'quotations': quotations,
      'timeline': [
        {'kind': 'created', 'text': 'lead · walk_in', 'at': '2026-10-27T06:00:00+00:00'}
      ],
    };

void main() {
  testWidgets('lead: value on top, next stage is the one big button', (tester) async {
    final api = _Api((m, path, b) {
      if (m == 'PUT' || m == 'PATCH') return {'ok': true};
      return {
        'id': 'l1',
        'name': 'Test Buyer',
        'kind': 'enquiry',
        'source': 'walk_in',
        'stage': 'new',
        'version': 1,
        'value_paise': 500000,
        'followups': [],
        'timeline': [
          {'text': 'Asked for a price', 'kind': 'note', 'at': '2026-11-20T10:00:00+05:30'}
        ],
      };
    });
    await _pump(tester, api, const AskodoxCrmLeadStepsScreen(businessId: 'b1', leadId: 'l1'));
    expect(find.byKey(const Key('askodoxCrmLeadSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmStepsNext')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCrmStepsNext')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.any((k) => k.startsWith('PUT') || k.startsWith('PATCH')), isTrue);
  });

  testWidgets('lead: lost from the stage pill sends the reason with the version it was read at; no old page', (tester) async {
    var stage = 'contacted';
    final api = _Api((method, path, body) {
      if (method == 'PATCH') stage = '${(body as Map)['stage']}';
      return _lead(stage: stage);
    });
    await _pump(tester, api, const AskodoxCrmLeadStepsScreen(businessId: 'b1', leadId: 'lead1'));
    expect(find.byKey(const Key('askodoxCrmStepsFull')), findsNothing);
    expect(find.byKey(const Key('askodoxCrmStepsQuote')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmStepsStagePill')));
    await tester.pumpAndSettle();
    // Back to "new" is allowed from contacted (the server's own moves).
    expect(find.byKey(const Key('askodoxCrmSetStage-new')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmSetStage-contacted')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxCrmSetStage-lost')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCrmStepsAsk')), 'Price too high');
    await tester.tap(find.byKey(const Key('askodoxCrmStepsAskYes')));
    await tester.pumpAndSettle();
    final sent = api.calls['PATCH /api/pos/businesses/b1/crm/leads/lead1'] as Map;
    expect(sent['stage'], 'lost');
    expect(sent['lost_reason'], 'Price too high');
    expect(sent['version'], 3);
  });

  testWidgets('lead: a closed one opens again only for the owner / a manager, after a yes', (tester) async {
    var role = 'cashier';
    final api = _Api((method, path, body) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'my_role': role, 'permissions': ['crm']};
      return _lead(stage: 'won');
    });
    await _pump(tester, api, const AskodoxCrmLeadStepsScreen(businessId: 'b1', leadId: 'lead1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmStepsStagePill')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmSetStage-contacted')), findsNothing);
    expect(find.textContaining('Only the owner or a manager'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    role = 'owner';
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, api, const AskodoxCrmLeadStepsScreen(businessId: 'b1', leadId: 'lead1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmStepsStagePill')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmSetStage-won')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxCrmSetStage-contacted')));
    await tester.pumpAndSettle();
    // కాదు = nothing changes (the old Stop key lives on the same button).
    expect(find.byKey(const Key('askodoxCrmReopenStop')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCrmReopenNo')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.startsWith('PATCH')), isEmpty);
    await tester.tap(find.byKey(const Key('askodoxCrmStepsStagePill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmSetStage-negotiation')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmReopenYes')));
    await tester.pumpAndSettle();
    expect((api.calls['PATCH /api/pos/businesses/b1/crm/leads/lead1'] as Map)['stage'], 'negotiation');
  });

  testWidgets('lead: its quotations are listed; a status is set only after a yes', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'PUT') return {'ok': true};
      return _lead(quotations: [
        {'draft_id': 'd1', 'title': 'Teak table', 'status': 'sent', 'estimate_paise': 2500000},
      ]);
    });
    await _pump(tester, api, const AskodoxCrmLeadStepsScreen(businessId: 'b1', leadId: 'lead1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmStepsQuoteRow-d1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCrmStepsQuoteRow-d1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmQuoteStatus-sent')), findsNothing, reason: 'already sent');
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteStatus-rejected')));
    await tester.pumpAndSettle();
    // సరిచెయ్యి = choose another.
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteStatus-accepted')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.startsWith('PUT')), isEmpty);
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteYes')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/crm/quotations/d1'], {'status': 'accepted'});
  });

  testWidgets('crm: the follow-up push (?tab=followups, even with an old ?full=1) lands on today\'s follow-ups', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/crm/pipeline')) {
        return {
          'stages': [
            {'stage': 'new', 'count': 2, 'value_paise': 0},
            {'stage': 'quoted', 'count': 1, 'value_paise': 900000},
          ],
          'open_value_paise': 900000,
          'followups_overdue': 1,
          'new_enquiries': 2,
          'complaints_active': 0,
        };
      }
      if (path.endsWith('/crm/followups')) {
        return {
          'followups': [
            {'id': 'f1', 'note': 'Call about the table', 'due_at': '2026-12-11T10:00+05:30', 'overdue': true, 'lead_id': 'lead1', 'lead_name': 'Ravi'},
          ],
        };
      }
      if (path.endsWith('/close')) return {'ok': true};
      return <String, Object?>{};
    });
    final router = GoRouter(initialLocation: '/pos/b1/crm?tab=followups&full=1', routes: askodoxPosRoutes);
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        growthRepositoryProvider.overrideWithValue(_Growth(const [])),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxEnquiriesSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmFollowup-f1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmStage-quoted')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCrmFollowup-f1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCrmFollowupOutcome')), 'Will come Sunday');
    await tester.tap(find.byKey(const Key('askodoxCrmFollowupDone')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/businesses/b1/crm/followups/f1/close'], {'status': 'done', 'outcome': 'Will come Sunday'});
  });

  testWidgets('crm: a pipeline row and ?stage= filter the enquiries; mine asks the server for mine', (tester) async {
    final api = _Api((method, path, body) => {
          'leads': [
            {'id': 'l1', 'name': 'Anil', 'stage': 'quoted', 'need': 'Sofa', 'value_paise': 400000},
            {'id': 'l2', 'name': 'Bala', 'stage': 'new', 'value_paise': 0},
            {'id': 'l3', 'name': 'Chitra', 'stage': 'won', 'value_paise': 0},
          ],
        });
    await _pump(tester, api, const AskodoxEnquiriesStepsScreen(businessId: 'b1', view: 'leads', stage: 'quoted'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxEnquiriesStepsRow-l1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxEnquiriesStepsRow-l2')), findsNothing);
    expect(api.gets.any((p) => p.contains('/crm/leads') && p.contains('stage=quoted')), isTrue);
    await tester.tap(find.byKey(const Key('askodoxCrmMine')));
    await tester.pumpAndSettle();
    expect(api.gets.any((p) => p.contains('/crm/leads') && p.contains('mine=true')), isTrue);
    await tester.ensureVisible(find.byKey(const Key('askodoxCrmLeadsFilter-all')));
    await tester.tap(find.byKey(const Key('askodoxCrmLeadsFilter-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxEnquiriesStepsRow-l3')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxCrmLeadSearch')), 'sofa');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxEnquiriesStepsRow-l1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxEnquiriesStepsRow-l3')), findsNothing);
  });

  testWidgets('crm: a request in ASKODOX is saved as an enquiry and opened', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST' && path.endsWith('/crm/leads')) return {'id': 'new1'};
      if (path.endsWith('/crm/followups')) return {'followups': []};
      return {'stages': []};
    });
    await _pump(tester, api, const AskodoxEnquiriesStepsScreen(businessId: 'b1', view: 'today'),
        requests: const [AskodoxLead(requestId: 'r1', message: 'Need a wooden cot')]);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmFollowupsNone')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxCrmRequest-r1')));
    await tester.tap(find.byKey(const Key('askodoxCrmRequest-r1')));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/businesses/b1/crm/leads'] as Map;
    expect(sent['source'], 'askodox');
    expect(sent['source_ref'], 'r1');
    expect(find.byKey(const Key('openedLead')), findsOneWidget);
  });

  testWidgets('crm: quotations view sets a status after a yes; stop sends nothing', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'PUT') return {'ok': true};
      return {
        'quotations': [
          {'draft_id': 'd9', 'title': 'Wardrobe', 'status': 'draft', 'estimate_paise': 1800000, 'lead_name': 'Ravi', 'made_at': '2026-12-01T10:00'},
        ],
      };
    });
    await _pump(tester, api, const AskodoxEnquiriesStepsScreen(businessId: 'b1', view: 'quotations'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmNewQuote')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCrmQuote-d9')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteStatus-sent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteStop')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.startsWith('PUT')), isEmpty);
    await tester.tap(find.byKey(const Key('askodoxCrmQuote-d9')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteStatus-sent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCrmQuoteYes')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/crm/quotations/d9'], {'status': 'sent'});
  });

  testWidgets('crm: complaints open / all, and a new one without a saved customer', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST' && path.endsWith('/crm/complaints')) return {'id': 'k7'};
      return {
        'complaints': [
          {'id': 'k1', 'subject': 'Leg loose', 'name': 'Suresh', 'status': 'open', 'priority': 'urgent'},
        ],
      };
    });
    await _pump(tester, api, const AskodoxEnquiriesStepsScreen(businessId: 'b1', view: 'complaints'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmComplaint-k1')), findsOneWidget);
    expect(api.gets.any((p) => p.contains('/crm/complaints') && p.contains('status=active')), isTrue);
    await tester.tap(find.byKey(const Key('askodoxStepToggle-all')));
    await tester.pumpAndSettle();
    expect(api.gets.last.contains('status='), isFalse);
    await tester.tap(find.byKey(const Key('askodoxCrmAddComplaint')));
    await tester.pumpAndSettle();
    final boxes = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(boxes.at(0), 'Walk-in lady');
    await tester.enterText(boxes.at(2), 'Wrong colour');
    await tester.tap(find.byKey(const Key('askodoxCrmSaveComplaint')));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/businesses/b1/crm/complaints'] as Map;
    expect(sent['name'], 'Walk-in lady');
    expect(sent['subject'], 'Wrong colour');
    expect(sent.containsKey('customer_id'), isFalse);
    expect(find.byKey(const Key('openedComplaint')), findsOneWidget);
  });

  testWidgets('crm: reports only for people who may see them', (tester) async {
    var perms = <String>['crm'];
    final api = _Api((method, path, body) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'my_role': 'cashier', 'permissions': perms};
      return {
        'leads': 4,
        'won': 1,
        'conversion_pct': 25,
        'followups': {'done': 3, 'overdue': 1},
        'complaints': {'raised': 2, 'solved': 1},
        'by_source': [
          {'source': 'whatsapp', 'leads': 3, 'won': 1, 'win_rate_pct': 33},
        ],
        'top_customers': [
          {'customer_id': 'c1', 'name': 'Suresh', 'bills': 2, 'billed_paise': 300000},
        ],
        'dues': [],
        'basis': 'From your bills.',
      };
    });
    await _pump(tester, api, const AskodoxEnquiriesStepsScreen(businessId: 'b1', view: 'reports'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmReportsLocked')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmTab-reports')), findsNothing);

    perms = ['crm', 'reports'];
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, api, const AskodoxEnquiriesStepsScreen(businessId: 'b1', view: 'reports'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCrmTab-reports')), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmReportTop-c1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmReportRange')), findsOneWidget);
    expect(api.gets.any((p) => p.contains('/crm/report?')), isTrue);
  });
}

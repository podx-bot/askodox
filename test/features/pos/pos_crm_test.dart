import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/pos_crm_screens.dart';
import 'package:podx/features/steps/presentation/crm_more_steps_screens.dart';

class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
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
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: child),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('labels and dates read the way the shop talks', () {
    expect(askodoxCrmStageLabel('negotiation', false), 'Negotiation');
    expect(askodoxCrmStageLabel('quoted', true), 'Quotation ఇచ్చాం');
    expect(askodoxCrmSourceLabel('askodox', false), 'ASKODOX app');
    expect(askodoxCrmWhen('2026-10-28T10:00+05:30'), '2026-10-28 10:00');
    expect(askodoxCrmStages.last, 'lost');
  });

  test('a link\'s ?tab= and ?stage= open the right view of the one CRM page', () {
    // The follow-up push sends ?tab=followups: it lands on today's follow-ups.
    expect(askodoxCrmView('followups'), 'today');
    expect(askodoxCrmView('today'), 'today');
    expect(askodoxCrmView('quotations'), 'quotations');
    expect(askodoxCrmView('complaints'), 'complaints');
    expect(askodoxCrmView('reports'), 'reports');
    expect(askodoxCrmView('leads'), 'leads');
    expect(askodoxCrmView(''), 'leads');
    expect(askodoxCrmView('something-old'), 'leads');
    expect(askodoxCrmLeadFilter('quoted'), 'quoted');
    expect(askodoxCrmLeadFilter('all'), 'all');
    expect(askodoxCrmLeadFilter(''), 'open');
    expect(askodoxCrmLeadFilter('nope'), 'open');
  });

  test('a lead moves like the server allows: back too, a closed one only for the owner or a manager', () {
    expect(askodoxCrmStageMoves('new', canReopen: false), ['contacted', 'quoted', 'negotiation', 'won', 'lost']);
    expect(askodoxCrmStageMoves('contacted', canReopen: false), ['new', 'quoted', 'negotiation', 'won', 'lost']);
    expect(askodoxCrmStageMoves('quoted', canReopen: false), ['contacted', 'negotiation', 'won', 'lost']);
    expect(askodoxCrmStageMoves('won', canReopen: false), isEmpty);
    expect(askodoxCrmStageMoves('lost', canReopen: true), askodoxCrmOpenStages);
    expect(askodoxCrmCanReopen({'my_role': 'manager'}), isTrue);
    expect(askodoxCrmCanReopen({'my_role': 'cashier'}), isFalse);
  });

  testWidgets('customer history shows the real bills, dues and open complaints', (tester) async {
    final api = _Api((method, path, body) => {
          'customer': {'id': 'c1', 'name': 'Suresh', 'phone': '9123456780'},
          'summary': {'bills': 2, 'billed_paise': 3000000, 'due_paise': 150000, 'open_leads': 1, 'open_complaints': 1},
          'invoices': [
            {'id': 'i1', 'doc_kind': 'invoice', 'number': 'LF/2627/000001', 'total_paise': 2500000, 'local_date': '2026-10-20',
              'status': 'issued'},
          ],
          'leads': [], 'complaints': [{'id': 'k1', 'subject': 'Leg loose', 'status': 'open'}],
          'timeline': [
            {'text': 'Complaint: Leg loose', 'kind': 'complaint', 'at': '2026-10-21T10:00:00+05:30'},
          ],
        });
    // The old CRM customer page is gone (tester advice 25): the 3-step page shows the same, with the timeline.
    await _pump(tester, api, const AskodoxCrmCustomerStepsScreen(businessId: 'b1', customerId: 'c1'));
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.textContaining('LF/2627/000001'), findsOneWidget);
    expect(find.text('Leg loose'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCrmCustomerStepsTimeline-0')), findsOneWidget);
    expect(find.text('Complaint: Leg loose'), findsOneWidget);
    expect(api.calls.keys, contains('GET /api/pos/businesses/b1/crm/customers/c1/history'));
  });
}

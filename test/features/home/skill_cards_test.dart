import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/fast_bill/money_said.dart' show askodoxMoneySaidProvider;
import 'package:podx/features/camera_work/camera_work_screen.dart';
import 'package:podx/features/home/presentation/chat_confirm_row.dart';
import 'package:podx/features/home/presentation/skill_cards.dart';
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:podx/features/notices/notice_repository.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/said_answers.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/in_app_assistant_service.dart' show askodoxWorkNow;
import 'package:podx/services/media_picker.dart';

/// Agents instead of pages (design section 13). Made-up shop data only.
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The camera cards' shop: eggs by the piece, chicken by weight, one job the camera found.
class _CamRepo extends _Repo {
  final counted = <String>[], closedWork = <String>[], looked = <String>[];
  Map<String, List<String>>? given;
  bool camera = true;
  @override
  Future<AskodoxJson> deskMenu(String biz) async => {
        'items': [
          {'id': 'p1', 'name': 'Eggs', 'unit': 'pcs'},
          {'id': 'p2', 'name': 'Chicken', 'unit': 'kg'},
        ],
      };
  @override
  Future<AskodoxJson> cameraJobsWhere(String id, String q) async {
    looked.add(q);
    return {
      'found': [
        {'name': 'Eggs', 'en': 'Eggs: 40 pcs in stock', 'te': 'Eggs: 40'},
      ],
      'none_en': 'No item', 'none_te': 'x',
    };
  }

  @override
  Future<AskodoxJson> photoCountRead(AskodoxJson photo) async => {
        'points': [
          [100, 100],
          [500, 500],
          [900, 900],
        ],
      };
  @override
  Future<AskodoxJson> stockFromCount(String id, String productId, double seen, {bool save = false}) async {
    if (save) counted.add('$productId ${seen.round()}');
    return {'stock_now': 40, 'stock_new': seen, 'billed_waiting': 0};
  }

  AskodoxJson get _view => {
        'boss': true, 'on': false, 'has_camera': camera, 'has_staff': true,
        'items': [
          if (camera) {'id': 7, 'job': 'stock', 'kind': 'rack_empty', 'en': 'Rack is empty', 'te': 'x', 'status': closedWork.isEmpty ? 'open' : 'done', 'red': false, 'opened_at': '2026-12-24T05:00:00+00:00'},
        ],
        'totals': {'made': camera ? 1 : 0, 'open': closedWork.isEmpty && camera ? 1 : 0},
        'jobs': [
          {'key': 'bill', 'en': 'Billing', 'te': 'x'},
          {'key': 'stock', 'en': 'Racks', 'te': 'x'},
        ],
        'offered': ['bill', 'stock'],
        'people': [
          {'id': 'm1', 'label': 'Sujatha', 'role': 'cashier', 'last4': '2222', 'jobs': <String>[], 'suggest': ['bill'], 'can_change': true, 'signed_in': true},
        ],
      };
  @override
  Future<AskodoxJson> cameraJobs(String id) async => _view;
  @override
  Future<AskodoxJson> cameraJobsMark(String id, String item, String what) async {
    closedWork.add('$item $what');
    return _view;
  }

  @override
  Future<AskodoxJson> cameraJobsAssign(String id, String answer, Map<String, List<String>> members) async {
    given = members;
    return _view;
  }
}

class _Photo implements AskodoxMediaPicker {
  @override
  Future<List<ChatAttachment>> pick(String source) async =>
      [ChatAttachment(name: 'shelf.jpg', bytes: Uint8List.fromList(const [1, 2, 3]), mimeType: 'image/jpeg')];
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Offers implements AskodoxNoticeRepository {
  _Offers({this.people = 240});
  final int people;
  final sent = <String>[];
  final txns = <String>{};
  bool broken = false;
  @override
  Future<AskodoxNoticeAnswer> draft(String shopId, {String say = '', String again = '', String lang = 'te'}) async =>
      say.contains('?')
          ? const AskodoxNoticeAnswer(data: {'want': 'question'})
          : AskodoxNoticeAnswer(data: {
              'title': say.isEmpty ? 'Dosa 10% off' : say, 'body': 'Sai Tiffins', 'ref': 'p1', 'auto': say.isEmpty, 'audience': 'both',
              'radius_km': 3, 'people': people, 'per_day': 3, 'sent_today': 0,
            });
  @override
  Future<AskodoxNoticeAnswer> send(
      {required String title,
      required String body,
      required String audience,
      required String clientTxnId,
      String shopId = '',
      double km = 3,
      double? lat,
      double? lon,
      List<int>? image,
      String imageMime = '',
      String ref = '',
      bool auto = false,
      String lang = ''}) async {
    txns.add(clientTxnId);
    if (broken) return const AskodoxNoticeAnswer(code: 'network');
    sent.add('$shopId $title $audience auto=$auto');
    return AskodoxNoticeAnswer(data: {'people': people});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo() : super(const _NoApi(), authToken: 't');
  AskodoxJson? link;
  final linkSaves = <AskodoxJson>[];
  @override
  Future<AskodoxJson> shopLink(String id) async =>
      {'link': link, 'suggested_slug': 'sai-tiffins', 'can_change': true, 'whatsapp_default': '9000000001', 'shop': {'name': 'Sai Tiffins'}};
  @override
  Future<AskodoxJson> saveShopLink(String id, AskodoxJson body) async {
    linkSaves.add(body);
    return {'link': {'slug': body['slug'], 'url': 'https://askodox.com/s/${body['slug']}', 'enabled': true}};
  }

  final postDrafts = <String>[], posts = <String>[];
  @override
  Future<AskodoxJson> shopPostDraft(String id, {String say = '', String lang = 'te', bool again = false}) async {
    if (id == 'broken') throw const AskodoxPosException('failed');
    postDrafts.add('$say|$again');
    return {'caption': 'Happy New Year', 'shop': 'Sai Tiffins',
      'image_base64': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='};
  }

  @override
  Future<AskodoxJson> createShopPost(String id, String caption, String imageBase64) async {
    expect(base64Decode(imageBase64), isNotEmpty);
    posts.add(caption);
    return const {};
  }

  final added = <String>[];
  final skipped = <String>[];
  @override
  Future<List<AskodoxJson>> customers(String id, {String q = ''}) async => [
        {'id': 'c1', 'name': 'Lakshmi', 'phone': '9000000002', 'balance_paise': 18000},
      ];
  @override
  Future<List<AskodoxJson>> customerSuggestions(String id) async => [
        {'phone': '9000000003', 'name': 'Anil', 'times': 3},
      ];
  @override
  Future<AskodoxJson> addCustomer(String id, AskodoxJson body) async {
    added.add('${body['name']} ${body['phone']}');
    return {'id': 'c9'};
  }

  @override
  Future<AskodoxJson> skipCustomerSuggestion(String id, String phone) async {
    skipped.add(phone);
    return {};
  }

  final asked = <String>[];
  @override
  Future<AskodoxJson> billHistory(String biz, {String from = '', String to = '', bool due = false, String q = '', String customer = '', bool sums = false}) async {
    asked.add('$from|$to|$due|$q|$customer');
    return {
      'bills': [
        {'id': 'i2', 'number': 'A/2', 'local_date': '2026-12-20', 'status': 'issued', 'total_paise': 50000, 'due_paise': 18000, 'modes': ['cash'], 'customer_name': 'Lakshmi'},
        {'id': 'i1', 'number': 'A/1', 'local_date': '2026-12-19', 'status': 'cancelled', 'total_paise': 90000, 'due_paise': 0, 'modes': <String>[], 'customer_name': ''},
      ],
      'labels': <String, Object?>{},
      'more': false,
    };
  }

  @override
  Future<AskodoxJson> invoice(String id, String invoiceId) async => {
        'lines': [
          {'name': 'Rice', 'qty_milli': 2000, 'total_paise': 50000},
        ],
      };
  @override
  Future<AskodoxJson> gstReport(String id, String from, String to) async {
    asked.add('gst $from $to');
    return {
      'b2b': {'taxable_paise': 100000, 'cgst_paise': 2500, 'sgst_paise': 2500},
      'b2c': {'taxable_paise': 200000, 'cgst_paise': 5000, 'sgst_paise': 5000},
      'by_rate': <AskodoxJson>[],
      'disclaimer': 'From your own bills.',
    };
  }

  final imported = <List<AskodoxJson>>[];
  @override
  Future<AskodoxJson> deskMenuParse(String biz, String text) async => {
        'items': [
          {'name': 'Tea', 'price_paise': 1500, 'unit': 'cup', 'exists': true, 'old_price_paise': 1200},
          {'name': 'Bun', 'price_paise': 0, 'unit': 'pcs', 'exists': false},
        ],
      };
  @override
  Future<AskodoxJson> deskMenuImport(String biz, List<AskodoxJson> items, {int rateBp = 0}) async {
    imported.add(items);
    return {'created': 1, 'updated': 1};
  }

  final marked = <String>[];
  final paidOut = <String>[];
  final months = <String>[];
  @override
  Future<AskodoxJson> attendanceToday(String biz) async => {
        'date': '2026-12-23',
        'people': [
          {'ref': '1111', 'name': 'Ravi', 'role': 'waiter', 'today': {'status': 'P'}},
          {'ref': '2222', 'name': 'Sujatha', 'role': 'cashier', 'today': null},
          {'ref': '3333', 'name': 'Kiran', 'role': 'kitchen', 'today': null},
        ],
      };
  @override
  Future<AskodoxJson> attendanceMark(String biz, String ref, String date, String status, {int otMin = 0}) async {
    marked.add('$ref $date $status');
    return {};
  }

  @override
  Future<AskodoxJson> teamSalary(String biz, {String month = ''}) async {
    months.add(month);
    return {
      'month': month,
      'people': [
        {'ref': '1111', 'name': 'Ravi', 'salary': {'set': true, 'net_paise': 900000, 'days': 30, 'base_paise': 1000000, 'advance_paise': 100000}, 'paid': null},
        {'ref': '2222', 'name': 'Sujatha', 'salary': {'set': false, 'net_paise': 0}, 'paid': null},
      ],
    };
  }

  @override
  Future<AskodoxJson> salaryPaid(String biz, String ref, String month) async {
    paidOut.add('salary $ref $month');
    return {};
  }

  @override
  Future<AskodoxJson> staffAdvance(String biz, String ref, int paise, {String note = ''}) async {
    paidOut.add('advance $ref $paise');
    return {};
  }

  List<AskodoxJson> orders = [];
  final did = <String>[];
  AskodoxJson? sentJob;
  @override
  Future<AskodoxJson> deskOrders(String biz, {String lane = 'active'}) async => {'orders': orders};
  @override
  Future<AskodoxJson> deskConfirm(String biz, String id, Map<String, bool> decisions) async {
    did.add('confirm $id $decisions');
    orders = [for (final o in orders) if (o['id'] == id) {...o, 'stage': 'preparing'} else o];
    return {};
  }

  @override
  Future<AskodoxJson> deskNotReady(String biz, String id, {int minutes = 10}) async {
    did.add('ready in $minutes');
    return {};
  }

  @override
  Future<AskodoxJson> deskReject(String biz, String id, String reason) async {
    did.add('reject $id $reason');
    orders = [for (final o in orders) if (o['id'] != id) o];
    return {};
  }

  @override
  Future<AskodoxJson> deskAdvance(String biz, String id, String stage,
      {String assignee = '', String assigneeUser = '', String courier = '', String awb = ''}) async {
    did.add('$id -> $stage');
    return {};
  }

  @override
  Future<AskodoxJson> deskBill(String biz, String id, List<AskodoxJson> payments, {String? customerId, String payFull = ''}) async {
    did.add('bill $id $payments$payFull');
    orders = [for (final o in orders) if (o['id'] != id) o];
    return {};
  }

  @override
  Future<AskodoxJson> deliveryDraft(String id, String text) async =>
      {'from': '', 'to': 'Uyyuru', 'item': 'Cake', 'fee_paise': 0, 'collect_paise': 25000, 'km': 4.5, 'minutes': 12};
  @override
  Future<AskodoxJson> deliveryCreate(String id, AskodoxJson body) async {
    sentJob = body;
    return {'id': 'd1', 'label': '#7', 'status': 'given', 'assignee_label': 'Ravi'};
  }

  final read = <String>[];
  final bought = <(String, AskodoxJson)>[];
  AskodoxPosException? refuse;
  AskodoxJson bill = const {
    'read': true,
    'supplier': {'name': 'Sri Traders', 'gstin': '', 'phone': ''},
    'supplier_id': null,
    'supplier_name': 'Sri Traders',
    'bill_no': '',
    'bill_date': '2026-12-22',
    'total_paise': 1560000,
    'lines': [
      {'name': 'Live birds', 'unit': 'kg', 'qty_milli': 130000, 'cost_paise': 12000, 'rate_bp': 0, 'new': true, 'price_paise': null, 'ask': <String>[]},
    ],
  };
  @override
  Future<AskodoxJson> purchaseBillPhoto(String id, List<AskodoxJson> images) async {
    read.add(id);
    return bill;
  }

  @override
  Future<AskodoxJson> purchaseFromPhoto(String id, AskodoxJson body) async {
    bought.add((id, body));
    final no = refuse;
    refuse = null;
    if (no != null) throw no;
    return {'created_items': 1};
  }

  final settled = <(String, String, int)>[];
  bool closedDay = false;
  AskodoxJson? closeBody;
  @override
  Future<AskodoxJson> dues(String biz) async => {
        'total_paise': 80000,
        'people': [
          {
            'name': 'Raju', 'last4': '1234', 'due_paise': 50000,
            'bills': [
              {'id': 'i2', 'number': 'A2', 'local_date': '2026-12-20', 'due_paise': 30000},
              {'id': 'i1', 'number': 'A1', 'local_date': '2026-12-10', 'due_paise': 20000},
            ],
          },
          {'name': 'Sita', 'last4': '5678', 'due_paise': 30000, 'bills': [{'id': 'i3', 'number': 'A3', 'local_date': '2026-12-11', 'due_paise': 30000}]},
        ],
      };
  @override
  Future<AskodoxJson> shopState(String biz) async => {'name': 'Test Shop'};
  @override
  Future<AskodoxJson> billSettle(String biz, String invoiceId, String pay, String txn, {int amountPaise = 0}) async {
    settled.add((invoiceId, pay, amountPaise));
    return {};
  }

  @override
  Future<AskodoxJson> day(String id, String date) async => {
        'sales_paise': 500000, 'invoices': 12,
        'payments': {'cash': {'net_paise': 300000}, 'upi': {'net_paise': 200000}},
        if (closedDay) 'closed': {'counted_cash_paise': 290000, 'difference_paise': -10000},
      };
  @override
  Future<AskodoxJson> closeDay(String id, AskodoxJson body) async {
    closeBody = body;
    closedDay = true;
    return day(id, '');
  }

  final sites = <String>[];
  final siteImported = <List<AskodoxJson>>[];
  bool verified = false;
  @override
  Future<AskodoxJson> deskMenuSite(String biz, String url) async {
    sites.add(url);
    return {
      'items': [
        {'name': 'Rice 5kg', 'price_paise': 45000, 'brand': 'Sona'},
        {'name': 'Dal', 'price_paise': 0},
      ],
      'verified': verified,
      'verify_code': 'ASKO-123',
    };
  }

  @override
  Future<AskodoxJson> deskMenuSiteImport(String biz, List<AskodoxJson> items, {int rateBp = 0}) async {
    siteImported.add(items);
    return {'created': items.length, 'updated': 0};
  }
}

Future<_Repo> _pump(WidgetTester tester, Widget card) async {
  final repo = _Repo();
  await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: card)))));
  await tester.pumpAndSettle();
  return repo;
}

/// A said word answers the card (owner 2026-12-24); the clock runs until the reply is there.
Future<String> _say(WidgetTester tester, AskodoxSaidAnswers said, String word) async {
  String? reply;
  unawaited(said.answer(askodoxBareConfirmAnswer(word)!.name, te: false).then((r) => reply = r));
  for (var i = 0; i < 30 && reply == null; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
  return reply!;
}

void main() {
  testWidgets('said yes = the tap: refused while a rate is missing, saved after it, told in the words of the card', (tester) async {
    final said = AskodoxSaidAnswers();
    final repo = await _pump(tester,
        AskodoxSaidScope(answers: said, child: AskodoxItemsSkillCard(businessId: 'b1', said: 'tea 15, bun', onDone: said.done)));
    expect(said.open, isTrue);
    expect(await _say(tester, said, 'అవును'), contains('card above')); // never "done" when nothing was saved
    expect(repo.imported, isEmpty);
    await tester.enterText(find.byKey(const Key('askodoxSkillItemsPrice-1')), '10');
    await tester.pump();
    final line = await _say(tester, said, 'సరే');
    expect(repo.imported, hasLength(1));
    expect(find.text(line), findsOneWidget);
    expect(said.open, isFalse, reason: 'a second yes has nothing to answer');
  });

  testWidgets('said change opens the edit, said no saves nothing', (tester) async {
    final said = AskodoxSaidAnswers();
    final repo = await _pump(tester,
        AskodoxSaidScope(answers: said, child: AskodoxItemsSkillCard(businessId: 'b1', said: 'tea 15', onDone: said.done)));
    for (var i = 0; i < 2; i++) {
      await _say(tester, said, 'సరిచెయ్యి'); // said again: the open edit never closes
      expect(find.byKey(const Key('askodoxSkillItemsPrice-0')), findsOneWidget);
    }
    await _say(tester, said, 'వద్దు');
    expect(repo.imported, isEmpty);
    expect(said.open, isFalse);
  });

  testWidgets('a card that has no code of its own for it closes the day by a said yes', (tester) async {
    final said = AskodoxSaidAnswers();
    final repo = await _pump(
        tester, AskodoxSaidScope(answers: said, child: AskodoxDaySkillCard(businessId: 'b1', onDone: said.done)));
    expect(said.open, isTrue);
    await _say(tester, said, 'avunu');
    expect(repo.closeBody, isNotNull);
  });

  test('short everyday words are the three answers, longer talk is not', () {
    for (final w in ['అవును', 'ఆ', 'సరే', 'అవునండి']) {
      expect(askodoxBareConfirmAnswer(w), AskodoxConfirmAnswer.yes, reason: w);
    }
    for (final w in ['కాదు', 'వద్దు', 'లేదు', 'వద్దండి']) {
      expect(askodoxBareConfirmAnswer(w), AskodoxConfirmAnswer.no, reason: w);
    }
    expect(askodoxBareConfirmAnswer('అవును రవి బాకీ కూడా చూపించు'), isNull);
  });

  test('price words: all up / down by percent or rupees, else item by item', () {
    expect(askodoxBulkPriceWords('అన్నీ 10% పెంచు'), (mode: 'up_percent', value: 10));
    expect(askodoxBulkPriceWords('all items down 5 percent'), (mode: 'down_percent', value: 5));
    expect(askodoxBulkPriceWords('అన్నిటికీ 2 రూపాయలు తగ్గించు'), (mode: 'down_rupees', value: 2));
    expect(askodoxBulkPriceWords('టీ 15, కాఫీ 20'), isNull);
    expect(askodoxBulkPriceWords('tea 15 rupees'), isNull); // one item, not all
  });

  test('every tile with a card names a key that has a card', () {
    for (final key in askodoxSkillOfPage.values) {
      expect(askodoxSkillCardKeys, contains(key));
    }
  });

  test('a page the shop talk opens is a card when its work has one', () {
    expect(askodoxSkillOfHubPage['money.dues'], 'shop_dues'); // owner's phone 2026-12-23: the old dues page opened
    expect(askodoxSkillCardKeys.containsAll(askodoxSkillOfHubPage.values), isTrue);
    expect(askodoxSkillCardKeys.containsAll(askodoxSkillOfPage.values), isTrue);
    expect(askodoxSkillOfHubPage['staff.checkin'], isNull); // the live face check stays on its own page
  });

  testWidgets('staff without the permission get one honest line, no card', (tester) async {
    await _pump(
        tester,
        askodoxSkillCard(
            const AskodoxSkillCardSpec(key: 'shop_items', business: {'id': 'b1', 'role': 'waiter', 'permissions': ['sell']}),
            te: false));
    expect(find.byKey(const Key('askodoxSkillCardNoPerm-shop_items')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillItems')), findsNothing);
  });

  testWidgets('items: new vs price change shown; a missing rate is asked before anything is saved', (tester) async {
    final repo = await _pump(tester, const AskodoxItemsSkillCard(businessId: 'b1', said: 'tea 15, bun'));
    expect(find.textContaining('Price changes'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillItemsYes')));
    await tester.pumpAndSettle();
    expect(repo.imported, isEmpty);
    expect(find.byKey(const Key('askodoxSkillItemsLine')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxSkillItemsPrice-1')), '10');
    await tester.tap(find.byKey(const Key('askodoxSkillItemsYes')));
    await tester.pumpAndSettle();
    expect(repo.imported.single.map((i) => i['price_paise']), [1500, 1000]);
    expect(find.byKey(const Key('askodoxSkillItemsDone')), findsOneWidget);
  });

  testWidgets('items: No saves nothing', (tester) async {
    final repo = await _pump(tester, const AskodoxItemsSkillCard(businessId: 'b1', said: 'tea 15'));
    await tester.tap(find.byKey(const Key('askodoxSkillItemsNo')));
    await tester.pumpAndSettle();
    expect(repo.imported, isEmpty);
    expect(find.text('Okay, nothing was added.'), findsOneWidget);
  });

  test('a website link is found in the said words', () {
    expect(askodoxLinkInWords('మా సైట్ myshop.in నుంచి పెట్టు'), 'https://myshop.in');
    expect(askodoxLinkInWords('items from https://shop.example.com/menu.'), 'https://shop.example.com/menu');
    expect(askodoxLinkInWords('టీ 15, కాఫీ 20'), '');
  });

  testWidgets('catalogue: a website is read from the words, saved only after it is shown to be the shop own', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
                    child: AskodoxCatalogSkillCard(businessId: 'b1', start: 'site', said: 'items from myshop.in'))))));
    await tester.pumpAndSettle();
    expect(repo.sites, ['https://myshop.in']);
    expect(find.byKey(const Key('askodoxSkillCatalogProve')), findsOneWidget);
    expect(find.text('ASKO-123'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogYes')));
    await tester.pumpAndSettle();
    expect(repo.siteImported, isEmpty);
    repo.verified = true;
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogRecheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSkillCatalogProve')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogYes')));
    await tester.pumpAndSettle();
    // The item without a rate is left out, never saved at zero.
    expect(repo.siteImported.single.map((i) => i['name']), ['Rice 5kg']);
    expect(find.byKey(const Key('askodoxSkillCatalogDone')), findsOneWidget);
  });

  testWidgets('catalogue: no link and no chat video = the four ways to show items, nothing read', (tester) async {
    final repo = await _pump(tester, const AskodoxCatalogSkillCard(businessId: 'b1'));
    for (final k in ['Photo', 'Shelf', 'Video', 'Site']) {
      expect(find.byKey(Key('askodoxSkillCatalog$k')), findsOneWidget);
    }
    expect(repo.sites, isEmpty);
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogSite')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSkillCatalogLink')), findsOneWidget);
  });

  test('dues: a said name picks one person; an amount over the due is never guessed', () {
    final people = [
      {'name': 'Raju Kumar', 'due_paise': 50000},
      {'name': 'Sita', 'due_paise': 30000},
    ];
    final pick = askodoxDuePick(people, 'రాజు raju 200 ఇచ్చాడు');
    expect(pick?.person['name'], 'Raju Kumar');
    expect(pick?.paise, 20000);
    expect(askodoxDuePick(people, 'sita 900')?.paise, isNull);
    expect(askodoxDuePick(people, '500 ఇచ్చారు'), isNull);
  });

  testWidgets('dues: the said person and amount, yes writes it on the oldest bill first', (tester) async {
    final repo = await _pump(tester, const AskodoxDuesSkillCard(businessId: 'b1', said: 'raju 250 upi'));
    expect(find.byKey(const Key('askodoxSkillDuesShown')), findsOneWidget);
    expect(find.text('₹250'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillDuesYes')));
    await tester.pumpAndSettle();
    expect(repo.settled, [('i1', 'upi', 20000), ('i2', 'upi', 5000)]);
    expect(find.byKey(const Key('askodoxSkillDuesDone')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillDuesReceipt')), findsOneWidget);
  });

  testWidgets('dues: no name = the list of who owes; No writes nothing', (tester) async {
    final repo = await _pump(tester, const AskodoxDuesSkillCard(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxSkillDuesTotal')), findsOneWidget);
    await tester.tap(find.text('Sita  ·  ₹300'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxSkillDuesNo')));
    await tester.pumpAndSettle();
    expect(repo.settled, isEmpty);
  });

  testWidgets('day: the drawer cash is filled from the cash sales; yes closes with that count', (tester) async {
    final repo = await _pump(tester, const AskodoxDaySkillCard(businessId: 'b1'));
    expect(find.text('₹3,000'), findsWidgets);
    expect(find.byKey(const Key('askodoxSkillDayDiff')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxSkillDayEdit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSkillDayCounted')), '2900');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSkillDayDiff')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillDayYes')));
    await tester.pumpAndSettle();
    expect(repo.closeBody?['counted_cash_paise'], 290000);
    expect(find.byKey(const Key('askodoxSkillDaySend')), findsOneWidget);
  });

  test('dues: names match in any script; as many fits = the list', () {
    final people = [
      {'name': 'Raju', 'due_paise': 50000},
      {'name': 'Raja', 'due_paise': 40000},
      {'name': 'Venkat Rao', 'due_paise': 30000},
      {'name': 'Seetha', 'due_paise': 20000},
      {'name': 'మూర్తి', 'due_paise': 10000},
    ];
    String? who(String said) => askodoxDuePick(people, said)?.person['name'] as String?;
    expect(who('రాజు 250 ఇచ్చాడు'), 'Raju');
    expect(who('రాజా 250'), 'Raja');
    expect(who('వెంకట్ 100 ఇచ్చాడు'), 'Venkat Rao');
    expect(who('సీత కట్టింది'), 'Seetha');
    expect(who('murthy paid'), 'మూర్తి');
    expect(askodoxDuePick([...people, {'name': 'Raju', 'due_paise': 1000}], 'రాజు 250'), isNull);
    expect(askodoxDuePick([{'name': 'K Raju', 'due_paise': 1000}], 'kittu 5'), isNull); // an initial is not a name
  });

  test('orders: the next step of each stage', () {
    String step(String kind, String stage, [AskodoxJson more = const {}]) {
      final s = askodoxOrderStep({'kind': kind, 'stage': stage, 'due_paise': 1000, ...more});
      return '${s.kind} ${s.stage}'.trim();
    }

    expect(step('takeaway', 'placed'), 'accept accepted');
    expect(step('takeaway', 'preparing'), 'ready ready');
    expect(step('takeaway', 'ready'), 'money handed');
    expect(step('dine_in', 'ready'), 'served served');
    expect(step('dine_in', 'served'), 'money');
    expect(step('dine_in', 'served', {'due_paise': 0}), 'none');
    expect(step('delivery', 'preparing'), 'ride');
    expect(step('delivery', 'ready', {'track': {'url': 'x'}}), 'page');
    expect(step('delivery', 'ready', {'assignee': 'Ravi'}), 'out out_for_delivery');
    expect(step('delivery', 'out_for_delivery'), 'money delivered');
    expect(step('takeaway', 'placed', {'print': {}}), 'page');
  });

  AskodoxJson order(String id, String stage, {String at = '1', String notes = ''}) => {
        'id': id, 'kind': 'takeaway', 'stage': stage, 'placed_at': at, 'notes': notes, 'estimate_paise': 12000, 'due_paise': 12000,
        'items': [
          {'product_id': 'p1', 'name': 'Tea', 'qty': 2},
          {'product_id': 'p2', 'name': 'Bun', 'qty': 1},
        ],
      };

  test('orders: new ones first, oldest first; a said token comes before all', () {
    final all = [order('b', 'placed', at: '3'), order('a', 'ready', at: '1', notes: 'Token 5. x'), order('c', 'placed', at: '2')];
    expect(askodoxOrdersToAsk(all).map((o) => o['id']), ['c', 'b', 'a']);
    expect(askodoxOrdersToAsk(all, said: 'టోకెన్ 5 రెడీ').first['id'], 'a');
    expect(askodoxOrdersToAsk(all, skipped: {'c:placed'}).first['id'], 'b');
  });

  Future<_Repo> pumpOrders(WidgetTester tester, List<AskodoxJson> orders) async {
    final repo = _Repo()..orders = orders;
    await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPosRepositoryProvider.overrideWithValue(repo),
          askodoxMoneySaidProvider.overrideWithValue(({int cash = 0, int online = 0}) {}),
        ],
        child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: AskodoxOrdersSkillCard(businessId: 'b1'))))));
    await tester.pumpAndSettle();
    return repo;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('orders: yes takes it with the shown minutes; a finished item is left out', (tester) async {
    final repo = await pumpOrders(tester, [order('o1', 'placed')]);
    await tap(tester, 'askodoxSkillOrdersEdit');
    await tap(tester, 'askodoxSkillOrdersItem-p2');
    await tap(tester, 'askodoxSkillOrdersMin-20');
    await tap(tester, 'askodoxSkillOrdersYes');
    expect(repo.did, ['confirm o1 {p1: true, p2: false}', 'ready in 20']);
  });

  testWidgets('orders: No on a new order refuses only after a reason; later refuses nothing', (tester) async {
    final repo = await pumpOrders(tester, [order('o1', 'placed', at: '1'), order('o2', 'placed', at: '2')]);
    await tap(tester, 'askodoxSkillOrdersNo');
    expect(repo.did, isEmpty);
    await tap(tester, 'askodoxSkillOrdersLater');
    expect(repo.did, isEmpty);
    expect(find.byKey(const Key('askodoxSkillOrdersOrder-o2')), findsOneWidget);
    await tap(tester, 'askodoxSkillOrdersNo');
    await tap(tester, 'askodoxSkillOrdersWhy-closed');
    expect(repo.did, ['reject o2 The shop is closed']);
  });

  testWidgets('orders: given and paid in one yes, by the way that was picked', (tester) async {
    final repo = await pumpOrders(tester, [order('o1', 'ready')]);
    await tap(tester, 'askodoxSkillOrdersEdit');
    await tap(tester, 'askodoxSkillOrdersWay-upi');
    await tap(tester, 'askodoxSkillOrdersYes');
    expect(repo.did, ['o1 -> handed', 'bill o1 []upi']);
    expect(find.byKey(const Key('askodoxSkillOrdersNone')), findsOneWidget);
  });

  testWidgets('send: the line is read, yes asks the free people, the card says who goes', (tester) async {
    final repo = await _pump(tester, const AskodoxSendSkillCard(businessId: 'b1', said: 'cake to Uyyuru, take 250'));
    expect(find.text('Uyyuru'), findsOneWidget);
    expect(find.text('₹250'), findsOneWidget);
    expect(repo.sentJob, isNull);
    await tap(tester, 'askodoxSkillSendYes');
    expect(repo.sentJob?['ask'], 'auto');
    expect(repo.sentJob?['collect_paise'], 25000);
    expect(find.textContaining('Ravi'), findsOneWidget);
  });

  // ---- a bill the shop bought goods with (owner 2026-12-22) ----

  const chicken = <String, Object?>{'id': 'c1', 'name': 'Ravi Chicken & Mutton', 'role': 'owner'};
  const tea = <String, Object?>{'id': 't1', 'name': 'Sai Tea Point', 'role': 'owner'};

  test('the shop named in the words is found in any script; unclear = null', () {
    expect(askodoxShopNamed([tea, chicken], 'నా చికెన్ అండ్ మటన్ షాప్ పేజీలో అప్‌లోడ్ చేయండి')?['id'], 'c1');
    expect(askodoxShopNamed([tea, chicken], 'upload it in my shop page'), isNull);
    expect(askodoxShopNamed([chicken, {...chicken, 'id': 'c2'}], 'chicken shop'), isNull);
  });

  test('a slip number comes from the photo: same photo = same number', () {
    final a = askodoxSlipNo([1, 2, 3], '2026-12-22');
    expect(a, startsWith('SLIP-2212-'));
    expect(askodoxSlipNo([1, 2, 3], '2026-12-22'), a);
    expect(askodoxSlipNo([1, 2, 4], '2026-12-22'), isNot(a));
  });

  Future<(_Repo, AskodoxSkillCardSlot)> purchase(WidgetTester tester,
      {bool photo = true, AskodoxJson? bill, AskodoxSkillCardSlot? kept}) async {
    final repo = _Repo();
    if (bill != null) repo.bill = bill;
    final slot = kept ?? AskodoxSkillCardSlot();
    await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPosRepositoryProvider.overrideWithValue(repo),
          askodoxMyShopsProvider.overrideWith((ref) async => const [chicken, tea]),
          if (photo)
            askodoxCameraWorkPhotoProvider.overrideWith((ref) =>
                AskodoxCameraWorkPhoto(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/jpeg', at: DateTime.now())),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
                    child: askodoxSkillCard(AskodoxSkillCardSpec(key: 'shop_purchase_bill', business: chicken, slot: slot),
                        te: false))))));
    await tester.pumpAndSettle();
    return (repo, slot);
  }

  testWidgets('purchase bill: the chat photo is read by itself; yes enters it in that shop', (tester) async {
    final (repo, _) = await purchase(tester);
    expect(repo.read, ['c1']);
    expect(find.text('Sri Traders'), findsOneWidget);
    expect(find.text('₹15600'), findsWidgets);
    expect(repo.bought, isEmpty);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    final (shop, body) = repo.bought.single;
    expect(shop, 'c1');
    expect(body['supplier_bill_no'], askodoxSlipNo([1, 2, 3], '2026-12-22'));
    expect((body['lines']! as List).single['qty_milli'], 130000);
    expect(find.byKey(const Key('askodoxSkillPurchaseDone')), findsOneWidget);
  });

  testWidgets('purchase bill: a said yes enters it, a said no saves nothing', (tester) async {
    final (repo, slot) = await purchase(tester);
    final done = slot.answer!(AskodoxConfirmAnswer.yes);
    await tester.pumpAndSettle();
    expect(await done, contains('Ravi Chicken & Mutton'));
    expect(repo.bought, hasLength(1));
    expect(slot.answer, isNull);
  });

  testWidgets('purchase bill: No saves nothing', (tester) async {
    final (repo, _) = await purchase(tester);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseNo')));
    await tester.pumpAndSettle();
    expect(repo.bought, isEmpty);
    expect(find.text('Okay, nothing was entered.'), findsOneWidget);
  });

  testWidgets('purchase bill: another shop is one tap, read again for that shop', (tester) async {
    final (repo, _) = await purchase(tester);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseShop-t1')));
    await tester.pumpAndSettle();
    expect(repo.read, ['c1', 't1']);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(repo.bought.single.$1, 't1');
  });

  testWidgets('purchase bill: a missing price is asked in the card before anything is saved', (tester) async {
    final (repo, _) = await purchase(tester, bill: const {
      'read': true,
      'supplier_name': '',
      'bill_no': '12',
      'lines': [
        {'name': 'Live birds', 'unit': 'kg', 'qty_milli': 5000, 'cost_paise': null, 'new': true},
      ],
    });
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(repo.bought, isEmpty);
    await tester.enterText(find.byKey(const Key('askodoxSkillPurchaseSupplier')), 'Balu');
    await tester.enterText(find.byKey(const Key('askodoxSkillPurchaseCost-0')), '120');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    final body = repo.bought.single.$2;
    expect((body['supplier']! as Map)['name'], 'Balu');
    expect((body['lines']! as List).single['cost_paise'], 12000);
  });

  testWidgets('purchase bill: a printed total that differs is asked once, then saved with the rows', (tester) async {
    final (repo, _) = await purchase(tester);
    repo.refuse = const AskodoxPosException('conflict', 'x', 'total_mismatch');
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(find.textContaining('the bill says'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(repo.bought.last.$2.containsKey('supplier_total_paise'), isFalse);
    expect(repo.bought.first.$2['client_txn_id'], isNot(repo.bought.last.$2['client_txn_id']));
  });

  testWidgets('purchase bill: drawn again by the chat, a refused bill stays refused and an edit stays', (tester) async {
    final (_, slot) = await purchase(tester);
    await slot.answer!(AskodoxConfirmAnswer.edit);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSkillPurchaseQty-0')), '125');
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    final (again, _) = await purchase(tester, kept: slot);
    expect(again.read, isEmpty);
    expect(find.text('125'), findsOneWidget);
    final no = slot.answer!(AskodoxConfirmAnswer.no);
    await tester.pumpAndSettle();
    expect(await no, 'Okay, nothing was entered.');
    await tester.pumpWidget(const SizedBox());
    final (third, _) = await purchase(tester, kept: slot);
    expect(third.read, isEmpty);
    expect(slot.answer, isNull);
    expect(find.byKey(const Key('askodoxSkillPurchaseDone')), findsOneWidget);
  });

  testWidgets('purchase bill: a written quantity that differs is asked once', (tester) async {
    final (repo, _) = await purchase(tester);
    await tester.pumpWidget(const SizedBox());
    final (other, _) = await purchase(tester, bill: {...repo.bill, 'total_qty_milli': 120000});
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(other.bought, isEmpty);
    expect(find.textContaining('120 kg in total'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(other.bought, hasLength(1));
  });

  testWidgets('purchase bill: no photo yet = the card asks for it', (tester) async {
    final (repo, slot) = await purchase(tester, photo: false);
    expect(repo.read, isEmpty);
    expect(slot.answer, isNull);
    expect(find.byKey(const Key('askodoxSkillPurchaseCamera')), findsOneWidget);
  });

  test('attendance said in one line, any script; nobody is guessed', () {
    final people = [
      {'ref': '1', 'name': 'Ravi'},
      {'ref': '2', 'name': 'Sujatha'},
      {'ref': '3', 'name': 'Kiran'},
    ];
    Map<String, String> said(String w) => askodoxSaidAttendance(people, w);
    expect(said('రవి, సుజాత వచ్చారు, కిరణ్ రాలేదు'), {'1': 'P', '2': 'P', '3': 'A'});
    expect(said('ravi came kiran did not come'), {'1': 'P', '3': 'A'});
    expect(said('అందరూ వచ్చారు, కిరణ్ రాలేదు'), {'1': 'P', '2': 'P', '3': 'A'});
    expect(said('కిరణ్ తప్ప అందరూ వచ్చారు'), {'1': 'P', '2': 'P', '3': 'A'});
    expect(said('everyone came except Kiran'), {'1': 'P', '2': 'P', '3': 'A'});
    expect(said('సుజాత సగం రోజు వచ్చింది'), {'2': 'half'});
    expect(said('సుజాత హాజరు వేయి'), {'2': 'P'});
    expect(said('absent: Ravi, Kiran'), {'1': 'A', '3': 'A'});
    expect(said('ఈ రోజు హాజరు చూపించు'), isEmpty);
    final two = [
      {'ref': '1', 'name': 'Ravi Kumar'},
      {'ref': '2', 'name': 'Ravi Teja'},
    ];
    expect(askodoxSaidAttendance(two, 'రవి వచ్చాడు'), isEmpty);
    expect(askodoxSaidAttendance(two, 'రవి కుమార్ వచ్చాడు'), {'1': 'P'});
  });

  test('salary or advance from the words', () {
    final people = [
      {'ref': '1', 'name': 'Ravi'},
      {'ref': '2', 'name': 'Sujatha'},
    ];
    final a = askodoxSaidPay(people, 'రవికి 2000 అడ్వాన్స్ ఇచ్చాను');
    expect((a?.person['ref'], a?.advance, a?.paise), ('1', true, 200000));
    final b = askodoxSaidPay(people, 'సుజాత జీతం ఇచ్చేశాను');
    expect((b?.person['ref'], b?.advance, b?.paise), ('2', false, null));
    expect(askodoxSaidPay(people, 'జీతాలు చూపించు'), isNull);
  });

  testWidgets('attendance: yes writes only what is new', (tester) async {
    final repo = await _pump(tester, const AskodoxAttendanceSkillCard(businessId: 'b1', said: 'అందరూ వచ్చారు, కిరణ్ రాలేదు'));
    expect(repo.marked, isEmpty);
    await tap(tester, 'askodoxSkillAttendanceYes');
    expect(repo.marked, ['2222 2026-12-23 P', '3333 2026-12-23 A']); // Ravi's own check-in stays
    expect(find.byKey(const Key('askodoxSkillAttendanceDone')), findsOneWidget);
  });

  testWidgets('attendance: nothing said = the choices on each row; No writes nothing', (tester) async {
    final repo = await _pump(tester, const AskodoxAttendanceSkillCard(businessId: 'b1'));
    await tap(tester, 'askodoxSkillAttendanceMark-3333-leave');
    await tap(tester, 'askodoxSkillAttendanceNo');
    expect(repo.marked, isEmpty);
  });

  testWidgets('salary: till the 10th it is last month; yes writes it as given', (tester) async {
    final repo = await _pump(tester, AskodoxSalarySkillCard(businessId: 'b1', said: 'రవి జీతం ఇచ్చాను', today: DateTime(2027, 1, 3)));
    expect(find.text('₹9,000'), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillSalaryEarly')), findsNothing);
    await tap(tester, 'askodoxSkillSalaryYes');
    expect(repo.paidOut, ['salary 1111 2026-12']);
  });

  testWidgets('salary: the middle of a month is said; an advance is its own amount', (tester) async {
    final repo = await _pump(tester, AskodoxSalarySkillCard(businessId: 'b1', said: 'ravi salary', today: DateTime(2026, 12, 23)));
    expect(repo.months.first, '2026-12');
    expect(find.byKey(const Key('askodoxSkillSalaryEarly')), findsOneWidget);
    await tap(tester, 'askodoxSkillSalaryEdit');
    await tap(tester, 'askodoxSkillSalaryKind-advance');
    await tap(tester, 'askodoxSkillSalaryYes');
    expect(repo.paidOut, isEmpty); // no amount yet
    await tester.enterText(find.byKey(const Key('askodoxSkillSalaryAmount')), '500');
    await tap(tester, 'askodoxSkillSalaryYes');
    expect(repo.paidOut, ['advance 1111 50000']);
  });

  Future<(_Offers, _Repo)> marketing(WidgetTester tester, Widget card, {_Offers? offers}) async {
    final repo = _Repo(), notices = offers ?? _Offers();
    await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPosRepositoryProvider.overrideWithValue(repo),
          askodoxNoticeRepositoryProvider.overrideWithValue(notices),
        ],
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: card)))));
    await tester.pumpAndSettle();
    return (notices, repo);
  }

  test('a post subject and a customer from the words', () {
    expect(askodoxCardSubject('ఈ రోజు పోస్ట్ చూపించు'), '');
    expect(askodoxCardSubject('సంక్రాంతి శుభాకాంక్షలు పోస్ట్ పెట్టు'), 'సంక్రాంతి శుభాకాంక్షలు');
    expect(askodoxCardSubject('make a post for Sunday sale'), 'Sunday sale');
    expect(askodoxSaidCustomer('రవి 98765 43210 కస్టమర్ గా చేర్చు'), (name: 'రవి', phone: '9876543210'));
    expect(askodoxSaidCustomer('add customer Ravi Kumar +91 9876543210'), (name: 'Ravi Kumar', phone: '9876543210'));
    expect(askodoxSaidCustomer('కస్టమర్ల లిస్ట్ చూపించు'), (name: '', phone: ''));
  });

  testWidgets('offer: nothing goes before yes; a broken network never sends it twice', (tester) async {
    final (offers, _) = await marketing(tester, const AskodoxOfferSkillCard(businessId: 'b1', said: 'can I send?'));
    expect(find.text('Dosa 10% off'), findsOneWidget); // a question names no offer: the shop's own best one
    expect(offers.sent, isEmpty);
    offers.broken = true;
    await tap(tester, 'askodoxSkillOfferYes');
    offers.broken = false;
    await tap(tester, 'askodoxSkillOfferYes');
    expect(offers.sent, ['b1 Dosa 10% off both auto=true']);
    expect(offers.txns.length, 1);
    expect(find.byKey(const Key('askodoxSkillOfferDone')), findsOneWidget);
  });

  testWidgets('offer: changed words are the owner own; No sends nothing', (tester) async {
    final (offers, _) = await marketing(tester, const AskodoxOfferSkillCard(businessId: 'b1'));
    await tap(tester, 'askodoxSkillOfferEdit');
    await tester.enterText(find.byKey(const Key('askodoxSkillOfferTitle')), 'Vada free');
    await tap(tester, 'askodoxSkillOfferYes');
    expect(offers.sent, ['b1 Vada free both auto=false']);
    final (none, _) = await marketing(tester, const AskodoxOfferSkillCard(key: Key('two'), businessId: 'b1'));
    await tap(tester, 'askodoxSkillOfferNo');
    expect(none.sent, isEmpty);
  });

  testWidgets('offer: nobody to reach is said before any tap', (tester) async {
    await marketing(tester, const AskodoxOfferSkillCard(businessId: 'b1'), offers: _Offers(people: 0));
    expect(find.byKey(const Key('askodoxSkillOfferYes')), findsNothing);
    expect(find.byKey(const Key('askodoxSkillOfferLink')), findsOneWidget);
  });

  testWidgets('link: made with one yes, the number shown first; Change gives another name', (tester) async {
    final (_, repo) = await marketing(tester, const AskodoxLinkSkillCard(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxSkillLinkNumber')), findsOneWidget);
    expect(repo.linkSaves, isEmpty);
    await tap(tester, 'askodoxSkillLinkEdit');
    await tester.enterText(find.byKey(const Key('askodoxSkillLinkName')), 'Sai Hotel');
    await tap(tester, 'askodoxSkillLinkYes');
    expect(repo.linkSaves, [{'slug': 'sai-hotel'}]);
    expect(find.byKey(const Key('askodoxSkillLinkCopy')), findsOneWidget);
  });

  testWidgets('customers: a said one is saved on yes only; a known number is not added again', (tester) async {
    final (_, repo) = await marketing(tester, const AskodoxCustomersSkillCard(businessId: 'b1', said: 'రవి 9876543210 చేర్చు'));
    expect(repo.added, isEmpty);
    await tap(tester, 'askodoxSkillCustomersYes');
    expect(repo.added, ['రవి 9876543210']);
    final (_, again) = await marketing(tester, const AskodoxCustomersSkillCard(key: Key('two'), businessId: 'b1', said: 'Lakshmi 9000000002 add'));
    expect(find.byKey(const Key('askodoxSkillCustomersFound-c1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillCustomersYes')), findsNothing);
    expect(again.added, isEmpty);
  });

  testWidgets('customers: nothing said = who already ordered; No leaves them out', (tester) async {
    final (_, repo) = await marketing(tester, const AskodoxCustomersSkillCard(businessId: 'b1', said: 'కస్టమర్ల లిస్ట్ చూపించు'));
    expect(find.textContaining('Anil'), findsOneWidget);
    await tap(tester, 'askodoxSkillCustomersNo');
    expect(repo.added, isEmpty);
    expect(repo.skipped, ['9000000003']);
    expect(find.byKey(const Key('askodoxSkillCustomersCount')), findsOneWidget);
  });

  testWidgets('post: a ready poster with nothing said, never an empty box; Yes posts that very picture', (tester) async {
    final (_, repo) = await marketing(tester, const AskodoxPostSkillCard(businessId: 'b1', said: 'ఈ రోజు పోస్ట్ పెట్టు'));
    expect(repo.postDrafts, ['|false'], reason: 'the words name no subject: the server makes it ready');
    expect(find.byKey(const Key('askodoxSkillPostPicture')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tap(tester, 'askodoxSkillPostEdit');
    expect(find.byKey(const Key('askodoxAsk-shop_post')), findsOneWidget);
    expect(askodoxWorkNow.asked, 'shop_post');
    await tap(tester, 'askodoxSkillPostAgain');
    expect(repo.postDrafts.last, '|true');
    expect(repo.posts, isEmpty);
    await tap(tester, 'askodoxSkillPostYes');
    expect(repo.posts, ['Happy New Year']);
    expect(find.byKey(const Key('askodoxSkillPostYes')), findsNothing);
  });

  testWidgets('post: said words make it; No posts nothing; no picture = one question', (tester) async {
    final (_, repo) = await marketing(tester, const AskodoxPostSkillCard(businessId: 'b1', said: 'సంక్రాంతి శుభాకాంక్షలు పోస్ట్ పెట్టు'));
    expect(repo.postDrafts, ['సంక్రాంతి శుభాకాంక్షలు పోస్ట్ పెట్టు|false']);
    await tap(tester, 'askodoxSkillPostNo');
    expect(find.byKey(const Key('askodoxSkillPostYes')), findsNothing);
    expect(repo.posts, isEmpty);
    await marketing(tester, const AskodoxPostSkillCard(key: Key('two'), businessId: 'broken'));
    expect(find.byKey(const Key('askodoxAsk-shop_post')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('a card with nothing to show asks one line in the chat, never an empty box', (tester) async {
    for (final (card, key) in <(Widget, String)>[
      (const AskodoxItemsSkillCard(businessId: 'b1'), 'shop_items'),
      (const AskodoxPricesSkillCard(businessId: 'b1'), 'shop_prices'),
      (const AskodoxSendSkillCard(businessId: 'b1'), 'shop_send'),
      (const AskodoxFindSkillCard(businessId: 'b1'), 'shop_find'),
    ]) {
      askodoxWorkNow.ask('');
      await tester.pumpWidget(const SizedBox());
      await marketing(tester, card);
      expect(find.byKey(Key('askodoxAsk-$key')), findsOneWidget, reason: key);
      expect(find.byType(TextField), findsNothing, reason: key);
      expect(askodoxWorkNow.asked, key);
      expect(askodoxSkillQuestion(key, te: true), isNotEmpty);
    }
  });

  Future<_CamRepo> camera(WidgetTester tester, Widget card, {bool set = true}) async {
    final repo = _CamRepo()..camera = set;
    await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPosRepositoryProvider.overrideWithValue(repo),
          askodoxMediaPickerProvider.overrideWithValue(_Photo()),
        ],
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: card)))));
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets('find: the said item in any script; nothing named = it asks which', (tester) async {
    final repo = await camera(tester, const AskodoxFindSkillCard(businessId: 'b1', said: 'chicken stock entha undi', canCount: true));
    expect(repo.looked, ['Chicken']);
    final other = await camera(tester, const AskodoxFindSkillCard(key: Key('two'), businessId: 'b1', said: 'stock chudu'));
    expect(other.looked, isEmpty);
    expect(find.byKey(const Key('askodoxAsk-shop_find')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(askodoxWorkNow.asked, 'shop_find');
  });

  testWidgets('count: the photo fills it, a tap fixes a dot, the stock changes on yes only', (tester) async {
    final repo = await camera(tester, const AskodoxCountSkillCard(businessId: 'b1', said: 'count the eggs'));
    await tap(tester, 'askodoxSkillCountCamera');
    expect(find.text('Set the stock of Eggs to 3?'), findsOneWidget);
    expect(repo.counted, isEmpty);
    await tap(tester, 'askodoxSkillCountEdit');
    await tester.ensureVisible(find.byKey(const Key('askodoxSkillCountPicture-0')));
    await tester.tap(find.byKey(const Key('askodoxSkillCountPicture-0'))); // the middle dot goes
    await tester.pumpAndSettle();
    await tap(tester, 'askodoxSkillCountYes');
    expect(repo.counted, ['p1 2']);
  });

  testWidgets('count: a thing sold by weight is only counted', (tester) async {
    final repo = await camera(tester, const AskodoxCountSkillCard(businessId: 'b1', said: 'count chicken'));
    await tap(tester, 'askodoxSkillCountCamera');
    expect(find.text('Total 3'), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillCountYes')), findsNothing);
    expect(repo.counted, isEmpty);
  });

  testWidgets('cameras today: No leaves the work, yes closes it; no camera = set one up', (tester) async {
    final repo = await camera(tester, const AskodoxCameraTodaySkillCard(businessId: 'b1'));
    await tap(tester, 'askodoxSkillCameraNo');
    expect(repo.closedWork, isEmpty);
    final second = await camera(tester, const AskodoxCameraTodaySkillCard(key: Key('two'), businessId: 'b1'));
    await tap(tester, 'askodoxSkillCameraYes');
    expect(second.closedWork, ['7 done']);
    expect(find.byKey(const Key('askodoxSkillCameraGive')), findsOneWidget);
    await camera(tester, const AskodoxCameraTodaySkillCard(key: Key('three'), businessId: 'b1'), set: false);
    expect(find.byKey(const Key('askodoxSkillCameraSetup')), findsOneWidget);
  });

  testWidgets('camera jobs: the suggestion, changed by a chip, is given on yes', (tester) async {
    final repo = await camera(tester, const AskodoxCameraPeopleSkillCard(businessId: 'b1'));
    expect(find.text('Billing'), findsOneWidget);
    await tap(tester, 'askodoxSkillCameraPeopleEdit');
    await tap(tester, 'askodoxSkillCameraChip-m1-stock');
    expect(repo.given, isNull);
    await tap(tester, 'askodoxSkillCameraPeopleYes');
    expect(repo.given, {'m1': ['bill', 'stock']});
  });

  test('the days a seller says for old bills, and a bill number', () {
    final now = DateTime(2026, 12, 24); // a Thursday
    ({String from, String to}) p(String a, [String? b]) => (from: a, to: b ?? a);
    expect(askodoxSaidPeriod('నిన్నటి బిల్లులు చూపించు', now), p('2026-12-23'));
    expect(askodoxSaidPeriod('ఈ రోజు బిల్లులు', now), p('2026-12-24'));
    expect(askodoxSaidPeriod('పోయిన నెల బిల్లులు', now), p('2026-11-01', '2026-11-30'));
    expect(askodoxSaidPeriod('ఈ నెల బిల్లులు', now), p('2026-12-01', '2026-12-24'));
    expect(askodoxSaidPeriod('last week bills', now), p('2026-12-14', '2026-12-20'));
    expect(askodoxSaidPeriod('10 రోజుల బిల్లులు', now), p('2026-12-15', '2026-12-24'));
    expect(askodoxSaidPeriod('12వ తేదీ బిల్లులు', now), p('2026-12-12'));
    expect(askodoxSaidPeriod('30 తారీఖు బిల్లులు', now), p('2026-11-30'));
    expect(askodoxSaidPeriod('అక్టోబర్ బిల్లులు', now), p('2026-10-01', '2026-10-31'));
    expect(askodoxSaidPeriod('bills of 5 november', now), p('2026-11-05'));
    expect(askodoxSaidPeriod('december 2025 bills', now), p('2025-12-01', '2025-12-31'));
    expect(askodoxSaidPeriod('రవి ఏం కొన్నాడు', now), isNull);
    expect(askodoxSaidPeriod('last month bills', DateTime(2027, 1, 5)), p('2026-12-01', '2026-12-31'));
    expect(askodoxSaidBillNo('బిల్లు నంబర్ A/45 చూపించు'), 'a/45');
    expect(askodoxSaidBillNo('show bill no 12'), '12');
    expect(askodoxSaidBillNo('10 రోజుల బిల్లులు'), '');
  });

  testWidgets('old bills of one customer: all days, a cancelled bill is not counted, a tap shows the items', (tester) async {
    final said = <String>[];
    final repo = await _pump(tester, AskodoxBillsSkillCard(businessId: 'b1', said: 'what did lakshmi buy', onSay: said.add));
    expect(repo.asked, ['||false||c1']);
    expect(find.text('Lakshmi: Bills 1, total ₹500. Still due ₹180.'), findsOneWidget);
    expect(said, ['Lakshmi: Bills 1, total ₹500. Still due ₹180.']);
    expect(find.textContaining('Cancelled'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillBillsRow-i2')));
    await tester.pumpAndSettle();
    expect(find.text('Rice × 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillBillsDue')));
    await tester.pumpAndSettle();
    expect(repo.asked.last, '||true||c1');
  });

  testWidgets('a bill number is looked for in all days', (tester) async {
    final repo = await _pump(tester, const AskodoxBillsSkillCard(businessId: 'b1', said: 'bill number 2'));
    expect(repo.asked, ['||false|2|']);
  });

  testWidgets('GST of the asked month from the bills, with the way to send it', (tester) async {
    final repo = await _pump(tester, const AskodoxGstSkillCard(businessId: 'b1', said: 'december 2025 GST'));
    expect(repo.asked, ['gst 2025-12-01 2025-12-31']);
    expect(find.text('12/2025: GST on sales ₹150.'), findsOneWidget);
    expect(find.text('₹3,000'), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillGstSend')), findsOneWidget);
    expect(find.text('From your own bills.'), findsOneWidget);
  });
}

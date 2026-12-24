import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'dart:async';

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

/// Agents instead of pages (design section 13). Made-up shop data only.
class _NoApi implements ApiClient {
  const _NoApi();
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

  final splitSends = <(String, String, bool, String)>[];
  final splitAsks = <(String, List<String>, int)>[];
  bool splitTwice = false;
  @override
  Future<AskodoxJson> splitRead(String biz, String text,
      {List<String> before = const [], List<AskodoxJson> current = const [], String lang = 'te'}) async {
    splitAsks.add((text, before, current.length));
    return {
      'read': true,
      'ref': '3333',
      'left': <String>[],
      'workers': [{'ref': '3333', 'name': 'కిరణ్', 'role': 'kitchen'}, {'ref': '1111', 'name': 'రవి', 'role': 'waiter'}],
      'orders': [
        {'who': 'లోటస్ రెస్టారెంట్', 'items': [{'name': 'బోన్‌లెస్', 'qty': 5, 'unit': 'కిలో'}, {'name': 'వింగ్స్', 'qty': 3.5, 'unit': 'కిలో'}]},
        {'who': 'గ్రీన్ హబ్', 'items': [{'name': '', 'qty': 8, 'unit': 'కిలో'}]},
      ],
    };
  }

  @override
  Future<AskodoxJson> splitSend(String biz, String txn, List<AskodoxJson> orders, String ref, {bool again = false}) async {
    splitSends.add((txn, ref, again, askodoxSplitMessage(orders)));
    if (splitTwice && !again) throw const AskodoxPosException('conflict', '', 'sent_today', {'who': ['లోటస్ రెస్టారెంట్']});
    return {
      'worker': 'కిరణ్',
      'reached': true,
      'orders': [
        {'id': 's1', 'who': 'లోటస్ రెస్టారెంట్', 'items': orders.first['items'], 'status': 'ready', 'worker': 'కిరణ్', 'billed': false},
        {'id': 's2', 'who': 'గ్రీన్ హబ్', 'items': orders.last['items'], 'status': 'given', 'worker': 'కిరణ్', 'billed': false},
      ],
    };
  }

  @override
  Future<AskodoxJson> splitToday(String biz) async => {'orders': <AskodoxJson>[], 'workers': <AskodoxJson>[]};

  final marked = <String>[];
  final paidOut = <String>[];
  final months = <String>[];
  @override
  Future<AskodoxJson> attendanceToday(String biz) async => {
        'date': '2026-12-23',
        'people': [
          {'ref': '1111', 'name': 'Ravi', 'role': 'waiter', 'today': {'status': 'P'}},
          {'ref': '2222', 'name': 'Sujatha', 'role': 'cashier', 'today': null},
          {'ref': '3333', 'name': 'కిరణ్', 'role': 'kitchen', 'today': null},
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
      {'name': 'Live birds', 'unit': 'కిలో', 'qty_milli': 130000, 'cost_paise': 12000, 'rate_bp': 0, 'new': true, 'price_paise': null, 'ask': <String>[]},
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
  testWidgets('look', (tester) async {
    Future<void> font(String family, String path) async => (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())))).load();
    await tester.runAsync(() async {
      await font('T', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf');
      final root = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
      for (final p in ['$root/artifacts/material_fonts/MaterialIcons-Regular.otf', '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']) {
        if (File(p).existsSync()) await font('MaterialIcons', p);
      }
    });
    tester.view.physicalSize = const Size(720, 1900);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('te'),
            supportedLocales: const [Locale('te'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(fontFamily: 'T'),
            home: const Scaffold(body: SafeArea(child: SingleChildScrollView(padding: EdgeInsets.all(10), child: AskodoxSplitSkillCard(businessId: 'b1', said: 'x')))))));
    await tester.pumpAndSettle();
    Future<void> shot(String n) async => expectLater(find.byType(MaterialApp), matchesGoldenFile('look-$n.png'));
    Future<void> tap(Finder f) async { await tester.ensureVisible(f); await tester.tap(f); await tester.pumpAndSettle(); }
    await shot('1-ask');
    await tap(find.byKey(const Key('askodoxSkillSplitPick-వింగ్స్')));
    await shot('2-ready');
    await tap(find.byKey(const Key('askodoxSkillSplitEdit')));
    await shot('3-edit');
    await tap(find.byKey(const Key('askodoxSkillSplitEdit')));
    await tap(find.byKey(const Key('askodoxSkillSplitYes')));
    await shot('4-sent');
    for (;;) { final e = tester.takeException(); if (e == null) break; debugPrint('OVERFLOW $e'); }
  });
}

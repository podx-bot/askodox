import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/askodox_app_bar.dart' show askodoxBrandHiddenOn;
import '../agents/agent_pages.dart' show askodoxAgentExtraPages;
import '../money_home/money_home_pages.dart' show AskodoxLaunchPage, askodoxBuyerPages, askodoxEarnPages, askodoxSellerPages;
import '../money_home/money_home_store.dart' show askodoxMyShopsProvider;
import '../pos/data/pos_repository.dart' show AskodoxJson;
import 'eye_bar.dart' show AskodoxEyeBarWords;
import 'guide_pages.dart';
import 'page_questions.dart';

/// Owner 2026-12-28: "on every page show what to do there as chips; and tell them that just saying it is enough, the work is
/// done." One row above the bar of every page, from ONE place (`AskodoxAskLayer`), design `docs/designs/page-says/`.
///
/// This file is DATA. [asks] = questions the shop talk answers from the shop's own records (a tap = saying it), each with the
/// permission its answer needs. [opens] = ids of pages: the label, the route and the right to open come from the pages this person
/// really has. [example] = what can be SAID here to get work done: a tap only puts the sample into the box, to change and send;
/// a sample never writes by itself. A page without a line here shows its ready questions.
class AskodoxPageSays {
  const AskodoxPageSays({this.example, this.asks = const [], this.opens = const []});
  final String Function(bool te)? example;
  final List<AskodoxPageAskLine> asks;
  final List<String> opens;
}

class AskodoxPageAskLine {
  const AskodoxPageAskLine(this.may, this.words);

  /// Any one of these permissions ("reports|day_close"), as `shop_talk.py` asks them.
  final String may;
  final String Function(bool te) words;
}

final _today = AskodoxPageAskLine('reports|day_close', (te) => askodoxWords(te, 'ఈ రోజు ఎంత అమ్మాను?', 'How much did I sell today?'));
final _unpaid = AskodoxPageAskLine('customers|sell', (te) => askodoxWords(te, 'ఎవరు ఎక్కువ బాకీ ఉన్నారు?', 'Who owes the most?'));
final _low = AskodoxPageAskLine('stock', (te) => askodoxWords(te, 'స్టాక్ ఏవి తక్కువ?', 'Which stock is low?'));
final _orders = AskodoxPageAskLine(
    'tables|kitchen|sell|deliver', (te) => askodoxWords(te, 'ఎన్ని ఆర్డర్లు ఉన్నాయి?', 'How many orders are there?'));
final _absent = AskodoxPageAskLine('members', (te) => askodoxWords(te, 'ఈ రోజు ఎవరు రాలేదు?', 'Who did not come today?'));
final _pay = AskodoxPageAskLine('members', (te) => askodoxWords(te, 'ఎవరికి ఎంత జీతం ఇవ్వాలి?', 'How much salary for whom?'));
final _gst = AskodoxPageAskLine('reports', (te) => askodoxWords(te, 'ఈ నెల GST ఎంత?', 'How much GST this month?'));
final _bought = AskodoxPageAskLine('purchases', (te) => askodoxWords(te, 'ఈ నెల ఏం కొన్నాను?', 'What did I buy this month?'));

String _paidEg(bool te) => askodoxWords(te, 'రవి 200 కట్టాడు', 'Ravi paid 200');
String _priceEg(bool te) => askodoxWords(te, 'పాలు 30 చేయి', 'Make milk 30');
String _stockEg(bool te) => askodoxWords(te, 'పాలు 20 వచ్చాయి', '20 milk came in');
String _absentEg(bool te) => askodoxWords(te, 'రవి ఈ రోజు రాలేదు', 'Ravi is absent today');
String _advanceEg(bool te) => askodoxWords(te, 'రవికి 500 అడ్వాన్స్', 'Ravi 500 advance');
String _workerEg(bool te) => askodoxWords(te, 'కొత్తగా రవి చేరాడు', 'Ravi joined us');
String _boughtEg(bool te) => askodoxWords(te, '10 కేజీల బియ్యం కొన్నాను', 'Bought 10 kg rice');
String _readyEg(bool te) => askodoxWords(te, 'రవి ఆర్డర్ రెడీ', "Ravi's order is ready");
String _closeEg(bool te) => askodoxWords(te, 'రోజు ముగించు', 'Close the day');

final _dues = AskodoxPageSays(example: _paidEg, asks: [_unpaid], opens: const ['s.collect', 's.qr', 's.history']);
final _billing = const AskodoxPageSays(opens: ['s.history', 's.additem', 's.dues']);
final _items = AskodoxPageSays(example: _priceEg, asks: [_low], opens: const ['s.additem', 's.prices', 's.stock']);
final _stock = AskodoxPageSays(example: _stockEg, asks: [_low], opens: const ['s.additem', 's.purchases', 's.expiry']);
final _buying = AskodoxPageSays(example: _boughtEg, asks: [_bought, _low], opens: const ['s.stock', 's.purchaseorders']);
final _staff = AskodoxPageSays(example: _absentEg, asks: [_absent, _pay], opens: const ['s.attendance', 's.salary', 's.tasks']);
final _people = AskodoxPageSays(example: _workerEg, asks: [_absent, _pay], opens: const ['s.attendance', 's.salary']);
final _reports = AskodoxPageSays(asks: [_today, _gst], opens: const ['s.day', 's.history', 's.cashbook']);
final _bills = AskodoxPageSays(asks: [_today, _unpaid], opens: const ['s.bill', 's.returns', 's.dues']);
final _todayPage = AskodoxPageSays(asks: [_today, _orders, _low], opens: const ['s.bill', 's.day']);
final _front = AskodoxPageSays(example: _readyEg, asks: [_orders], opens: const ['s.tables', 's.kitchen', 's.send', 's.history']);
final _customers = AskodoxPageSays(example: _paidEg, asks: [_unpaid], opens: const ['s.notice', 's.dues', 's.link']);
const _grow = AskodoxPageSays(opens: ['s.link', 's.post', 's.customers', 's.qrcodes']);
const _bookings = AskodoxPageSays(opens: ['s.bookings', 's.jobs', 's.monthly', 's.members', 's.bill']);

/// Route pattern -> what can be said, asked and opened there. Order inside a line = most needed first.
final askodoxPageSays = <String, AskodoxPageSays>{
  // The shop's own pages.
  '/me/business': _todayPage,
  '/biz/:id': _todayPage,
  '/biz/:id/:group': _todayPage,
  '/pos/:id': _todayPage,
  '/pos/:id/today': _todayPage,
  '/pos/:id/brief': _todayPage,
  '/pos/:id/meeting': _todayPage,
  '/me/business/:id/bill': _billing,
  '/pos/:id/sale': _billing,
  '/biz/:id/money/dues': _dues,
  '/pos/:id/dues': _dues,
  '/pos/:id/customers/:cid': _dues,
  '/pos/:id/customers': _customers,
  '/pos/:id/crm': _customers,
  '/pos/:id/crm/leads': _customers,
  '/biz/:id/money/history': _bills,
  '/pos/:id/invoices': _bills,
  '/pos/:id/invoice/:iid': _bills,
  '/pos/:id/returns': _bills,
  '/pos/:id/collect': _dues,
  '/biz/:id/money/cashbook': _reports,
  '/biz/:id/reports': _reports,
  '/biz/:id/reports/day': _reports,
  '/desk/:id/sales': _reports,
  '/pos/:id/gst': _reports,
  '/pos/:id/day': AskodoxPageSays(example: _closeEg, asks: [_today], opens: const ['s.history', 's.cashbook', 's.dues']),
  '/biz/:id/menu': _items,
  '/biz/:id/menu/section/:name': _items,
  '/biz/:id/menu/item/:pid': _items,
  '/pos/:id/item/:pid': _items,
  '/desk/:id/menu': const AskodoxPageSays(opens: ['s.additem', 's.prices', 's.stock']),
  '/pos/:id/prices': _items,
  '/pos/:id/catalogue': const AskodoxPageSays(opens: ['s.additem', 's.menu', 's.stock']),
  '/pos/:id/items': _stock,
  '/pos/:id/stock-report': _stock,
  '/pos/:id/live-stock': _stock,
  '/pos/:id/suppliers': _buying,
  '/pos/:id/suppliers/:sid': _buying,
  '/pos/:id/purchase/new': _buying,
  '/pos/:id/purchase-orders': _buying,
  '/desk/:id': _front,
  '/pos/:id/deliveries': _front,
  '/pos/:id/tables': _front,
  '/pos/:id/kitchen': _front,
  '/pos/:id/order/:oid': _front,
  '/biz/:id/staff': _staff,
  '/biz/:id/staff/today': _staff,
  '/biz/:id/staff/person/:ref': AskodoxPageSays(example: _advanceEg, asks: [_pay], opens: const ['s.attendance', 's.salary']),
  '/biz/:id/staff/salary': AskodoxPageSays(example: _advanceEg, asks: [_pay], opens: const ['s.attendance', 's.people']),
  '/biz/:id/staff/tasks': const AskodoxPageSays(opens: ['s.attendance', 's.checkin', 's.mymonth']),
  '/biz/:id/staff/checkin': const AskodoxPageSays(opens: ['s.mymonth', 's.tasks', 's.attendance']),
  '/pos/:id/staff': _people,
  '/pos/:id/team': _people,
  '/pos/:id/link': _grow,
  '/desk/:id/qr': _grow,
  '/shops/:id/post': _grow,
  '/biz/:id/bookings': _bookings,
  '/biz/:id/jobs': _bookings,
  '/biz/:id/monthly': _bookings,
  '/biz/:id/members': _bookings,
  // The person's own pages.
  '/me/payments': const AskodoxPageSays(opens: ['b.qr', 'b.bills', 'b.dues']),
  '/me/payments/phone': const AskodoxPageSays(opens: ['b.payments', 'b.bills']),
  '/money': const AskodoxPageSays(opens: ['b.payments', 'b.bills', 'b.dues']),
  '/me/bills': const AskodoxPageSays(opens: ['b.dues', 'b.vault', 'b.returns']),
  '/me/dues': const AskodoxPageSays(opens: ['b.duephoto', 'b.bills', 'b.qr']),
  '/me/due-reminders': const AskodoxPageSays(opens: ['b.dues', 'b.vault']),
  '/me/vault': const AskodoxPageSays(opens: ['b.duephoto', 'b.bills', 'b.returns']),
  '/orders/mine': const AskodoxPageSays(opens: ['b.directory', 'b.returns', 'b.cart']),
  '/order-desk/track/:oid': const AskodoxPageSays(opens: ['b.updates', 'b.returns']),
  '/me/returns': const AskodoxPageSays(opens: ['b.updates', 'b.bills']),
  '/cart': const AskodoxPageSays(opens: ['b.directory', 'b.updates']),
  '/shops/directory': const AskodoxPageSays(opens: ['b.following', 'b.ordercode', 'b.cart']),
  '/me/following': const AskodoxPageSays(opens: ['b.shopfeed', 'b.directory']),
  '/me/shop-feed': const AskodoxPageSays(opens: ['b.following', 'b.directory']),
  '/me/prescriptions': const AskodoxPageSays(opens: ['b.prescription', 'b.health', 'b.directory']),
  '/me/prescriptions/new': const AskodoxPageSays(opens: ['b.directory', 'b.health']),
  '/me/health-history': const AskodoxPageSays(opens: ['b.prescription', 'b.bookings', 'b.followups']),
  '/me/bookings': const AskodoxPageSays(opens: ['b.directory', 'b.tickets', 'b.memberships']),
  '/me/tickets': const AskodoxPageSays(opens: ['b.bookings', 'b.directory']),
  '/me/memberships': const AskodoxPageSays(opens: ['b.monthly', 'b.bookings']),
  '/me/monthly': const AskodoxPageSays(opens: ['b.memberships', 'b.dues']),
  '/me/service-orders': const AskodoxPageSays(opens: ['b.directory', 'b.bills']),
  '/me/kitchen': const AskodoxPageSays(opens: ['b.cart', 'b.directory']),
  '/me/work': const AskodoxPageSays(opens: ['s.mydeliveries', 's.partner']),
  '/hire': const AskodoxPageSays(opens: ['s.mywork', 'b.myposts']),
  '/posts': const AskodoxPageSays(opens: ['b.myposts', 'b.directory']),
  '/posts/mine': const AskodoxPageSays(opens: ['b.posts', 'b.reels']),
};

/// Phones that stand before customers or staff (a counter desk, an attendance or token tab): none of the owner's chips there.
const askodoxPageSaysNever = {'/pos/:id/desk-phone', '/biz/:id/staff/kiosk', '/biz/:id/op/kiosk'};

/// One line, whatever the page: no more than this is taken from it.
const askodoxPageSaysHeight = 46.0;

/// Bill pages count money while a customer waits: their item tiles need the room on a small phone.
const _roomy = {'/me/business/:id/bill', '/pos/:id/sale'};

bool askodoxPageSaysFits(String pattern, String path, double height) =>
    !askodoxPageSaysNever.contains(pattern) && !askodoxBrandHiddenOn(path) && height >= (_roomy.contains(pattern) ? 720 : 640);

/// The shop in front as the server gives it (null on the person's own pages) and every page this person can open.
typedef AskodoxPageSaysHave = ({AskodoxJson? shop, List<AskodoxGuidePage> pages});

/// Asked once per shop, not per page.
final askodoxPageSaysHaveProvider = FutureProvider.autoDispose.family<AskodoxPageSaysHave, String>((ref, shopId) async {
  ref.keepAlive();
  var shops = const <AskodoxJson>[];
  if (shopId.isNotEmpty) {
    try {
      shops = await ref.watch(askodoxMyShopsProvider.future);
    } catch (_) {} // no net: the person's own pages and the ready questions are still there
  }
  final shop = shops.where((s) => '${s['id']}' == shopId).firstOrNull;
  return askodoxPageSaysHaveOf(shop);
});

AskodoxPageSaysHave askodoxPageSaysHaveOf(AskodoxJson? shop) {
  final id = '${shop?['id'] ?? ''}';
  AskodoxGuidePage page(AskodoxLaunchPage p) => AskodoxGuidePage(p.id, p.en, p.te, p.route ?? '');
  return (
    shop: shop,
    pages: [
      for (final p in [
        if (shop != null) ...askodoxSellerPages(id, shop, merged: false),
        ...askodoxBuyerPages,
        ...askodoxAgentExtraPages(),
        if (shop == null) ...askodoxEarnPages,
        if (shop != null) ...askodoxAgentExtraPages(shop: id, owner: '${shop['my_role'] ?? shop['role']}' == 'owner'),
      ])
        if ((p.route ?? '').isNotEmpty) page(p),
    ],
  );
}

sealed class AskodoxPageChip {
  const AskodoxPageChip(this.label);
  final String label;
}

class AskodoxAskChip extends AskodoxPageChip {
  const AskodoxAskChip(super.label);
}

/// A sample of what to say: it goes into the bar's box, nothing is sent.
class AskodoxSampleChip extends AskodoxPageChip {
  const AskodoxSampleChip(super.label, this.words);
  final String words;
}

class AskodoxOpenChip extends AskodoxPageChip {
  const AskodoxOpenChip(super.label, this.route);
  final String route;
}

class AskodoxQuestionChip extends AskodoxPageChip {
  const AskodoxQuestionChip(super.label, this.question);
  final AskodoxPageQuestion question;
}

/// What the talk of this shop can do for this person: only then is a sentence offered.
bool _talks(AskodoxPageSaysHave? have) => have?.shop?['shop_talk'] == true;

List<AskodoxPageChip> askodoxPageChips(String pattern, String path, {required bool te, AskodoxPageSaysHave? have}) {
  final says = askodoxPageSays[pattern];
  final may = {for (final p in (have?.shop?['permissions'] as List? ?? const [])) '$p'};
  // A page that takes the bar's words itself (a bill, the menu) would take the question for goods.
  final own = AskodoxEyeBarWords.quickFor(pattern) != null || AskodoxEyeBarWords.forPattern(pattern) != null;
  final sample = _talks(have) && !own ? says?.example?.call(te) ?? '' : '';
  final out = <AskodoxPageChip>[
    if (sample.isNotEmpty) AskodoxSampleChip('"$sample"', sample),
    if (_talks(have) && !own)
      for (final a in says?.asks ?? const <AskodoxPageAskLine>[])
        if (a.may.split('|').any(may.contains)) AskodoxAskChip(a.words(te)),
  ];
  var opened = 0;
  for (final id in says?.opens ?? const <String>[]) {
    final page = have?.pages.where((p) => p.key == id).firstOrNull;
    if (page == null || opened >= 3 || askodoxAlreadyOn(path, page.route)) continue;
    opened++;
    out.add(AskodoxOpenChip(te ? page.te : askodoxInWords(page.en), page.route));
  }
  final questions = askodoxQuestionsFor(pattern);
  for (final q in questions.take(out.isEmpty ? 3 : 1)) {
    out.add(AskodoxQuestionChip(q.ask(te), q));
  }
  return out;
}

/// The bar's hint where the chips stand (owner: "tell them that just saying it is enough").
String askodoxPageSaysHint(bool te) => askodoxWords(te, 'మాట చెప్పినా చాలు', 'Just say it');

class AskodoxPageSaysRow extends StatelessWidget {
  const AskodoxPageSaysRow({super.key, required this.chips, required this.onTap});
  final List<AskodoxPageChip> chips;
  final ValueChanged<AskodoxPageChip> onTap;

  @override
  Widget build(BuildContext context) => Material(
        key: const Key('askodoxPageSays'),
        color: AskodoxLook.bg,
        child: SizedBox(
          height: askodoxPageSaysHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            itemCount: chips.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final chip = chips[i];
              final icon = switch (chip) {
                AskodoxAskChip() || AskodoxSampleChip() => Icons.mic_rounded,
                AskodoxOpenChip() => null,
                AskodoxQuestionChip() => Icons.help_outline_rounded,
              };
              return Material(
                color: AskodoxLook.raised,
                shape: StadiumBorder(side: BorderSide(color: AskodoxLook.line)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: Key('askodoxPageSay-$i'),
                  onTap: () => onTap(chip),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (icon != null) ...[Icon(icon, size: 16, color: AskodoxLook.accentText), const SizedBox(width: 6)],
                      Text(chip.label,
                          maxLines: 1,
                          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AskodoxLook.text)),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      );
}

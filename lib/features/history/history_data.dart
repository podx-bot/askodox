import '../../core/i18n/app_words.dart';
import '../../shared/widgets/header_menu.dart' show askodoxRestoreChatPrefix;
import '../home/application/conversation_archive.dart' show AskodoxConversationSnapshot;
import '../pos/data/pos_repository.dart' show AskodoxJson, askodoxHubShows, askodoxPosInt, askodoxPosList, askodoxPosMap;
import '../pos/domain/money_ledger.dart' show AskodoxMoneyItem, askodoxDay;
import '../pos/domain/pos_money.dart' show askodoxShortPaise;

/// HISTORY, one page (owner 2026-12-27/28, docs/designs/new-look part 2): the chats, bills, payments and orders a person
/// already has, by day. It keeps nothing of its own: every row is read from where it lives and opens that page.
enum AskodoxHistoryKind { chat, bill, payment, order }

class AskodoxHistoryItem {
  const AskodoxHistoryItem({
    required this.kind,
    required this.id,
    required this.at,
    required this.title,
    required this.sub,
    required this.open,
    this.amount = '',
    this.cameIn = false,
    this.gone = false,
    this.seller = false,
    this.unknownSide = false,
    this.shop = '',
  });

  final AskodoxHistoryKind kind;
  final String id;

  /// The phone's own clock.
  final DateTime at;
  final String title, sub;

  /// A route, or the old chat to bring back ([askodoxRestoreChatPrefix]).
  final String open;

  /// "₹350" with its sign for payments; '' = no amount.
  final String amount;

  /// Money that came in (green).
  final bool cameIn;

  /// Cancelled / not taken: the amount is struck through.
  final bool gone;

  /// The shop's row (true) or the person's own; [unknownSide] = an old chat that never said which.
  final bool seller, unknownSide;

  /// The business it belongs to, when the row knows it.
  final String shop;

  bool has(String words) =>
      '$title $sub $amount'.toLowerCase().contains(words) ||
      amount.replaceAll(RegExp('[^0-9.]'), '') == words.replaceAll(',', '');
}

/// "సాయంత్రం 6:12" / "6:12 PM".
String askodoxHistoryClock(DateTime t, bool te) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final clock = '$h:${t.minute.toString().padLeft(2, '0')}';
  if (!te) return '$clock ${t.hour < 12 ? 'AM' : 'PM'}';
  final part = t.hour < 4 || t.hour >= 20
      ? 'రాత్రి'
      : t.hour < 12
          ? 'ఉదయం'
          : t.hour < 16
              ? 'మధ్యాహ్నం'
              : 'సాయంత్రం';
  return '$part $clock';
}

const _monthsTe = ['జనవరి', 'ఫిబ్రవరి', 'మార్చి', 'ఏప్రిల్', 'మే', 'జూన్', 'జూలై', 'ఆగస్టు', 'సెప్టెంబర్', 'అక్టోబర్', 'నవంబర్', 'డిసెంబర్'];
const _monthsEn = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// "ఈ రోజు", "నిన్న", "25 డిసెంబర్" (another year says its year).
String askodoxHistoryDay(DateTime day, DateTime now, bool te) {
  final key = askodoxDay(day);
  if (key == askodoxDay(now)) return askodoxWords(te, 'ఈ రోజు', 'Today');
  if (key == askodoxDay(DateTime(now.year, now.month, now.day - 1))) return askodoxWords(te, 'నిన్న', 'Yesterday');
  return '${day.day} ${(te ? _monthsTe : askodoxInWords(_monthsEn))[day.month - 1]}${day.year == now.year ? '' : ' ${day.year}'}';
}

String _line(List<String> parts) => parts.where((p) => p.trim().isNotEmpty).join(', ');

DateTime? _at(Object? iso) => DateTime.tryParse('${iso ?? ''}')?.toLocal();

List<AskodoxHistoryItem> askodoxHistoryChats(Iterable<AskodoxConversationSnapshot> chats, bool te) => [
      for (final c in chats)
        if (c.title.trim().isNotEmpty)
          AskodoxHistoryItem(
              kind: AskodoxHistoryKind.chat,
              id: c.id,
              at: c.updatedAt.toLocal(),
              title: c.title.trim(),
              sub: _line([askodoxWords(te, 'చాట్', 'Chat'), askodoxHistoryClock(c.updatedAt.toLocal(), te)]),
              seller: c.seller ?? false,
              unknownSide: c.seller == null,
              shop: c.shop,
              open: '$askodoxRestoreChatPrefix${c.id}'),
    ];

/// The shop's own bills (`GET .../bills`).
List<AskodoxHistoryItem> askodoxHistoryShopBills(Iterable<AskodoxJson> bills, String shop, bool te) => [
      for (final b in bills)
        if (_at(b['issued_at']) case final at?) _bill(b, at, '/pos/$shop/invoice/${b['id']}', '${b['customer_name'] ?? ''}'.trim(), te, seller: true),
    ];

/// Bills shops sent to this person (`GET /me/bills`).
List<AskodoxHistoryItem> askodoxHistoryMyBills(Iterable<AskodoxJson> bills, bool te) => [
      for (final b in bills)
        if (_at(b['issued_at']) case final at?) _bill(b, at, '/me/bills', '${b['shop'] ?? ''}'.trim(), te),
    ];

AskodoxHistoryItem _bill(AskodoxJson b, DateTime at, String open, String who, bool te, {bool seller = false}) {
  final number = '${askodoxWords(te, 'బిల్లు', 'Bill')} ${b['number'] ?? ''}'.trim();
  final gone = '${b['status']}' == 'cancelled';
  final due = gone ? 0 : askodoxPosInt(b['due_paise']);
  return AskodoxHistoryItem(
      kind: AskodoxHistoryKind.bill,
      id: 'bill:${b['id'] ?? b['token']}',
      at: at,
      title: who.isEmpty ? number : who,
      sub: _line([
        if (who.isNotEmpty) number,
        askodoxHistoryClock(at, te),
        if (gone) askodoxWords(te, 'రద్దయింది', 'Cancelled'),
        if (due > 0) '${askodoxWords(te, 'బాకీ', 'Due')} ${askodoxShortPaise(due)}',
      ]),
      amount: askodoxShortPaise(askodoxPosInt(b['total_paise'])),
      gone: gone,
      seller: seller,
      open: open);
}

/// Payments: what the shop's phones heard, or this phone's own list ([askodoxItemsFromShopAlerts] / [askodoxItemsFromPhone]).
List<AskodoxHistoryItem> askodoxHistoryPayments(Iterable<AskodoxMoneyItem> rows, String open, bool te, {bool shop = false}) => [
      for (final r in rows)
        if (r.kind == 'payment' && r.at.year > 2000)
          AskodoxHistoryItem(
              kind: AskodoxHistoryKind.payment,
              id: r.id,
              at: r.at,
              title: r.title.trim().isEmpty ? askodoxWords(te, 'పేమెంట్', 'Payment') : r.title.trim(),
              sub: _line([
                r.direction == 'out' ? askodoxWords(te, 'మీరు కట్టింది', 'You paid') : askodoxWords(te, 'పేమెంట్', 'Payment'),
                askodoxHistoryClock(r.at, te),
              ]),
              amount: '${r.direction == 'out' ? '−' : '+'}${askodoxShortPaise(r.amountPaise)}',
              cameIn: r.direction != 'out',
              seller: shop,
              open: open),
    ];

/// One order's state in a few words, the same for the shop and the buyer.
String askodoxHistoryOrderState(AskodoxJson o, bool te) => switch ('${o['stage']}') {
      'placed' || 'accepting' => askodoxWords(te, 'షాప్ చూడాలి', 'Waiting for the shop'),
      'accepted' => askodoxWords(te, 'ఒప్పుకున్నారు', 'Accepted'),
      'preparing' => askodoxWords(te, 'తయారవుతోంది', 'Being made'),
      'ready' => askodoxWords(te, 'సిద్ధంగా ఉంది', 'Ready'),
      'packed' => askodoxWords(te, 'ప్యాక్ చేశారు', 'Packed'),
      'served' => askodoxWords(te, 'వడ్డించారు', 'Served'),
      'handed' => askodoxWords(te, 'చేతికి ఇచ్చారు', 'Handed over'),
      'out_for_delivery' => askodoxWords(te, 'దారిలో ఉంది', 'On the way'),
      'delivered' => askodoxWords(te, 'డెలివరీ అయింది', 'Delivered'),
      'done' => askodoxWords(te, 'పూర్తయింది', 'Completed'),
      'rejected' => askodoxWords(te, 'షాప్ తీసుకోలేదు', 'The shop did not accept it'),
      'cancelled' => askodoxWords(te, 'రద్దయింది', 'Cancelled'),
      'awaiting_pay' => askodoxWords(te, 'పేమెంట్ కోసం ఉంది', 'Waiting for the payment'),
      _ => '${askodoxPosMap(o['stage_text'])[te ? 'te' : 'en'] ?? ''}'.split('.').first,
    };

/// Orders of the shop ([shop] given) or of this person. A billed order of the shop opens its bill, any other the desk.
List<AskodoxHistoryItem> askodoxHistoryOrders(Iterable<AskodoxJson> orders, bool te, {String? shop}) {
  final seen = <String>{};
  return [
    for (final o in orders)
      if (o['is_test'] != true && seen.add('${o['id']}'))
        if (_at(o['placed_at']) case final at?)
          AskodoxHistoryItem(
              kind: AskodoxHistoryKind.order,
              id: 'order:${o['id']}',
              at: at,
              title: _orderTitle(o, shop != null, te),
              sub: _line([
                askodoxWords(te, 'ఆర్డర్', 'Order'),
                askodoxHistoryClock(at, te),
                askodoxHistoryOrderState(o, te),
              ]),
              amount: _orderAmount(o),
              gone: const {'rejected', 'cancelled'}.contains('${o['stage']}'),
              seller: shop != null,
              open: shop == null
                  ? '/order-desk/track/${o['id']}'
                  : askodoxPosMap(o['invoice'])['id'] == null
                      ? '/desk/$shop'
                      : '/pos/$shop/invoice/${askodoxPosMap(o['invoice'])['id']}'),
  ];
}

/// What its bill says once there is one; before that the order's own estimate; nothing known = nothing said.
String _orderAmount(AskodoxJson o) {
  final billed = askodoxPosInt(askodoxPosMap(o['invoice'])['total_paise']);
  final paise = billed > 0 ? billed : askodoxPosInt(o['bill_paise']);
  return paise > 0 ? askodoxShortPaise(paise) : '';
}

String _orderTitle(AskodoxJson o, bool shopSide, bool te) {
  final who = '${(shopSide ? o['customer_name'] : o['business_name']) ?? ''}'.trim();
  if (who.isNotEmpty) return who;
  final table = '${o['table_name'] ?? ''}'.trim();
  if (table.isNotEmpty) return '${askodoxWords(te, 'టేబుల్', 'Table')} $table';
  final items = askodoxPosList(o['items']);
  return items.isEmpty ? askodoxWords(te, 'ఆర్డర్', 'Order') : '${items.first['name'] ?? ''}'.trim();
}

/// Sales by day (yyyy-MM-dd -> paise) out of the hub's own answers, so this page and Home never say two numbers: today
/// from `hub`, this month's other days from `hub/month`. A day neither knows is left out.
Map<String, int> askodoxHistorySales(Object? hub, Object? month) {
  final out = <String, int>{};
  for (final d in askodoxPosList(askodoxPosMap(month)['days'])) {
    if (d['paise'] is num) out['${d['date']}'] = askodoxPosInt(d['paise']);
  }
  final h = askodoxPosMap(hub);
  final sales = askodoxPosMap(h['sales']);
  if ('${h['date'] ?? ''}'.isNotEmpty && sales['paise'] is num && askodoxHubShows(h, 'sales')) out['${h['date']}'] = askodoxPosInt(sales['paise']);
  return out;
}

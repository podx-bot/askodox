import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/api/file_upload.dart';
import '../../../core/net/outbound_clicks.dart' show askodoxOpenOutside;
import '../../../core/i18n/app_words.dart';
import '../../../core/navigation/said_words.dart' show askodoxSaidRoute;
import '../../business/presentation/biz_hub.dart' show askodoxBizAllowed;
import '../../camera_jobs/camera_jobs_screen.dart' show askodoxJobsRoleWord;
import '../../camera_work/camera_work_screen.dart' show AskodoxCameraWorkPhoto, askodoxCameraWorkPhotoProvider;
import '../../fast_bill/fast_bill_desk.dart';
import '../../fast_bill/fast_bill_logic.dart';
import '../../fast_bill/fast_bill_widgets.dart' show AskodoxFastBillCard;
import '../../../services/in_app_assistant_service.dart' show askodoxPlaceOnTop, askodoxWorkNow;
import '../application/my_place.dart';
import '../domain/shopping_mode.dart' show askodoxSellerModeProvider;
import '../../../services/media_picker.dart';
import '../../../shared/widgets/qr_poster.dart' show AskodoxQrPoster;
import '../../money_home/money_home_store.dart' show askodoxMyShopsProvider;
import '../../notices/notice_repository.dart';
import '../../notices/offer_home_card.dart' show askodoxOfferHomeProvider;
import '../../pos/application/catalog_video_handoff.dart';
import '../../smart_tools/domain/photo_count.dart';
import '../../steps/domain/shop_link_logic.dart';
import '../../fast_bill/money_said.dart' show askodoxMoneySaidProvider;
import '../../pos/data/due_payment.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_common.dart' show askodoxPosToday;
import '../../pos/domain/pos_name_sound.dart' show askodoxLatin, askodoxLatinDigits, askodoxSameSound, askodoxSound, askodoxSoundWords;
import '../../pos/domain/pos_commands.dart' show AskodoxPosItemRef, askodoxPhraseHasQty;
import '../../pos/domain/pos_money.dart' show askodoxParseMilli, askodoxParsePaise;
import '../../pos/presentation/pos_bill_photo_screen.dart';
import '../../pos/presentation/pos_frontdesk_staff_screens.dart' show AskodoxMasterThumb;
import '../../pos/presentation/pos_sale_screen.dart' show askodoxDefaultUpi;
import '../../steps/presentation/desk_menu_steps_screens.dart' show askodoxDeskMenuSavable;
import '../../steps/presentation/said_attendance_card.dart' show AskodoxSaidAttendanceCard;
import '../../steps/domain/step_logic.dart' show askodoxLinePaise, askodoxQtyShort, askodoxWeighable, askodoxSpokenRupees, askodoxStepRupees;
import '../../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import 'chat_confirm_row.dart' show AskodoxConfirmAnswer;
import '../../../core/net/while_in_front.dart';
import '../../../core/i18n/how_many.dart';

part 'skill_cards_bill.dart';
part 'skill_cards_camera.dart';
part 'skill_cards_history.dart';
part 'skill_cards_marketing.dart';
part 'skill_cards_orders.dart';
part 'skill_cards_staff.dart';

/// Agents instead of pages (design `docs/designs/agents-chat-first/` section 13): a Shop skill opens as a CARD inside
/// the chat -- question, the values ASKODOX filled, అవును / సరిచెయ్యి / కాదు. One entry per card; a key that is not
/// here opens its page as before. The server's `ai_choice.SKILL_CARD_KEYS` must hold exactly these keys.
const askodoxSkillCardKeys = <String>{
  'shop_new_bill',
  'shop_items',
  'shop_prices',
  'shop_stock_in',
  'shop_catalog_video',
  'shop_catalog_site',
  'shop_purchase_bill',
  'shop_dues',
  'shop_day',
  'shop_orders',
  'shop_send',
  'shop_attendance',
  'shop_salary',
  'send_offer',
  'shop_link',
  'shop_post',
  'shop_customers',
  'shop_find',
  'shop_count',
  'camera_today',
  'camera_people',
  'shop_bills',
  'shop_gst',
};

/// Side-page tiles whose skill opens as a card (page id -> chat key).
const askodoxSkillOfPage = <String, String>{
  's.bill': 'shop_new_bill',
  's.additem': 'shop_items',
  's.prices': 'shop_prices',
  's.stock': 'shop_stock_in',
  's.dues': 'shop_dues',
  's.day': 'shop_day',
  's.orders': 'shop_orders',
  's.send': 'shop_send',
  's.attendance': 'shop_attendance',
  's.salary': 'shop_salary',
  's.notice': 'send_offer',
  's.link': 'shop_link',
  's.post': 'shop_post',
  's.customers': 'shop_customers',
  's.history': 'shop_bills',
  's.gst': 'shop_gst',
};

/// A page the shop talk (`pos_hub.PAGES`, answered before the AI) would open whose work has a card: the card opens in the
/// chat instead (owner's phone 2026-12-23: "బాకీలు చూపించు" still opened the old dues page). Every other page is unchanged.
const askodoxSkillOfHubPage = <String, String>{
  'money.dues': 'shop_dues',
  'money.bill': 'shop_new_bill',
  'menu.add': 'shop_items',
  'menu.photo': 'shop_catalog_video',
  'orders.incoming': 'shop_orders',
  'orders.send': 'shop_send',
  'staff.attendance': 'shop_attendance',
  'staff.salary': 'shop_salary',
  'customers.post': 'shop_post',
  'customers.list': 'shop_customers',
  'money.history': 'shop_bills',
  'money.gst': 'shop_gst',
  'settings.gst': 'shop_gst',
};

/// What each card needs on the shop, any one of a `|` list (staff see only the cards their role allows).
const _permOf = {
  'shop_new_bill': 'sell',
  'shop_items': 'products',
  'shop_prices': 'products',
  'shop_stock_in': 'stock',
  'shop_catalog_video': 'products',
  'shop_catalog_site': 'products',
  'shop_purchase_bill': 'purchases',
  'shop_dues': 'collect',
  'shop_day': 'day_close',
  'shop_orders': 'tables|kitchen|sell|deliver',
  'shop_send': 'sell',
  'shop_attendance': 'members',
  'shop_salary': 'members',
  'send_offer': 'owner', // only the owner speaks for the shop
  'shop_link': 'reports',
  'shop_post': 'owner',
  'shop_customers': 'customers',
  'shop_find': 'sell|stock|kitchen|tables|products', // staff without `stock` see "there / a little / none", never a number
  'shop_count': 'stock',
  'camera_today': 'sell|members|stock', // the server gives a worker only their own camera work
  'camera_people': 'members',
  'shop_bills': 'sell|return|cancel|reports',
  'shop_gst': 'reports',
};

/// A tile tap on the side page asks the chat to open a skill's card (only while `askodoxSkillCardsOn`).
class AskodoxSkillCardRequest {
  const AskodoxSkillCardRequest(this.key, {this.said = ''});
  final String key;
  final String said;
}

final askodoxSkillCardRequestProvider = StateProvider<AskodoxSkillCardRequest?>((ref) => null);

/// One open card in the chat, tied to the shop it opened with.
class AskodoxSkillCardSpec {
  const AskodoxSkillCardSpec({required this.key, required this.business, this.said = '', this.slot, this.shops = const [], this.sure = true});
  final String key;
  final AskodoxJson business;
  final String said;

  /// Lets a said / typed అవును reach the card (the purchase bill card).
  final AskodoxSkillCardSlot? slot;

  /// The bill card of a person with several shops: every shop the words fit, [business] first.
  final List<AskodoxJson> shops;

  /// False = the words fit two shops and none is in view: a bill said with "cash" still waits for the tap.
  final bool sure;
  String get businessId => '${business['id']}';
}

/// The line written above the card in the chat (the card brings the facts).
String askodoxSkillCardLine(String key, {required bool te}) => switch (key) {
      'shop_new_bill' => askodoxWords(te, 'బిల్లు ఇక్కడే వేద్దాం.', "Let's make the bill right here."),
      'shop_items' => askodoxWords(te, 'ఐటమ్స్ ఇక్కడే పెడదాం.', "Let's add the items right here."),
      'shop_prices' => askodoxWords(te, 'ధరలు ఇక్కడే మారుద్దాం.', "Let's change the prices right here."),
      'shop_stock_in' => askodoxWords(te, 'వచ్చిన స్టాక్ ఇక్కడే ఎక్కిద్దాం.', "Let's enter the stock that came, right here."),
      'shop_catalog_video' || 'shop_catalog_site' =>
        askodoxWords(te, 'ఫోటో / వీడియో / వెబ్‌సైట్ నుండి ఐటమ్స్ ఇక్కడే తెద్దాం.', "Let's bring the items in from a photo, video or website, right here."),
      'shop_purchase_bill' => askodoxWords(te, 'బిల్లు చదివి మీ షాప్‌లో ఎక్కిస్తాను.', 'I will read the bill and enter it in your shop.'),
      'shop_dues' => askodoxWords(te, 'బాకీ ఇక్కడే రాసుకుందాం.', "Let's take the due money right here."),
      'shop_day' => askodoxWords(te, 'ఈ రోజు లెక్క ఇక్కడే చూద్దాం.', "Let's close today's count right here."),
      'shop_orders' => askodoxWords(te, 'ఆర్డర్లు ఇక్కడే చూద్దాం.', "Let's go through the orders right here."),
      'shop_send' => askodoxWords(te, 'డెలివరీ ఇక్కడి నుంచే పంపుదాం.', "Let's send the delivery right here."),
      'shop_attendance' => askodoxWords(te, 'హాజరు ఇక్కడే వేద్దాం.', "Let's mark the attendance right here."),
      'shop_salary' => askodoxWords(te, 'జీతం, అడ్వాన్స్ ఇక్కడే రాద్దాం.', "Let's write the salary or advance right here."),
      'send_offer' => askodoxWords(te, 'ఆఫర్ తయారు చేస్తున్నాను.', 'Making your offer.'),
      'shop_link' => askodoxWords(te, 'షాప్ లింక్ ఇక్కడే చూద్దాం.', "Let's see your shop link right here."),
      'shop_post' => askodoxWords(te, 'ఈ రోజు పోస్ట్ ఇక్కడే పెడదాం.', "Let's put up today's post right here."),
      'shop_customers' => askodoxWords(te, 'కస్టమర్లని ఇక్కడే చూద్దాం.', "Let's see your customers right here."),
      'shop_find' => askodoxWords(te, 'మీ స్టాక్‌లో చూస్తున్నాను.', 'Looking in your stock.'),
      'shop_count' => askodoxWords(te, 'ఫోటో తీస్తే నేను లెక్కపెడతాను.', 'Take a photo and I will count.'),
      'camera_today' => askodoxWords(te, 'కెమెరాలు ఏం చూశాయో ఇక్కడే చూద్దాం.', "Let's see what the cameras saw, right here."),
      'camera_people' => askodoxWords(te, 'కెమెరా పనులు ఎవరికో ఇక్కడే చూద్దాం.', "Let's give out the camera jobs right here."),
      'shop_bills' => askodoxWords(te, 'మీ పాత బిల్లులు ఇవిగో.', 'Here are your old bills.'),
      'shop_gst' => askodoxWords(te, 'మీ అమ్మకాల GST ఇదిగో.', 'Here is the GST on your sales.'),
      _ => '',
    };

/// What a job needs to hear before it has anything to show: ONE line in the chat, answered by voice or typing there (owner
/// phone test 2026-12-28: "why these empty boxes?"). '' = the card has something to show by itself. The server's
/// `work_now.ASKED` holds the same keys.
String askodoxSkillQuestion(String key, {required bool te}) => switch (key) {
      'shop_items' => askodoxWords(te, 'కొత్త ఐటమ్స్, రేట్లు చెప్పండి. ఉదా: "టీ 15, కాఫీ 20".', 'Say the items and rates. Example: "tea 15, coffee 20".'),
      'shop_prices' =>
        askodoxWords(te, 'ఏ ఐటమ్ ధర ఎంత? ఉదా: "టీ 15" లేదా "అన్నీ 10% పెంచు".', 'Which item, what price? Example: "tea 15" or "all up 10%".'),
      'shop_send' => askodoxWords(te, 'ఏం, ఎక్కడికి పంపాలి? ఉదా: "ఉయ్యూరుకి కేక్ పంపు".', 'What goes where? Example: "send a cake to Uyyuru".'),
      'shop_find' => askodoxWords(te, 'ఏ సరుకు గురించి? పేరు చెప్పండి.', 'Which item? Say its name.'),
      _ => '',
    };

bool askodoxSkillAllowed(String key, AskodoxJson shop) =>
    (_permOf[key] ?? '').split('|').any((perm) => askodoxBizAllowed(perm, shop));

/// A card with nothing to approve yet: only the question (and what went wrong before it). The answer is said in the chat;
/// the next words go to this job.
class _AskInChat extends StatefulWidget {
  const _AskInChat(this.skill, this.question, {this.line = ''});
  final String skill;
  final String question;
  final String line;

  @override
  State<_AskInChat> createState() => _AskInChatState();
}

class _AskInChatState extends State<_AskInChat> {
  @override
  void initState() {
    super.initState();
    askodoxWorkNow.ask(widget.skill);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (widget.line.isNotEmpty)
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(widget.line, key: Key('askodoxAskLine-${widget.skill}'), style: const TextStyle(fontSize: 15))),
          Text(widget.question, key: Key('askodoxAsk-${widget.skill}'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, height: 1.35)),
        ]),
      );
}

/// The card for [spec]; a person without the permission gets one honest line.
Widget askodoxSkillCard(AskodoxSkillCardSpec spec, {required bool te, ValueChanged<String>? onDone, ValueChanged<String>? onSay}) {
  // A worker marks only their own day, and that needs the live face + place check of the check-in page.
  if (spec.key == 'shop_attendance' && !askodoxBizAllowed('members', spec.business)) {
    return Builder(
      builder: (context) => Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          key: const Key('askodoxSkillAttendanceMine'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52)),
          onPressed: () => unawaited(context.push('/biz/${spec.businessId}/staff/checkin')),
          child: Text(askodoxWords(te, 'నా హాజరు వేయి', 'Mark my attendance')),
        ),
      ),
    );
  }
  if (!askodoxSkillAllowed(spec.key, spec.business)) {
    return _Note(askodoxWords(te, 'ఇది చేయడానికి మీ ఓనర్ అనుమతి కావాలి.', "This needs your owner's permission."),
        key: Key('askodoxSkillCardNoPerm-${spec.key}'));
  }
  return _KeptCard(child: switch (spec.key) {
    'shop_new_bill' =>
      AskodoxBillSkillCard(businessId: spec.businessId, said: spec.said, shops: spec.shops, sure: spec.sure, onDone: onDone),
    'shop_items' => AskodoxItemsSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_prices' => AskodoxPricesSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_stock_in' => AskodoxStockInSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_catalog_video' || 'shop_catalog_site' => AskodoxCatalogSkillCard(
        businessId: spec.businessId, said: spec.said, start: spec.key == 'shop_catalog_site' ? 'site' : 'video', onDone: onDone),
    'shop_purchase_bill' =>
      AskodoxPurchaseBillSkillCard(business: spec.business, slot: spec.slot, onDone: onDone, onSay: onSay),
    'shop_dues' => AskodoxDuesSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_day' => AskodoxDaySkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_orders' => AskodoxOrdersSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_send' => AskodoxSendSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_attendance' => AskodoxAttendanceSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_salary' => AskodoxSalarySkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'send_offer' => AskodoxOfferSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_link' => AskodoxLinkSkillCard(businessId: spec.businessId, onDone: onDone),
    'shop_post' =>
      AskodoxPostSkillCard(businessId: spec.businessId, shopName: '${spec.business['name'] ?? ''}', said: spec.said, onDone: onDone),
    'shop_customers' => AskodoxCustomersSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'shop_find' => AskodoxFindSkillCard(businessId: spec.businessId, said: spec.said, canCount: askodoxBizAllowed('stock', spec.business)),
    'shop_count' => AskodoxCountSkillCard(businessId: spec.businessId, said: spec.said, onDone: onDone),
    'camera_today' => AskodoxCameraTodaySkillCard(businessId: spec.businessId, onDone: onDone),
    'camera_people' => AskodoxCameraPeopleSkillCard(businessId: spec.businessId, onDone: onDone),
    'shop_bills' => AskodoxBillsSkillCard(businessId: spec.businessId, said: spec.said, onSay: onSay),
    'shop_gst' =>
      AskodoxGstSkillCard(businessId: spec.businessId, shopName: '${spec.business['name'] ?? ''}', said: spec.said, onSay: onSay),
    _ => const SizedBox.shrink(),
  });
}

/// A card keeps what it did while it is scrolled away: built again from the words it was asked with, it offered the same stock, due,
/// advance or delivery a second time, and a second అవును wrote it twice.
class _KeptCard extends StatefulWidget {
  const _KeptCard({required this.child});
  final Widget child;
  @override
  State<_KeptCard> createState() => _KeptCardState();
}

class _KeptCardState extends State<_KeptCard> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(text, style: const TextStyle(fontSize: 15)),
      );
}

String _rs(int paise) {
  final r = paise / 100;
  return '₹${r == r.truncateToDouble() ? r.toInt() : r.toStringAsFixed(2)}';
}

/// The shop's answer did not come (no net, server busy): the card says so and one button reads again. A card never says
/// "nobody owes you" or stands empty when it only could not ask (owner 2026-12-28: "the chips do not work").
Widget _notCome(bool te, String line, VoidCallback again, {bool retry = true}) => Container(
      key: const Key('askodoxSkillNotCome'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(line, style: const TextStyle(fontSize: 16, height: 1.4, fontWeight: FontWeight.w700)),
        if (retry) ...[
          const SizedBox(height: 10),
          OutlinedButton(
            key: const Key('askodoxSkillAgain'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52)),
            onPressed: again,
            child: Text(askodoxWords(te, 'మళ్లీ ప్రయత్నించండి', 'Try again')),
          ),
        ],
      ]),
    );

BoxDecoration get _box => BoxDecoration(
      color: AskodoxLook.sheet,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AskodoxLook.line),
    );

// ============================================================================================ items

/// "కొత్త ఐటమ్స్ చెప్పండి": the said list read by the shop's menu reader (nothing saved), each row "కొత్త" or "ధర
/// మారుతుంది ₹old → ₹new"; అవును saves them all, సరిచెయ్యి = rates editable in the card, కాదు = nothing saved.
class AskodoxItemsSkillCard extends ConsumerStatefulWidget {
  const AskodoxItemsSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxItemsSkillCard> createState() => _ItemsCardState();
}

class _ItemsCardState extends ConsumerState<AskodoxItemsSkillCard> {
  List<AskodoxJson> _rows = const [];
  final Map<int, TextEditingController> _price = {};
  bool _busy = false;
  bool _editing = false;
  String _line = '';
  bool _done = false;
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    if (widget.said.trim().isNotEmpty) unawaited(_read(widget.said));
  }

  @override
  void dispose() {
    for (final c in _price.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _read(String words) async {
    if (words.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _line = '';
    });
    try {
      final out = await _repo.deskMenuParse(widget.businessId, words);
      if (!mounted) return;
      final rows = [for (final m in askodoxPosList(out['items'])) Map<String, Object?>.from(m)];
      for (final c in _price.values) {
        c.dispose();
      }
      _price.clear();
      for (var i = 0; i < rows.length; i++) {
        final p = askodoxPosInt(rows[i]['price_paise']);
        _price[i] = TextEditingController(text: p > 0 ? '${p ~/ 100}' : '');
      }
      setState(() {
        _rows = rows;
        _busy = false;
        _editing = rows.any((r) => askodoxPosInt(r['price_paise']) <= 0); // a missing rate is asked in the card
        if (rows.isEmpty) {
          // "ఐటమ్స్ పెట్టు" named none: the question alone. A list that was said and not read is told.
          _line = RegExp(r'\d').hasMatch(askodoxLatinDigits(words)) ? askodoxWords(_te, 'ఐటమ్స్ అర్థం కాలేదు.', 'Could not read the items.') : '';
        }
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(_te);
        });
      }
    }
  }

  int _rateOf(int i) => ((num.tryParse(_price[i]?.text.trim() ?? '') ?? 0) * 100).round();

  Future<void> _save() async {
    final items = <AskodoxJson>[];
    for (var i = 0; i < _rows.length; i++) {
      final rate = _rateOf(i);
      if (rate <= 0) {
        setState(() {
          _editing = true;
          _line = askodoxWords(_te, '"${_rows[i]['name']}" రేటు చెప్పండి.', 'Tell the rate of "${_rows[i]['name']}".');
        });
        return;
      }
      items.add({..._rows[i], 'price_paise': rate});
    }
    setState(() => _busy = true);
    try {
      await _repo.deskMenuImport(widget.businessId, items);
      if (!mounted) return;
      final said = askodoxWords(_te, '${askodoxHowMany(items.length, 'ఐటమ్', 'ఐటమ్స్')} పెట్టాను.', 'Added ${items.length} items.');
      setState(() {
        _busy = false;
        _done = true;
        _line = said;
      });
      widget.onDone?.call(said);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(_te);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_done) return _Note(_line, key: const Key('askodoxSkillItemsDone'));
    if (_rows.isEmpty && !_busy) return _AskInChat('shop_items', askodoxSkillQuestion('shop_items', te: te), line: _line);
    return Container(
      key: const Key('askodoxSkillItems'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (_rows.isNotEmpty) ...[
          for (var i = 0; i < _rows.length; i++) _row(i, te),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillItems',
            busy: _busy,
            onYes: () => unawaited(_save()),
            editing: _editing,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() {
              _done = true;
              _line = askodoxWords(te, 'సరే, ఏమీ పెట్టలేదు.', 'Okay, nothing was added.');
            }),
          ),
        ],
        if (_busy && _rows.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_line, key: const Key('askodoxSkillItemsLine'), style: const TextStyle(fontSize: 15))),
        TextButton(
          key: const Key('askodoxSkillItemsBig'),
          onPressed: () => unawaited(context.push('/desk/${widget.businessId}/menu')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (ఐటమ్స్ పేజీ)', 'See it big (items page)')),
        ),
      ]),
    );
  }

  Widget _row(int i, bool te) {
    final r = _rows[i];
    final old = askodoxPosInt(r['old_price_paise']);
    final exists = r['exists'] == true;
    final rate = _rateOf(i);
    final tag = !exists
        ? askodoxWords(te, 'కొత్త', 'New')
        : (rate > 0 && rate != old
            ? '${askodoxWords(te, 'ధర మారుతుంది', 'Price changes')} ${_rs(old)} → ${_rs(rate)}'
            : askodoxWords(te, 'ఉన్నదే', 'Already there'));
    return Padding(
      key: Key('askodoxSkillItemsRow-$i'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(tag, style: TextStyle(fontSize: 13, color: exists ? AskodoxLook.accentInk : AskodoxLook.muted)),
          ]),
        ),
        SizedBox(
          width: 90,
          child: _editing
              ? TextField(
                  key: Key('askodoxSkillItemsPrice-$i'),
                  controller: _price[i],
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(prefixText: '₹'),
                  onChanged: (_) => setState(() {}),
                )
              : Text(rate > 0 ? _rs(rate) : '₹ ?', textAlign: TextAlign.end, style: const TextStyle(fontSize: 16)),
        ),
      ]),
    );
  }
}

// ============================================================================================ prices

/// What a price change said in words is: all items up / down by a percent or rupees. Null = item by item.
({String mode, num value})? askodoxBulkPriceWords(String words) {
  final w = words.toLowerCase();
  final number = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(w);
  if (number == null) return null;
  final percent = RegExp(r'%|శాతం|percent|प्रतिशत|फीसदी').hasMatch(w);
  final rupees = RegExp(r'రూపాయ|rupee|rs\b|₹|रुपये').hasMatch(w);
  final all = RegExp(r'అన్ని|అన్నీ|మొత్తం|\ball\b|every|सब|सभी').hasMatch(w);
  final up = RegExp(r'పెంచ|పెరుగ|increase|\bup\b|raise|बढ़ा').hasMatch(w);
  final down = RegExp(r'తగ్గ|decrease|reduce|\bdown\b|घटा|कम').hasMatch(w);
  if (!(percent || (rupees && all)) || up == down) return null;
  final value = num.parse(number.group(1)!);
  if (value <= 0) return null;
  return (mode: '${up ? 'up' : 'down'}_${percent ? 'percent' : 'rupees'}', value: value);
}

/// "టీ 15, కాఫీ 20" = those items' new rates; "అన్నీ 10% పెంచు" = every item. Only the shop's own items change; a name
/// the shop does not have is shown and left out. అవును saves, సరిచెయ్యి = rates in the card, కాదు = nothing changes.
class AskodoxPricesSkillCard extends ConsumerStatefulWidget {
  const AskodoxPricesSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxPricesSkillCard> createState() => _PricesCardState();
}

class _PricesCardState extends ConsumerState<AskodoxPricesSkillCard> {
  List<AskodoxJson> _rows = const []; // {id, name, old_paise, new_paise}
  List<String> _unknown = const [];
  AskodoxJson? _bulkBody;
  final Map<int, TextEditingController> _price = {};
  bool _busy = false, _editing = false, _done = false;
  String _line = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    if (widget.said.trim().isNotEmpty) unawaited(_read(widget.said));
  }

  @override
  void dispose() {
    for (final c in _price.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _setRows(List<AskodoxJson> rows) {
    for (final c in _price.values) {
      c.dispose();
    }
    _price.clear();
    for (var i = 0; i < rows.length; i++) {
      _price[i] = TextEditingController(text: '${askodoxPosInt(rows[i]['new_paise']) ~/ 100}');
    }
    _rows = rows;
  }

  Future<void> _read(String words) async {
    if (words.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _line = '';
    });
    try {
      final bulk = askodoxBulkPriceWords(words);
      if (bulk != null) {
        await _showBulk({'scope': 'all', 'mode': bulk.mode, 'value': bulk.value, 'round_paise': 100});
        return;
      }
      final out = await _repo.deskMenuParse(widget.businessId, words);
      // The reader marks names the shop already has; their ids come from the shop's own menu (same name match).
      final idOf = {
        for (final m in askodoxPosList((await _repo.deskMenu(widget.businessId))['items']))
          '${m['name']}'.trim().toLowerCase(): '${m['id']}',
      };
      if (!mounted) return;
      final parsed = askodoxPosList(out['items']);
      setState(() {
        _bulkBody = null;
        _setRows([
          for (final r in parsed)
            if (r['exists'] == true && idOf['${r['name']}'.trim().toLowerCase()] != null && askodoxPosInt(r['price_paise']) > 0)
              {
                'id': idOf['${r['name']}'.trim().toLowerCase()],
                'name': r['name'],
                'old_paise': r['old_price_paise'],
                'new_paise': r['price_paise'],
              },
        ]);
        _unknown = [
          for (final r in parsed)
            if (r['exists'] != true || idOf['${r['name']}'.trim().toLowerCase()] == null) '${r['name']}',
        ];
        _busy = false;
        if (_rows.isEmpty) {
          _line = askodoxWords(_te, 'మీ ఐటమ్స్‌లో ఈ పేర్లు దొరకలేదు. ఉదా: "టీ 15" లేదా "అన్నీ 10% పెంచు".',
              'None of these are your items. Example: "tea 15" or "all up 10%".');
        }
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(_te);
        });
      }
    }
  }

  int _rateOf(int i) => ((num.tryParse(_price[i]?.text.trim() ?? '') ?? 0) * 100).round();

  /// The old and the new price of every item, before the yes. [line] = why it is shown again.
  Future<void> _showBulk(AskodoxJson body, {String line = ''}) async {
    final out = await _repo.bulkPrice(widget.businessId, body);
    if (!mounted) return;
    setState(() {
      _bulkBody = body;
      _unknown = const [];
      _setRows([
        for (final l in askodoxPosList(out['items']))
          if (l['changes'] == true) {'id': l['id'], 'name': l['name'], 'old_paise': l['old_paise'], 'new_paise': l['new_paise']},
      ]);
      _editing = false;
      _busy = false;
      _line = _rows.isEmpty ? askodoxWords(_te, 'ఏ ఐటమ్ ధరా మారదు.', 'No item price would change.') : line;
    });
  }

  bool get _edited => [for (var i = 0; i < _rows.length; i++) i].any((i) => _rateOf(i) != askodoxPosInt(_rows[i]['new_paise']));

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      var n = 0;
      if (_bulkBody != null && !_edited) {
        final out = await _repo.bulkPrice(widget.businessId, _bulkBody!, apply: true, shown: _rows);
        n = askodoxPosInt(out['changed']);
      } else {
        for (var i = 0; i < _rows.length; i++) {
          final rate = _rateOf(i);
          if (rate <= 0 || rate == askodoxPosInt(_rows[i]['old_paise'])) continue;
          await _repo.updateProduct(widget.businessId, '${_rows[i]['id']}', {'price_paise': rate});
          n++;
        }
      }
      if (!mounted) return;
      final said = askodoxWords(_te, '${askodoxHowMany(n, 'ఐటమ్', 'ఐటమ్స్')} ధరలు మార్చాను.', 'Changed the price of $n items.');
      setState(() {
        _busy = false;
        _done = true;
        _line = said;
      });
      widget.onDone?.call(said);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(_te);
        });
      }
      if (mounted && e.code == 'prices_changed' && _bulkBody != null) {
        try {
          await _showBulk(_bulkBody!, line: e.message(_te)); // the prices as they are now, then a new yes
        } on AskodoxPosException catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_done) return _Note(_line, key: const Key('askodoxSkillPricesDone'));
    if (_rows.isEmpty && !_busy) {
      final missing = _unknown.isEmpty ? '' : '${askodoxWords(te, 'మీ ఐటమ్స్‌లో లేవు', 'Not your items')}: ${_unknown.join(', ')}';
      return _AskInChat('shop_prices', askodoxSkillQuestion('shop_prices', te: te),
          line: [_line, missing].where((s) => s.isNotEmpty).join('\n'));
    }
    return Container(
      key: const Key('askodoxSkillPrices'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (_rows.isNotEmpty) ...[
          for (var i = 0; i < _rows.length && i < 40; i++)
            Padding(
              key: Key('askodoxSkillPricesRow-$i'),
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Expanded(
                    child: Text('${_rows[i]['name']}  ${_rs(askodoxPosInt(_rows[i]['old_paise']))} →',
                        style: const TextStyle(fontSize: 15))),
                SizedBox(
                  width: 90,
                  child: _editing
                      ? TextField(
                          key: Key('askodoxSkillPricesPrice-$i'),
                          controller: _price[i],
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(prefixText: '₹'),
                          onChanged: (_) => setState(() {}),
                        )
                      : Text(_rs(_rateOf(i)), textAlign: TextAlign.end, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          if (_rows.length > 40) Text('+ ${_rows.length - 40}', style: TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillPrices',
            busy: _busy,
            onYes: () => unawaited(_save()),
            editing: _editing,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() {
              _done = true;
              _line = askodoxWords(te, 'సరే, ఏ ధరా మార్చలేదు.', 'Okay, no price was changed.');
            }),
          ),
        ],
        if (_unknown.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${askodoxWords(te, 'మీ ఐటమ్స్‌లో లేవు', 'Not your items')}: ${_unknown.join(', ')}',
                  key: const Key('askodoxSkillPricesUnknown'), style: TextStyle(fontSize: 13, color: AskodoxLook.muted))),
        if (_busy && _rows.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        if (_line.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_line, key: const Key('askodoxSkillPricesLine'))),
        TextButton(
          key: const Key('askodoxSkillPricesBig'),
          onPressed: () => unawaited(context.push('/pos/${widget.businessId}/prices')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (ధరల పేజీ)', 'See it big (prices page)')),
        ),
      ]),
    );
  }
}

// ============================================================================================ stock in

/// "పాలు 20, బ్రెడ్ 10 వచ్చాయి": the shop's own items and the counts said (the counter's own reader). Nothing said =
/// the items running low, with the usual order count to start from. అవును adds them to stock (a purchase entry per item),
/// సరిచెయ్యి = - / + per row, కాదు = nothing changes.
class AskodoxStockInSkillCard extends ConsumerStatefulWidget {
  const AskodoxStockInSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxStockInSkillCard> createState() => _StockInCardState();
}

class _StockInCardState extends ConsumerState<AskodoxStockInSkillCard> {
  List<AskodoxJson> _menu = const [];
  final Map<String, int> _qty = {};
  final Map<String, String> _names = {};
  bool _loading = true, _busy = false, _editing = false, _done = false, _fromLow = false, _failed = false;
  String _line = '';
  final _words = TextEditingController();
  final _once = AskodoxSaveOnce();

  /// Per item: what is in the books from this card, and what was sent and never answered (it may be in as well).
  final Map<String, int> _in = {}, _sent = {};
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final menu = [for (final m in askodoxPosList((await _repo.deskMenu(widget.businessId))['items'])) m];
      if (!mounted) return;
      _menu = menu;
      for (final m in menu) {
        _names['${m['id']}'] = '${m['name']}';
      }
      if (widget.said.trim().isNotEmpty && _hear(widget.said)) {
        setState(() => _loading = false);
        return;
      }
      try {
        final low = (await _repo.shopAutomations(widget.businessId))['low_stock'];
        if (low is Map) {
          final lines = [
            for (final g in askodoxPosList(low['suppliers'])) ...askodoxPosList(g['lines']),
            ...askodoxPosList(low['no_supplier']),
          ];
          for (final l in lines.take(12)) {
            _qty['${l['product_id']}'] = askodoxPosInt(l['qty_milli']);
            _names['${l['product_id']}'] = '${l['name']}';
          }
          _fromLow = _qty.isNotEmpty;
        }
      } catch (_) {}
      if (mounted) setState(() => _loading = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  bool _hear(String words) {
    final heard = askodoxHearBill(words, [for (final m in _menu) AskodoxPosItemRef.fromJson(m, itemNo: askodoxPosInt(m['item_no']))]);
    if (heard.lines.isEmpty) return false;
    _qty.clear();
    for (final l in heard.lines) {
      _qty[l.item.id] = (_qty[l.item.id] ?? 0) + l.qtyMilli;
    }
    _fromLow = false;
    return true;
  }

  /// [qty] more (or less) of an item goes in; the same thing keeps its id until an answer came.
  Future<void> _put(String item, int qty) async {
    _sent[item] = qty;
    try {
      await _once.save([item, _in[item] ?? 0, qty], (id) => _repo.stock(widget.businessId, {
            'product_id': item, 'kind': qty > 0 ? 'purchase' : 'adjustment', 'qty_milli': qty, 'client_txn_id': id,
            if (qty < 0) 'reason': 'corrected in the chat',
          }));
    } on AskodoxPosException catch (e) {
      if (!e.retryable) _sent.remove(item);
      rethrow;
    }
    _sent.remove(item);
    _in[item] = (_in[item] ?? 0) + qty;
  }

  /// Tapped again after half of them went, or after a count was changed: only what is missing goes, never the whole count again.
  Future<void> _save() async {
    setState(() => _busy = true);
    var n = 0;
    try {
      for (final item in {..._qty.keys, ..._in.keys, ..._sent.keys}) {
        final want = _qty[item] ?? 0;
        if (_sent[item] case final open? when open != want - (_in[item] ?? 0)) await _put(item, open);
        final missing = want - (_in[item] ?? 0);
        if (missing != 0) await _put(item, missing);
        if (want > 0) n++;
      }
      if (!mounted) return;
      final said = askodoxWords(_te, '${askodoxHowMany(n, 'ఐటమ్', 'ఐటమ్స్')} స్టాక్ ఎక్కించాను.', 'Added stock for $n items.');
      setState(() {
        _busy = false;
        _done = true;
        _line = said;
      });
      widget.onDone?.call(said);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = n == 0 ? e.message(_te) : '${askodoxWords(_te, '$n ఎక్కాయి, మిగతావి ఆగాయి', '$n added, the rest stopped')}: ${e.message(_te)}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_loading) return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
    if (_done) return _Note(_line, key: const Key('askodoxSkillStockDone'));
    if (_failed) {
      return _notCome(te, const AskodoxPosException('network').message(te), () {
        setState(() {
          _failed = false;
          _loading = true;
        });
        unawaited(_load());
      });
    }
    if (_menu.isEmpty) {
      return _Note(askodoxWords(te, 'ముందు షాప్ ఐటమ్స్ పెట్టాలి. "ఐటమ్స్ పెట్టు" అని చెప్పండి.', 'Add your shop items first. Say "add items".'),
          key: const Key('askodoxSkillStockNoItems'));
    }
    if (_qty.isEmpty) {
      return _AskInChat('shop_stock_in',
          askodoxWords(te, 'ఏ ఐటమ్స్ ఎన్ని వచ్చాయి? ఉదా: "పాలు 20, బ్రెడ్ 10".', 'What came in, how many? Example: "milk 20, bread 10".'),
          line: widget.said.trim().isEmpty ? '' : askodoxWords(te, 'ఈ పేర్లు మీ ఐటమ్స్‌లో లేవు.', 'These names are not your items.'));
    }
    return Container(
      key: const Key('askodoxSkillStock'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(
          _fromLow
              ? askodoxWords(te, 'ఇవి తక్కువగా ఉన్నాయి. ఎన్ని వచ్చాయో సరిచూడండి.', 'These are running low. Check how many came.')
              : askodoxWords(te, 'ఈ స్టాక్ ఎక్కించనా?', 'Add this stock?'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        for (final e in _qty.entries.toList())
          Row(key: Key('askodoxSkillStockRow-${e.key}'), children: [
            Expanded(child: Text(_names[e.key] ?? '', style: const TextStyle(fontSize: 15))),
            if (_editing)
              TextButton(
                  key: Key('askodoxSkillStockLess-${e.key}'),
                  onPressed: () => setState(() => _qty[e.key] = (e.value - 1000).clamp(0, 1 << 40)),
                  child: const Text('−', style: TextStyle(fontSize: 20))),
            Text(askodoxQtyShort(e.value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (_editing)
              TextButton(
                  key: Key('askodoxSkillStockMore-${e.key}'),
                  onPressed: () => setState(() => _qty[e.key] = e.value + 1000),
                  child: const Text('+', style: TextStyle(fontSize: 20))),
          ]),
        if (_editing) ...[
          TextField(
            key: const Key('askodoxSkillStockWords'),
            controller: _words,
            decoration: InputDecoration(hintText: askodoxWords(te, 'పాలు 20, బ్రెడ్ 10', 'milk 20, bread 10')),
            onSubmitted: (w) => setState(() {
              if (!_hear(w)) _line = askodoxWords(te, 'ఈ పేర్లు మీ ఐటమ్స్‌లో లేవు.', 'These names are not your items.');
            }),
          ),
        ],
        const SizedBox(height: 10),
        if (_qty.values.any((q) => q > 0))
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillStock',
            busy: _busy,
            onYes: () => unawaited(_save()),
            editing: _editing,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() {
              _done = true;
              _line = _in.isEmpty
                  ? askodoxWords(te, 'సరే, స్టాక్ ఏమీ మారలేదు.', 'Okay, stock was not changed.')
                  : askodoxWords(te, 'సరే, మిగతాది ఎక్కించలేదు.', 'Okay, the rest was not added.');
            }),
          ),
        if (_line.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_line, key: const Key('askodoxSkillStockLine'))),
        TextButton(
          key: const Key('askodoxSkillStockBig'),
          onPressed: () => unawaited(context.push('/pos/${widget.businessId}/items')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (స్టాక్ పేజీ)', 'See it big (stock page)')),
        ),
      ]),
    );
  }
}

// ============================================================================================ catalogue in

/// The first web link in [words] ("మా సైట్ myshop.in నుంచి పెట్టు" -> https://myshop.in), or ''.
String askodoxLinkInWords(String words) {
  final m = RegExp(r'(https?://\S+|(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:in|com|shop|store|net|org|co|online|site)(?:/\S*)?)',
          caseSensitive: false)
      .firstMatch(words);
  if (m == null) return '';
  final link = m.group(1)!.replaceAll(RegExp(r'[).,;!?]+$'), '');
  return link.toLowerCase().startsWith('http') ? link : 'https://$link';
}

/// Items in from what the shop already has: a menu / rate-list photo, a shelf photo (each pack cut out with its MRP),
/// ONE shop video (the video the person just sent in the chat is read at once) or the shop's own website. ASKODOX reads
/// it; the person sees every item with its rate and says అవును / సరిచెయ్యి / కాదు. Nothing is saved before అవును; an item
/// without a rate is asked in the card; a website is saved only after it is shown to be the shop's own (the code).
class AskodoxCatalogSkillCard extends ConsumerStatefulWidget {
  const AskodoxCatalogSkillCard({super.key, required this.businessId, this.said = '', this.start = 'video', this.onDone});
  final String businessId;
  final String said;

  /// 'video' (the chat's video when there is one) or 'site' (a link in [said] is read at once).
  final String start;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxCatalogSkillCard> createState() => _CatalogCardState();
}

class _CatalogCardState extends ConsumerState<AskodoxCatalogSkillCard> {
  List<AskodoxJson> _rows = const [];
  final Map<int, TextEditingController> _price = {};
  String _from = '';
  bool _busy = false;
  bool _editing = false;
  bool _done = false;
  bool _askLink = false;
  String _line = '';
  String _site = '';
  bool _siteOk = false;
  String _code = '';
  final _link = TextEditingController();
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final link = askodoxLinkInWords(widget.said);
      if (widget.start == 'site') {
        if (link.isNotEmpty) {
          unawaited(_readSite(link));
        } else {
          setState(() => _askLink = true);
        }
        return;
      }
      final handed = ref.read(askodoxCatalogVideoProvider);
      if (handed != null && handed.fresh) unawaited(_readVideo(handed.bytes, handed.mimeType));
    });
  }

  @override
  void dispose() {
    _link.dispose();
    for (final c in _price.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _failWords(AskodoxPosException e) => e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
      ? askodoxWords(_te, 'AI Credits అయిపోయాయి. ఐటమ్స్ చెప్పండి లేదా రాయండి.', 'AI Credits are used up. Say or type the items.')
      : e.detail == 'VIDEO_TOO_LARGE'
          ? askodoxWords(_te, 'వీడియో చాలా పెద్దది. 3 నిమిషాల లోపు వీడియో పెట్టండి.', 'That video is too large. Use one under 3 minutes.')
          : e.retryable
              ? askodoxWords(_te, 'చదవడం పూర్తి కాలేదు — నెట్ బాగున్నచోట మళ్ళీ పంపండి.', 'Could not finish reading — try again on a better network.')
              : e.message(_te);

  /// One read -> the rows of the card (or one plain line when nothing came out).
  Future<void> _run(String from, Future<AskodoxJson> Function() read, String empty) async {
    setState(() {
      _busy = true;
      _from = from;
      _askLink = false;
      _line = from == 'video'
          ? askodoxWords(_te, 'వీడియో చూస్తున్నాను... (2-3 నిమిషాలు పట్టొచ్చు)', 'Watching the video... (may take 2-3 minutes)')
          : askodoxWords(_te, 'చదువుతున్నాను...', 'Reading...');
    });
    AskodoxJson? out;
    var note = '';
    try {
      out = await read();
    } on AskodoxPosException catch (e) {
      note = _failWords(e);
    }
    if (!mounted) return;
    final rows = out == null ? const <AskodoxJson>[] : [for (final m in askodoxPosList(out['items'])) Map<String, Object?>.from(m)];
    if (out != null && rows.isEmpty) {
      note = out['blocked'] == true
          ? askodoxWords(_te, 'మీ వెబ్‌సైట్ ASKODOX ని లోపలికి రానివ్వలేదు. ఐటమ్స్ పేర్లు, రేట్లు చెప్పండి.', 'Your website did not let ASKODOX in. Say the item names and rates.')
          : empty;
    }
    for (final c in _price.values) {
      c.dispose();
    }
    _price.clear();
    for (var i = 0; i < rows.length; i++) {
      final p = askodoxPosInt(rows[i]['price_paise']);
      _price[i] = TextEditingController(text: p > 0 ? '${p ~/ 100}' : '');
    }
    setState(() {
      _busy = false;
      _rows = rows;
      _line = note;
      if (from == 'site' && out != null) {
        _siteOk = out['verified'] == true;
        _code = '${out['verify_code'] ?? ''}';
      }
      _editing = rows.any((r) => !askodoxDeskMenuSavable(r));
    });
  }

  Future<void> _photo(String what, String source) async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    if (picked.any((a) => a.bytes.length > 4400000)) {
      setState(() => _line = askodoxWords(_te, 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.', 'That photo is too large. Use a smaller one.'));
      return;
    }
    final images = [for (final a in picked.take(4)) {'data': base64Encode(a.bytes), 'mime': a.mimeType}];
    await _run(
        what,
        () => what == 'shelf' ? _repo.deskMenuShelf(widget.businessId, images) : _repo.deskMenuPhoto(widget.businessId, images),
        what == 'shelf'
            ? askodoxWords(_te, 'షెల్ఫ్ ఫోటో నుంచి ఏ ప్యాకెట్ చదవలేకపోయాను. దగ్గరగా, వెలుతురులో తీయండి.', 'Could not read any pack. Take the photo closer, in good light.')
            : askodoxWords(_te, 'ఫోటో నుంచి చదవలేకపోయాను. స్పష్టమైన ఫోటో తీయండి.', 'Could not read that photo. Take a clearer one.'));
  }

  Future<void> _pickVideo() async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('video')).where((a) => a.isVideo).toList();
    if (picked.isEmpty || !mounted) return;
    await _readVideo(picked.first.bytes, picked.first.mimeType);
  }

  Future<void> _readVideo(Uint8List bytes, String mime) async {
    ref.read(askodoxCatalogVideoProvider.notifier).state = null;
    if (bytes.length > 60 * 1024 * 1024) {
      setState(() => _line = askodoxWords(_te, 'వీడియో చాలా పెద్దది. 3 నిమిషాల లోపు వీడియో పెట్టండి.', 'That video is too large. Use one under 3 minutes.'));
      return;
    }
    await _run(
        'video',
        () => _repo.deskMenuVideo(widget.businessId, AskodoxUpload.bytes(bytes, mime: mime)),
        askodoxWords(_te, 'వీడియోలో అమ్మే ఐటమ్స్ కనపడలేదు. ఒక్కో ఐటమ్ దగ్గరగా చూపించి, పేరు-రేటు చెబుతూ తీయండి.',
            'No items for sale found. Show each item up close and say its name and price.'));
  }

  Future<void> _readSite(String url) async {
    _site = url;
    await _run('site', () => _repo.deskMenuSite(widget.businessId, url),
        askodoxWords(_te, 'ఈ వెబ్‌సైట్‌లో అమ్మే ఐటమ్స్ కనపడలేదు. ఒక ఐటమ్ పేజీ లింక్ పెట్టి చూడండి.', 'No items for sale found on this website. Try one item page link.'));
  }

  int _rateOf(int i) => ((num.tryParse(_price[i]?.text.trim() ?? '') ?? 0) * 100).round();

  AskodoxJson _withRate(int i) {
    final rate = _rateOf(i);
    return {..._rows[i], 'price_paise': rate > 0 ? rate : askodoxPosInt(_rows[i]['price_paise'])};
  }

  Future<void> _save() async {
    if (_from == 'site' && !_siteOk) {
      setState(() => _line = askodoxWords(_te, 'ముందు ఇది మీ వెబ్‌సైట్ అని చూపించండి (పై కోడ్).', 'First show this website is yours (the code above).'));
      return;
    }
    final all = [for (var i = 0; i < _rows.length; i++) _withRate(i)];
    final ready = all.where(askodoxDeskMenuSavable).toList();
    if (ready.isEmpty) {
      setState(() {
        _editing = true;
        _line = askodoxWords(_te, 'రేట్లు చెప్పండి. రేటు లేనివి సేవ్ కావు.', 'Tell the rates. Items without a rate are not saved.');
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final out = _from == 'site'
          ? await _repo.deskMenuSiteImport(widget.businessId, ready)
          : await _repo.deskMenuImport(widget.businessId, ready);
      if (!mounted) return;
      final left = all.length - ready.length;
      final said = askodoxWords(
          _te,
          '${out['created'] ?? ready.length} కొత్త, ${out['updated'] ?? 0} మార్పు.${left > 0 ? ' $left రేటు లేనివి వదిలేశాను.' : ''}',
          '${out['created'] ?? ready.length} new, ${out['updated'] ?? 0} updated.${left > 0 ? ' Left out $left without a rate.' : ''}');
      setState(() {
        _busy = false;
        _done = true;
        _line = said;
      });
      widget.onDone?.call(said);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _line = e.message(_te);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_done) return _Note(_line, key: const Key('askodoxSkillCatalogDone'));
    final reading = _busy && _rows.isEmpty;
    return Container(
      key: const Key('askodoxSkillCatalog'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (_rows.isEmpty && !reading) ..._choose(te),
        if (reading) const Padding(padding: EdgeInsets.only(bottom: 8), child: LinearProgressIndicator()),
        if (_rows.isNotEmpty) ...[
          Text(askodoxWords(te, '${askodoxHowMany(_rows.length, 'ఐటమ్ దొరికింది', 'ఐటమ్స్ దొరికాయి')}. సరిగ్గా ఉన్నాయా?', 'Found ${_rows.length} items. Are they right?'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          if (_from == 'site' && !_siteOk) _prove(te),
          for (var i = 0; i < _rows.length && i < 40; i++) _row(i, te),
          if (_rows.length > 40)
            Text(askodoxWords(te, 'ఇంకా ${_rows.length - 40} — అవును అంటే అన్నీ పెడతాను.', '${_rows.length - 40} more — yes adds them all.'),
                style: TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillCatalog',
            busy: _busy,
            onYes: () => unawaited(_save()),
            editing: _editing,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() {
              _done = true;
              _line = askodoxWords(te, 'సరే, ఏమీ పెట్టలేదు.', 'Okay, nothing was added.');
            }),
          ),
        ],
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_line, key: const Key('askodoxSkillCatalogLine'), style: const TextStyle(fontSize: 15))),
        TextButton(
          key: const Key('askodoxSkillCatalogBig'),
          onPressed: () => unawaited(context.push('/desk/${widget.businessId}/menu')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (ఐటమ్స్ పేజీ)', 'See it big (items page)')),
        ),
      ]),
    );
  }

  List<Widget> _choose(bool te) => [
        Text(askodoxWords(te, 'ఐటమ్స్ ఎక్కడ ఉన్నాయి? చూపించండి, నేను చదువుతాను.', 'Where are the items? Show me, I will read them.'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(askodoxWords(te, 'మీరు అవును అనే వరకు ఏదీ సేవ్ కాదు.', 'Nothing is saved before your yes.'), style: TextStyle(color: AskodoxLook.muted)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _pill('askodoxSkillCatalogPhoto', askodoxWords(te, 'మెనూ / రేట్ల ఫోటో', 'Menu / rate photo'), () => _photo('photo', 'camera')),
          _pill('askodoxSkillCatalogGallery', askodoxWords(te, 'గ్యాలరీ ఫోటో', 'Gallery photo'), () => _photo('photo', 'photos')),
          _pill('askodoxSkillCatalogShelf', askodoxWords(te, 'షెల్ఫ్ ఫోటో', 'Shelf photo'), () => _photo('shelf', 'camera')),
          _pill('askodoxSkillCatalogVideo', askodoxWords(te, 'షాప్ వీడియో', 'Shop video'), _pickVideo),
          _pill('askodoxSkillCatalogSite', askodoxWords(te, 'వెబ్‌సైట్', 'Website'), () async {
            setState(() => _askLink = true);
          }),
        ]),
        if (_askLink) ...[
          const SizedBox(height: 10),
          TextField(
            key: const Key('askodoxSkillCatalogLink'),
            controller: _link,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(hintText: 'myshop.in'),
            onSubmitted: (_) => unawaited(_readLink()),
          ),
          const SizedBox(height: 8),
          FilledButton(
              key: const Key('askodoxSkillCatalogLinkRead'),
              onPressed: _busy ? null : () => unawaited(_readLink()),
              child: Text(askodoxWords(te, 'చదువు', 'Read'))),
        ],
      ];

  Future<void> _readLink() async {
    final link = askodoxLinkInWords(_link.text.trim());
    if (link.isEmpty) {
      setState(() => _line = askodoxWords(_te, 'వెబ్‌సైట్ లింక్ రాయండి. ఉదా: myshop.in', 'Type the website link. Example: myshop.in'));
      return;
    }
    await _readSite(link);
  }

  Widget _pill(String key, String label, Future<void> Function() onTap) => OutlinedButton(
        key: Key(key),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: _busy ? null : () => unawaited(onTap()),
        child: Text(label),
      );

  Widget _prove(bool te) => Container(
        key: const Key('askodoxSkillCatalogProve'),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              askodoxWords(te, 'ఇది మీ వెబ్‌సైట్ అని ఒక్కసారి చూపించండి: మీ ASKODOX నంబర్ లేదా ఈ కోడ్ వెబ్‌సైట్‌లో పెట్టండి.',
                  'Prove once that this website is yours: put your ASKODOX number or this code on it.'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          SelectableText(_code, key: const Key('askodoxSkillCatalogCode'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1)),
          TextButton(
              key: const Key('askodoxSkillCatalogRecheck'),
              onPressed: _busy ? null : () => unawaited(_readSite(_site)),
              child: Text(askodoxWords(te, 'పెట్టాను — మళ్లీ చెక్ చేయి', 'Done — check again'))),
        ]),
      );

  Widget? _thumb(AskodoxJson m) {
    final own = '${m['photo_b64'] ?? ''}';
    if (own.isNotEmpty) {
      try {
        return ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(base64Decode(own), width: 40, height: 40, fit: BoxFit.cover, gaplessPlayback: true));
      } catch (_) {
        return null;
      }
    }
    final photoRef = '${m['photo'] ?? ''}';
    return photoRef.isEmpty ? null : AskodoxMasterThumb(photoRef: photoRef);
  }

  Widget _row(int i, bool te) {
    final r = _rows[i];
    final rate = _rateOf(i);
    final ask = r['ask_price'] == true && rate <= 0;
    final extra = [for (final k in ['brand', 'pack']) if ('${r[k] ?? ''}'.trim().isNotEmpty) '${r[k]}'.trim()].join(' · ');
    final thumb = _thumb(r);
    return Padding(
      key: Key('askodoxSkillCatalogRow-$i'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        if (thumb != null) ...[thumb, const SizedBox(width: 8)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (extra.isNotEmpty) Text(extra, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          ]),
        ),
        SizedBox(
          width: 90,
          child: _editing
              ? TextField(
                  key: Key('askodoxSkillCatalogPrice-$i'),
                  controller: _price[i],
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(prefixText: '₹'),
                  onChanged: (_) => setState(() {}),
                )
              : Text(rate > 0 ? _rs(rate) : (ask ? askodoxWords(te, 'ధర అడగండి', 'Ask the price') : '₹ ?'),
                  textAlign: TextAlign.end, style: const TextStyle(fontSize: 16)),
        ),
      ]),
    );
  }
}

// ============================================================================================ money: dues

/// How many words of [name] were said in [words], in any script ("రాజు" = "Raju"). A short ending is allowed
/// ("రాజుకి"); a one-letter initial never counts.
int askodoxNameHits(String name, String words) {
  List<String> split(String t) =>
      // "వెంకట్" is written vemkat, Venkat with an n: the nasal before a consonant is one sound.
      askodoxLatin(t.toLowerCase())
          .replaceAll(RegExp('m(?=[bcdfgjklnpqrstvwxz])'), 'n')
          .split(RegExp(r'[^a-z]+'))
          .where((w) => w.length > 1)
          .toList();
  // Seetha / Sita / సీత, Swamy / స్వామి.
  String flat(String w) => w
      .replaceAll('oo', 'u')
      .replaceAll('ee', 'i')
      .replaceAll('th', 't')
      .replaceAll('dh', 'd')
      .replaceAll(RegExp(r'y$'), 'i')
      .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
  final said = split(words);
  return split(name).where((n) {
    final nf = flat(n), ns = askodoxSound(n);
    return said.any((w) {
      final wf = flat(w);
      if (nf == wf || (nf.length >= 4 && wf.startsWith(nf) && wf.length - nf.length <= 3)) return true;
      // The consonants alone are too thin for a short name (Raju / Raja): the vowels above must agree there.
      return ns.length >= 3 && askodoxSameSound(ns, askodoxSound(w));
    });
  }).length;
}

/// Who the said words name among the people who owe ("రాజు 500 ఇచ్చాడు" -> Raju, ₹500), whatever script the name was
/// saved in. One clear name only; an amount over that person's due is dropped (never guessed). Null = nobody, or more
/// than one name fits as well.
({AskodoxJson person, int? paise})? askodoxDuePick(List<AskodoxJson> people, String words) {
  final hits = [for (final p in people) (p, askodoxNameHits('${p['name']}', words))];
  final best = hits.fold(0, (m, h) => h.$2 > m ? h.$2 : m);
  if (best == 0) return null;
  final hit = [for (final h in hits) if (h.$2 == best) h.$1];
  if (hit.length != 1) return null;
  final paise = askodoxSpokenRupees(askodoxLatinDigits(words));
  final due = askodoxPosInt(hit.single['due_paise']);
  return (person: hit.single, paise: paise != null && paise > 0 && paise <= due ? paise : null);
}

/// "Who paid the due?": the people who owe (biggest first), a said name opens that person with the amount; అవును =
/// the money is written on their bills oldest first (cash or UPI), సరిచెయ్యి = the amount / way, కాదు = nothing. After the
/// money: a receipt to send on WhatsApp. A person with nothing paid yet gets a reminder message (sent by the owner).
class AskodoxDuesSkillCard extends ConsumerStatefulWidget {
  const AskodoxDuesSkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxDuesSkillCard> createState() => _DuesCardState();
}

class _DuesCardState extends ConsumerState<AskodoxDuesSkillCard> {
  List<AskodoxJson> _people = const [];
  int _total = 0;
  bool _loaded = false;
  AskodoxPosException? _failed;
  AskodoxJson? _person;
  final _amount = TextEditingController();
  String _pay = 'cash';
  bool _editing = false;
  bool _busy = false;
  bool _done = false;
  int _got = 0;
  int _left = 0;
  String _line = '';
  String _shop = '';
  final _payment = AskodoxDuePayment();
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_repo.shopState(widget.businessId).then((s) {
      if (mounted) _shop = '${s['name'] ?? ''}';
    }, onError: (_) {}));
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _read();
      if (!mounted) return;
      final pick = askodoxDuePick(_people, widget.said);
      if (pick != null) _open(pick.person, paise: pick.paise);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _failed = e);
    }
  }

  /// The dues as they are written now.
  Future<AskodoxJson> _read() async {
    final d = await _repo.dues(widget.businessId);
    if (mounted) {
      setState(() {
        _people = askodoxPosList(d['people']).toList()
          ..sort((a, b) => askodoxPosInt(b['due_paise']).compareTo(askodoxPosInt(a['due_paise'])));
        _total = askodoxPosInt(d['total_paise']);
        _loaded = true;
        _failed = null;
      });
    }
    return d;
  }

  String _name(AskodoxJson p) => '${p['name']}'.trim().isEmpty ? askodoxWords(_te, 'పేరు లేదు', 'No name') : '${p['name']}';

  void _open(AskodoxJson p, {int? paise}) => setState(() {
        _payment.fresh();
        _person = p;
        _amount.text = '${(paise ?? askodoxPosInt(p['due_paise'])) ~/ 100}';
        _pay = RegExp(r'upi|phonepe|gpay|ఫోన్‌పే|యూపీఐ', caseSensitive: false).hasMatch(widget.said) ? 'upi' : 'cash';
        _editing = false;
        _line = '';
      });

  int get _paise => ((num.tryParse(_amount.text.trim()) ?? 0) * 100).round();

  Future<void> _collect() async {
    final te = _te;
    final person = _person;
    if (person == null || _busy) return;
    final due = askodoxPosInt(person['due_paise']);
    final amount = _paise;
    if (amount <= 0 || amount > due) {
      setState(() {
        _editing = true;
        _line = amount <= 0
            ? askodoxWords(te, 'ఎంత ఇచ్చారో రాయండి.', 'Type how much they paid.')
            : askodoxWords(te, 'బాకీ ${askodoxStepRupees(due)} కంటే ఎక్కువ రాయలేం.', 'Cannot be more than the due ${askodoxStepRupees(due)}.');
      });
      return;
    }
    setState(() => _busy = true);
    final out = await _payment.take(_repo, widget.businessId, person, amount, _pay, again: () async {
      try {
        return await _read();
      } catch (_) {
        return null;
      }
    });
    if (!mounted) return;
    if (out.failed case final e?) {
      // What is written is read again: only the rest is asked, the part that went in is never typed a second time.
      setState(() {
        _busy = false;
        if (out.read) _person = out.now;
        if (out.got > 0 && out.now != null) _amount.text = '${(amount - out.got) ~/ 100}';
        _line = out.got > 0
            ? (te
                ? '${askodoxStepRupees(out.got)} రాశాను, మిగతాది రాయలేకపోయాను: ${e.message(te)}'
                : askodoxFill('Saved {0}; these could not be saved: {1}', [askodoxStepRupees(out.got), e.message(te)]))
            : e.message(te);
      });
      return;
    }
    ref.read(askodoxMoneySaidProvider)(cash: _pay == 'cash' ? out.got : 0, online: _pay == 'cash' ? 0 : out.got);
    final said = te
        ? '${_name(person)} నుండి ${askodoxStepRupees(out.got)} వచ్చింది. మిగిలిన బాకీ ${askodoxStepRupees(out.left)}.'
        : askodoxFill('Got {0} from {1}. Due left {2}.', [askodoxStepRupees(out.got), _name(person), askodoxStepRupees(out.left)]);
    setState(() {
      _busy = false;
      _done = true;
      _got = out.got;
      _left = out.left;
      _line = said;
    });
    widget.onDone?.call(said);
  }

  Future<void> _whatsApp(String text) async {
    final opened = await askodoxOpenOutside(null, Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), source: 'skill_card');
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _line = askodoxWords(_te, 'WhatsApp తెరుచుకోలేదు — మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open — message copied.'));
    }
  }

  String get _shopName => _shop.isEmpty ? 'ASKODOX' : _shop;

  Future<void> _remind(AskodoxJson p) => _whatsApp(askodoxWords(
      _te,
      '$_shopName: ${_name(p)} గారు, మీ బాకీ ${askodoxStepRupees(askodoxPosInt(p['due_paise']))} ఉంది. వీలైనప్పుడు కట్టండి. ధన్యవాదాలు 🙏',
      '$_shopName: ${_name(p)}, your due is ${askodoxStepRupees(askodoxPosInt(p['due_paise']))}. Please pay when you can. Thank you 🙏'));

  @override
  Widget build(BuildContext context) {
    final te = _te;
    if (_done) {
      final person = _person!;
      return Container(
        key: const Key('askodoxSkillDuesDone'),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: _box,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(_line, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('askodoxSkillDuesReceipt'),
            onPressed: () => unawaited(_whatsApp(askodoxWords(
                te,
                '$_shopName: ${_name(person)} గారు, ${askodoxStepRupees(_got)} అందింది. మిగిలిన బాకీ ${askodoxStepRupees(_left)}. ధన్యవాదాలు 🙏',
                '$_shopName: ${_name(person)}, we received ${askodoxStepRupees(_got)}. Balance due ${askodoxStepRupees(_left)}. Thank you 🙏'))),
            child: Text(askodoxWords(te, 'రసీదు WhatsApp లో పంపు', 'Send the receipt on WhatsApp')),
          ),
        ]),
      );
    }
    final person = _person;
    if (_failed case final e?) {
      return _notCome(te, e.message(te), () {
        setState(() => _failed = null);
        unawaited(_load());
      }, retry: e.retryable);
    }
    return Container(
      key: const Key('askodoxSkillDues'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (!_loaded) const LinearProgressIndicator(),
        if (_loaded && person == null) ...[
          Text(
              _people.isEmpty
                  ? askodoxWords(te, 'ఎవరూ బాకీ లేరు.', 'Nobody owes you.')
                  : askodoxWords(te, 'మొత్తం బాకీ ${askodoxStepRupees(_total)}. ఎవరు ఇచ్చారు?', 'Total due ${askodoxStepRupees(_total)}. Who paid?'),
              key: const Key('askodoxSkillDuesTotal'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          for (final p in _people.take(8))
            Padding(
              key: Key('askodoxSkillDuesPerson-${p['name']}-${p['last4']}'),
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _open(p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text('${_name(p)}  ·  ${askodoxStepRupees(askodoxPosInt(p['due_paise']))}',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
                TextButton(
                  key: Key('askodoxSkillDuesRemind-${p['name']}-${p['last4']}'),
                  onPressed: () => unawaited(_remind(p)),
                  child: Text(askodoxWords(te, 'గుర్తు చేయి', 'Remind')),
                ),
              ]),
            ),
          if (_people.length > 8)
            Text(askodoxWords(te, 'ఇంకా ${_people.length - 8} మంది — పేరు చెప్పండి.', '${_people.length - 8} more — say the name.'),
                style: TextStyle(color: AskodoxLook.muted)),
        ],
        if (person != null) ...[
          Text(
              askodoxWords(te, '${_name(person)} బాకీ ${askodoxStepRupees(askodoxPosInt(person['due_paise']))}. ఇంత ఇచ్చారా?',
                  '${_name(person)} owes ${askodoxStepRupees(askodoxPosInt(person['due_paise']))}. Did they pay this much?'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (_editing)
            TextField(
              key: const Key('askodoxSkillDuesAmount'),
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(prefixText: '₹'),
              onChanged: (_) => setState(() {}),
            )
          else
            Text(askodoxStepRupees(_paise), key: const Key('askodoxSkillDuesShown'),
                style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            for (final (way, label) in [('cash', askodoxWords(te, 'క్యాష్', 'Cash')), ('upi', 'UPI')])
              ChoiceChip(
                key: Key('askodoxSkillDuesWay-$way'),
                label: Text(label),
                selected: _pay == way,
                onSelected: (_) => setState(() => _pay = way),
              ),
          ]),
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxSkillDues',
            busy: _busy,
            onYes: () => unawaited(_collect()),
            editing: _editing,
            onEdit: () => setState(() => _editing = !_editing),
            onNo: () => setState(() {
              _person = null;
              _line = _payment.begun
                  ? askodoxWords(te, 'సరే, మిగతాది రాయలేదు.', 'Okay, the rest was not written.')
                  : askodoxWords(te, 'సరే, ఏమీ రాయలేదు.', 'Okay, nothing was written.');
            }),
          ),
        ],
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_line, key: const Key('askodoxSkillDuesLine'), style: const TextStyle(fontSize: 15))),
        TextButton(
          key: const Key('askodoxSkillDuesBig'),
          onPressed: () => unawaited(context.push('/biz/${widget.businessId}/money/dues')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (బాకీల పేజీ)', 'See it big (dues page)')),
        ),
      ]),
    );
  }
}

// ============================================================================================ money: day close

/// "ఈ రోజు లెక్క": today's sales, bills, cash and online read from the shop's own bills; the cash that should be in the
/// drawer is filled in (morning cash + cash sales). అవును = the day is closed with that count (final), సరిచెయ్యి = the
/// counted cash / morning cash, కాదు = nothing. A closed day shows its summary to send on WhatsApp.
class AskodoxDaySkillCard extends ConsumerStatefulWidget {
  const AskodoxDaySkillCard({super.key, required this.businessId, this.said = '', this.onDone});
  final String businessId;
  final String said;
  final ValueChanged<String>? onDone;

  @override
  ConsumerState<AskodoxDaySkillCard> createState() => _DayCardState();
}

class _DayCardState extends ConsumerState<AskodoxDaySkillCard> {
  final String _date = askodoxPosToday();
  AskodoxJson? _day;
  AskodoxPosException? _failed;
  final _counted = TextEditingController();
  final _float = TextEditingController(text: '0');
  bool _editing = false;
  bool _busy = false;
  bool _no = false;
  String _line = '';
  String _shop = '';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_repo.shopState(widget.businessId).then((s) {
      if (mounted) _shop = '${s['name'] ?? ''}';
    }, onError: (_) {}));
  }

  @override
  void dispose() {
    _counted.dispose();
    _float.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.day(widget.businessId, _date);
      if (!mounted) return;
      final said = askodoxSpokenRupees(widget.said);
      setState(() {
        _day = d;
        _counted.text = '${(said ?? _expected) ~/ 100}';
      });
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _failed = e);
    }
  }

  AskodoxJson get _payments => askodoxPosMap(_day?['payments']);
  int _net(String m) => askodoxPosInt(askodoxPosMap(_payments[m])['net_paise']);
  int get _cash => _net('cash');
  int get _online => _payments.keys.where((k) => k != 'cash').fold(0, (sum, k) => sum + _net(k));
  int get _floatPaise => ((num.tryParse(_float.text.trim()) ?? 0) * 100).round();
  int get _expected => _floatPaise + _cash;
  int get _countedPaise => ((num.tryParse(_counted.text.trim()) ?? 0) * 100).round();

  Future<void> _close() async {
    if (_counted.text.trim().isEmpty) {
      setState(() {
        _editing = true;
        _line = askodoxWords(_te, 'డ్రాయర్‌లో ఉన్న క్యాష్ రాయండి (లేకపోతే 0).', 'Type the cash in the drawer (0 if none).');
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final d = await _repo.closeDay(widget.businessId,
          {'local_date': _date, 'opening_float_paise': _floatPaise, 'counted_cash_paise': _countedPaise});
      if (!mounted) return;
      setState(() {
        _busy = false;
        _day = d;
      });
      widget.onDone?.call(_summary(_te));
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _line = e.message(_te);
      });
      if (e.code == 'day_closed') unawaited(_load());
    }
  }

  String _summary(bool te) {
    final d = _day ?? const <String, Object?>{};
    final closed = askodoxPosMap(d['closed']);
    final shop = _shop.isEmpty ? 'ASKODOX' : _shop;
    final when = '${_date.substring(8)}/${_date.substring(5, 7)}';
    return [
      askodoxWords(te, '$shop · $when రోజు ముగింపు', '$shop · day close $when'),
      askodoxWords(te, 'అమ్మకం ${askodoxStepRupees(askodoxPosInt(d['sales_paise']))} · ${askodoxHowMany(askodoxPosInt(d['invoices']), 'బిల్లు', 'బిల్లులు')}',
          'Sales ${askodoxStepRupees(askodoxPosInt(d['sales_paise']))} · ${askodoxPosInt(d['invoices'])} bills'),
      askodoxWords(te, 'క్యాష్ ${askodoxStepRupees(_cash)} · ఆన్‌లైన్ ${askodoxStepRupees(_online)}',
          'Cash ${askodoxStepRupees(_cash)} · online ${askodoxStepRupees(_online)}'),
      if (closed.isNotEmpty)
        askodoxWords(
            te,
            'డ్రాయర్ ${askodoxStepRupees(askodoxPosInt(closed['counted_cash_paise']))} · తేడా ${askodoxStepRupees(askodoxPosInt(closed['difference_paise']))}',
            'Drawer ${askodoxStepRupees(askodoxPosInt(closed['counted_cash_paise']))} · difference ${askodoxStepRupees(askodoxPosInt(closed['difference_paise']))}'),
    ].join('\n');
  }

  Future<void> _send() async {
    final text = _summary(_te);
    final opened = await askodoxOpenOutside(null, Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), source: 'skill_card');
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _line = askodoxWords(_te, 'WhatsApp తెరుచుకోలేదు — మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open — message copied.'));
    }
  }

  Widget _fact(String label, String value, {Key? key}) => Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
          Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final d = _day;
    if (_no) return _Note(askodoxWords(te, 'సరే, రోజు ముగించలేదు.', 'Okay, the day is not closed.'), key: const Key('askodoxSkillDayNo'));
    if (_failed case final e? when d == null) {
      return _notCome(te, e.message(te), () {
        setState(() => _failed = null);
        unawaited(_load());
      }, retry: e.retryable);
    }
    final closed = askodoxPosMap(d?['closed']);
    final diff = _countedPaise - _expected;
    return Container(
      key: const Key('askodoxSkillDay'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (d == null && _line.isEmpty) const LinearProgressIndicator(),
        if (d != null) ...[
          Text(
              closed.isNotEmpty
                  ? askodoxWords(te, 'ఈ రోజు ముగిసింది.', 'Today is closed.')
                  : askodoxWords(te, 'ఈ రోజు లెక్క', "Today's count"),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          _fact(askodoxWords(te, 'అమ్మకం', 'Sales'), askodoxStepRupees(askodoxPosInt(d['sales_paise'])), key: const Key('askodoxSkillDaySales')),
          _fact(askodoxWords(te, 'బిల్లులు', 'Bills'), '${askodoxPosInt(d['invoices'])}'),
          _fact(askodoxWords(te, 'క్యాష్', 'Cash'), askodoxStepRupees(_cash)),
          _fact(askodoxWords(te, 'ఆన్‌లైన్', 'Online'), askodoxStepRupees(_online)),
          const Divider(),
          if (closed.isNotEmpty) ...[
            _fact(askodoxWords(te, 'డ్రాయర్', 'Cash drawer'), askodoxStepRupees(askodoxPosInt(closed['counted_cash_paise']))),
            _fact(askodoxWords(te, 'తేడా', 'Difference'), askodoxStepRupees(askodoxPosInt(closed['difference_paise']))),
            const SizedBox(height: 6),
            OutlinedButton(
              key: const Key('askodoxSkillDaySend'),
              onPressed: () => unawaited(_send()),
              child: Text(askodoxWords(te, 'WhatsApp లో పంపు', 'Send on WhatsApp')),
            ),
          ] else ...[
            Text(askodoxWords(te, 'డ్రాయర్‌లో ఇంత క్యాష్ ఉందా?', 'Is this much cash in the drawer?'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            if (_editing) ...[
              TextField(
                key: const Key('askodoxSkillDayCounted'),
                controller: _counted,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(prefixText: '₹', labelText: askodoxWords(te, 'డ్రాయర్‌లో క్యాష్', 'Cash in the drawer')),
                onChanged: (_) => setState(() {}),
              ),
              TextField(
                key: const Key('askodoxSkillDayFloat'),
                controller: _float,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(prefixText: '₹', labelText: askodoxWords(te, 'ఉదయం పెట్టిన క్యాష్', 'Cash put in this morning')),
                onChanged: (_) => setState(() {}),
              ),
            ] else
              Text(askodoxStepRupees(_countedPaise), key: const Key('askodoxSkillDayCountedShown'),
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
            if (diff != 0)
              Text(
                  askodoxWords(te, 'ఉండాల్సింది ${askodoxStepRupees(_expected)} · తేడా ${askodoxStepRupees(diff)}',
                      'Should be ${askodoxStepRupees(_expected)} · difference ${askodoxStepRupees(diff)}'),
                  key: const Key('askodoxSkillDayDiff'),
                  style: TextStyle(color: AskodoxLook.bad, fontWeight: FontWeight.w700)),
            Text(askodoxWords(te, 'అవును అంటే రోజు ముగుస్తుంది, తర్వాత మార్చలేం.', 'Yes closes the day; it cannot be changed after.'),
                style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
            const SizedBox(height: 10),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxSkillDay',
              busy: _busy,
              onYes: () => unawaited(_close()),
              editing: _editing,
              onEdit: () => setState(() => _editing = !_editing),
              onNo: () => setState(() => _no = true),
            ),
          ],
        ],
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_line, key: const Key('askodoxSkillDayLine'), style: const TextStyle(fontSize: 15))),
        TextButton(
          key: const Key('askodoxSkillDayBig'),
          onPressed: () => unawaited(context.push('/pos/${widget.businessId}/day')),
          child: Text(askodoxWords(te, 'పెద్దగా చూడు (రోజు ముగింపు పేజీ)', 'See it big (day close page)')),
        ),
      ]),
    );
  }
}

// ==================================================================================== a bill we BOUGHT goods with

/// The purchase bill card's whole state, kept by the CHAT TURN and not by the widget: the chat list rebuilds a card when
/// new messages come, and a refused or half-edited bill must never be read again or asked again. Also what a said / typed
/// అవును / సరిచెయ్యి / కాదు answers ([answer] null = nothing is open, the words go to the chat as usual).
class AskodoxSkillCardSlot extends ChangeNotifier {
  Future<String> Function(AskodoxConfirmAnswer answer)? answer;
  bool started = false;
  bool te = true;
  AskodoxJson shop = const {};
  List<({Uint8List bytes, String mimeType})> photos = const [];
  AskodoxJson read = const {};
  final List<_BoughtLine> _lines = [];
  final supplier = TextEditingController();
  final billNo = TextEditingController();
  String supplierReadAs = '';
  String txn = askodoxNewTxnId();
  bool busy = false, reading = false, editing = false, done = false, saved = false;
  bool skipTotal = false, qtySeen = false;
  int? computed;
  String line = '';
  ValueChanged<String>? onDone, onSay;

  void changed() => notifyListeners();
}

/// The shop the person NAMED in their words ("చికెన్ అండ్ మటన్ షాప్ పేజీలో"), by sound in any script, from the shop's
/// name and its Business Kit names. Null when no shop, or more than one, fits best.
AskodoxJson? askodoxShopNamed(List<AskodoxJson> shops, String said) {
  final plain = askodoxSoundWords('shop షాప్ store స్టోర్ center సెంటర్ and అండ్ page పేజీ bill బిల్లు').toSet();
  final heard = askodoxSoundWords(said).where((w) => !plain.contains(w)).toList();
  AskodoxJson? best;
  var top = 0;
  var tie = false;
  for (final shop in shops) {
    final kit = askodoxPosMap(shop['kit']);
    final words = askodoxSoundWords([
      '${shop['name'] ?? ''}',
      for (final n in askodoxPosList(kit['names'])) '${n['en'] ?? ''} ${n['te'] ?? ''}',
    ].join(' ')).toSet().difference(plain);
    final score = words.where((w) => heard.any((h) => askodoxSameSound(w, h))).length;
    if (score > top) {
      top = score;
      best = shop;
      tie = false;
    } else if (score == top && score > 0) {
      tie = true;
    }
  }
  return tie ? null : best;
}

/// A hand slip often has no number: a number made from the photo itself, so the SAME photo is never entered twice.
String askodoxSlipNo(List<int> photo, String day) {
  var h = 0x811c9dc5;
  for (final b in photo) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  final d = day.length == 10 ? '${day.substring(8)}${day.substring(5, 7)}' : '';
  return 'SLIP-${d.isEmpty ? '' : '$d-'}${h.toRadixString(36).padLeft(7, '0')}';
}

class _BoughtLine {
  _BoughtLine(this.row)
      : name = TextEditingController(text: '${row['name'] ?? ''}'),
        qty = TextEditingController(text: _num(row['qty_milli'], 1000)),
        cost = TextEditingController(text: _num(row['cost_paise'], 100));
  final AskodoxJson row;
  final TextEditingController name, qty, cost;

  static String _num(Object? v, int by) {
    if (v is! num) return '';
    return v % by == 0 ? '${v ~/ by}' : '${v / by}';
  }

  String get unit => '${row['unit'] ?? 'pcs'}';
  int? get qtyMilli => askodoxParseMilli(qty.text);
  int? get costPaise => askodoxParsePaise(cost.text);
  bool get ready => name.text.trim().length > 1 && (qtyMilli ?? 0) > 0 && costPaise != null;
  int get amount => ready ? (qtyMilli! * costPaise! / 1000).round() : 0;

  AskodoxJson get json => {
        ...row,
        'name': name.text.trim(),
        'qty_milli': qtyMilli,
        'cost_paise': costPaise,
      };
}

/// "సరుకు కొన్నాను, ఈ బిల్లు నా షాప్‌లో ఎక్కించు" (owner 2026-12-22): the bill photo already in the chat is read with the
/// SAME reader as the Purchases page, shown as supplier + items + total for the shop he named, and అవును enters the
/// purchase and the stock. సరిచెయ్యి = every value editable here; కాదు = nothing is saved. A missing supplier name,
/// quantity or price is asked in its box, a slip with no number gets one from the photo.
class AskodoxPurchaseBillSkillCard extends ConsumerStatefulWidget {
  const AskodoxPurchaseBillSkillCard({super.key, required this.business, this.slot, this.onDone, this.onSay});
  final AskodoxJson business;
  final AskodoxSkillCardSlot? slot;
  final ValueChanged<String>? onDone;
  final ValueChanged<String>? onSay;

  @override
  ConsumerState<AskodoxPurchaseBillSkillCard> createState() => _PurchaseBillCardState();
}

class _PurchaseBillCardState extends ConsumerState<AskodoxPurchaseBillSkillCard> {
  late final AskodoxSkillCardSlot _h = widget.slot ?? AskodoxSkillCardSlot();
  late final AskodoxPosRepository _repo;
  late final StateController<AskodoxCameraWorkPhoto?> _sent;
  AskodoxJson get _shop => _h.shop;
  set _shop(AskodoxJson v) => _h.shop = v;
  List<({Uint8List bytes, String mimeType})> get _photos => _h.photos;
  set _photos(List<({Uint8List bytes, String mimeType})> v) => _h.photos = v;
  AskodoxJson get _read => _h.read;
  set _read(AskodoxJson v) => _h.read = v;
  String get _supplierReadAs => _h.supplierReadAs;
  set _supplierReadAs(String v) => _h.supplierReadAs = v;
  String get _txn => _h.txn;
  set _txn(String v) => _h.txn = v;
  bool get _busy => _h.busy;
  set _busy(bool v) => _h.busy = v;
  bool get _reading => _h.reading;
  set _reading(bool v) => _h.reading = v;
  bool get _editing => _h.editing;
  set _editing(bool v) => _h.editing = v;
  bool get _skipTotal => _h.skipTotal;
  set _skipTotal(bool v) => _h.skipTotal = v;
  bool get _qtySeen => _h.qtySeen;
  set _qtySeen(bool v) => _h.qtySeen = v;
  bool get _done => _h.done;
  set _done(bool v) => _h.done = v;
  bool get _saved => _h.saved;
  set _saved(bool v) => _h.saved = v;
  String get _line => _h.line;
  set _line(String v) => _h.line = v;
  List<_BoughtLine> get _lines => _h._lines;
  TextEditingController get _supplier => _h.supplier;
  TextEditingController get _billNo => _h.billNo;
  bool get _te => _h.te;
  String get _shopId => '${_shop['id']}';
  bool get _open => _lines.isNotEmpty && !_done && !_busy;

  /// The change goes to the turn's state; whichever card is on screen draws it (this one may be gone by then).
  @override
  void setState(VoidCallback fn) {
    fn();
    _h.changed();
  }

  void _redraw() {
    if (mounted) super.setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _repo = ref.read(askodoxPosRepositoryProvider);
    _sent = ref.read(askodoxCameraWorkPhotoProvider.notifier);
    _h.addListener(_redraw);
    if (_h.started) return;
    _h.started = true;
    _h.shop = widget.business;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final sent = _sent.state;
      if (!mounted || sent == null || !sent.fresh) return;
      _photos = [(bytes: sent.bytes, mimeType: sent.mimeType), ...sent.more];
      unawaited(_readPhotos());
    });
  }

  @override
  void dispose() {
    _h.removeListener(_redraw);
    super.dispose();
  }

  Future<void> _pick(String source) async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).take(4).toList();
    if (picked.isEmpty || !mounted) return;
    _photos = [for (final a in picked) (bytes: a.bytes, mimeType: a.mimeType)];
    await _readPhotos();
  }

  Future<void> _readPhotos() async {
    if (_photos.any((p) => p.bytes.length > 4400000)) {
      setState(() => _line = askodoxWords(_te, 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.', 'That photo is too large. Use a smaller one.'));
      return;
    }
    setState(() {
      _busy = _reading = true;
      _line = '';
    });
    AskodoxJson? out;
    var note = '';
    try {
      out = await _repo.purchaseBillPhoto(_shopId, [
        for (final p in _photos) {'data': base64Encode(p.bytes), 'mime': p.mimeType},
      ]);
    } on AskodoxPosException catch (e) {
      note = e.message(_te);
    }
    final rows = out == null || out['read'] != true ? const <AskodoxJson>[] : askodoxPosList(out['lines']);
    if (out != null && rows.isEmpty) {
      note = askodoxWords(_te, 'ఈ ఫోటోలో కొన్న బిల్లు చదవలేకపోయాను. వెలుతురులో, బిల్లు మొత్తం కనపడేలా మళ్లీ తీయండి.',
          'Could not read a purchase bill in this photo. Take it again in good light, with the whole bill in view.');
    }
    _fill(out ?? const {}, rows);
    setState(() {
      _busy = _reading = false;
      _line = note;
    });
    _h.onSay?.call(rows.isEmpty ? note : _ask(_te));
  }

  void _fill(AskodoxJson out, List<AskodoxJson> rows) {
    _read = out;
    _lines
      ..clear()
      ..addAll([for (final r in rows) _BoughtLine(r)]);
    _supplier.text = _supplierReadAs = '${out['supplier_name'] ?? ''}'.trim();
    _billNo.text = '${out['bill_no'] ?? ''}'.trim();
    _changed();
    _editing = rows.isNotEmpty && !_ready;
    _h.answer = rows.isEmpty ? null : _heard;
  }

  /// A changed bill is a new ask: the printed total is checked again, under a new transaction id.
  void _changed() {
    _skipTotal = _h.qtySeen = false;
    _h.computed = null;
    _txn = askodoxNewTxnId();
  }

  bool get _ready => _supplier.text.trim().isNotEmpty && _lines.isNotEmpty && _lines.every((l) => l.ready);
  /// GST is part of the bill only when the supplier is registered (the server's own rule).
  int get _gst => _read['registered'] != true
      ? 0
      : _lines.fold(0, (s, l) => s + (l.amount * askodoxPosInt(l.row['rate_bp']) / 10000).round());
  int get _sum => _h.computed ?? _lines.fold<int>(0, (s, l) => s + l.amount) + _gst;

  /// The rows' quantity added up, when every row has one unit.
  int? get _qtySum => _lines.any((l) => l.unit != _lines.first.unit)
      ? null
      : _lines.fold<int>(0, (s, l) => s + (l.qtyMilli ?? 0));
  int get _total => _read['total_paise'] is num && !_skipTotal ? (_read['total_paise'] as num).round() : _sum;
  String get _day => '${_read['bill_date'] ?? ''}';

  String _ask(bool te) {
    final who = _supplier.text.trim();
    final head = who.isEmpty ? '' : '$who, ';
    if (!_ready) {
      return askodoxWords(te, 'బిల్లు చదివాను: $head${_lines.length} ఐటమ్స్. ఖాళీగా ఉన్నవి చెప్పండి లేదా రాయండి.',
          'I read the bill: $head${_lines.length} items. Fill what is empty.');
    }
    final first = _lines.first;
    final what = _lines.length == 1
        ? '${first.name.text.trim()} ${first.qty.text} ${first.unit}'
        : askodoxWords(te, askodoxHowMany(_lines.length, 'ఐటమ్', 'ఐటమ్స్'), '${_lines.length} items');
    return askodoxWords(te, '$head$what, మొత్తం ${_rs(_total)}. ${_shop['name']} లో ఎక్కించనా?',
        '$head$what, total ${_rs(_total)}. Shall I enter it in ${_shop['name']}?');
  }

  /// అవును / సరిచెయ్యి / కాదు said or typed in the chat.
  Future<String> _heard(AskodoxConfirmAnswer answer) async {
    if (!_open) return askodoxWords(_te, 'ఒక్క క్షణం, పని జరుగుతోంది.', 'One moment, still working.');
    switch (answer) {
      case AskodoxConfirmAnswer.yes:
        await _save();
      case AskodoxConfirmAnswer.edit:
        setState(() => _editing = true);
        return askodoxWords(_te, 'సరే, పైన కార్డ్‌లో మార్చి అవును అనండి.', 'Okay, change it in the card above and say yes.');
      default:
        _no();
    }
    return _line;
  }

  void _no() {
    _h.answer = null;
    setState(() {
      _done = true;
      _line = askodoxWords(_te, 'సరే, ఏమీ ఎక్కించలేదు.', 'Okay, nothing was entered.');
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    final te = _te;
    if (!_ready) {
      setState(() {
        _editing = true;
        _line = _supplier.text.trim().isEmpty
            ? askodoxWords(te, 'ఎవరి దగ్గర కొన్నారు? పేరు రాయండి.', 'Who did you buy from? Write the name.')
            : askodoxWords(te, 'ఖాళీగా ఉన్న పరిమాణం, ధర నింపండి.', 'Fill the empty quantity and price.');
      });
      return;
    }
    // Owner 2026-11-26: "Total 130 kg" on the bill against what the rows add up to -- said once, the next అవును enters it.
    final written = _read['total_qty_milli'];
    final sum = _qtySum;
    if (written is num && sum != null && written.round() != sum && !_qtySeen) {
      final unit = _lines.first.unit;
      final a = _BoughtLine._num(written, 1000), b = _BoughtLine._num(sum, 1000);
      setState(() {
        _qtySeen = true;
        _line = askodoxWords(te, 'బిల్లు మీద మొత్తం $a $unit, ఐటమ్స్ కలిపితే $b $unit. ఇలాగే ఎక్కించనా?',
            'The bill says $a $unit in total, the items add up to $b $unit. Enter it like this?');
      });
      return;
    }
    if (_billNo.text.trim().isEmpty) _billNo.text = askodoxSlipNo(_photos.first.bytes, _day);
    final supplier = _supplier.text.trim();
    final known = _read['supplier_id'] != null && supplier == _supplierReadAs;
    setState(() {
      _busy = true;
      _line = '';
    });
    try {
      final out = await _repo.purchaseFromPhoto(_shopId, {
        'client_txn_id': _txn,
        if (known) 'supplier_id': _read['supplier_id'],
        // Another name typed over a known supplier: the old one's GSTIN / phone must not pull the bill back to it.
        'supplier': {if (known || _read['supplier_id'] == null) ...askodoxPosMap(_read['supplier']), 'name': supplier},
        'supplier_bill_no': _billNo.text.trim(),
        if (_day.isNotEmpty) 'bill_date': _day,
        if (_read['total_paise'] is num && !_skipTotal) 'supplier_total_paise': _read['total_paise'],
        'lines': [
          for (final l in _lines)
            {
              if (l.row['product_id'] != null) 'product_id': l.row['product_id'],
              'name': l.name.text.trim(),
              'unit': l.unit,
              'qty_milli': l.qtyMilli,
              'cost_paise': l.costPaise,
              'rate_bp': askodoxPosInt(l.row['rate_bp']),
              if (l.row['new'] == true && askodoxPosInt(l.row['price_paise']) > 0) 'price_paise': l.row['price_paise'],
              if ('${l.row['batch_no'] ?? ''}'.isNotEmpty) 'batch_no': l.row['batch_no'],
              if ('${l.row['expiry_date'] ?? ''}'.isNotEmpty) 'expiry_date': l.row['expiry_date'],
            }
        ],
      });
      _finish(askodoxPosInt(out['created_items']));
    } on AskodoxPosException catch (e) {
      setState(() {
        _busy = false;
        if (e.code == 'total_mismatch' && !_skipTotal) {
          // The rows do not add up to the amount printed on the bill: the person decides with the next అవును.
          final printed = _total;
          _skipTotal = true;
          if (e.extra['computed_paise'] case final num sum) _h.computed = sum.round();
          _txn = askodoxNewTxnId();
          _line = askodoxWords(te, 'ఐటమ్స్ కలిపితే ${_rs(_sum)}, బిల్లు మీద ${_rs(printed)}. ఐటమ్స్ లెక్కతోనే ఎక్కించనా?',
              'The items add up to ${_rs(_sum)}, the bill says ${_rs(printed)}. Enter it with the items total?');
        } else {
          _line = e.message(te);
        }
      });
    }
  }

  void _finish(int created) {
    _sent.state = null;
    _h.answer = null;
    final te = _te;
    final more = created > 0 ? askodoxWords(te, ' $created కొత్త ఐటమ్స్ చేరాయి.', ' $created new items added.') : '';
    setState(() {
      _busy = false;
      _done = _saved = true;
      _line = '${askodoxWords(te, 'బిల్లు ${_shop['name']} లో ఎక్కించాను. స్టాక్ పెరిగింది.', 'The bill is entered in ${_shop['name']}. Stock went up.')}$more';
    });
    _h.onDone?.call(_line);
  }

  Future<void> _big() async {
    final saved = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(
        builder: (_) => AskodoxPosBillPhotoScreen(
            businessId: _shopId,
            read: _lines.isEmpty
                ? null
                : {
                    ..._read,
                    'supplier_id': _supplier.text.trim() == _supplierReadAs ? _read['supplier_id'] : null,
                    if (_read['supplier_id'] != null && _supplier.text.trim() != _supplierReadAs) 'supplier': const <String, Object?>{},
                    'supplier_name': _supplier.text.trim(),
                    'bill_no': _billNo.text.trim(),
                    'lines': [for (final l in _lines) l.json],
                  })));
    if (saved == true) _finish(0);
  }

  void _toShop(AskodoxJson shop) {
    setState(() {
      _shop = shop;
      _fill(const {}, const []);
    });
    if (_photos.isNotEmpty) unawaited(_readPhotos());
  }

  @override
  Widget build(BuildContext context) {
    _h
      ..te = Localizations.localeOf(context).languageCode == 'te'
      ..onDone = widget.onDone
      ..onSay = widget.onSay;
    final te = _te;
    if (_done) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        _Note(_line, key: const Key('askodoxSkillPurchaseDone')),
        if (_saved)
          TextButton(
              key: const Key('askodoxSkillPurchaseSee'),
              onPressed: () => unawaited(context.push('/pos/$_shopId/suppliers')),
              child: Text(askodoxWords(te, 'కొనుగోళ్లు చూడు', 'See purchases'))),
      ]);
    }
    final others = [
      for (final s in ref.watch(askodoxMyShopsProvider).valueOrNull ?? const <AskodoxJson>[])
        if ('${s['id']}' != _shopId && askodoxBizAllowed('purchases', s)) s,
    ];
    return Container(
      key: const Key('askodoxSkillPurchase'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: _box,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(askodoxWords(te, 'కొన్న బిల్లు · ${_shop['name']}', 'Purchase bill · ${_shop['name']}'),
            key: const Key('askodoxSkillPurchaseShop'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        if (others.isNotEmpty)
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(askodoxWords(te, 'వేరే షాపా?', 'Another shop?'), style: TextStyle(color: AskodoxLook.muted)),
            for (final s in others)
              TextButton(
                  key: Key('askodoxSkillPurchaseShop-${s['id']}'),
                  onPressed: _busy ? null : () => _toShop(s),
                  child: Text('${s['name']}')),
          ]),
        const SizedBox(height: 6),
        if (_reading) ...[
          Text(askodoxWords(te, 'బిల్లు చదువుతున్నాను...', 'Reading the bill...'), style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ] else if (_lines.isEmpty) ...[
          Text(askodoxWords(te, 'బిల్లు ఫోటో చూపించండి, మిగతాది నేను చేస్తాను.', 'Show me the bill photo, I will do the rest.'),
              style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _pill('askodoxSkillPurchaseCamera', askodoxWords(te, 'ఫోటో తీయి', 'Take photo'), () => _pick('scan')),
            _pill('askodoxSkillPurchaseGallery', askodoxWords(te, 'గ్యాలరీ', 'Gallery'), () => _pick('photos')),
          ]),
        ] else
          ..._bill(te),
        if (_line.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_line, key: const Key('askodoxSkillPurchaseLine'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
        if (!_reading)
          TextButton(
            key: const Key('askodoxSkillPurchaseBig'),
            onPressed: _busy ? null : () => unawaited(_big()),
            child: Text(askodoxWords(te, 'పెద్దగా చూడు', 'See it big')),
          ),
      ]),
    );
  }

  List<Widget> _bill(bool te) {
    final day = _day.length == 10 ? '${_day.substring(8)}-${_day.substring(5, 7)}-${_day.substring(0, 4)}' : '';
    final facts = [if (_billNo.text.trim().isNotEmpty) '${askodoxWords(te, 'బిల్లు', 'Bill')} ${_billNo.text.trim()}', if (day.isNotEmpty) day].join(' · ');
    final gstMissing = _lines.any((l) => (l.row['ask'] as List? ?? const []).contains('rate_bp'));
    return [
      if (_editing)
        TextField(
          key: const Key('askodoxSkillPurchaseSupplier'),
          controller: _supplier,
          decoration: InputDecoration(labelText: askodoxWords(te, 'ఎవరి దగ్గర కొన్నారు?', 'Who did you buy from?')),
          onChanged: (_) => setState(() {}),
        )
      else
        Text(_supplier.text.trim(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      if (facts.isNotEmpty) Text(facts, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      const SizedBox(height: 6),
      for (var i = 0; i < _lines.length; i++) _row(i, te),
      const Divider(),
      Row(children: [
        Expanded(child: Text(askodoxWords(te, 'మొత్తం', 'Total'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        Text(_rs(_total), key: const Key('askodoxSkillPurchaseTotal'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      ]),
      if (_gst > 0) Text(askodoxWords(te, 'ఇందులో GST ${_rs(_gst)}', 'Includes GST ${_rs(_gst)}'), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      if (gstMissing)
        Text(askodoxWords(te, 'GST రేటు బిల్లులో కనపడలేదు. ఉంటే "పెద్దగా చూడు" లో ఎంచుకోండి.', 'The GST rate is not visible on the bill. If there is one, choose it in "See it big".'),
            style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      const SizedBox(height: 8),
      Text(askodoxWords(te, 'ఈ బిల్లు ఎక్కించనా? స్టాక్ కూడా పెరుగుతుంది.', 'Enter this bill? The stock goes up too.'), style: const TextStyle(fontSize: 15)),
      const SizedBox(height: 8),
      AskodoxYesNoStop(
        keyPrefix: 'askodoxSkillPurchase',
        busy: _busy,
        onYes: () => unawaited(_save()),
        editing: _editing,
        onEdit: () => setState(() => _editing = !_editing),
        onNo: _no,
      ),
    ];
  }

  /// A new item says so, with the selling price it will get (the MRP printed on the bill).
  String _isNew(_BoughtLine l, bool te) {
    if (l.row['new'] != true) return '';
    final mrp = askodoxPosInt(l.row['price_paise']);
    return mrp > 0
        ? askodoxWords(te, ' · కొత్త ఐటమ్, అమ్మే ధర ${_rs(mrp)}', ' · new item, selling price ${_rs(mrp)}')
        : askodoxWords(te, ' · కొత్త ఐటమ్', ' · new item');
  }

  Widget _row(int i, bool te) {
    final l = _lines[i];
    if (!_editing) {
      return Padding(
        key: Key('askodoxSkillPurchaseRow-$i'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.name.text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              Text('${l.qty.text} ${l.unit} × ${_rs(l.costPaise ?? 0)}${_isNew(l, te)}',
                  style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
            ]),
          ),
          Text(_rs(l.amount), style: const TextStyle(fontSize: 16)),
        ]),
      );
    }
    Widget box(String key, TextEditingController c, String label, {bool number = true}) => TextField(
          key: Key('$key-$i'),
          controller: c,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
          decoration: InputDecoration(labelText: label, isDense: true),
          onChanged: (_) => setState(_changed),
        );
    return Padding(
      key: Key('askodoxSkillPurchaseRow-$i'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // An item the shop already has keeps its name: another name here would still add stock to that item.
        if (l.row['product_id'] == null)
          box('askodoxSkillPurchaseName', l.name, askodoxWords(te, 'ఐటమ్', 'Item'), number: false)
        else
          Text(l.name.text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        Row(children: [
          Expanded(child: box('askodoxSkillPurchaseQty', l.qty, '${askodoxWords(te, 'ఎంత', 'How much')} (${l.unit})')),
          const SizedBox(width: 8),
          Expanded(child: box('askodoxSkillPurchaseCost', l.cost, '₹ / ${l.unit}')),
        ]),
        if (_lines.length > 1)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
                key: Key('askodoxSkillPurchaseRemove-$i'),
                onPressed: () => setState(() {
                      _lines.removeAt(i);
                      _changed();
                    }),
                child: Text(askodoxWords(te, 'ఇది తీసేయి', 'Remove this'))),
          ),
      ]),
    );
  }

  Widget _pill(String key, String label, Future<void> Function() onTap) => OutlinedButton(
        key: Key(key),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: _busy ? null : () => unawaited(onTap()),
        child: Text(label),
      );
}

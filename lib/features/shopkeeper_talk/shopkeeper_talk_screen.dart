import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider, askodoxAnswerTextWait, askodoxHushGuide;
import '../home/presentation/question_mic.dart';
import '../location/presentation/map_pin_picker.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import 'advisor_desk_screen.dart' show AskodoxLeadFacts;
import 'cloth_view.dart';
import 'kept_paper.dart';
import 'see_on_me.dart';
import 'talk_bill_pdf.dart';
import 'talk_print.dart';
import 'hear_all.dart';
import '../../shared/widgets/net_picture.dart';
import '../../core/net/while_in_front.dart';
import '../turn_view/turn_view.dart' show askodoxOpenTurn;

/// `/shopkeeper-talk` (owner 2026-12-24): Claude is the seller, the tester is the buyer. A free talk like standing in
/// front of a shopkeeper: words, and pictures laid into the talk. No cards, no steps; only the bill at the end is
/// fixed. A demo: nothing is ordered and nothing is paid. Design: docs/designs/shopkeeper-talk/.
///
/// With [code] or [desk] (owner 2026-12-26, docs/designs/one-counter/) the same page is a REAL shop: its own goods and
/// prices, and the yes on the bill sends a real order. [code] = the customer's own phone (the shop's or its table's order
/// code). [desk] = the shop's entrance phone, shared by everybody: it closes with the placed order (paid on the desk
/// page) or by itself when nobody speaks.
class AskodoxShopkeeperTalkScreen extends ConsumerStatefulWidget {
  const AskodoxShopkeeperTalkScreen({super.key, this.fromJoin = '', this.top, this.code = '', this.desk = '', this.lang = ''});

  /// A joining talk (join_talk_screen.dart): its owner stands in his own place as a customer.
  final String fromJoin;

  final String code;
  final String desk;

  /// The language chosen on the desk phone; '' = the app's.
  final String lang;

  /// The choice between the two demos, under the bar.
  final Widget? top;

  @override
  ConsumerState<AskodoxShopkeeperTalkScreen> createState() => _AskodoxShopkeeperTalkScreenState();
}

/// One line of the talk.
class AskodoxTalkLine {
  const AskodoxTalkLine(this.mine, this.text, {this.goods = const [], this.bill, this.see, this.lead, this.news = false});
  final bool mine;
  final String text;
  final List<Map<String, Object?>> goods;
  final Map<String, Object?>? bill;

  /// "See it on me / in my house": the thing to see (id, name, image, where).
  final Map<String, Object?>? see;

  /// What would go to an insurance / card advisor, waiting for the person's yes (or already gone).
  final Map<String, Object?>? lead;

  /// The seller spoke by himself about an order on its way: the bill or card before it still waits for its answer.
  final bool news;
}

/// "₹1,240" (Indian grouping); a missing number is ₹0.
String askodoxTalkRupees(Object? value) {
  if (value is num && (value - value.round()).abs() >= 0.005) {
    final paise = (value.abs() * 100).round(); // a real shop's ₹12.50 is not ₹13
    return '${value < 0 ? '-' : ''}${askodoxTalkRupees(paise ~/ 100)}.${'${paise % 100}'.padLeft(2, '0')}';
  }
  var n = value is num ? value.round() : 0;
  final minus = n < 0;
  if (minus) n = -n;
  var s = '$n';
  if (s.length > 3) {
    final tail = s.substring(s.length - 3);
    final head = s.substring(0, s.length - 3).replaceAllMapped(RegExp(r'(\d)(?=(\d\d)+$)'), (m) => '${m[1]},');
    s = '$head,$tail';
  }
  return '${minus ? '-' : ''}₹$s';
}

/// What one unit of a bill line costs before anything came off: its usual price, else the shop's price.
num askodoxTalkBefore(Map<String, Object?> line) {
  final usual = line['usual'], marked = line['marked'];
  final m = marked is num ? marked : 0;
  return usual is num && usual > m ? usual : m;
}

/// The PIN code inside a map address ("Vuyyuru, Andhra Pradesh 521165, India"), or ''.
String askodoxPinIn(String address) => RegExp(r'(?<!\d)[1-9]\d{5}(?!\d)').firstMatch(address)?.group(0) ?? '';

/// Opens the map and gives the marked place: its words and where it is (a provider, so tests need no map).
typedef AskodoxTalkSpot = ({String label, double lat, double lng});
final askodoxTalkMapProvider = Provider<Future<AskodoxTalkSpot?> Function(BuildContext context, String title)>((ref) => (context, title) async {
      final place = await AskodoxMapPinPicker.open(context, title: title, here: true);
      return place == null ? null : (label: place.label, lat: place.latitude, lng: place.longitude);
    });

/// Opens the shop's own UPI payment in the person's UPI app (a provider for tests).
final askodoxTalkPayProvider = Provider<Future<bool> Function(String link)>((ref) => (link) => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication));

class _AskodoxShopkeeperTalkScreenState extends ConsumerState<AskodoxShopkeeperTalkScreen> {
  final _box = TextEditingController();
  final _scroll = ScrollController();
  final _address = TextEditingController();
  final _pin = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _facts = <String, TextEditingController>{}; // what this bill still asks for, by its label (patient, age ...)
  bool _placeMissing = false;
  AskodoxTalkSpot? _spot; // marked on the map; another address typed later = it no longer stands
  bool get _spotStands => _spot != null && _address.text.contains(_spot!.label);
  String _paperNote = '';
  VoidCallback? _paperAgain;
  String _billNo = '';
  int _stars = 0;
  final _lines = <AskodoxTalkLine>[];
  String _talk = '';
  String _shop = '';
  String _note = '';
  bool _busy = false;
  bool _cloth = false; // this shop sells sarees: one photo can turn into a 360 view
  bool _myDesk = false; // this person is the invited seller
  bool _realDesk = false; // an advisor who really gets the lead
  int _visit = 0;
  bool _spoke = false; // the seller's voice may still be heard
  bool _byVoice = false; // the last words were spoken, so the seller's news is heard too
  bool _listening = false;
  final _orders = <String, Map<String, Object?>>{}; // where each order is now (services/shopkeeper_order.py)
  Timer? _newsAt;
  Future<void>? _asking;
  int _missed = 0;

  void _hush() {
    if (_spoke) askodoxHushGuide();
    _spoke = false;
  }

  String get _lang => widget.lang.isNotEmpty ? widget.lang : Localizations.localeOf(context).languageCode;
  bool get _te => _lang == 'te';

  /// A real shop, not the demo.
  bool get _real => widget.code.isNotEmpty || widget.desk.isNotEmpty;
  String get _url => _real ? '/api/me/counter-talk' : '/api/me/shopkeeper-talk';
  Map<String, Object?> get _where => {if (widget.code.isNotEmpty) 'code': widget.code, if (widget.desk.isNotEmpty) 'desk': widget.desk};
  Timer? _leaveAt;

  /// The shared phone goes back to its first page when nobody speaks any more.
  void _touched() {
    _leaveAt?.cancel();
    if (widget.desk.isEmpty) return;
    _leaveAt = Timer(const Duration(seconds: 75), () {
      if (!mounted) return;
      if (_busy || _listening) {
        _touched();
      } else if (context.canPop()) {
        context.pop();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_walkIn()));
  }

  /// The seller speaks first, as in a real shop. No answer = the page waits quietly for the person's own words.
  Future<void> _walkIn() async {
    if (!mounted || _busy || _lines.isNotEmpty) return;
    _touched();
    final lang = _lang;
    final visit = _visit;
    setState(() => _busy = true);
    ApiResult<Map<String, Object?>>? result;
    try {
      result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(_url,
          body: {'enter': true, 'text': '', 'language': lang, ..._where, if (widget.fromJoin.isNotEmpty) 'from_join': widget.fromJoin}, options: const ApiRequestOptions(timeout: Duration(seconds: 20)));
    } catch (_) {
      result = null;
    }
    if (!mounted || visit != _visit) return;
    setState(() {
      _busy = false;
      if (result case ApiSuccess<Map<String, Object?>>(:final data)) {
        _talk = '${data['talk_id'] ?? ''}';
        _myDesk = data['my_desk'] == true;
        _shop = '${data['shop'] ?? ''}';
        _lines.add(AskodoxTalkLine(false, '${data['reply'] ?? ''}'));
      } else if (_real) {
        _note = askodoxWords(_te, 'ఈ షాపు ఇప్పుడు తెరుచుకోలేదు. కాసేపటి తర్వాత పైన "మళ్ళీ మొదలు" నొక్కండి.', 'This shop did not open just now. Tap "Start again" at the top after a while.');
      } else if (widget.fromJoin.isNotEmpty) {
        // Without this answer any words would open some other shop.
        _note = askodoxWords(_te, 'మీ స్థలం తెరుచుకోలేదు. పైన "మళ్ళీ తెరువు" నొక్కండి.', 'Your place did not open. Tap "Open again" at the top.');
      }
    });
  }

  /// Where the orders are, and when the next news of one is due.
  void _takeOrders(Object? list) {
    if (list is! List) return;
    var next = 0;
    for (final o in _maps(list)) {
      _orders['${o['id']}'] = o;
      final due = o['news_in'];
      if (due is num && due > 0 && (next == 0 || due < next)) next = due.ceil();
    }
    _newsAt?.cancel();
    _newsAt = next == 0 ? null : Timer(Duration(seconds: next), _askNews);
  }

  /// Nobody spoke: the seller tells how the order goes. Never over the person's own words; a failure is asked again.
  void _askNews() {
    if (!mounted) return;
    if (_busy || _listening || _asking != null || !AskodoxWhileInFront.appInFront) {
      _newsAt = Timer(const Duration(seconds: 3), _askNews);
      return;
    }
    _asking = _news().whenComplete(() => _asking = null);
  }

  Future<void> _news() async {
    final lang = _lang;
    final visit = _visit;
    ApiResult<Map<String, Object?>>? result;
    try {
      result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(_url,
          body: {'talk_id': _talk, 'text': '', 'tick': true, 'language': lang, if (_real) 'spoken': _byVoice}, options: const ApiRequestOptions(timeout: Duration(seconds: 40)));
    } catch (_) {
      result = null;
    }
    if (!mounted || visit != _visit) return;
    if (result is! ApiSuccess<Map<String, Object?>>) {
      final gone = result is ApiError<Map<String, Object?>> && const {403, 404}.contains(result.failure.statusCode);
      if (!gone && _missed++ < 5) _newsAt = Timer(const Duration(seconds: 10), _askNews);
      return;
    }
    _missed = 0;
    final data = result.data;
    final reply = '${data['reply'] ?? ''}';
    if (reply.isNotEmpty && _byVoice && data['voice'] != false && !_listening && !_busy) {
      _spoke = true;
      try {
        await ref.read(askodoxAnswerSpeakerProvider)(askodoxAloud(data, reply), lang).timeout(askodoxAnswerTextWait);
      } catch (_) {
        // The words show now and the voice follows.
      }
      if (!mounted || visit != _visit) return;
    }
    setState(() {
      if (reply.isNotEmpty) _lines.add(AskodoxTalkLine(false, reply, news: true));
      _takeOrders(data['orders']);
    });
    if (reply.isNotEmpty) _toEnd();
  }

  @override
  void dispose() {
    _newsAt?.cancel();
    _leaveAt?.cancel();
    _hush();
    _box.dispose();
    _address.dispose();
    _pin.dispose();
    _name.dispose();
    _phone.dispose();
    for (final c in _facts.values) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  List<Map<String, Object?>> _maps(Object? list) =>
      (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });

  /// [spoken] = said by mic, so the seller answers by voice too (typed = words only).
  Future<void> _say(String words, {bool spoken = false, int stars = 0, bool yes = false}) async {
    final text = words.trim();
    if (text.isEmpty || _busy) return;
    _touched();
    _hush(); // new words: the answer before them is not talked over
    final te = _te;
    final lang = _lang;
    final visit = _visit;
    final open = _openBill;
    final card = _openLead;
    final mine = AskodoxTalkLine(true, text);
    _byVoice = spoken || (_byVoice && (yes || stars > 0 || open != null)); // a tap on the bill does not end a spoken talk
    setState(() {
      _placeMissing = false;
      _paperNote = '';
      _paperAgain = null;
      _busy = true;
      _note = '';
      _lines.add(mine);
      _box.clear();
    });
    _toEnd();
    await _asking; // the server answers one at a time
    if (!mounted || visit != _visit) return;
    ApiResult<Map<String, Object?>>? result;
    try {
      result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(_url,
          body: {
            'talk_id': _talk,
            if (_talk.isEmpty) ..._where,
            'text': text,
            'language': lang,
            if (_real) 'spoken': _byVoice,
            if (_real) 'can': const ['see', 'turn', 'paper'], // what this app draws besides the bill (an older one drew only that)
            // What stands in the bill's own boxes goes along, however the yes is given.
            if (open?['needs_place'] == true) 'place': {'address': _address.text.trim(), 'pin': _pin.text.trim(), if (_spotStands) 'lat': _spot!.lat, if (_spotStands) 'lng': _spot!.lng},
            if (open?['needs_person'] == true) 'buyer': {'name': _name.text.trim(), 'phone': _phone.text.trim()},
            if (open != null && _asked(open).isNotEmpty) 'details': {for (final label in _asked(open)) label: _factBox(label).text.trim()},
            if (stars > 0) 'stars': stars,
            // The very card this person sees now: a yes to anything else sends nothing.
            if (card != null) 'card': '${card['id'] ?? ''}',
            if (card != null && yes) 'yes': true,
          },
          options: const ApiRequestOptions(timeout: Duration(seconds: 90)));
    } catch (_) {
      result = null;
    }
    if (!mounted || visit != _visit) return; // a new shop was opened meanwhile
    if (result is ApiSuccess<Map<String, Object?>>) {
      final data = result.data;
      final placed = data['placed'];
      if (placed is Map && widget.desk.isNotEmpty && context.canPop()) {
        context.pop(placed.cast<String, Object?>()); // the desk page shows the QR and the token
        return;
      }
      _touched();
      final reply = '${data['reply'] ?? ''}';
      final bill = data['checkout'], see = data['see'], lead = data['lead'];
      // voice false = the shopper's spoken answers of the day are used up: the words only.
      if (_byVoice && reply.isNotEmpty && data['voice'] != false) {
        // In short parts with the live voice, words and voice together (owner 2026-12-25: the whole answer went to the
        // slow recording voice in one piece, so it was heard 10-20 seconds after the words).
        _spoke = true;
        try {
          await ref.read(askodoxAnswerSpeakerProvider)(askodoxAloud(data, reply), lang).timeout(askodoxAnswerTextWait);
        } catch (_) {
          // Slower than that: the words show now and the voice follows.
        }
        if (!mounted || visit != _visit) return;
      }
      setState(() {
        _busy = false;
        _stars = 0;
        _takeOrders(data['orders']);
        if (bill is Map) {
          if ('${bill['address'] ?? ''}'.isNotEmpty) _address.text = '${bill['address']}';
          if ('${bill['pin'] ?? ''}'.isNotEmpty) _pin.text = '${bill['pin']}';
          final buyer = bill['buyer'];
          final no = '${bill['no'] ?? ''}';
          if (no != _billNo) _name.clear(); // another bill: a patient's name never moves on to it
          _billNo = no;
          if (buyer is Map) {
            if ('${buyer['name'] ?? ''}'.isNotEmpty) _name.text = '${buyer['name']}';
            if ('${buyer['phone'] ?? ''}'.isNotEmpty) _phone.text = '${buyer['phone']}';
          }
        }
        _talk = '${data['talk_id'] ?? _talk}';
        _shop = '${data['shop'] ?? _shop}';
        _realDesk = data['real_desk'] == true;
        _cloth = data['cloth'] == true;
        _lines.add(AskodoxTalkLine(false, reply,
            goods: _maps(data['goods']), bill: bill is Map ? bill.cast<String, Object?>() : null,
            see: see is Map ? see.cast<String, Object?>() : null, lead: lead is Map ? lead.cast<String, Object?>() : null));
      });
      _toEnd();
      final paper = data['paper'];
      if (paper is Map) await _hand(paper.cast<String, Object?>());
      return;
    }
    final failure = result is ApiError<Map<String, Object?>> ? result.failure : null;
    setState(() {
      _busy = false;
      _stars = 0;
      _lines.remove(mine); // not heard: the words go back to the box, nothing is lost
      if (_box.text.isEmpty) _box.text = text;
      _note = switch (failure?.statusCode) {
        403 => askodoxWords(te, 'ఈ డెమో షాప్ ASKODOX స్టాఫ్, టెస్టర్లకు మాత్రమే.', 'This demo shop is only for ASKODOX staff and testers.'),
        404 => askodoxWords(te, 'ఆ సంభాషణ ముగిసింది. పైన "కొత్త షాప్" నొక్కండి.', 'That talk is over. Tap "New shop" at the top.'),
        409 => askodoxWords(te, 'సెల్లర్ ఇంకా జవాబు చెప్తున్నారు, లేదా ఈ సంభాషణ చాలా పెద్దదైంది. కాసేపు ఆగండి, లేదా "కొత్త షాప్" నొక్కండి.',
            'The seller is still answering, or this talk got too long. Wait a moment, or tap "New shop".'),
        _ => askodoxWords(te, 'జవాబు రాలేదు. మళ్ళీ పంపండి.', 'No answer came. Send it again.'),
      };
    });
  }

  /// The bill waiting for a yes, when it is the last thing said.
  Map<String, Object?>? get _openBill {
    final bill = _lines.lastWhere((l) => !l.mine && !l.news, orElse: () => const AskodoxTalkLine(false, '')).bill;
    return bill?['state'] == 'open' ? bill : null;
  }

  /// The lead card waiting for a yes, when it is the last thing said.
  Map<String, Object?>? get _openLead {
    final lead = _lines.lastWhere((l) => !l.news, orElse: () => const AskodoxTalkLine(false, '')).lead;
    return lead?['state'] == 'open' ? lead : null;
  }

  /// The details this bill still asks for: their labels.
  List<String> _asked(Map<String, Object?> bill) =>
      [for (final d in _maps(bill['details'])) if ('${d['value'] ?? ''}'.isEmpty) '${d['label']}'];

  TextEditingController _factBox(String label) => _facts.putIfAbsent(label, TextEditingController.new);

  void _yes() {
    final open = _openBill;
    final noPlace = open?['needs_place'] == true &&
        (_address.text.trim().isEmpty || !RegExp(r'^[1-9]\d{5}$').hasMatch(_pin.text.replaceAll(' ', '')));
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    final noPerson = open?['needs_person'] == true && (_name.text.trim().isEmpty || !RegExp(r'[6-9]\d{9}$').hasMatch(digits));
    final noFact = open != null && _asked(open).any((label) => _factBox(label).text.trim().isEmpty);
    if (noPlace || noPerson || noFact) {
      setState(() => _placeMissing = true);
      return;
    }
    unawaited(_say(askodoxWords(_te, 'అవును', 'Yes')));
  }

  Future<void> _onMap() async {
    final spot = await ref.read(askodoxTalkMapProvider)(context, askodoxWords(_te, 'ఎక్కడికి పంపాలి?', 'Where should it go?'));
    if (spot == null || !mounted) return;
    final label = spot.label;
    setState(() {
      _spot = spot;
      final written = _address.text.trim(); // a house number already written stays in front
      _address.text = written.isEmpty || label.contains(written) ? label : '$written, $label';
      final pin = askodoxPinIn(label);
      if (pin.isNotEmpty) _pin.text = pin;
      _placeMissing = false;
    });
  }

  /// The money goes from their own UPI app straight to the shop; whether it came, only the shop can say.
  Future<void> _payShop(String link) async {
    var opened = false;
    try {
      opened = await ref.read(askodoxTalkPayProvider)(link);
    } catch (_) {}
    if (!opened && mounted) {
      setState(() => _note = askodoxWords(_te, 'ఈ ఫోన్‌లో UPI యాప్ తెరుచుకోలేదు. క్యాష్ ఇవ్వొచ్చు, లేదా ఆర్డర్ పేజీలో QR చూడండి.',
          'No UPI app opened on this phone. You can pay cash, or see the QR on the order page.'));
    }
  }

  /// The paper the seller hands over: big on the screen, to WhatsApp, or to a printer when they spoke of one.
  Future<void> _hand(Map<String, Object?> paper) async {
    final bill = paper['bill'] is Map ? (paper['bill']! as Map).cast<String, Object?>() : null;
    if (bill == null) return;
    switch (paper['how']) {
      case 'whatsapp':
        await _whatsapp(bill);
      case 'print':
      case 'packet':
        await _print(bill, label: paper['how'] == 'packet');
      default:
        _show(bill);
    }
  }

  /// The bill as it stands now: the shop may have written the money since the yes.
  Map<String, Object?> _paperNow(Map<String, Object?> b) => askodoxTalkPaperNow(b, _orders['${b['order']}']);

  void _show(Map<String, Object?> b) => unawaited(
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AskodoxKeptPaperScreen(bill: _paperNow(b), place: _placeOf(b)))));

  Future<void> _whatsapp(Map<String, Object?> b) async {
    final te = _te;
    var sent = false;
    try {
      sent = await ref.read(askodoxPaperSendProvider)(askodoxTalkBillPaper(_paperNow(b), te: te, place: _placeOf(b)), 'bill_${b['no'] ?? ''}');
    } catch (_) {
      // The line below says it.
    }
    if (mounted && !sent) setState(() => _paperNote = askodoxWords(te, 'పంపడం కుదరలేదు. మళ్ళీ నొక్కండి.', 'It could not be sent. Tap again.'));
  }

  Future<void> _print(Map<String, Object?> b, {required bool label, bool other = false}) async {
    setState(() {
      _paperNote = '';
      _paperAgain = null;
    });
    final note = await askodoxPrintTalkPaper(context, ref, _paperNow(b), label: label, place: _placeOf(b), other: other);
    if (!mounted || note == null) return;
    setState(() {
      _paperNote = note;
      _paperAgain = () => unawaited(_print(b, label: label, other: true));
    });
  }

  /// Where it goes now: the bill's place, or the one it was changed to after the yes.
  String _placeOf(Map<String, Object?> b) {
    final changed = '${_orders['${b['order']}']?['place'] ?? ''}';
    return changed.isNotEmpty ? changed : ['${b['address'] ?? ''}', '${b['pin'] ?? ''}'].where((t) => t.isNotEmpty).join(' - ');
  }

  Future<void> _oneCloth() async {
    _hush();
    final kept = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const AskodoxClothMakeScreen()));
    if (kept == true && mounted) _newShop(); // the shop opens anew with it
  }

  void _turn(Map<String, Object?> g) {
    _hush();
    if ('${g['turn'] ?? ''}'.isNotEmpty) {
      unawaited(askodoxOpenTurn(context, '${g['turn']}', '${g['name'] ?? ''}')); // a real shop's thing: turned and zoomed, from its own video
      return;
    }
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AskodoxClothViewScreen(view: '${g['view']}', name: '${g['name'] ?? ''}', picture: '${g['image'] ?? ''}'))));
  }

  void _newShop() {
    _hush();
    _newsAt?.cancel();
    setState(() {
      _visit++;
      _orders.clear();
      _byVoice = false;
      _stars = 0;
      _placeMissing = false;
      _paperNote = '';
      _paperAgain = null;
      for (final c in _facts.values) {
        c.clear(); // another shop, another bill: a patient's name never stands on it
      }
      _lines.clear();
      _talk = '';
      _shop = '';
      _realDesk = false;
      _cloth = false;
      _note = '';
      _busy = false;
    });
    unawaited(_walkIn());
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final lastSaid = _lines.lastIndexWhere((l) => !l.news); // news never closes the bill or card before it
    return Scaffold(
      appBar: AskodoxAppBar(
        brandTile: !AskodoxLook.fresh,
        title: Text(_shop.isNotEmpty ? _shop : _real ? askodoxWords(te, 'షాపు', 'Shop') : askodoxWords(te, 'డెమో షాప్', 'Demo shop')),
        actions: [
          TextButton(
            key: const Key('askodoxTalkNewShop'),
            onPressed: _lines.isEmpty && _note.isEmpty ? null : _newShop,
            child: Text(_real ? askodoxWords(te, 'మళ్ళీ మొదలు', 'Start again') : widget.fromJoin.isEmpty ? askodoxWords(te, 'కొత్త షాప్', 'New shop') : askodoxWords(te, 'మళ్ళీ తెరువు', 'Open again'),
                style: TextStyle(color: _lines.isEmpty && _note.isEmpty ? AskodoxLook.muted : AskodoxLook.accentText)),
          ),
        ],
      ),
      body: Listener(
        onPointerDown: (_) => _touched(), // looking or scrolling is not leaving
        child: SafeArea(
        child: Column(children: [
          if (widget.top != null) widget.top!,
          Container(
            key: const Key('askodoxTalkDemoLine'),
            width: double.infinity,
            color: AskodoxLook.fresh ? null : AskodoxLook.warnBg,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(
                _realDesk
                    ? askodoxWords(te, 'మాట్లాడేది AI. సలహాదారు నిజమైన వ్యక్తి: కార్డ్ మీద అవును అంటేనే మీ నంబర్ వెళ్తుంది. ఇది సాధారణ సమాచారం, సలహా కాదు.',
                        'An AI is talking. The advisor is real: your number goes only with your yes on the card. General information, not advice.')
                    : _real
                    ? askodoxWords(te, 'మాట్లాడేది AI. షాపు, ధరలు నిజమైనవి: బిల్లు మీద అవును అంటే ఆర్డర్ షాపుకి వెళ్తుంది.',
                        'An AI is talking. The shop and its prices are real: your yes on the bill sends the order to the shop.')
                    : askodoxWords(te, 'డెమో: సెల్లర్ Claude. నిజమైన ఆర్డర్, డబ్బు లేవు.', 'Demo: Claude is the seller. No real order, no money.'),
                style: AskodoxLook.fresh
                    ? TextStyle(color: AskodoxLook.muted, fontSize: 15, height: 1.4)
                    : TextStyle(color: AskodoxLook.warnText, fontSize: 13)),
          ),
          if (_myDesk)
            TextButton(
              key: const Key('askodoxTalkMyDesk'),
              onPressed: () => unawaited(context.push('/me/advisor-desk')),
              child: Text(askodoxWords(te, 'నా సెల్లర్ డెస్క్: లీడ్లు, కాగితాలు', 'My seller desk: leads, papers')),
            ),
          // The seller's side of the same demo: one photo of a saree becomes a 360 view on this shop's shelf.
          // Only where sarees are sold (owner 2026-12-25: it stood in a hospital).
          if (_cloth)
            TextButton(
              key: const Key('askodoxTalkCloth'),
              onPressed: () => unawaited(_oneCloth()),
              child: Text(askodoxWords(te, 'నా చీర ఫోటోని 360 వ్యూ చేయి', 'Turn my saree photo into a 360 view')),
            ),
          Expanded(
            child: _lines.isEmpty && !_busy
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                          _real
                              ? askodoxWords(te, 'ఏం కావాలో చెప్పండి, రాయండి.', 'Say or write what you would like.')
                              : askodoxWords(te, 'ఏ షాప్‌కైనా వెళ్ళినట్టే మాట్లాడండి.\nమీరు అడిగిన షాప్ వెంటనే తెరుచుకుంటుంది.',
                              'Talk as if you walked into any shop.\nThe shop you ask for opens at once.'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AskodoxLook.fresh ? AskodoxLook.text : AskodoxLook.muted, fontSize: AskodoxLook.fresh ? 18 : 16, height: 1.5)),
                    ),
                  )
                : ListView(
                    key: const Key('askodoxTalkList'),
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    children: [
                      for (final (i, line) in _lines.indexed) _line(line, i == lastSaid),
                      if (_busy)
                        const Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Padding(
                            padding: EdgeInsets.all(8),
                            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                        ),
                    ],
                  ),
          ),
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(_note, key: const Key('askodoxTalkNote'), style: TextStyle(color: AskodoxLook.bad)),
            ),
          if (_paperNote.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(_paperNote, key: const Key('askodoxTalkPaperNote'), style: TextStyle(color: AskodoxLook.muted)),
            ),
          if (_paperAgain != null)
            TextButton(
                key: const Key('askodoxTalkOtherPrinter'),
                onPressed: _paperAgain,
                child: Text(askodoxWords(te, 'వేరే ప్రింటర్ / వేరే కాగితం', 'Another printer / another paper'))),
          Container(
            // The new look: this page has no chat box of its own below, so its answer box IS the counter.
            decoration: AskodoxLook.fresh
                ? BoxDecoration(color: AskodoxLook.dock, borderRadius: const BorderRadius.vertical(top: Radius.circular(24)))
                : null,
            padding: AskodoxLook.fresh ? const EdgeInsets.fromLTRB(16, 10, 8, 10) : const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: IconTheme.merge(
            data: IconThemeData(color: AskodoxLook.fresh ? AskodoxLook.dockInk : null),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: TextField(
                  key: const Key('askodoxTalkBox'),
                  controller: _box,
                  onChanged: (_) => _touched(),
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (words) => unawaited(_say(words)),
                  style: AskodoxLook.fresh ? const TextStyle(fontSize: 17, color: AskodoxLook.dockInk) : null,
                  cursorColor: AskodoxLook.fresh ? AskodoxLook.accent : null,
                  decoration: AskodoxLook.fresh
                      ? InputDecoration(
                          hintText: askodoxWords(te, 'సెల్లర్‌తో మాట్లాడండి', 'Talk to the seller'),
                          hintStyle: const TextStyle(fontSize: 17, color: AskodoxLook.dockSoft),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none)
                      : InputDecoration(hintText: askodoxWords(te, 'సెల్లర్‌తో మాట్లాడండి', 'Talk to the seller')),
                ),
              ),
              const SizedBox(width: 6),
              AskodoxQuestionMic(
                key: const Key('askodoxTalkMic'),
                lang: _lang,
                always: true,
                recordingInk: AskodoxLook.fresh ? AskodoxLook.accent : null,
                followCentre: false,
                onPhase: (phase) => _listening = phase != 'idle',
                onText: (words) => unawaited(_say(words, spoken: true)),
              ),
              IconButton(
                key: const Key('askodoxTalkSend'),
                tooltip: askodoxWords(te, 'పంపు', 'Send'),
                onPressed: _busy ? null : () => unawaited(_say(_box.text)),
                icon: Icon(Icons.send_rounded, color: AskodoxLook.fresh ? AskodoxLook.accent : AskodoxLook.accentInk),
              ),
            ]),
          )),
        ]),
      ),
      ),
    );
  }

  Widget _line(AskodoxTalkLine line, bool last) {
    if (line.mine) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Container(
          margin: const EdgeInsetsDirectional.only(start: 48, bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
              color: AskodoxLook.fresh ? AskodoxLook.saidTint : AskodoxLook.raised, borderRadius: BorderRadius.circular(AskodoxLook.fresh ? 20 : 16)),
          child: Text(line.text, style: TextStyle(color: AskodoxLook.text, fontSize: AskodoxLook.fresh ? 17 : 16, height: 1.4)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (line.text.isNotEmpty) Text(line.text, style: TextStyle(color: AskodoxLook.text, fontSize: AskodoxLook.fresh ? 17 : 16, height: 1.5)),
        AskodoxHearAll(text: line.text),
        if (line.goods.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final g in line.goods.take(3))
                Expanded(child: Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: _thing(g))),
              if (line.goods.length == 1) const Spacer(),
            ]),
          ),
        if (line.see != null)
          AskodoxSeeOnMe(
            key: ValueKey('askodoxSee-${_lines.indexOf(line)}-$_visit'),
            name: '${line.see!['name'] ?? ''}',
            imageUrl: '${line.see!['image'] ?? ''}',
            inHome: line.see!['where'] == 'in_home',
            onShown: _toEnd,
          ),
        if (line.bill != null) _bill(line.bill!, last),
        if (line.lead != null) _lead(line.lead!, last),
      ]),
    );
  }

  /// A thing laid on the counter: its picture, name and price. Not a button -- the person says what they think of it.
  Widget _thing(Map<String, Object?> g) {
    final url = '${g['image'] ?? ''}';
    final none = Container(
        height: 110,
        color: AskodoxLook.raised,
        alignment: Alignment.center,
        child: Icon(Icons.storefront_rounded, color: AskodoxLook.accentInk));
    final turns = '${g['view'] ?? ''}'.isNotEmpty || '${g['turn'] ?? ''}'.isNotEmpty; // a real one: tapped, it turns all round
    final picture = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: url.isEmpty
          ? none
          : AskodoxNetPicture(url,
              height: turns ? 190 : 110, width: double.infinity, fit: turns ? BoxFit.contain : BoxFit.cover, fallback: none),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (turns)
        InkWell(
          key: Key('askodoxTalkTurn-${g['id']}'),
          onTap: () => _turn(g),
          child: Stack(alignment: AlignmentDirectional.bottomEnd, children: [
            picture,
            Container(
              margin: const EdgeInsets.all(6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: AskodoxLook.headerBar, borderRadius: BorderRadius.circular(12)),
              child: Text(askodoxWords(_te, '360° తిప్పి చూడండి', 'Turn it 360°'),
                  style: TextStyle(color: AskodoxLook.headerInk, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ]),
        )
      else
        picture,
      const SizedBox(height: 4),
      Text('${g['name'] ?? ''}', style: TextStyle(color: AskodoxLook.text, fontSize: 14)),
      Text.rich(TextSpan(children: [
        TextSpan(text: askodoxTalkRupees(g['price']), style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w700)),
        if (g['usual'] is num && g['price'] is num && (g['usual']! as num) > (g['price']! as num))
          TextSpan(
              text: '  ${askodoxTalkRupees(g['usual'])}',
              style: TextStyle(color: AskodoxLook.muted, fontSize: 13, decoration: TextDecoration.lineThrough)),
      ])),
      // Practice goods have practice reviews, and say so.
      if (g['rating'] is num && (g['rating']! as num) > 0)
        Text(['★ ${g['rating']} ${askodoxWords(_te, 'డెమో', 'demo')}', if ('${g['review'] ?? ''}'.isNotEmpty) '"${g['review']}"'].join('  '),
            style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
    ]);
  }

  Widget _row(String name, String value, {bool strong = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Text(name,
                  style: TextStyle(color: color ?? AskodoxLook.text, fontSize: strong ? 17 : 15, fontWeight: strong ? (AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w800) : null))),
          const SizedBox(width: 12),
          Text(value,
              style: TextStyle(color: color ?? AskodoxLook.text, fontSize: strong ? 17 : 15, fontWeight: strong ? (AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w800) : null)),
        ]),
      );

  /// Where it goes: address, PIN code, map -- part of the fixed bill. An old or finished bill only shows it.
  Widget _place(Map<String, Object?> b, bool last) {
    final te = _te;
    final where = _placeOf(b);
    if (b['state'] == 'done' || !last) {
      return where.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(where, key: const Key('askodoxTalkPlace'), style: TextStyle(color: AskodoxLook.text)));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: const Key('askodoxTalkAddress'),
          controller: _address,
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(
              labelText: askodoxWords(te, 'మీ అడ్రస్ (ఎక్కడికి పంపాలి)', 'Your address (where to send it)'),
              hintText: askodoxWords(te, 'ఇంటి నంబర్, వీధి, ఊరు', 'House number, street, town')),
        ),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TextField(
              key: const Key('askodoxTalkPin'),
              controller: _pin,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: InputDecoration(labelText: askodoxWords(te, 'పిన్ కోడ్', 'PIN code'), counterText: ''),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
                key: const Key('askodoxTalkMap'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _busy ? null : () => unawaited(_onMap()),
                child: Text(askodoxWords(te, 'మ్యాప్ మీద చూపించు', 'Show on the map'), textAlign: TextAlign.center)),
          ),
        ]),
      ]),
    );
  }

  /// Whose bill it is and what a bill of this trade also says. What was told stands as words; what is not known yet is a box.
  Widget _person(Map<String, Object?> b, bool last) {
    final te = _te;
    final open = b['state'] == 'open' && last;
    final buyer = b['buyer'] is Map ? (b['buyer']! as Map).cast<String, Object?>() : const <String, Object?>{};
    final asks = open && b['needs_person'] == true;
    Widget fact(String name, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 2, child: Text(name, style: TextStyle(color: AskodoxLook.muted, fontSize: 14))),
            const SizedBox(width: 8),
            Expanded(flex: 3, child: Text(value, style: TextStyle(color: AskodoxLook.text, fontSize: 15, fontWeight: FontWeight.w600))),
          ]),
        );
    Widget box(Key key, TextEditingController words, String name, {TextInputType? keyboard}) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextField(key: key, controller: words, keyboardType: keyboard, decoration: InputDecoration(labelText: name)),
        );
    // A hospital has a patient, a room a guest: the trade's own word, else "customer".
    final called = '${b['person_called'] ?? ''}';
    final turn = b['turn'] is Map ? (b['turn']! as Map).cast<String, Object?>() : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (asks) ...[
        box(const Key('askodoxTalkName'), _name, called.isNotEmpty ? called : askodoxWords(te, 'మీ పేరు', 'Your name')),
        box(const Key('askodoxTalkPhone'), _phone, askodoxWords(te, 'ఫోన్ నంబర్', 'Phone number'), keyboard: TextInputType.phone),
        const SizedBox(height: 6),
      ] else ...[
        if ('${buyer['name'] ?? ''}'.isNotEmpty) fact(called.isNotEmpty ? called : askodoxWords(te, 'కస్టమర్ పేరు', 'Customer'), '${buyer['name']}'),
        if ('${buyer['phone'] ?? ''}'.isNotEmpty) fact(askodoxWords(te, 'ఫోన్', 'Phone'), '${buyer['phone']}'),
      ],
      if (turn != null)
        Container(
          key: const Key('askodoxTalkTurn'),
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            fact('${turn['called']}', '${turn['number']}'),
            fact(askodoxWords(te, 'ముందు ఉన్నవారు', 'Before you'), '${turn['ahead']}'),
            fact(askodoxWords(te, 'అంచనా విజిటింగ్ టైం', 'Estimated visiting time'), '${turn['at']}'),
            Text(askodoxTalkEstimateLine(te), style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
          ]),
        ),
      for (final d in _maps(b['details']))
        if ('${d['value'] ?? ''}'.isNotEmpty)
          fact('${d['label']}', '${d['value']}')
        else if (open)
          box(Key('askodoxTalkFact-${d['label']}'), _factBox('${d['label']}'), '${d['label']}'),
    ]);
  }

  /// Stars after the order: one tap; words about it are just said in the talk.
  Widget _rate(Map<String, Object?> b) {
    final kept = b['rating'] ?? _orders['${b['order']}']?['rating'];
    final stars = kept is Map && kept['stars'] is num ? (kept['stars']! as num).toInt() : _stars;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (var i = 1; i <= 5; i++)
        TextButton(
          key: Key('askodoxTalkStar-$i'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero),
          onPressed: _busy || stars > 0
              ? null
              : () {
                  setState(() => _stars = i);
                  unawaited(_say('★' * i, stars: i));
                },
          child: Text(i <= stars ? '★' : '☆',
              semanticsLabel: _te ? '$i స్టార్లు' : askodoxFill('{0} stars', [i]), style: TextStyle(color: AskodoxLook.accentInk, fontSize: 30)),
        ),
    ]);
  }

  /// Where the order is: its steps, one under the other, and how far it is now. Part of the bill, nothing to press.
  Widget _way(Map<String, Object?> order) {
    final te = _te;
    final steps = _maps(order['steps']);
    final where = '${order['where'] ?? ''}';
    final now = steps.lastIndexWhere((s) => s['done'] == true);
    return Column(key: const Key('askodoxTalkWay'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (order['state'] == 'cancelled')
        Text(askodoxWords(te, 'ఆర్డర్ రద్దు చేశాం', 'Order cancelled'), style: TextStyle(color: AskodoxLook.bad, fontWeight: FontWeight.w700)),
      for (final (i, s) in steps.indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text('${i <= now ? '●' : '○'}  ${s['text']}${i == now && where.isNotEmpty ? '\n     $where' : ''}',
              style: TextStyle(
                  color: i == now ? AskodoxLook.good : i < now ? AskodoxLook.text : AskodoxLook.muted,
                  fontSize: 15,
                  height: 1.4,
                  fontWeight: i == now ? FontWeight.w700 : null)),
        ),
    ]);
  }

  /// What goes to the advisor, and nothing before this yes. An older card only shows itself.
  Widget _lead(Map<String, Object?> lead, bool last) {
    final te = _te;
    final to = '${lead['to'] ?? ''}', state = '${lead['state']}';
    return Container(
      key: const Key('askodoxTalkLead'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(AskodoxLook.fresh ? 20 : 16), border: Border.all(color: AskodoxLook.accentText, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(te ? '$to గారికి ఇవి ఇవ్వనా?' : askodoxFill('Shall I give these to {0}?', [to]),
            style: TextStyle(color: AskodoxLook.text, fontSize: 17, fontWeight: FontWeight.w700)),
        if ('${lead['line'] ?? ''}'.isNotEmpty) Text('${askodoxWords(te, 'వారు చెప్పిన వివరం', 'In their own words')}: ${lead['line']}', style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        const SizedBox(height: 6),
        AskodoxLeadFacts(facts: lead['facts'], te: te),
        Text(
            lead['real'] == true
                ? askodoxWords(te, 'మీ ఫోన్ నంబర్ కూడా వెళ్తుంది, ఫోన్ చేయడానికే.', 'Your phone number goes too, only for this call.')
                : askodoxWords(te, 'ఇది డెమో: ఎవరికీ వెళ్ళదు.', 'This is a demo: it goes to nobody.'),
            style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        if (state == 'sent' || state == 'practice')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
                state == 'sent' ? askodoxWords(te, 'ఇచ్చాం, ఫోన్ వస్తుంది', 'Given, you will get a call') : askodoxWords(te, 'డెమో పూర్తయింది', 'Demo done'),
                key: const Key('askodoxTalkLeadDone'), style: TextStyle(color: AskodoxLook.good, fontWeight: FontWeight.w700)),
          )
        else if (last) ...[
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxTalkLead',
            busy: _busy,
            onYes: () => unawaited(_say(askodoxWords(te, 'అవును', 'Yes'), yes: true)),
            onEdit: () => unawaited(_say(askodoxWords(te, 'ఇందులో కొంచెం మార్చాలి', 'I want to change something in this'))),
            onNo: () => unawaited(_say(askodoxWords(te, 'కాదు, ఇప్పుడు వద్దు', 'No, not now'))),
          ),
        ],
      ]),
    );
  }

  /// The one fixed thing: the bill, always in the same order.
  Widget _bill(Map<String, Object?> b, bool last) {
    final te = _te;
    num n(String key) => b[key] is num ? b[key]! as num : 0;
    final real = b['real'] == true;
    final note = '${b['note'] ?? ''}';
    final order = _orders['${b['order']}'];
    return Container(
      key: const Key('askodoxTalkBill'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(AskodoxLook.fresh ? 20 : 16), border: Border.all(color: AskodoxLook.accentText, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(real ? askodoxWords(te, 'మీ బిల్లు', 'Your bill') : '${b['paper_called'] ?? ''}'.isNotEmpty ? '${b['paper_called']} (${askodoxWords(te, 'డెమో', 'demo')})' : askodoxWords(te, 'మీ బిల్లు (డెమో)', 'Your bill (demo)'), style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        if ('${b['shop'] ?? ''}'.isNotEmpty)
          Text('${b['shop']}', key: const Key('askodoxTalkBillShop'), style: TextStyle(color: AskodoxLook.text, fontSize: 18, fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w800)),
        if ('${b['shop_address'] ?? ''}'.isNotEmpty) Text('${b['shop_address']}', style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        if ('${b['no'] ?? ''}'.isNotEmpty)
          Text('${askodoxWords(te, 'బిల్లు నంబర్', 'Bill number')} ${b['no']}   ${b['date'] ?? ''}', style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
        const Divider(),
        for (final l in _maps(b['lines'])) ...[
          _row(['${l['name'] ?? ''}', if ('${l['option'] ?? ''}'.isNotEmpty) '${l['option']}', '× ${l['qty'] ?? 1}'].join('  '),
              askodoxTalkRupees(l['amount'])),
          // Both prices in sight, so what came off can be added up by the person.
          if (l['price'] is num && (l['price']! as num) < askodoxTalkBefore(l))
            Text(
                te
                    ? '${askodoxTalkRupees(askodoxTalkBefore(l))} బదులు ${askodoxTalkRupees(l['price'])}'
                    : askodoxFill('{0} instead of {1}', [askodoxTalkRupees(l['price']), askodoxTalkRupees(askodoxTalkBefore(l))]),
                style: TextStyle(color: AskodoxLook.good, fontSize: 13)),
        ],
        if (n('off') > 0) _row('${b['offer'] ?? ''}', askodoxTalkRupees(-n('off')), color: AskodoxLook.good),
        if (n('extra') > 0) _row('GST', askodoxTalkRupees(n('extra'))),
        if (b['delivery'] == true)
          _row(askodoxWords(te, 'ఇంటికి డెలివరీ', 'Home delivery'),
              n('delivery_fee') == 0 ? askodoxWords(te, 'ఉచితం', 'Free') : askodoxTalkRupees(n('delivery_fee'))),
        const Divider(),
        _row(askodoxWords(te, 'కట్టాల్సింది', 'To pay'), askodoxTalkRupees(n('total')), strong: true),
        if (n('saved') > 0)
          _row(askodoxWords(te, 'బేరంలో తగ్గింది', 'Saved by bargaining'), askodoxTalkRupees(n('saved')), color: AskodoxLook.good),
        if (n('saved_all') > n('saved'))
          Container(
            key: const Key('askodoxTalkSavedAll'),
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(10)),
            child: _row(askodoxWords(te, 'మీకు ఇప్పటికే మొత్తం తగ్గించింది', 'Total already taken off for you'), askodoxTalkRupees(n('saved_all')),
                strong: true, color: AskodoxLook.good),
          ),
        if (note.isNotEmpty) Text(note, style: TextStyle(color: AskodoxLook.muted)),
        const SizedBox(height: 6),
        _person(b, last),
        if (b['needs_place'] == true) _place(b, last),
        if (_placeMissing && last && b['state'] == 'open')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                askodoxWords(te, 'ఖాళీగా ఉన్నవి రాయండి. ఫోన్ నంబర్ 10 అంకెలు, పిన్ కోడ్ 6 అంకెలు.',
                    'Fill the empty ones. The phone number has 10 digits, the PIN code 6.'),
                key: const Key('askodoxTalkPlaceMissing'), style: TextStyle(color: AskodoxLook.bad)),
          ),
        if (b['state'] == 'done') ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Text(
                // Only a thing that travels or waits is "an order somewhere"; a doctor's visit or a seat is not.
                real
                    ? askodoxWords(te, 'నిజమైన ఆర్డర్: షాపు చెప్పినట్టు', 'A real order: as the shop says')
                    : order == null || order['state'] == 'done'
                    ? askodoxWords(te, 'పూర్తయింది (డెమో)', 'Done (demo)')
                    : const {'booked', 'visit'}.contains(order['way'])
                        ? askodoxWords(te, 'ఇప్పటివరకు (డెమో)', 'So far (demo)')
                        : askodoxWords(te, 'డెమో ఆర్డర్ ఎక్కడ ఉంది', 'Where the demo order is'),
                key: const Key('askodoxTalkDone'), style: TextStyle(color: AskodoxLook.good, fontWeight: FontWeight.w700)),
          ),
          if (order != null) _way(order),
          if (order != null && '${order['pay_link'] ?? ''}'.startsWith('upi://'))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton(
                key: const Key('askodoxTalkPay'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () => unawaited(_payShop('${order['pay_link']}')),
                child: Text(askodoxWords(te, 'షాపుకి UPI తో ₹${order['due']} కట్టు', 'Pay the shop ₹${order['due']} by UPI')),
              ),
            ),
          if (real && '${b['order'] ?? ''}'.isNotEmpty)
            TextButton(
              key: const Key('askodoxTalkTrack'),
              onPressed: () => unawaited(context.push('/order-desk/track/${b['order']}')),
              child: Text(askodoxWords(te, 'ఆర్డర్ తెరువు: డబ్బు కట్టడం, అందింది అని చెప్పడం', 'Open the order: pay, or say it has come')),
            ),
          // The seller decided that this paper is needed later: it is theirs now, on the phone (no printer in a patient's hand).
          if (b['keep_paper'] == true && order?['state'] != 'cancelled') ...[
            const SizedBox(height: 8),
            Text(askodoxWords(te, 'ఇది మీ "నా బిల్లులు"లో ఉంది. అడిగినప్పుడు ఫోన్ చూపిస్తే చాలు.', 'It is kept in your "My bills". When asked, just show the phone.'),
                key: const Key('askodoxTalkKept'), style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                    key: const Key('askodoxTalkShowPaper'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => _show(b),
                    child: Text(askodoxWords(te, 'చూపించు', 'Show'))),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                    key: const Key('askodoxTalkWhatsApp'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => unawaited(_whatsapp(b)),
                    child: const Text('WhatsApp')),
              ),
            ]),
          ],
          // Stars once it has come, on the newest order.
          if (!real && (order == null ? last || b['rating'] is Map : order['rating'] is Map || (order['state'] == 'done' && b['order'] == _orders.keys.last))) _rate(b),
        ] else if (last) ...[
          const SizedBox(height: 10),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxTalk',
            busy: _busy,
            onYes: _yes,
            onEdit: () => unawaited(_say(askodoxWords(te, 'ఇందులో కొంచెం మార్చాలి', 'I want to change something in this'))),
            onNo: () => unawaited(_say(askodoxWords(te, 'కాదు, ఇప్పుడు వద్దు', 'No, not now'))),
          ),
        ],
      ]),
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/async/within.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/image_studio_service.dart';
import '../../services/media_picker.dart';
import '../location/application/location_controller.dart';
import '../money_home/money_home_store.dart';
import '../pos/presentation/pos_common.dart' show askodoxPosTe;
import 'notice_repository.dart';
import '../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../home/domain/shopping_mode.dart';
import 'offer_home_card.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// "నోటిఫికేషన్ పంపండి" (owner 2026-11-24): subject -> AI designs the picture (or own photo) -> who gets it
/// (my shop's followers / people nearby / both) -> how many people + price -> Send. One screen, no long scroll.
class AskodoxNoticeCreateScreen extends ConsumerStatefulWidget {
  const AskodoxNoticeCreateScreen({super.key, this.shopId = '', this.say = '', this.again = '', this.edit = false});

  final String shopId;

  /// The owner's words from the chat ("ఆదివారం చికెన్ ఆఫర్ పంపు").
  final String say;

  /// An offer sent before, to send once more.
  final String again;

  /// Came with "Change": the boxes are open at once.
  final bool edit;

  @override
  ConsumerState<AskodoxNoticeCreateScreen> createState() => _AskodoxNoticeCreateScreenState();
}

class _AskodoxNoticeCreateScreenState extends ConsumerState<AskodoxNoticeCreateScreen> {
  final _subject = TextEditingController();
  final _heading = TextEditingController();
  final _offer = TextEditingController();
  late String _audience = widget.shopId.isEmpty ? 'nearby' : 'followers';
  bool _noPin = false;
  double _km = 3;
  Uint8List? _image;
  String _imageMime = '';
  bool _designing = false;
  bool _sending = false;
  AskodoxNoticeAnswer? _count;
  String _txn = 'ntc-${DateTime.now().microsecondsSinceEpoch}';
  Timer? _debounce;

  /// A shop's offer is made by ASKODOX and shown as it will arrive; the boxes open only with "Change".
  bool _making = false;
  bool _ready = false;
  bool _sent = false;
  String _ref = '';
  bool _auto = false;
  String _madeTitle = '';
  String _madeBody = '';

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
    AskodoxEyeBarWords.takeAsks('/notices/new', _words);
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseAsks('/notices/new', _words);
    _debounce?.cancel();
    _subject.dispose();
    _heading.dispose();
    _offer.dispose();
    super.dispose();
  }

  /// The shop this page is about: its own address, or the shop in view on the My Business side (opened from the chat).
  Future<void> _start() async {
    if (!mounted) return; // closed before its first frame ended
    if (widget.shopId.isEmpty && !ref.read(askodoxSellerModeProvider)) {
      if (widget.say.trim().isNotEmpty) _subject.text = widget.say.trim();
      return _refreshCount();
    }
    setState(() => _making = true);
    try {
      await ref.read(askodoxMyShopsProvider.future);
    } catch (_) {}
    if (!mounted) return;
    if (_shop == null) {
      if (widget.shopId.isNotEmpty) _say(askodoxNoticeReason('not_owner', _te));
      _audience = 'nearby';
    }
    final want = await _make(say: widget.say, again: widget.again, edit: widget.edit);
    // "ఆఫర్ అందరికీ పంపు" names no offer: the best one from the shop's own records.
    if (want.isNotEmpty && mounted) await _make(edit: widget.edit);
  }

  /// '' = made; otherwise what the words meant instead (send / no / question).
  Future<String> _make({String say = '', String again = '', bool edit = false}) async {
    final shop = '${_shop?['id'] ?? ''}';
    if (shop.isEmpty) {
      setState(() => _making = false);
      await _refreshCount();
      return '';
    }
    setState(() {
      _making = true;
      _sent = false;
    });
    final answer = await ref.read(askodoxNoticeRepositoryProvider).draft(shop,
        say: say, again: again, lang: Localizations.localeOf(context).languageCode);
    if (!mounted) return '';
    final d = answer.data;
    final want = '${d['want'] ?? ''}';
    if (answer.ok && want.isNotEmpty) {
      setState(() => _making = false);
      return want;
    }
    if (!answer.ok || d['empty'] == true) {
      if (say.trim().isNotEmpty) _subject.text = say.trim();
      setState(() => _making = false);
      if (!answer.ok) _say(askodoxNoticeReason(answer.code, _te));
      await _refreshCount();
      return '';
    }
    Uint8List? picture;
    try {
      final raw = '${d['image_base64'] ?? ''}';
      if (raw.isNotEmpty) picture = base64Decode(raw);
    } on FormatException {
      picture = null;
    }
    setState(() {
      _making = false;
      _ready = !edit;
      _heading.text = _madeTitle = '${d['title'] ?? ''}';
      _offer.text = _madeBody = '${d['body'] ?? ''}';
      _image = picture;
      _imageMime = picture == null ? '' : '${d['image_mime'] ?? ''}';
      _ref = '${d['ref'] ?? ''}';
      _auto = d['auto'] == true;
      _audience = '${d['audience'] ?? 'followers'}';
      final km = (d['radius_km'] as num?)?.toDouble() ?? 0;
      if (km > 0) _km = km;
      _noPin = d['no_pin'] == true;
      _latest.next(); // a count still on its way was for another choice
      _count = answer;
    });
    return '';
  }

  /// Words on the bar: a new offer, "send it", "no", or a question (null = the page help answers it).
  Future<String?> _words(String words) async {
    if (words.trim().isEmpty || _making || _sending || _shop == null || !_ready) return null;
    final want = await _make(say: words);
    if (!mounted) return '';
    if (want == 'send') {
      if (_stopReason(_count).isEmpty) unawaited(_send());
      return '';
    }
    if (want == 'no') {
      context.canPop() ? context.pop() : context.go('/');
      return '';
    }
    if (want == 'unclear') {
      return askodoxWords(_te, 'అర్థం కాలేదు. ఐటమ్ పేరు, ధర చెప్పండి, లేదా సరిచెయ్యి నొక్కండి.',
          'I did not get that. Say the item and the price, or tap Change.');
    }
    return want == 'question' ? null : '';
  }

  /// Why it cannot go now, said on the page instead of after the tap ('' = it can).
  String _stopReason(AskodoxNoticeAnswer? count) => askodoxNoticeStop(count?.data ?? const {});

  Map<String, Object?>? get _shop {
    final shops = ref.read(askodoxMyShopsProvider).valueOrNull ?? const [];
    final owned = [for (final s in shops) if ('${s['role']}' == 'owner') s];
    if (owned.isEmpty) return null;
    // Opened from the chat = the shop in view on the My Business side.
    final wanted = widget.shopId.isNotEmpty ? widget.shopId : ref.read(askodoxMoneyShopProvider) ?? '';
    for (final s in owned) {
      if ('${s['id']}' == wanted) return s;
    }
    if (wanted.isNotEmpty) return null; // someone else's shop is in view: never another shop's offer instead
    return owned.first;
  }

  (double?, double?) get _where {
    final place = ref.read(locationControllerProvider);
    return place.hasPlace ? (place.centre.latitude, place.centre.longitude) : (null, null);
  }

  final _latest = AskodoxLatest();

  Future<void> _refreshCount() async {
    final turn = _latest.next();
    final (lat, lon) = _where;
    final answer = await ref.read(askodoxNoticeRepositoryProvider).preview(
        audience: _audience, shopId: '${_shop?['id'] ?? ''}', km: _km, lat: lat, lon: lon);
    if (mounted && _latest.isNow(turn)) setState(() => _count = answer);
  }

  void _choose(String audience, [double? km]) {
    _latest.next();
    setState(() {
      _audience = audience;
      if (km != null) _km = km;
      _count = null;
    });
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _refreshCount);
  }

  Future<void> _design() async {
    final subject = _subject.text.trim();
    if (subject.length < 3 || _designing) {
      _say(askodoxWords(_te, 'ముందు దేని గురించో రాయండి (ఉదా: దీపావళి ఆఫర్ బిర్యానీ 20% తగ్గింపు).', 'First write the subject (e.g. Diwali offer, 20% off biryani).'));
      return;
    }
    if (_heading.text.trim().isEmpty) _heading.text = askodoxNoticeHeading(subject);
    setState(() => _designing = true);
    final result = await ref.read(imageStudioServiceProvider).edit(
          prompt: askodoxNoticeDesignPrompt(subject: subject, shop: '${_shop?['name'] ?? ''}', heading: _heading.text),
          images: const [],
          language: _te ? 'te' : 'en',
          authToken: ref.read(authSessionProvider).tokenPlaceholder,
        );
    if (!mounted) return;
    setState(() {
      _designing = false;
      if (result.ok) {
        _image = result.bytes;
        _imageMime = 'image/png';
      }
    });
    if (!result.ok) {
      _say(switch (result.code) {
        'credits_low' => askodoxNoticeReason('AI_CREDITS_LOW', _te),
        'daily_limit' => askodoxWords(_te, 'ఈరోజు AI బొమ్మలు అయిపోయాయి. మీ ఫోటో పెట్టండి.', "Today's AI pictures are used up. Add your own photo."),
        'sign_in' => askodoxNoticeReason('sign_in', _te),
        _ => askodoxWords(_te, 'బొమ్మ ఇప్పుడు రాలేదు. మళ్ళీ నొక్కండి లేదా మీ ఫోటో పెట్టండి.', 'No picture this time. Try again or add your photo.'),
      });
    }
  }

  Future<void> _photo() async {
    final picked = await ref.read(askodoxMediaPickerProvider).pick('photos');
    final photo = picked.where((p) => p.isImage).firstOrNull;
    if (photo == null || !mounted) return;
    setState(() {
      _image = photo.bytes;
      _imageMime = photo.mimeType;
    });
  }

  Future<void> _send() async {
    if (_sending) return;
    if (_heading.text.trim().isEmpty) _heading.text = askodoxNoticeHeading(_subject.text);
    if (_heading.text.trim().isEmpty) {
      _say(askodoxWords(_te, 'హెడ్డింగ్ రాయండి.', 'Write a heading.'));
      return;
    }
    setState(() => _sending = true);
    // The people and the price on the ready page were counted around the shop: nothing else goes with it.
    final (lat, lon) = _ready ? (null, null) : _where;
    final answer = await ref.read(askodoxNoticeRepositoryProvider).send(
          title: _heading.text.trim(),
          body: _offer.text.trim().isEmpty ? _subject.text.trim() : _offer.text.trim(),
          audience: _audience,
          shopId: '${_shop?['id'] ?? ''}',
          km: _km,
          lat: lat,
          lon: lon,
          image: _image,
          imageMime: _imageMime,
          clientTxnId: _txn,
          ref: _ref,
          // Changed by hand = the owner's own words now, not ASKODOX's record any more.
          auto: _auto && _heading.text.trim() == _madeTitle && _offer.text.trim() == _madeBody,
          lang: _ref.isEmpty ? '' : Localizations.localeOf(context).languageCode,
        );
    if (!mounted) return;
    setState(() => _sending = false);
    if (!answer.ok) {
      _say(askodoxNoticeReason(answer.code, _te));
      return;
    }
    final people = answer.data['people'] ?? 0;
    final cost = (answer.data['cost_paise'] as num?)?.toInt() ?? 0;
    _say(_te
        ? '✓ $people మందికి పంపుతున్నాం${cost > 0 ? ' · ${askodoxNoticeRupees(cost)}. చేరనివాళ్ళ డబ్బు తిరిగి వస్తుంది' : ''}.'
        : askodoxFill('✓ Sending to {0} people{1}.', [people, cost > 0 ? askodoxFill(' · {0}. Not delivered = money back', [askodoxNoticeRupees(cost)]) : '']));
    setState(() {
      _txn = 'ntc-${DateTime.now().microsecondsSinceEpoch}';
      _subject.clear();
      _heading.clear();
      _offer.clear();
      _image = null;
      _ref = '';
      _auto = false;
      _sent = _ready;
      _ready = false;
    });
    ref.invalidate(askodoxOfferHomeProvider);
    ref.invalidate(_askodoxMyNoticesProvider);
  }

  void _openBoxes() => setState(() => _ready = false);

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final te = _te;
    ref.watch(askodoxMyShopsProvider);
    final shop = _shop;
    final count = _count;
    final people = (count?.data['people'] as num?)?.toInt() ?? 0;
    final cost = (count?.data['cost_paise'] as num?)?.toInt() ?? 0;
    final charging = count?.data['charging'] == true;
    Widget chip(String key, String label, bool on, VoidCallback tap) => ChoiceChip(
          key: Key('askodoxNoticeAudience-$key'),
          label: Text(label),
          selected: on,
          onSelected: (_) => tap(),
        );
    if (_making || _ready || _sent) return _offerPage(te, count, people, cost, charging);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నోటిఫికేషన్ పంపండి', 'Send a notification'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          TextField(
            key: const Key('askodoxNoticeSubject'),
            controller: _subject,
            minLines: 1,
            maxLines: 2,
            maxLength: 200,
            decoration: InputDecoration(
              labelText: askodoxWords(te, 'దేని గురించి? (సబ్జెక్ట్)', 'What is it about? (subject)'),
              hintText: askodoxWords(te, 'ఉదా: సంక్రాంతి ఆఫర్ — చికెన్ కిలో ₹20 తగ్గింపు', 'e.g. Sankranti offer — ₹20 off per kg chicken'),
            ),
          ),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('askodoxNoticeDesign'),
                onPressed: _designing ? null : _design,
                icon: _designing
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_awesome_rounded),
                label: Text(askodoxWords(te, 'AI డిజైన్', 'AI design')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('askodoxNoticePhoto'),
                onPressed: _photo,
                icon: const Icon(Icons.photo_outlined),
                label: Text(askodoxWords(te, 'నా ఫోటో', 'My photo')),
              ),
            ),
          ]),
          if (_image != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Stack(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(_image!, key: const Key('askodoxNoticePicture'), height: 180, width: double.infinity,
                      fit: BoxFit.cover),
                ),
                Positioned(
                  right: 4,
                  top: 4,
                  child: IconButton.filledTonal(tooltip: askodoxIconTip(Icons.close_rounded), 
                      onPressed: () => setState(() => _image = null), icon: const Icon(Icons.close_rounded)),
                ),
              ]),
            ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxNoticeHeading'),
            controller: _heading,
            maxLength: 60,
            decoration: InputDecoration(labelText: askodoxWords(te, 'హెడ్డింగ్', 'Heading')),
          ),
          TextField(
            key: const Key('askodoxNoticeOffer'),
            controller: _offer,
            maxLength: 200,
            minLines: 1,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: askodoxWords(te, 'ఆఫర్ / వివరాలు (లింక్‌లు, నంబర్లు వద్దు)', 'Offer / details (no links or numbers)'),
            ),
          ),
          Text(askodoxWords(te, 'ఎవరికి?', 'Who gets it?'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 4, children: [
            if (shop != null)
              chip('followers', askodoxWords(te, 'నా షాప్ ఫాలోవర్స్', 'My shop followers'), _audience == 'followers',
                  () => _choose('followers')),
            for (final km in const [1.0, 3.0, 5.0, 10.0])
              chip('nearby-${km.toInt()}', te ? '${km.toInt()} కి.మీ లోపు' : askodoxFill('Within {0} km', [km.toInt()]),
                  _audience == 'nearby' && _km == km, () => _choose('nearby', km)),
            if (shop != null)
              chip('both', askodoxWords(te, 'రెండూ', 'Both'), _audience == 'both', () => _choose('both')),
          ]),
          const SizedBox(height: 8),
          Card(
            key: const Key('askodoxNoticeCount'),
            elevation: 0,
            child: ListTile(
              leading: const Icon(Icons.groups_rounded),
              title: Text(count == null
                  ? (askodoxWords(te, 'లెక్కపెడుతున్నాం…', 'Counting…'))
                  : !count.ok
                      ? askodoxNoticeReason(count.code, te)
                      : te
                          ? '$people మందికి చేరుతుంది'
                          : askodoxFill('Reaches {0} people', [people])),
              subtitle: count == null || !count.ok
                  ? null
                  : Text(charging
                      ? (te
                          ? '${askodoxNoticeRupees((count.data['rate_paise'] as num?)?.toInt() ?? 0)} ఒక్కొక్కరికి = ${askodoxNoticeRupees(cost)} (AI Credits నుంచి). చేరనివాళ్ళ డబ్బు తిరిగి వస్తుంది.'
                          : askodoxFill('{0} each = {1} from AI Credits. Not delivered = money back.', [askodoxNoticeRupees((count.data['rate_paise'] as num?)?.toInt() ?? 0), askodoxNoticeRupees(cost)]))
                      : (askodoxWords(te, 'ఇప్పుడు ఉచితం (టెస్టింగ్).', 'Free for now (testing).'))),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('askodoxNoticeSend'),
            onPressed: _sending || count == null || !count.ok || people == 0 ? null : _send,
            icon: const Icon(Icons.send_rounded),
            label: Text(askodoxWords(te, 'పంపండి', 'Send')),
          ),
          const SizedBox(height: 6),
          Text(
            askodoxWords(te, 'అందుకునేవాళ్ళు సెట్టింగ్స్ → నోటిఫికేషన్స్‌లో "ఆఫర్లు" ఆఫ్ చేయొచ్చు. ఒక్కరికి రోజుకి 3 కంటే ఎక్కువ, మీ నుంచి 1 కంటే ఎక్కువ రావు.', 'People can turn "Offers" off in Settings → Notifications. Nobody gets more than 3 a day, or more than 1 from you.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Divider(height: 28),
          Text(askodoxWords(te, 'నేను పంపినవి', 'Sent by me'), style: Theme.of(context).textTheme.titleSmall),
          const _AskodoxMyNotices(),
        ],
      ),
    );
  }
}

/// What ASKODOX made, as it will arrive: picture, words, who, how many, price -> send / change / no.
extension on _AskodoxNoticeCreateScreenState {
  Widget _offerPage(bool te, AskodoxNoticeAnswer? count, int people, int cost, bool charging) {
    if (_making) {
      return Scaffold(
        appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఆఫర్', 'Offer'))),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 14),
            Text(askodoxWords(te, 'ఆఫర్ తయారు చేస్తున్నాను…', 'Making your offer…'), key: const Key('askodoxOfferMaking')),
          ]),
        ),
      );
    }
    if (_sent) {
      return Scaffold(
        appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఆఫర్', 'Offer'))),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.check_circle_rounded, size: 64, color: AskodoxLook.good),
              const SizedBox(height: 12),
              Text(askodoxWords(te, 'ఆఫర్ వెళ్తోంది', 'Your offer is on its way'),
                  key: const Key('askodoxOfferSent'), style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                  askodoxWords(te, 'ఎంతమంది చూశారు, ఎన్ని ఆర్డర్లు వచ్చాయో 3 గంటల తర్వాత చెబుతాను.',
                      'After 3 hours I will tell you how many opened it and how many orders came.'),
                  textAlign: TextAlign.center),
              const SizedBox(height: 18),
              FilledButton(
                key: const Key('askodoxOfferSentOk'),
                onPressed: () => context.canPop() ? context.pop() : context.go('/'),
                child: Text(askodoxWords(te, 'సరే', 'OK')),
              ),
            ]),
          ),
        ),
      );
    }
    final stop = _stopReason(count);
    final who = [
      if (_audience != 'followers') te ? '${_km.toInt()} కి.మీ లోపు' : askodoxFill('within {0} km', [_km.toInt()]),
      if (_audience != 'nearby') askodoxWords(te, 'ఫాలోవర్స్', 'followers'),
    ].join(' + ');
    Widget line(String a, String b) => Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AskodoxLook.line))),
          child: Row(children: [
            Text(a, style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
            const SizedBox(width: 12),
            Expanded(
                child: Text(b,
                    textAlign: TextAlign.end, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.text))),
          ]),
        );
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఇలా వెళ్తుంది', 'This is how it goes'))),
      body: ListView(
        key: const Key('askodoxOfferPreview'),
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          if (_image != null)
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
                child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.memory(_image!, key: const Key('askodoxOfferPicture'), fit: BoxFit.contain)),
              ),
            ),
          const SizedBox(height: 10),
          Text(_heading.text, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          Text(_offer.text, style: TextStyle(fontSize: 15, height: 1.4, color: AskodoxLook.muted)),
          const SizedBox(height: 6),
          line(askodoxWords(te, 'ఎవరికి', 'Who'), who),
          line(askodoxWords(te, 'ఎంతమంది', 'How many'), '$people'),
          line(askodoxWords(te, 'ఖర్చు', 'Cost'),
              charging ? askodoxNoticeRupees(cost) : askodoxWords(te, 'ఇప్పుడు ఉచితం (టెస్టింగ్)', 'Free for now (testing)')),
          if (_noPin)
            TextButton(
                key: const Key('askodoxOfferPin'),
                onPressed: () => context.push('/me/business/${_shop?['id']}/profile'),
                child: Text(askodoxWords(te, 'షాప్ చోటు మ్యాప్‌లో పెట్టండి: దగ్గర్లో వాళ్ళకీ వెళ్తుంది',
                    'Set your shop on the map: people nearby get it too'))),
          const SizedBox(height: 8),
          if (stop.isNotEmpty)
            Text(askodoxNoticeReason(stop, te),
                key: const Key('askodoxOfferStop'), style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.bad))
          else if (charging)
            Text(askodoxWords(te, 'చేరనివాళ్ళ డబ్బు తిరిగి వస్తుంది.', 'Not delivered = money back.'),
                style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          const SizedBox(height: 12),
          if (stop == 'AI_CREDITS_LOW')
            FilledButton(
                key: const Key('askodoxOfferRecharge'),
                onPressed: () => context.push('/me/ai-credits'),
                child: Text(askodoxWords(te, 'రీఛార్జ్', 'Recharge')))
          else if (stop == 'nobody')
            FilledButton(
                key: const Key('askodoxOfferShareLink'),
                onPressed: () => context.push('/pos/${_shop?['id']}/link'),
                child: Text(askodoxWords(te, 'షాప్ లింక్ పంపు', 'Share my shop link'))),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: FilledButton(
                  key: const Key('askodoxOfferSend'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 54), padding: const EdgeInsets.symmetric(horizontal: 4)),
                  onPressed: _sending || stop.isNotEmpty ? null : _send,
                  child: _sending
                      ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(askodoxWords(te, 'పంపు', 'Send'))),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                  key: const Key('askodoxOfferEdit'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54), padding: const EdgeInsets.symmetric(horizontal: 4)),
                  onPressed: _sending ? null : _openBoxes,
                  child: FittedBox(child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change')))),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                  key: const Key('askodoxOfferNo'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54), padding: const EdgeInsets.symmetric(horizontal: 4)),
                  onPressed: _sending ? null : () => context.canPop() ? context.pop() : context.go('/'),
                  child: Text(askodoxWords(te, 'కాదు', 'No'))),
            ),
          ]),
          const SizedBox(height: 14),
          Text(askodoxWords(te, 'మార్చాలంటే కింద చెప్పండి: “ఆదివారం మటన్ ఆఫర్”', 'To change it, say it below: “Sunday mutton offer”'),
              style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          const SizedBox(height: 6),
          const _AskodoxMyNotices(folded: true),
        ],
      ),
    );
  }
}

final _askodoxMyNoticesProvider = FutureProvider.autoDispose<List<Map<String, Object?>>>(
    (ref) => ref.watch(askodoxNoticeRepositoryProvider).mine());

class _AskodoxMyNotices extends ConsumerWidget {
  const _AskodoxMyNotices({this.folded = false});

  /// Under the ready offer: one line that opens, nothing when nothing was sent.
  final bool folded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = askodoxPosTe(context);
    final rows = ref.watch(_askodoxMyNoticesProvider).valueOrNull ?? const [];
    if (rows.isEmpty && folded) return const SizedBox.shrink();
    if (rows.isEmpty) {
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(askodoxWords(te, 'ఇంకా ఏమీ పంపలేదు.', 'Nothing sent yet.')));
    }
    final list = Column(children: [
      for (final r in rows)
        ListTile(
          key: Key('askodoxNoticeMine-${r['id']}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text('${r['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(te
              ? '${r['reached']} మందికి చేరింది · ${r['opened']} మంది తెరిచారు · ${askodoxNoticeRupees((r['cost_paise'] as num?)?.toInt() ?? 0)}'
              : askodoxFill('Reached {0} · opened {1} · {2}', [r['reached'], r['opened'], askodoxNoticeRupees((r['cost_paise'] as num?)?.toInt() ?? 0)])),
          onTap: () => context.push('/notice/${r['id']}'),
        ),
    ]);
    if (!folded) return list;
    return ExpansionTile(
      key: const Key('askodoxOfferMine'),
      shape: const Border(),
      tilePadding: EdgeInsets.zero,
      title: Text(askodoxWords(te, 'నేను పంపినవి', 'Sent by me'), style: TextStyle(fontSize: 15, color: AskodoxLook.text)),
      children: [list],
    );
  }
}

/// What a receiver sees when they tap the notification (`/notice/:id`).
class AskodoxNoticeViewScreen extends ConsumerWidget {
  const AskodoxNoticeViewScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = askodoxPosTe(context);
    final answer = ref.watch(_askodoxNoticeProvider(id));
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఆఫర్', 'Offer'))),
      body: answer.when(
        loading: () => const AskodoxPageLoading(),
        error: (_, __) => Center(child: Text(askodoxNoticeReason('failed', te))),
        data: (a) {
          if (!a.ok) return Center(child: Text(askodoxNoticeReason(a.code, te)));
          final d = a.data;
          Uint8List? picture;
          try {
            final raw = '${d['image_base64'] ?? ''}';
            if (raw.isNotEmpty) picture = base64Decode(raw);
          } on FormatException {
            picture = null;
          }
          final shopId = '${d['business_id'] ?? ''}';
          return ListView(padding: const EdgeInsets.all(16), children: [
            if (picture != null)
              ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(picture, key: const Key('askodoxNoticeViewPicture'), fit: BoxFit.cover)),
            const SizedBox(height: 12),
            Text('${d['title']}', style: Theme.of(context).textTheme.headlineSmall),
            if ('${d['from_shop'] ?? ''}'.isNotEmpty)
              Text('${d['from_shop']}', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Text('${d['body']}'),
            const SizedBox(height: 16),
            if (d['result'] case final Map r)
              AskodoxOfferNumbers(
                  te: te,
                  reached: (r['reached'] as num?)?.toInt() ?? 0,
                  opened: (r['opened'] as num?)?.toInt() ?? 0,
                  orders: (r['orders'] as num?)?.toInt() ?? 0)
            else ...[
              if ('${d['order_code'] ?? ''}'.isNotEmpty)
                FilledButton.icon(
                  key: const Key('askodoxNoticeOrder'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: () => context.push('/order-desk?code=${Uri.encodeQueryComponent('${d['order_code']}')}'),
                  icon: const Icon(Icons.shopping_cart_rounded),
                  label: Text(askodoxWords(te, 'ఆర్డర్', 'Order')),
                ),
              const SizedBox(height: 8),
              Row(children: [
                if ('${d['phone'] ?? ''}'.isNotEmpty)
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('askodoxNoticeCall'),
                      onPressed: () => unawaited(launchUrl(Uri(scheme: 'tel', path: '+91${d['phone']}'))),
                      icon: const Icon(Icons.call_rounded),
                      label: Text(askodoxWords(te, 'కాల్', 'Call')),
                    ),
                  ),
                if ('${d['phone'] ?? ''}'.isNotEmpty && d['lat'] != null) const SizedBox(width: 8),
                if (d['lat'] != null)
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('askodoxNoticeWay'),
                      onPressed: () => unawaited(launchUrl(
                          Uri.parse('https://www.google.com/maps/dir/?api=1&destination=${d['lat']},${d['lon']}'),
                          mode: LaunchMode.externalApplication)),
                      icon: const Icon(Icons.directions_rounded),
                      label: Text(askodoxWords(te, 'దారి', 'Directions')),
                    ),
                  ),
              ]),
              if (shopId.isNotEmpty)
                TextButton.icon(
                  key: const Key('askodoxNoticeOpenShop'),
                  onPressed: () => context.push('/shops/$shopId'),
                  icon: const Icon(Icons.storefront_rounded),
                  label: Text(askodoxWords(te, 'షాప్ చూడండి', 'See the shop')),
                ),
            ],
            if (d['mine'] != true)
            TextButton(
              key: const Key('askodoxNoticeTurnOff'),
              onPressed: () => context.push('/settings/notifications'),
              child: Text(askodoxWords(te, 'ఇలాంటివి వద్దా? ఆఫ్ చేయండి', "Don't want these? Turn them off")),
            ),
          ]);
        },
      ),
    );
  }
}

final _askodoxNoticeProvider = FutureProvider.autoDispose.family<AskodoxNoticeAnswer, String>(
    (ref, id) => ref.watch(askodoxNoticeRepositoryProvider).open(id));

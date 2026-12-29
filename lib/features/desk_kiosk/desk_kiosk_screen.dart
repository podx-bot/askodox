import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/early_access.dart' show askodoxEarlyAccessFull;
import '../../core/net/shop_changes_watch.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/askodox_breakpoints.dart';
import '../camera_eyes/screen_rest.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider, askodoxGuideSpeakerProvider;
import '../home/presentation/question_mic.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import 'desk_kiosk_logic.dart';
import 'package:podx/shared/widgets/askodox_brand.dart';
import '../../shared/widgets/icon_tips.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/talk_lines.dart';

/// ASKODOX Desk (owner 2026-12-04, design canvas XihJBk8qG1vv3md6rwWirN): the shop's own phone or tablet on the
/// entrance desk. A customer walks up -> reads / talks -> the order fills itself -> one "Confirm" -> the OWNER's UPI QR
/// (or cash at the counter) -> a token. ASKODOX never holds the money. The phone is pinned to this screen; only the
/// owner's PIN (kept on this phone as a hash) takes it out. Phone = 3 steps, tablet / iPad = menu and order side by side.
class AskodoxDeskKioskScreen extends ConsumerStatefulWidget {
  const AskodoxDeskKioskScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxDeskKioskScreen> createState() => _DeskKioskState();
}

class _DeskKioskState extends ConsumerState<AskodoxDeskKioskScreen> {
  static const _device = MethodChannel('com.askodox.app/device');

  AskodoxDeskStage _stage = AskodoxDeskStage.welcome;
  final _cart = AskodoxDeskCart();
  List<AskodoxJson> _menu = const [];
  String _shop = '';
  Object? _error;
  bool _loading = true;
  String _lang = 'te';
  String _group = '';
  String _reply = '';
  AskodoxDeskWay _way = AskodoxDeskWay.parcel;
  bool _busy = false;
  String _txn = askodoxNewTxnId();
  AskodoxJson? _order;
  AskodoxJson? _pay;
  bool _cash = false;
  bool _locked = false;
  String? _pinHash;
  Timer? _idle;
  AskodoxWhileInFront? _poll;
  // Speed fix 5: the money's notice answers at once; the 3 s check stays for a customer standing at the desk.
  late final AskodoxShopWatch _watch;

  String get _pinKey => 'askodox.desk.pin.v1.${widget.businessId}';
  bool get _te => _lang == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  /// Telugu / Hindi / English line for the customer's chosen language.
  String _t(String te, String en, [String? hi]) => switch (_lang) {
        'te' => te,
        'hi' => hi ?? en,
        _ => en,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _lang = askodoxPosTe(context) ? 'te' : 'en');
    });
    AskodoxEyeBarWords.takeQuick(_barPattern, _fromBar);
    unawaited(_load());
    unawaited(_screenOn(true));
    _watch = AskodoxShopWatch(
        businessId: widget.businessId, ask: askodoxShopAsk(ref.read(askodoxSignedApiProvider)), onChange: _check)
      ..start();
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseQuick(_barPattern, _fromBar);
    _idle?.cancel();
    _poll?.stop();
    _watch.stop();
    unawaited(_screenOn(false));
    super.dispose();
  }

  // through the one keeper of the screen: a camera watching behind this page never lets it go dark
  Future<void> _screenOn(bool on) => on ? AskodoxScreenRest.instance.watch(this, dim: false) : AskodoxScreenRest.instance.stop(this);

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _pinHash = prefs.getString(_pinKey);
      final got = await Future.wait<Object?>([_repo.business(widget.businessId), _repo.keptMenu(widget.businessId)]);
      if (!mounted) return;
      setState(() {
        _shop = '${askodoxPosMap(got[0])['name'] ?? ''}';
        _menu = [for (final m in askodoxPosList(got[1])) if (m['buy_only'] != true) m];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------- menu helpers
  AskodoxJson? _item(String id) {
    for (final m in _menu) {
      if ('${m['id']}' == id) return m;
    }
    return null;
  }

  int _price(String id) => askodoxPosInt(_item(id)?['price_paise']);
  bool _onMenu(String id) => _item(id)?['available'] == true;

  String _name(String id) {
    final m = _item(id);
    if (m == null) return '';
    return _te && '${m['name_te'] ?? ''}'.isNotEmpty ? '${m['name_te']}' : '${m['name'] ?? ''}';
  }

  List<String> get _groups => [
        for (final g in {for (final m in _menu) '${m['menu_group'] ?? ''}'.trim()})
          if (g.isNotEmpty) g,
      ];

  List<AskodoxJson> get _shown => [
        for (final m in _menu)
          if (_group.isEmpty || '${m['menu_group'] ?? ''}'.trim() == _group) m,
      ];

  // ---------------------------------------------------------------- flow
  void _touched() {
    _idle?.cancel();
    final wait = askodoxDeskIdleFor(_stage);
    if (wait == Duration.zero) return;
    _idle = Timer(wait, _startOver);
  }

  void _go(AskodoxDeskStage stage) {
    setState(() => _stage = stage);
    _touched();
  }

  void _startOver() {
    _poll?.stop();
    if (!mounted) return;
    setState(() {
      _cart.clear();
      _reply = '';
      _order = null;
      _pay = null;
      _cash = false;
      _group = '';
      _way = AskodoxDeskWay.parcel;
      _txn = askodoxNewTxnId();
      _stage = AskodoxDeskStage.welcome;
    });
  }

  /// [answer] = free words for this person: in short parts, the first heard in a second; a fixed line is kept ready.
  Future<void> _say(String text, {bool answer = false}) async {
    if (text.trim().isEmpty) return;
    try {
      await ref.read(answer ? askodoxAnswerSpeakerProvider : askodoxGuideSpeakerProvider)(text, _lang);
    } catch (_) {}
  }

  void _start() {
    _go(AskodoxDeskStage.order);
    unawaited(_say(_t(askodoxOpening('నమస్తే! ఏం కావాలో చెప్పండి, లేదా కింద నొక్కండి.', 'నమస్తే', 'te'), 'Hello! Tell me what you would like, or tap below.',
        'नमस्ते! बताइए क्या चाहिए, या नीचे दबाइए।')));
  }

  /// A free talk with the shop's AI seller (owner 2026-12-26); it comes back with the placed order, paid here as always.
  Future<void> _seller() async {
    final order = await context.push<Object?>('/shopkeeper-talk?desk=${Uri.encodeQueryComponent(widget.businessId)}&lang=$_lang');
    if (!mounted || order is! Map) return;
    setState(() => _order = order.cast<String, Object?>());
    _go(AskodoxDeskStage.pay);
    final total = askodoxPaise(askodoxPosInt(_order?['bill_paise'] ?? _order?['estimate_paise']));
    unawaited(_say(_t('ఆర్డర్ వచ్చింది. మొత్తం $total. QR స్కాన్ చేసి కట్టండి, లేదా క్యాష్ నొక్కండి.',
        askodoxFill('Order taken. Total {0}. Scan the QR to pay, or tap cash.', [total]), 'ऑर्डर मिल गया। कुल $total। QR स्कैन करके पैसे दीजिए, या कैश दबाइए।')));
    await _showQr();
  }

  static const _barPattern = '/pos/:id/desk-phone';

  /// Owner 2026-12-18: a customer typed / said "two tea" on the BOTTOM bar and the app guide answered with market
  /// prices ("tea is usually Rs 20-30"). On the desk every word on the bar is the customer's order: it goes to the
  /// same receptionist as the desk's own mic, which reads only THIS shop's menu.
  bool _fromBar(String words) {
    if (words.trim().isEmpty) return false;
    if (_stage == AskodoxDeskStage.pay) {
      unawaited(_say(_t('ముందు ఈ ఆర్డర్ డబ్బు కట్టండి. తర్వాత కొత్త ఆర్డర్ చెప్పండి.', askodoxWordsFor('Please pay for this order first, then tell me the next one.'),
          'पहले इस ऑर्डर का पैसा दीजिए, फिर अगला ऑर्डर बताइए।')));
      return true;
    }
    if (_stage == AskodoxDeskStage.done) _startOver();
    unawaited(_heard(words));
    return true;
  }

  /// The same receptionist as the counter (`/desk/assist`): one sentence in, the cart changes and a reply out.
  Future<void> _heard(String text) async {
    final said = text.trim();
    if (said.isEmpty) return;
    if (_stage == AskodoxDeskStage.welcome) _go(AskodoxDeskStage.order);
    _touched();
    try {
      final out = await _repo.deskCounterAssist(widget.businessId, said, _cart.toAssist(_price), te: _te);
      if (!mounted) return;
      setState(() {
        _cart.apply(out, _onMenu);
        _reply = '${out['reply'] ?? ''}';
        _txn = askodoxNewTxnId();
      });
      unawaited(_say(_reply, answer: true));
      if (out['confirm'] == true && !_cart.isEmpty) await _place();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  void _tap(String id, int by) {
    if (!_onMenu(id) && by > 0) return;
    setState(() {
      _cart.add(id, by);
      _txn = askodoxNewTxnId();
    });
    _touched();
  }

  /// Confirm = the order goes to the shop (kitchen / counter) with a token, then payment.
  Future<void> _place() async {
    if (_cart.isEmpty || _busy) return;
    final way = askodoxDeskWayOrder(_way);
    setState(() => _busy = true);
    try {
      final order = await _repo.deskStaffPlace(widget.businessId, {
        'items': _cart.toItems(),
        'kind': way.kind,
        'notes': way.note,
        'source': 'desk_phone',
        'client_txn_id': _txn,
      });
      if (!mounted) return;
      setState(() => _order = order);
      _go(AskodoxDeskStage.pay);
      final total = askodoxPaise(askodoxPosInt(order['bill_paise'] ?? order['estimate_paise']));
      unawaited(_say(_t('ఆర్డర్ వచ్చింది. మొత్తం $total. QR స్కాన్ చేసి కట్టండి, లేదా క్యాష్ నొక్కండి.',
          askodoxFill('Order taken. Total {0}. Scan the QR to pay, or tap cash.', [total]), 'ऑर्डर मिल गया। कुल $total। QR स्कैन करके पैसे दीजिए, या कैश दबाइए।')));
      await _showQr();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The OWNER's own UPI QR for this order (`collect/for` kind desk); checked every 3 s.
  Future<void> _showQr() async {
    final order = _order;
    if (order == null) return;
    try {
      final req = await _repo.collectFor(widget.businessId, 'desk', '${order['id']}');
      if (!mounted) return;
      setState(() => _pay = req);
      _poll?.stop();
      _poll = AskodoxWhileInFront(const Duration(seconds: 3), _check, page: this)..start();
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      // No UPI set by the owner yet: cash still works.
      setState(() => _pay = {'error': e.message(_te), 'code': e.code});
    }
  }

  Future<void> _check() async {
    final pay = _pay;
    if (pay == null || pay['id'] == null) return;
    try {
      for (final r in await _repo.collectRequests(widget.businessId, only: '${pay['id']}')) {
        if ('${r['id']}' == '${pay['id']}' && mounted) {
          setState(() => _pay = r);
          if (askodoxDeskPaid('${r['status']}')) _finish(cash: false);
        }
      }
    } catch (_) {}
  }

  void _finish({required bool cash}) {
    _poll?.stop();
    setState(() => _cash = cash);
    _go(AskodoxDeskStage.done);
    final token = '${_order?['token'] ?? ''}';
    unawaited(_say(cash
        ? _t('మీ టోకెన్ $token. క్యాష్ కౌంటర్ దగ్గర ఇవ్వండి.', askodoxFill('Your token is {0}. Please pay cash at the counter.', [token]),
            'आपका टोकन $token। कैश काउंटर पर दीजिए।')
        : _t('డబ్బు అందింది. మీ టోకెన్ $token. ధన్యవాదాలు!', askodoxFill('Payment received. Your token is {0}. Thank you!', [token]),
            'पैसे मिल गए। आपका टोकन $token। धन्यवाद!')));
  }

  // ---------------------------------------------------------------- owner lock
  Future<String?> _askPin(String title) async {
    final box = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('askodoxDeskPinBox'),
          controller: box,
          autofocus: true,
          obscureText: true,
          maxLength: 6,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(border: OutlineInputBorder(), hintText: '••••'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(_te, 'వద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxDeskPinOk'),
              onPressed: () => Navigator.pop(ctx, box.text.trim()),
              child: Text(askodoxWords(_te, 'సరే', 'OK'))),
        ],
      ),
    );
    box.dispose();
    return pin;
  }

  /// Owner: lock the phone to the desk (first time = choose a 4-6 digit PIN, kept on this phone only).
  Future<void> _lock() async {
    if (_pinHash == null) {
      final pin = await _askPin(askodoxWords(_te, 'డెస్క్ PIN పెట్టండి (4-6 అంకెలు)', 'Set a desk PIN (4-6 digits)'));
      if (pin == null || !mounted) return;
      if (!askodoxDeskPinValid(pin)) {
        askodoxPosSnack(context, askodoxWords(_te, 'PIN 4 నుంచి 6 అంకెలు ఉండాలి.', 'The PIN must be 4 to 6 digits.'));
        return;
      }
      final salt = '${Random.secure().nextInt(1 << 30)}';
      final hash = '$salt:${askodoxDeskPinHash(pin, salt)}';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pinKey, hash);
      _pinHash = hash;
    }
    var pinned = false;
    try {
      pinned = await _device.invokeMethod<bool>('deskLock', {'on': true}) ?? false;
    } catch (_) {}
    if (!mounted) return;
    setState(() => _locked = true);
    if (!pinned) {
      askodoxPosSnack(
          context,
          askodoxWords(_te, 'డెస్క్ లాక్ అయింది. ఫోన్ పూర్తిగా లాక్ కావాలంటే Settings లో "App pinning" ఆన్ చేయండి.', 'Desk locked. To pin the whole phone, turn on "App pinning" in the phone Settings.'));
    }
  }

  /// Owner: the PIN takes the desk out of the lock and closes it.
  Future<void> _unlock() async {
    final pin = await _askPin(askodoxWords(_te, 'ఓనర్ PIN', 'Owner PIN'));
    if (pin == null || !mounted) return;
    final saved = _pinHash ?? '';
    final at = saved.indexOf(':');
    final ok = at > 0 && askodoxDeskPinHash(pin, saved.substring(0, at)) == saved.substring(at + 1);
    if (!ok) {
      askodoxPosSnack(context, askodoxWords(_te, 'PIN తప్పు.', 'Wrong PIN.'));
      return;
    }
    try {
      await _device.invokeMethod<bool>('deskLock', {'on': false});
    } catch (_) {}
    if (!mounted) return;
    setState(() => _locked = false);
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  // ---------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_locked,
      child: Listener(
        onPointerDown: (_) => _touched(),
        child: Scaffold(
          backgroundColor: AskodoxLook.bg,
          body: SafeArea(
            child: _loading
                ? const AskodoxPageLoading()
                : _error != null
                    ? _errorView()
                    : LayoutBuilder(builder: (context, box) {
                        final wide = askodoxScreenSizeFor(box.maxWidth) != AskodoxScreenSize.phone;
                        return Column(children: [
                          _topBar(),
                          Expanded(child: _body(wide, box.maxWidth)),
                        ]);
                      }),
          ),
        ),
      ),
    );
  }

  Widget _errorView() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(askodoxWords(_te, 'మెనూ తెరవలేకపోయాం.', 'Could not open the menu.'), style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 12),
            FilledButton(onPressed: () {
              setState(() => _loading = true);
              unawaited(_load());
            }, child: Text(askodoxWords(_te, 'మళ్ళీ ప్రయత్నించు', 'Try again'))),
          ]),
        ),
      );

  Widget _topBar() => LayoutBuilder(builder: (context, box) {
        final languages = [
          for (final l in const [('te', 'తెలుగు'), ('hi', 'हिंदी'), ('en', 'English')])
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: ChoiceChip(
                key: Key('askodoxDeskLang-${l.$1}'),
                label: Text(l.$2),
                selected: _lang == l.$1,
                onSelected: (_) => setState(() => _lang = l.$1),
              ),
            ),
        ];
        // A phone: the languages go under the shop's name, so the name is never squeezed out.
        final narrow = AskodoxLook.fresh && box.maxWidth < 560;
        final top = Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_shop, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AskodoxLook.text),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: AskodoxBrand(size: 16, suffix: 'DESK'),
              ),
            ]),
          ),
          if (!narrow) ...languages,
          IconButton(
            key: const Key('askodoxDeskLock'),
            tooltip: _locked ? (askodoxWords(_te, 'ఓనర్ మాత్రమే', 'Owner only')) : (askodoxWords(_te, 'డెస్క్ లాక్ చేయి', 'Lock the desk')),
            onPressed: _locked ? null : _lock,
            icon: Icon(_locked ? Icons.lock_rounded : Icons.lock_open_rounded, color: AskodoxLook.muted),
          ),
          if (_locked)
            GestureDetector(
              key: const Key('askodoxDeskUnlock'),
              onLongPress: _unlock,
              child: Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.more_vert_rounded, color: AskodoxLook.muted),
              ),
            )
          else
            IconButton(
              tooltip: askodoxWords(_te, 'మూసేయి', 'Close'),
              onPressed: () => context.canPop() ? context.pop() : context.go('/'),
              icon: Icon(Icons.close_rounded, color: AskodoxLook.muted),
            ),
        ]);
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
          child: narrow
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [top, const SizedBox(height: 6), Wrap(runSpacing: 6, children: languages)])
              : top,
        );
      });

  Widget _body(bool wide, double width) => switch (_stage) {
        AskodoxDeskStage.welcome => _welcome(),
        AskodoxDeskStage.order => wide ? _orderWide(width) : _orderPhone(width),
        AskodoxDeskStage.pay => wide ? _payWide() : _payView(),
        AskodoxDeskStage.done => _doneView(),
      };

  // ---------------------------------------------------------------- welcome
  Widget _welcome() => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_t(askodoxOpening('నమస్తే!\nఏం కావాలి?', 'నమస్తే', 'te'), 'Hello!\nWhat would you like?', 'नमस्ते!\nक्या चाहिए?'),
                key: const Key('askodoxDeskWelcome'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, height: 1.25, color: AskodoxLook.text)),
            const SizedBox(height: 10),
            Text(
                _t('మాట్లాడి చెప్పండి, లేదా మెనూ చూసి నొక్కండి. ఆర్డర్, పేమెంట్ అన్నీ ఇక్కడే.',
                    askodoxWordsFor('Say it, or tap from the menu. Order and payment, all here.'), 'बोलिए, या मेन्यू से दबाइए। ऑर्डर और पेमेंट, सब यहीं।'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
            const SizedBox(height: 36),
            SizedBox(
              width: 168,
              height: 168,
              child: FilledButton(
                key: const Key('askodoxDeskTalk'),
                style: FilledButton.styleFrom(
                    shape: const CircleBorder(), backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
                onPressed: _start,
                child: const Icon(Icons.touch_app_rounded, size: 64),
              ),
            ),
            const SizedBox(height: 16),
            Text(_t('ఇక్కడ నొక్కండి', askodoxWordsFor('Tap here to start'), 'यहाँ दबाइए'),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
            if (askodoxEarlyAccessFull) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                key: const Key('askodoxDeskSeller'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(220, 56)),
                onPressed: () => unawaited(_seller()),
                child: Text(_t('మాట్లాడుతూ కొనండి', askodoxWordsFor('Talk and buy'), 'बात करके ख़रीदिए'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ],
            const SizedBox(height: 28),
            Text(_t('UPI · క్యాష్ రెండూ తీసుకుంటాం', askodoxWordsFor('UPI and cash both welcome'), 'UPI और कैश दोनों चलेंगे'),
                style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          ]),
        ),
      );

  // ---------------------------------------------------------------- order
  Widget _micRow() => Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(18), border: Border.all(color: AskodoxLook.line)),
        child: Row(children: [
          Container(
            decoration: BoxDecoration(color: AskodoxLook.accent, shape: BoxShape.circle),
            child: Transform.scale(
              scale: 1.4,
              child: IconTheme(
                data: const IconThemeData(color: AskodoxLook.onAccent),
                child: AskodoxQuestionMic(
                    key: const Key('askodoxDeskMic'), onText: _heard, lang: _lang, followCentre: false, always: true),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _reply.isNotEmpty
                  ? _reply
                  : _t('మైక్ నొక్కి చెప్పండి: “రెండు ఇడ్లీ, ఒక దోస పార్సెల్”', askodoxWordsFor('Tap the mic and say: “two idli, one dosa parcel”'),
                      'माइक दबाकर बोलिए: “दो इडली, एक डोसा पार्सल”'),
              key: const Key('askodoxDeskReply'),
              style: TextStyle(fontSize: 14, color: _reply.isNotEmpty ? AskodoxLook.accentText : AskodoxLook.muted),
            ),
          ),
        ]),
      );

  Widget _groupChips() => _groups.length < 2
      ? const SizedBox.shrink()
      : SizedBox(
          height: 46,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(label: Text(askodoxWords(_te, 'అన్నీ', 'All')), selected: _group.isEmpty, onSelected: (_) => setState(() => _group = '')),
            ),
            for (final g in _groups)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(g), selected: _group == g, onSelected: (_) => setState(() => _group = g)),
              ),
          ]),
        );

  Widget _menuGrid(double width) {
    final items = _shown;
    if (items.isEmpty) {
      return Center(child: Text(askodoxWords(_te, 'మెనూలో ఐటమ్స్ లేవు.', 'No items on the menu yet.')));
    }
    return GridView.builder(
      key: const Key('askodoxDeskMenu'),
      padding: const EdgeInsets.only(bottom: 12),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: askodoxGridColumns(width, minTile: 170, min: 2, max: 5),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.35),
      itemCount: items.length,
      itemBuilder: (context, i) => _tile(items[i]),
    );
  }

  Widget _tile(AskodoxJson m) {
    final id = '${m['id']}';
    final on = m['available'] == true;
    final q = _cart.qtyOf(id);
    return Material(
      color: q > 0 ? AskodoxLook.tealTint : AskodoxLook.cardA,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: Key('askodoxDeskItem-$id'),
        borderRadius: BorderRadius.circular(18),
        onTap: on ? () => _tap(id, 1) : null,
        onLongPress: q > 0 ? () => _tap(id, -1) : null,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18), border: Border.all(color: q > 0 ? AskodoxLook.accentText : AskodoxLook.line, width: q > 0 ? 2 : 1)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Text(_name(id),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: on ? AskodoxLook.text : AskodoxLook.muted)),
            ),
            Row(children: [
              Expanded(
                child: Text(on ? askodoxPaise(askodoxPosInt(m['price_paise'])) : (askodoxWords(_te, 'అయిపోయింది', 'Finished')),
                    style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
              ),
              if (q > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(12)),
                  child: Text('×$q', style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w800)),
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _wayChips() => Row(children: [
        for (final w in AskodoxDeskWay.values)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: ChoiceChip(
                key: Key('askodoxDeskWay-${w.name}'),
                label: Text(w == AskodoxDeskWay.eatHere ? _t('ఇక్కడే తింటాం', askodoxWordsFor('Eat here'), 'यहीं खाएँगे') : _t('పార్సెల్', askodoxWordsFor('Parcel'), 'पार्सल'),
                    textAlign: TextAlign.center),
                selected: _way == w,
                onSelected: (_) => setState(() => _way = w),
              ),
            ),
          ),
      ]);

  Widget _cartLines() => Column(children: [
        for (final e in _cart.lines.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Expanded(child: Text(_name(e.key), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
              IconButton(tooltip: askodoxIconTip(Icons.remove_circle_outline_rounded), 
                  key: Key('askodoxDeskLess-${e.key}'),
                  onPressed: () => _tap(e.key, -1),
                  icon: const Icon(Icons.remove_circle_outline_rounded)),
              Text('${e.value}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              IconButton(tooltip: askodoxIconTip(Icons.add_circle_outline_rounded), 
                  key: Key('askodoxDeskMore-${e.key}'),
                  onPressed: () => _tap(e.key, 1),
                  icon: const Icon(Icons.add_circle_outline_rounded)),
            ]),
          ),
      ]);

  Widget _confirmButton() => SizedBox(
        width: double.infinity,
        height: 58,
        child: FilledButton(
          key: const Key('askodoxDeskConfirm'),
          style: FilledButton.styleFrom(
              backgroundColor: AskodoxLook.accent,
              foregroundColor: AskodoxLook.onAccent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          onPressed: _cart.isEmpty || _busy ? null : _place,
          child: _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(
                  _cart.isEmpty
                      ? _t('ఐటమ్స్ ఎంచుకోండి', askodoxWordsFor('Choose items'), 'आइटम चुनिए')
                      : '${_t('సరే, కన్ఫర్మ్', 'OK, Confirm', 'ठीक है, कन्फ़र्म')} · ${askodoxPaise(_cart.total(_price))}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        ),
      );

  /// Phone: mic + menu on top, a short cart and ONE big confirm at the bottom.
  Widget _orderPhone(double width) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Column(children: [
          _micRow(),
          const SizedBox(height: 8),
          _groupChips(),
          Expanded(child: _menuGrid(width - 24)),
          if (!_cart.isEmpty) ...[
            ConstrainedBox(constraints: const BoxConstraints(maxHeight: 150), child: SingleChildScrollView(child: _cartLines())),
            const SizedBox(height: 6),
            _wayChips(),
            const SizedBox(height: 8),
          ],
          _confirmButton(),
        ]),
      );

  /// Tablet / iPad: the menu on the left, the mic + order + confirm on the right.
  Widget _orderWide(double width) {
    const panel = 390.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(children: [
            _groupChips(),
            Expanded(child: _menuGrid(width - panel - 48)),
          ]),
        ),
        const SizedBox(width: 16),
        Container(
          width: panel,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(24), border: Border.all(color: AskodoxLook.line)),
          child: Column(children: [
            _micRow(),
            const SizedBox(height: 10),
            _wayChips(),
            const SizedBox(height: 6),
            Expanded(
              child: _cart.isEmpty
                  ? Center(
                      child: Text(_t('ఇంకా ఏమీ ఎంచుకోలేదు', askodoxWordsFor('Nothing chosen yet'), 'अभी कुछ नहीं चुना'),
                          style: TextStyle(color: AskodoxLook.muted)))
                  : SingleChildScrollView(child: _cartLines()),
            ),
            _confirmButton(),
          ]),
        ),
      ]),
    );
  }

  // ---------------------------------------------------------------- pay
  Widget _qrCard() {
    final pay = _pay;
    if (pay == null) return const Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator());
    if (pay['error'] != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
            _t('ఈ షాప్ ఇంకా UPI పెట్టలేదు. దయచేసి క్యాష్ ఇవ్వండి.', askodoxWordsFor('This shop has not added UPI yet. Please pay cash.'),
                'इस दुकान ने अभी UPI नहीं जोड़ा। कृपया कैश दीजिए।'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16)),
      );
    }
    final rupees = askodoxPaise(askodoxPosInt(pay['amount_paise']));
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text(rupees, key: const Key('askodoxDeskAmount'), style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900)),
      const SizedBox(height: 8),
      Container(
        color: AskodoxLook.paperWhite,
        padding: const EdgeInsets.all(10),
        child: QrImageView(key: const Key('askodoxDeskQr'), data: '${pay['upi_link']}', size: 230),
      ),
      const SizedBox(height: 8),
      Text(_t('PhonePe · GPay · Paytm · ఏ UPI యాప్‌తో అయినా స్కాన్ చేయండి', askodoxWordsFor('Scan with any UPI app'), 'किसी भी UPI ऐप से स्कैन करें'),
          textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
      const SizedBox(height: 6),
      Row(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 8),
        Text(_t('పేమెంట్ కోసం చూస్తున్నాం…', askodoxWordsFor('Waiting for the payment…'), 'पेमेंट का इंतज़ार…'),
            style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
      ]),
    ]);
  }

  Widget _cashButton() => SizedBox(
        width: double.infinity,
        height: 54,
        child: OutlinedButton(
          key: const Key('askodoxDeskPayCash'),
          style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          onPressed: () => _finish(cash: true),
          child: Text(_t('క్యాష్ కౌంటర్‌లో ఇస్తాను', askodoxWordsFor('I will pay cash at the counter'), 'काउंटर पर कैश देना है'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      );

  Widget _payView() => SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(children: [
          Text(_t('Payment', 'Payment', 'पेमेंट'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(22), border: Border.all(color: AskodoxLook.line)),
            child: _qrCard(),
          ),
          const SizedBox(height: 14),
          _cashButton(),
        ]),
      );

  Widget _payWide() => Padding(
        padding: const EdgeInsets.all(20),
        child: Row(children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(24), border: Border.all(color: AskodoxLook.line)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_t('మీ ఆర్డర్', askodoxWordsFor('Your order'), 'आपका ऑर्डर'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                const SizedBox(height: 10),
                for (final e in _cart.lines.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text('${_name(e.key)} × ${e.value}', style: const TextStyle(fontSize: 17)),
                  ),
                const Spacer(),
                _cashButton(),
              ]),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(child: Center(child: SingleChildScrollView(child: _qrCard()))),
        ]),
      );

  // ---------------------------------------------------------------- done
  Widget _doneView() {
    final token = '${_order?['token'] ?? ''}';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.check_circle_rounded, size: 96, color: AskodoxLook.good),
          const SizedBox(height: 8),
          Text(
              _cash
                  ? _t('క్యాష్ కౌంటర్ దగ్గర ఇవ్వండి', askodoxWordsFor('Please pay cash at the counter'), 'कैश काउंटर पर दीजिए')
                  : _t('డబ్బు అందింది!', askodoxWordsFor('Payment received!'), 'पैसे मिल गए!'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 14),
            decoration: BoxDecoration(
                color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(22), border: Border.all(color: AskodoxLook.accent, width: 2)),
            child: Column(children: [
              Text(_t('మీ టోకెన్', askodoxWordsFor('Your token'), 'आपका टोकन'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.warnStrong)),
              Text(token, key: const Key('askodoxDeskToken'), style: const TextStyle(fontSize: 60, fontWeight: FontWeight.w900)),
            ]),
          ),
          const SizedBox(height: 14),
          Text(_t('టోకెన్ పిలిచినప్పుడు కౌంటర్ దగ్గర తీసుకోండి', askodoxWordsFor('Collect at the counter when your token is called'),
              'आपका टोकन बुलाया जाए तो काउंटर से लीजिए'), textAlign: TextAlign.center),
          const SizedBox(height: 22),
          SizedBox(
            width: 320,
            height: 54,
            child: FilledButton(
              key: const Key('askodoxDeskNext'),
              style: FilledButton.styleFrom(backgroundColor: AskodoxLook.accentText, foregroundColor: AskodoxLook.sheet),
              onPressed: _startOver,
              child: Text(_t('తర్వాతి కస్టమర్', askodoxWordsFor('Next customer'), 'अगला ग्राहक'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          ),
        ]),
      ),
    );
  }
}

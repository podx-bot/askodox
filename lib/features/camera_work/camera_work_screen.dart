import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/providers/backend_providers.dart';
import '../../services/chat_attachment_service.dart';
import '../../services/media_picker.dart';
import '../../shared/widgets/teach_card.dart';
import '../../shared/widgets/video_viewer.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import '../pos/application/catalog_video_handoff.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_bill_photo_screen.dart';
import '../pos/presentation/pos_common.dart';
import '../shop_plans/shop_plan_limit.dart';
import 'camera_work_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../core/i18n/how_many.dart';

const _device = MethodChannel('com.askodox.app/device');

/// A photo the Home chat already has (the person dropped it there and said "bill it" / "add it"): the page reads the
/// SAME photo without asking for it again. Memory only, used once, never after 15 minutes.
class AskodoxCameraWorkPhoto {
  const AskodoxCameraWorkPhoto({required this.bytes, required this.mimeType, required this.at, this.more = const []});
  final Uint8List bytes;
  final String mimeType;
  final DateTime at;

  /// The other photos of the same message (a long bill in parts), for the purchase bill card in the chat.
  final List<({Uint8List bytes, String mimeType})> more;
  bool get fresh => DateTime.now().difference(at) < const Duration(minutes: 15);
}

final askodoxCameraWorkPhotoProvider = StateProvider<AskodoxCameraWorkPhoto?>((ref) => null);

/// DO IT WITH THE CAMERA / కెమెరాతో పని (owner 2026-12-11): the person shows something to the camera and ASKODOX does
/// that page's work: a product or shelf goes into the catalog, a supplier bill into purchases, our own sale bill / hand
/// slip is billed, a bill a customer brought back becomes a return, a shop video gives items + a short video (with
/// voice, or without). Every card is answered with అవును / సరిచెయ్యి / కాదు (tap or the bottom bar's words; owner
/// 2026-12-20: no ఆపు). సరిచెయ్యి = the card's change (what it is, the payment, refund or dues, the video items'
/// prices); కాదు = leave it, nothing saved. Nothing is saved before అవును. Design: docs/designs/camera-work/design_draft.md
/// section 10.
class AskodoxCameraWorkScreen extends ConsumerStatefulWidget {
  const AskodoxCameraWorkScreen({super.key, required this.businessId, this.showLog = false, this.fromChat = false});
  final String businessId;
  final bool showLog;
  final bool fromChat;

  @override
  ConsumerState<AskodoxCameraWorkScreen> createState() => _CameraWorkState();
}

class _CameraWorkState extends ConsumerState<AskodoxCameraWorkScreen> {
  static const _pattern = '/pos/:id/camera-work';
  List<AskodoxJson> _kinds = const [];
  bool _busy = false;
  String _busyWords = '';
  String _note = '';
  String _done = '';
  List<AskodoxJson> _images = const [];
  String _proof = '';
  AskodoxJson? _card;
  bool _askWhat = false; // "సరిచెయ్యి" on the first card: "ఇది ఏమిటి?" chips
  bool _checkKind = false; // not sure what it is: "ఇది X అనుకుంటున్నాను, అవునా?" before the card (owner 2026-12-11)

  // product / shelf / menu
  List<AskodoxJson> _items = const [];
  final Set<int> _skip = {};
  final Map<int, TextEditingController> _price = {};

  // our sale bill
  List<CameraSaleLine> _sale = const [];
  String _pay = 'cash';
  String? _customerId;
  bool _askCustomer = false;

  // return
  List<CameraReturnLine> _ret = const [];
  bool _refund = true;

  // video
  List<AskodoxJson> _videoItems = const [];
  bool _videoAdded = false;
  String _reelStage = ''; // items | ask | made
  String _reelPath = '';
  bool _reelVoiced = false;
  bool _editVideo = false; // సరిచెయ్యి on the video's items: a price box on each item

  bool get _te => askodoxPosTe(context);
  String get _id => widget.businessId;
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _kind => '${_card?['kind'] ?? ''}';
  AskodoxJson get _read => askodoxPosMap(_card?['read']);

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.take(_pattern, _onWords);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.release(_pattern, _onWords);
    for (final c in _price.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final out = await _repo.cameraWorkKinds(_id, te: _te);
      if (mounted) setState(() => _kinds = askodoxPosList(out['kinds']));
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(_te));
    }
    if (!mounted) return;
    if (widget.showLog) return unawaited(_showLog());
    // The chat already holds the photo / video the person dropped there.
    final photo = ref.read(askodoxCameraWorkPhotoProvider);
    final video = ref.read(askodoxCatalogVideoProvider);
    if (photo != null && photo.fresh) {
      ref.read(askodoxCameraWorkPhotoProvider.notifier).state = null;
      await _readPhotos([ChatAttachment(name: 'chat.jpg', bytes: photo.bytes, mimeType: photo.mimeType)]);
    } else if (video != null && video.fresh && (widget.fromChat || photo == null)) {
      ref.read(askodoxCatalogVideoProvider.notifier).state = null;
      await _readVideo(ChatAttachment(name: 'chat.mp4', bytes: video.bytes, mimeType: video.mimeType));
    }
  }

  // ------------------------------------------------------------------ words on the bottom bar
  /// What each button of the card says now -> what it does (filled by [build]): saying a button's words is pressing it.
  final Map<String, VoidCallback> _says = {};

  static String _bare(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[.,!?।]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// A button's own words, also kept as words that can be said.
  Text _sayable(String label, VoidCallback act) {
    _says[_bare(label)] = act;
    return Text(label);
  }

  /// సరిచెయ్యి said on the bottom bar (any of the change words).
  static bool _isEditWord(String said) {
    final first = said.trim().toLowerCase().split(RegExp(r'[\s,.!?।]+')).first;
    return const {'సరిచెయ్యి', 'సరిచేయి', 'సరిచెయ్', 'మార్చు', 'edit', 'change', 'बदलो', 'बदलें'}.contains(first);
  }

  void _onWords(String said) {
    final choice = askodoxCameraChoiceOf(said);
    if (_busy) return;
    final button = _says[_bare(said)];
    if (button != null) return button();
    // A bare "వద్దు" to "add this customer?" leaves the customer out, never the whole bill.
    if (_askCustomer && (choice == 'no' || choice == 'stop')) return _edit();
    if (choice == 'stop') return _stop(); // a stop word is still heard: it means కాదు
    if (_reelStage == 'ask') {
      final lower = said.toLowerCase();
      if (lower.contains('వాయిస్ లేకుండా') || lower.contains('without')) return unawaited(_makeReel(false));
      if (lower.contains('వాయిస్') || lower.contains('voice')) return unawaited(_makeReel(true));
      if (choice == 'no') return _stop();
      if (choice == 'yes') return unawaited(_makeReel(true));
      return;
    }
    // "సప్లయర్ బిల్లు", "రిటర్న్", "షెల్ఫ్"... answers "ఇది ఏ బిల్లు / ఏమిటి?" in words.
    if (_card != null && (_askWhat || _checkKind || _kind == 'ask_whose' || _kind == 'unclear')) {
      final said0 = askodoxCameraKindFromWords(said);
      if (said0.isNotEmpty && choice.isEmpty) {
        if (_checkKind && said0 == _kind) return unawaited(_yes());
        return unawaited(_readAgain(said0));
      }
    }
    if (choice == 'yes') return unawaited(_yes());
    if (_isEditWord(said)) return _edit();
    if (choice == 'no') return _noAnswer();
    // Words like "బిల్లు", "రిటర్న్", "వీడియో" open the camera for that.
    final lower = said.toLowerCase();
    if (_card != null && (lower.contains('వదిలే') || lower.contains('వదిలెయ్'))) return _noAnswer();
    if (lower.contains('వీడియో') || lower.contains('video')) return unawaited(_pick('video'));
    if (lower.contains('ఫోటో') || lower.contains('కెమెరా') || lower.contains('photo') || lower.contains('camera')) {
      unawaited(_pick('camera'));
    }
  }

  void _stop() => setState(() {
        _card = null;
        _askWhat = false;
        _checkKind = false;
        _askCustomer = false;
        _reelStage = '';
        _videoItems = const [];
        _editVideo = false;
        _note = askodoxWords(_te, 'సరే, వదిలేశాను. ఏమీ సేవ్ చేయలేదు.', 'OK, I left it. Nothing was saved.');
      });

  /// కాదు: leave the card, nothing saved. On a video's items it is "no items, just the video" (the video step still
  /// has its own వద్దు), so the video is not lost.
  void _noAnswer() {
    if (_kind == 'video' && _reelStage == 'items') return setState(() => _reelStage = 'ask');
    _stop();
  }

  // ------------------------------------------------------------------ show to the camera
  Future<void> _pick(String source) async {
    if (_busy) return;
    final picked = await ref.read(askodoxMediaPickerProvider).pick(source);
    if (!mounted || picked.isEmpty) return;
    final video = picked.where((a) => a.isVideo).toList();
    if (video.isNotEmpty) return _readVideo(video.first);
    await _readPhotos(picked.where((a) => a.isImage).take(4).toList());
  }

  Future<void> _readPhotos(List<ChatAttachment> photos, {String hint = ''}) async {
    if (photos.isEmpty) return;
    if (photos.any((p) => p.bytes.length > 4400000)) {
      setState(() => _note = askodoxWords(_te, 'ఫోటో చాలా పెద్దది. ఇంకొకటి తీయండి.', 'The photo is too large. Take another.'));
      return;
    }
    _images = [
      for (final p in photos) {'data': base64Encode(p.bytes), 'mime': p.mimeType}
    ];
    _proof = '${_images.first['data']}';
    await _readAgain(hint);
  }

  Future<void> _readAgain(String hint) async {
    await _work(askodoxWords(_te, 'చూస్తున్నాను...', 'Looking...'), () async {
      final out = await _repo.cameraWorkRead(_id, _images, hint: hint);
      _openCard(out);
    });
  }

  void _say(String line) =>
      unawaited(ref.read(askodoxAnswerSpeakerProvider)(line, _te ? 'te' : 'en').catchError((_) {}));

  void _openCard(AskodoxJson out) {
    _card = out;
    _askWhat = false;
    _checkKind = out['confirm'] == true;
    final kind = '${out['kind'] ?? ''}';
    if (_checkKind) {
      _say(askodoxCameraCheckLine(kind, '${out['maybe'] ?? ''}', _te));
    } else if (kind == 'ask_whose') {
      _say(askodoxCameraWhoseLine(_te));
    } else if (kind == 'unclear') {
      _say(askodoxWords(_te, 'ఇది ఏమిటో స్పష్టంగా కనిపించలేదు. ఇంకో ఫోటో తీయండి, లేదా ఇది ఏమిటో చెప్పండి.', 'I could not tell what this is. Take another photo, or say what it is.'));
    }
    _askCustomer = false;
    _done = '';
    _note = '';
    final read = askodoxPosMap(out['read']);
    _items = askodoxPosList(read['items']);
    _skip.clear();
    for (final c in _price.values) {
      c.dispose();
    }
    _price.clear();
    for (var i = 0; i < _items.length; i++) {
      final paise = askodoxPosInt(_items[i]['price_paise']);
      _price[i] = TextEditingController(text: paise > 0 ? (paise / 100).toStringAsFixed(paise % 100 == 0 ? 0 : 2) : '');
    }
    _sale = [
      for (final l in askodoxPosList(read['lines']))
        if (l.containsKey('slip_price_paise')) CameraSaleLine(l)
    ];
    _pay = '${read['pay_proposal'] ?? 'cash'}';
    _customerId = askodoxPosMap(read['customer_match'])['id']?.toString();
    final ret = [
      for (final l in askodoxPosList(read['lines']))
        if (l.containsKey('left_milli')) CameraReturnLine(l)
    ];
    final ticked =
        askodoxPosList(read['lines']).where((l) => l['tick'] == true).map((l) => askodoxPosInt(l['line_no']));
    if (ticked.isNotEmpty) {
      for (final l in ret) {
        if (!ticked.contains(l.lineNo)) l.qtyMilli = 0;
      }
    }
    _ret = ret;
    _refund = '${askodoxPosMap(read['refund_proposal'])['how'] ?? 'refund'}' == 'refund';
  }

  Future<void> _readVideo(ChatAttachment video) async {
    if (video.bytes.length > 60 * 1024 * 1024) {
      setState(() => _note =
          askodoxWords(_te, 'వీడియో చాలా పెద్దది (3 నిమిషాల లోపు తీయండి).', 'The video is too large (keep it under 3 minutes).'));
      return;
    }
    await _work(
        askodoxWords(_te, 'వీడియో చూస్తున్నాను (కొంచెం సమయం పడుతుంది)...', 'Watching the video (this takes a little while)...'),
        () async {
      final out = await _repo.deskMenuVideo(_id, {'data': base64Encode(video.bytes), 'mime': video.mimeType});
      final items = askodoxPosList(out['items']);
      _card = {'kind': 'video'};
      _editVideo = false;
      _videoItems = items;
      _videoAdded = false;
      _reelStage = items.isEmpty ? '' : 'items';
      _reelPath = '';
      _done = '';
      _note = items.isEmpty ? (askodoxWords(_te, 'వీడియోలో ఐటమ్స్ కనిపించలేదు.', 'No items were seen in the video.')) : '';
    });
  }

  Future<void> _work(String words, Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _busyWords = words;
      _note = '';
    });
    try {
      await job();
    } on AskodoxPosException catch (e) {
      if (e.code == 'PLAN_LIMIT' && mounted) unawaited(askodoxShowPlanLimit(context, widget.businessId, 'photo'));
      _note = e.code == 'AI_CREDITS_LOW' || e.detail.contains('AI_CREDITS_LOW')
          ? (askodoxWords(_te, 'AI క్రెడిట్స్ అయిపోయాయి. వాయిస్ లేకుండా చేయగలను.', 'AI Credits are used up. I can make it without voice.'))
          : e.message(_te);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ అవును / సరిచెయ్యి / కాదు
  Future<void> _yes() async {
    if (_card == null) return;
    if (_checkKind) return setState(() => _checkKind = false);
    switch (_kind) {
      case 'product' || 'shelf' || 'menu_board':
        return _addItems();
      case 'supplier_bill':
        return _openSupplierBill();
      case 'sale_slip':
        return _askCustomer ? _addCustomer() : _saveSale();
      case 'issued_bill':
        return _saveReturn();
      case 'video':
        if (_reelStage == 'items') return _addVideoItems();
      case 'ask_whose':
        // "Which bill?" has three answers, so a bare yes asks again instead of guessing one.
        return _say(askodoxCameraWhoseLine(_te));
      case 'no_bill':
        if (mounted) context.push('/pos/$_id/invoices');
    }
  }

  /// సరిచెయ్యి: change what the card says (what it is, the payment, refund vs dues, the video items' prices).
  void _edit() {
    if (_card == null) return;
    if (_kind == 'video' && _reelStage == 'items') return _editVideoPrices();
    if (_checkKind) {
      setState(() {
        _checkKind = false;
        _askWhat = true;
      });
      return _say(askodoxWords(_te, 'సరే. ఇది ఏమిటి? కింద ఉన్న వాటిలో ఒకటి చెప్పండి.', 'OK. What is it? Say one of these.'));
    }
    setState(() {
      if (_askCustomer) {
        _askCustomer = false;
      } else if (_kind == 'sale_slip') {
        _pay = askodoxCameraNextPay(_pay);
      } else if (_kind == 'issued_bill') {
        _refund = !_refund;
      } else if (_kind == 'ask_whose') {
        _askWhat = true; // "not any of these bills" -> the full "what is it?" list
      } else {
        _askWhat = true;
      }
    });
  }

  /// సరిచెయ్యి on a video's items: a price box on each one (an item with no price seen can then be added too).
  void _editVideoPrices() {
    for (final c in _price.values) {
      c.dispose();
    }
    _price.clear();
    for (var i = 0; i < _videoItems.length; i++) {
      final paise = askodoxPosInt(_videoItems[i]['price_paise']);
      _price[i] = TextEditingController(text: paise > 0 ? (paise / 100).toStringAsFixed(paise % 100 == 0 ? 0 : 2) : '');
    }
    setState(() => _editVideo = true);
  }

  Future<void> _addItems() async {
    final items = <AskodoxJson>[];
    for (var i = 0; i < _items.length; i++) {
      if (_skip.contains(i) || _items[i]['exists'] == true) continue;
      final paise = askodoxParsePaise(_price[i]?.text ?? '');
      if (paise == null || paise <= 0) {
        setState(
            () => _note = _te ? '${_items[i]['name']} కి ధర చెప్పండి.' : askodoxFill('Say the price for {0}.', [_items[i]['name']]));
        return;
      }
      items.add({..._items[i], 'price_paise': paise});
    }
    if (items.isEmpty) {
      setState(
          () => _note = askodoxWords(_te, 'కొత్త ఐటమ్స్ ఏమీ లేవు. అన్నీ ఇప్పటికే ఉన్నాయి.', 'Nothing new. All are already there.'));
      return;
    }
    await _work(askodoxWords(_te, 'జోడిస్తున్నాను...', 'Adding...'), () async {
      final out = await _repo.deskMenuImport(_id, items);
      final n = askodoxPosInt(out['created']) > 0 ? askodoxPosInt(out['created']) : items.length;
      _card = null;
      _done = _te ? '${askodoxHowMany(n, 'ఐటమ్', 'ఐటమ్స్')} క్యాటలాగ్‌లో జోడించాను.' : askodoxFill('Added {0} items to the catalog.', [n]);
    });
  }

  Future<void> _openSupplierBill() async {
    final read = _read;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => AskodoxPosBillPhotoScreen(businessId: _id, read: read)));
    if (mounted) setState(() => _card = null);
  }

  Future<void> _addCustomer() async {
    final c = askodoxPosMap(_read['customer']);
    final name = '${c['name'] ?? ''}'.trim();
    if (name.isEmpty) return;
    await _work(askodoxWords(_te, 'కస్టమర్‌ను జోడిస్తున్నాను...', 'Adding the customer...'), () async {
      final out =
          await _repo.addCustomer(_id, {'name': name, if ('${c['phone'] ?? ''}'.isNotEmpty) 'phone': '${c['phone']}'});
      _customerId = '${askodoxPosMap(out['customer'])['id'] ?? out['id'] ?? ''}';
      if (_customerId!.isEmpty) _customerId = null;
      _askCustomer = false;
    });
  }

  Future<void> _saveSale() async {
    final read = _read;
    final missing = _sale.expand((l) => l.missing).toSet();
    if (read['missing_permissions'] is List && (read['missing_permissions'] as List).isNotEmpty) {
      setState(() => _note = askodoxWords(_te, 'ఈ బిల్లుకు యజమాని అనుమతి కావాలి.', 'This bill needs the owner\'s permission.'));
      return;
    }
    if (missing.contains('serials')) {
      setState(() => _note = askodoxWords(_te, 'సీరియల్ నంబర్ ఉన్న ఐటమ్ ఉంది. దాన్ని కౌంటర్ బిల్లులో వేయండి.', 'An item needs serial numbers. Bill it at the counter.'));
      return;
    }
    if (missing.isNotEmpty) {
      setState(() => _note = askodoxWords(_te, 'పసుపు రంగు లైన్లలో ఉన్నవి సరి చూడండి.', 'Check the lines marked in yellow.'));
      return;
    }
    if (_pay == 'credit' && _customerId == null) {
      final name = '${askodoxPosMap(read['customer'])['name'] ?? ''}'.trim();
      setState(() {
        _askCustomer = name.isNotEmpty;
        _note = name.isEmpty
            ? (askodoxWords(_te, 'ఖాతాకు కస్టమర్ పేరు కావాలి. క్యాష్ / UPI కి "పేమెంట్ మార్చు" అనండి.', 'Credit needs a customer. Say "Change payment" for cash / UPI.'))
            : '';
      });
      return;
    }
    await _work(askodoxWords(_te, 'బిల్లు చేస్తున్నాను...', 'Billing...'), () async {
      final out = await _repo.cameraWorkSale(
          _id,
          askodoxCameraSaleBody(read, _sale, _pay,
              customerId: _pay == 'credit' ? _customerId : null,
              photoSha: '${_card?['photo_sha256'] ?? ''}',
              photoB64: _proof));
      _card = null;
      _done = _te
          ? 'బిల్లు ${out['number'] ?? ''} అయింది: ${askodoxPaise(askodoxPosInt(out['total_paise']))} (${askodoxCameraPayWord(_pay, true)}).'
          : askodoxFill('Bill {0} done: {1} ({2}).', [out['number'] ?? '', askodoxPaise(askodoxPosInt(out['total_paise'])), askodoxCameraPayWord(_pay, false)]);
    });
  }

  Future<void> _saveReturn() async {
    final read = _read;
    if (read['missing_permissions'] is List && (read['missing_permissions'] as List).isNotEmpty) {
      setState(() => _note = askodoxWords(_te, 'రిటర్న్‌కు యజమాని అనుమతి కావాలి.', 'Returns need the owner\'s permission.'));
      return;
    }
    if (read['open_return'] != null) {
      context.push('/pos/$_id/returns');
      return;
    }
    if (!_ret.any((l) => l.qtyMilli > 0)) {
      setState(() => _note = askodoxWords(_te, 'ఏది వెనక్కి వచ్చిందో చెప్పండి.', 'Say what came back.'));
      return;
    }
    await _work(askodoxWords(_te, 'రిటర్న్ చేస్తున్నాను...', 'Recording the return...'), () async {
      final out = await _repo.cameraWorkReturn(
          _id,
          askodoxCameraReturnBody(read, _ret,
              refund: _refund, photoSha: '${_card?['photo_sha256'] ?? ''}', photoB64: _proof));
      final amount = askodoxPaise(askodoxPosInt(out['total_paise']).abs());
      _card = null;
      _done = out['refunded'] == true
          ? (_te
              ? 'రిటర్న్ అయింది. $amount కస్టమర్‌కు వెనక్కి ఇవ్వండి.'
              : askodoxFill('Return done. Give {0} back to the customer.', [amount]))
          : (_te
              ? 'రిటర్న్ అయింది. $amount కస్టమర్ బాకీలో తగ్గించాను.'
              : askodoxFill("Return done. {0} taken off the customer's dues.", [amount]));
    });
  }

  Future<void> _addVideoItems() async {
    final items = [
      for (var i = 0; i < _videoItems.length; i++)
        if (!_skip.contains(i))
          _editVideo && (askodoxParsePaise(_price[i]?.text ?? '') ?? 0) > 0
              ? {..._videoItems[i], 'price_paise': askodoxParsePaise(_price[i]!.text)}
              : _videoItems[i]
    ];
    final priced = items.where((m) => askodoxPosInt(m['price_paise']) > 0).toList();
    if (priced.isEmpty) {
      setState(() {
        _reelStage = 'ask';
        _note = askodoxWords(_te, 'ధరలు కనిపించలేదు, ఐటమ్స్ జోడించలేదు.', 'No prices were seen, so no items were added.');
      });
      return;
    }
    await _work(askodoxWords(_te, 'జోడిస్తున్నాను...', 'Adding...'), () async {
      await _repo.deskMenuImport(_id, priced);
      _videoAdded = true;
      _videoItems = priced;
      _reelStage = 'ask';
      _done = _te ? '${askodoxHowMany(priced.length, 'ఐటమ్', 'ఐటమ్స్')} క్యాటలాగ్‌లో జోడించాను.' : askodoxFill('Added {0} items to the catalog.', [priced.length]);
    });
  }

  Future<void> _makeReel(bool voice) async {
    final withClips = _videoItems.where((m) => '${m['clip'] ?? ''}'.isNotEmpty).toList();
    if (withClips.isEmpty) {
      setState(() {
        _reelStage = '';
        _note = askodoxWords(_te, 'వీడియోలో మంచి సీన్స్ కనిపించలేదు.', 'No good scenes were found in the video.');
      });
      return;
    }
    await _work(askodoxWords(_te, 'వీడియో చేస్తున్నాను...', 'Making the video...'), () async {
      final out =
          await _repo.cameraWorkReel(_id, askodoxCameraReelBody(withClips, voice: voice, te: _te, added: _videoAdded));
      _reelPath = _repo.cameraWorkReelPath(_id, '${out['token']}');
      _reelVoiced = out['voiced'] == true;
      _reelStage = 'made';
      if (voice && out['voice_missing'] == true) {
        _note = askodoxWords(_te, 'వాయిస్ రాలేదు, వాయిస్ లేకుండా చేశాను.', 'The voice could not be made, so I made it without a voice.');
      }
    });
  }

  Uri _videoUri(String path) {
    final base = ref.read(appConfigProvider).apiBaseUrl;
    return base == null ? Uri.parse(path) : base.resolve(path);
  }

  Future<void> _share() async {
    try {
      final tmp = await getTemporaryDirectory();
      final file = File('${tmp.path}/askodox-shop-${DateTime.now().millisecondsSinceEpoch}.mp4');
      final client = HttpClient();
      final response = await (await client.getUrl(_videoUri(_reelPath))).close();
      await response.pipe(file.openWrite());
      client.close();
      await _device.invokeMethod<bool>(
          'shareFile', {'path': file.path, 'mime': 'video/mp4', 'title': askodoxWords(_te, 'వీడియో షేర్', 'Share video')});
    } catch (_) {
      if (mounted) {
        setState(
            () => _note = askodoxWords(_te, 'వీడియో షేర్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not share the video. Try again.'));
      }
    }
  }

  Future<void> _showLog() async {
    List<AskodoxJson> log;
    try {
      log = await _repo.cameraWorkLog(_id);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(_te));
      return;
    }
    if (!mounted) return;
    final te = _te;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => ListView(
        key: const ValueKey('askodoxCameraWorkLog'),
        padding: const EdgeInsets.all(16),
        children: [
          Text(askodoxWords(te, 'కెమెరాతో చేసిన పనులు (90 రోజులు)', 'Work done with the camera (90 days)'),
              style: Theme.of(context).textTheme.titleMedium),
          if (log.isEmpty) Text(askodoxWords(te, 'ఇంకా ఏమీ లేదు.', 'Nothing yet.')),
          for (final row in log)
            ListTile(
              title: Text(askodoxCameraKindTitle('${row['kind'] == 'return' ? 'issued_bill' : row['kind']}', te)),
              subtitle: Text('${row['at'] ?? ''}'.replaceFirst('T', ' ').split('.').first),
              trailing: Text(askodoxPaise(askodoxPosInt(row['amount_paise']))),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ the page
  @override
  Widget build(BuildContext context) {
    final te = _te;
    _says.clear();
    final body = <Widget>[];
    if (_card == null) {
      body.addAll(_startView(te));
    } else {
      body.add(_cardView(te));
    }
    if (_done.isNotEmpty) {
      body.add(Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(_done,
            key: const ValueKey('askodoxCameraWorkDone'), style: const TextStyle(fontWeight: FontWeight.w600)),
      ));
    }
    if (_note.isNotEmpty) {
      body.add(Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(_note, key: const ValueKey('askodoxCameraWorkNote')),
      ));
    }
    return Scaffold(
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(te, 'కెమెరాతో పని', 'Do it with the camera')),
        actions: [
          IconButton(
            key: const ValueKey('askodoxCameraWorkLogButton'),
            tooltip: askodoxWords(te, 'చేసిన పనులు', 'Work done'),
            onPressed: _busy ? null : _showLog,
            icon: const Icon(Icons.history_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_busy) ...[
            const LinearProgressIndicator(),
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_busyWords)),
          ],
          ...body,
        ]),
      ),
    );
  }

  List<Widget> _startView(bool te) => [
        AskodoxTeach(
          id: 'camera-work',
          te: te,
          child: Text(
            askodoxWords(te, 'కెమెరాకు చూపించండి, నేను ఆ పని చేస్తాను.', 'Show it to the camera and I do the work.'),
            key: const ValueKey('askodoxCameraWorkIntro'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            key: const ValueKey('askodoxCameraWorkCamera'),
            onPressed: _busy ? null : () => _pick('camera'),
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(askodoxWords(te, 'ఫోటో తీయండి', 'Take a photo')),
          ),
          OutlinedButton.icon(
            key: const ValueKey('askodoxCameraWorkGallery'),
            onPressed: _busy ? null : () => _pick('photos'),
            icon: const Icon(Icons.photo_library_outlined),
            label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery')),
          ),
          OutlinedButton.icon(
            key: const ValueKey('askodoxCameraWorkVideo'),
            onPressed: _busy ? null : () => _pick('video'),
            icon: const Icon(Icons.videocam_outlined),
            label: Text(askodoxWords(te, 'షాప్ వీడియో', 'Shop video')),
          ),
        ]),
        const SizedBox(height: 16),
        for (final k in _kinds)
          AskodoxTeach(
            id: 'camera-work',
            te: te,
            ask: false,
            child: Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• ${k['line'] ?? ''}')),
          ),
      ];

  /// అవును / సరిచెయ్యి / కాదు, or the card's own words. [noEdit]: nothing to change on this card.
  Widget _choices({String yes = '', String edit = '', String no = '', bool noEdit = false}) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton(
            key: const ValueKey('askodoxCameraWorkYes'),
            onPressed: _busy ? null : _yes,
            child: _sayable(yes.isNotEmpty ? yes : (askodoxWords(_te, 'అవును', 'Yes')), _yes),
          ),
          if (!noEdit)
            OutlinedButton(
              key: const ValueKey('askodoxCameraWorkEdit'),
              onPressed: _busy ? null : _edit,
              child: _sayable(edit.isNotEmpty ? edit : (askodoxWords(_te, 'సరిచెయ్యి', 'Change')), _edit),
            ),
          TextButton(
            key: const ValueKey('askodoxCameraWorkNo'),
            onPressed: _busy ? null : _noAnswer,
            child: _sayable(no.isNotEmpty ? no : (askodoxWords(_te, 'కాదు', 'No')), _noAnswer),
          ),
        ]),
      );

  Widget _cardView(bool te) {
    final children = <Widget>[
      Text(askodoxCameraKindTitle(_kind, te),
          key: const ValueKey('askodoxCameraWorkCardTitle'), style: Theme.of(context).textTheme.titleLarge),
    ];
    final seenBefore = askodoxPosMap(_card?['seen_before']);
    if (seenBefore.isNotEmpty) {
      children.add(Text(
        askodoxWords(te, 'ఈ ఫోటో ఇంతకు ముందే వాడారు.', 'This photo was used before.'),
        key: const ValueKey('askodoxCameraWorkSeenBefore'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ));
    }
    if (_checkKind && !_askWhat) {
      children.add(Text(askodoxCameraCheckLine(_kind, '${_card?['maybe'] ?? ''}', te),
          key: const ValueKey('askodoxCameraWorkCheckKind')));
      children.add(_choices());
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
    }
    if (_askWhat) {
      children.add(Text(askodoxWords(te, 'ఇది ఏమిటి?', 'What is this?')));
      // The server's order: its next guess comes first.
      final given = _card?['alternatives'] is List
          ? [for (final k in _card!['alternatives'] as List) '$k']
          : askodoxCameraChipKinds;
      final alts = given.where((k) => askodoxCameraChipKinds.contains(k) && k != _kind);
      children.add(Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in alts)
          ActionChip(
            key: ValueKey('askodoxCameraWorkChip-$k'),
            label: Text(askodoxCameraKindTitle(k, te)),
            onPressed: _busy ? null : () => _readAgain(k),
          ),
      ]));
      children.add(TextButton(
          key: const ValueKey('askodoxCameraWorkStop'),
          onPressed: _stop,
          child: _sayable(askodoxWords(te, 'వదిలేయి', 'Leave it'), _stop)));
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
    }
    final perms = _card?['missing_permissions'];
    if (perms is List && perms.isNotEmpty) {
      children.add(Text(askodoxWords(te, 'ఇది చేయడానికి యజమాని అనుమతి కావాలి.', 'This needs the owner\'s permission.')));
      children.add(TextButton(onPressed: _stop, child: Text(askodoxWords(te, 'సరే', 'OK'))));
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
    }
    switch (_kind) {
      case 'product' || 'shelf' || 'menu_board':
        children.addAll(_itemsView(te));
      case 'supplier_bill':
        children.add(Text(te
            ? 'సప్లయర్ బిల్లు చదివాను (${askodoxHowMany(_items.length, 'ఐటమ్', 'ఐటమ్స్')}). బిల్లు పేజీ నింపి తెరవనా? అక్కడ సేవ్ చేయండి.'
            : askodoxFill('I read the supplier bill ({0} items). Open the bill page filled in? You save it there.', [_items.length])));
        children.add(_choices(
            yes: askodoxWords(te, 'తెరువు', 'Open'),
            edit: askodoxWords(te, 'ఇది వేరే కాగితం', 'It is something else'),
            no: askodoxWords(te, 'వదిలేయి', 'Leave it')));
      case 'sale_slip':
        children.addAll(_saleView(te));
      case 'issued_bill':
        children.addAll(_returnView(te));
      case 'video':
        children.addAll(_videoView(te));
      case 'ask_whose':
        final seen = askodoxPosMap(_card?['seen']);
        final top = '${seen['top_name'] ?? ''}'.trim();
        if (top.isNotEmpty) children.add(Text(te ? 'బిల్లు పైన "$top" ఉంది.' : askodoxFill('The top of the bill says "{0}".', [top])));
        children.add(Text(askodoxCameraWhoseLine(te)));
        final billKinds = _card?['bill_kinds'] is List
            ? [for (final k in _card!['bill_kinds'] as List) '$k']
            : const ['sale_slip', 'supplier_bill', 'issued_bill'];
        children.add(Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in billKinds)
              ActionChip(
                key: ValueKey('askodoxCameraWorkBillChip-$k'),
                label: Text(askodoxCameraKindTitle(k, te)),
                onPressed: _busy ? null : () => _readAgain(k),
              ),
            ActionChip(
              key: const ValueKey('askodoxCameraWorkBillChip-other'),
              label: Text(askodoxWords(te, 'బిల్లు కాదు / ఇంకేదైనా', 'Not a bill / something else')),
              onPressed: _busy ? null : () => setState(() => _askWhat = true),
            ),
          ]),
        ));
        children.add(TextButton(
            key: const ValueKey('askodoxCameraWorkStop'),
            onPressed: _busy ? null : _stop,
            child: _sayable(askodoxWords(te, 'వదిలేయి', 'Leave it'), _stop)));
      case 'no_bill':
        final seen = askodoxPosMap(_card?['seen']);
        children.add(Text(te
            ? 'బిల్లు నంబర్ ${seen['bill_no'] ?? ''} మన బిల్లుల్లో దొరకలేదు. బిల్లుల పేజీలో వెతుకుదామా?'
            : askodoxFill('Bill number {0} is not among our bills. Look for it on the bills page?', [seen['bill_no'] ?? ''])));
        children.add(_choices(
            yes: askodoxWords(te, 'బిల్లులు తెరువు', 'Open bills'),
            edit: askodoxWords(te, 'ఇది వేరే కాగితం', 'It is something else'),
            no: askodoxWords(te, 'వదిలేయి', 'Leave it')));
      default:
        children.add(Text(askodoxWords(te, 'స్పష్టంగా కనిపించలేదు. వెలుతురులో, దగ్గరగా ఇంకో ఫోటో తీయండి, లేదా ఇది ఏమిటో చెప్పండి.', 'Not clear. Take another photo closer, in good light, or say what it is.')));
        children.add(Wrap(spacing: 8, children: [
          FilledButton(onPressed: _busy ? null : () => _pick('camera'), child: Text(askodoxWords(te, 'మళ్ళీ ఫోటో', 'Photo again'))),
          OutlinedButton(
              key: const ValueKey('askodoxCameraWorkEdit'),
              onPressed: _busy ? null : () => setState(() => _askWhat = true),
              child: _sayable(askodoxWords(te, 'ఇది ఏమిటో చెప్తాను', 'I will tell what it is'), _edit)),
          TextButton(
              key: const ValueKey('askodoxCameraWorkStop'),
              onPressed: _stop,
              child: _sayable(askodoxWords(te, 'వదిలేయి', 'Leave it'), _stop)),
        ]));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  List<Widget> _itemsView(bool te) {
    if (_items.isEmpty) {
      return [
        Text(askodoxWords(te, 'ఐటమ్స్ చదవలేకపోయాను. ఇంకో ఫోటో తీయండి.', 'Could not read items. Take another photo.')),
        TextButton(onPressed: _stop, child: Text(askodoxWords(te, 'సరే', 'OK'))),
      ];
    }
    return [
      Text(askodoxWords(te, 'ఇవి క్యాటలాగ్‌లో జోడించాలా?', 'Add these to the catalog?')),
      for (var i = 0; i < _items.length; i++)
        Row(key: ValueKey('askodoxCameraWorkItem-$i'), children: [
          Checkbox(
            value: !_skip.contains(i) && _items[i]['exists'] != true,
            onChanged:
                _items[i]['exists'] == true ? null : (v) => setState(() => v == true ? _skip.remove(i) : _skip.add(i)),
          ),
          Expanded(
            child: Text(_items[i]['exists'] == true
                ? '${_items[i]['name']} (${askodoxWords(te, 'ఇప్పటికే ఉంది', 'already there')})'
                : '${_items[i]['name']}'),
          ),
          if (_items[i]['exists'] != true)
            SizedBox(
              width: 90,
              child: TextField(
                controller: _price[i],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  prefixText: '₹',
                  hintText: askodoxWords(te, 'ధర', 'Price'),
                  isDense: true,
                  filled: _items[i]['needs_price'] == true || askodoxPosInt(_items[i]['price_paise']) <= 0,
                ),
              ),
            ),
        ]),
      _choices(edit: askodoxWords(te, 'ఇది వేరేది', 'It is another thing')),
    ];
  }

  List<Widget> _saleView(bool te) {
    final read = _read;
    final total = _sale.where((l) => l.keep).fold<int>(0, (a, l) => a + l.amountPaise);
    final warn = Theme.of(context).colorScheme.error;
    return [
      if (read['duplicate'] != null)
        Text(
            te
                ? 'ఈ బిల్లు నంబర్ ఇప్పటికే బిల్ అయింది (${askodoxPosMap(read['duplicate'])['number']}).'
                : askodoxFill('This bill number was already billed ({0}).', [askodoxPosMap(read['duplicate'])['number']]),
            key: const ValueKey('askodoxCameraWorkDuplicate'),
            style: TextStyle(color: warn)),
      if (read['old_date'] == true)
        Text(
            te
                ? 'బిల్లు తేదీ ${read['bill_date']}. ఇది ఈరోజు అమ్మకంగా పడుతుంది.'
                : askodoxFill("The bill date is {0}. It is billed as today's sale.", [read['bill_date']]),
            style: TextStyle(color: warn)),
      if (read['total_differs'] == true)
        Text(
            te
                ? 'బిల్లు మొత్తం ${askodoxPaise(askodoxPosInt(read['total_paise']))}, లైన్ల మొత్తం ${askodoxPaise(askodoxPosInt(read['slip_sum_paise']))}. సరి చూడండి.'
                : askodoxFill('The bill says {0} but the lines add to {1}.', [askodoxPaise(askodoxPosInt(read['total_paise'])), askodoxPaise(askodoxPosInt(read['slip_sum_paise']))]),
            style: TextStyle(color: warn)),
      for (var i = 0; i < _sale.length; i++) _saleLine(i, te),
      const SizedBox(height: 8),
      Text(te ? 'మొత్తం: ${askodoxPaise(total)}' : askodoxFill('Total: {0}', [askodoxPaise(total)]),
          key: const ValueKey('askodoxCameraWorkSaleTotal'), style: const TextStyle(fontWeight: FontWeight.w600)),
      Text(
          te
              ? 'పేమెంట్: ${askodoxCameraPayWord(_pay, true)}'
              : askodoxFill('Payment: {0}', [askodoxCameraPayWord(_pay, false)]),
          key: const ValueKey('askodoxCameraWorkPay')),
      if (_pay == 'credit' && _customerId != null)
        Text(te
            ? 'కస్టమర్: ${askodoxPosMap(read['customer_match'])['name'] ?? askodoxPosMap(read['customer'])['name'] ?? ''}'
            : askodoxFill('Customer: {0}', [askodoxPosMap(read['customer_match'])['name'] ?? askodoxPosMap(read['customer'])['name'] ?? ''])),
      if (_askCustomer)
        Text(
            te
                ? '${askodoxPosMap(read['customer'])['name']} ని కస్టమర్‌గా జోడించాలా?'
                : askodoxFill('Add {0} as a customer?', [askodoxPosMap(read['customer'])['name']]),
            key: const ValueKey('askodoxCameraWorkAskCustomer')),
      // The middle answer goes back to the bill (still credit: "పేమెంట్ మార్చు" there makes it cash / UPI).
      if (_askCustomer)
        _choices(
            yes: askodoxWords(te, 'జోడించు', 'Add'),
            edit: askodoxWords(te, 'వద్దు, బిల్లుకి వెనక్కి', 'No, back to the bill'),
            no: askodoxWords(te, 'బిల్లు వదిలేయి', 'Drop the bill'))
      else
        _choices(
            yes: askodoxWords(te, 'అవును, బిల్లు చేయి', 'Yes, bill it'),
            edit: askodoxWords(te, 'పేమెంట్ మార్చు', 'Change payment')),
    ];
  }

  Widget _saleLine(int i, bool te) {
    final l = _sale[i];
    final missing = l.missing;
    final warn = missing.isNotEmpty ? Theme.of(context).colorScheme.errorContainer : null;
    return Container(
      key: ValueKey('askodoxCameraWorkSaleLine-$i'),
      color: warn,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Checkbox(value: l.keep, onChanged: (v) => setState(() => l.keep = v ?? true)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.isNew
                ? '${l.name} (${askodoxWords(te, 'కొత్త ఐటమ్', 'new item')})'
                : (l.sure ? l.name : '${l.name} → ${l.productName}?')),
            Text('${l.qtyMilli == null ? '? ${l.unit}' : askodoxQty(l.qtyMilli!, l.unit)} × '
                '${l.pricePaise == null ? '?' : askodoxPaise(l.pricePaise!)}'),
            if (!l.isNew && !l.sure)
              TextButton(
                onPressed: () => setState(() => l.sure = true),
                child: Text(askodoxWords(te, 'అవును, ఇదే ఐటమ్', 'Yes, this item')),
              ),
            if (l.isNew && l.askRate)
              Wrap(spacing: 6, children: [
                Text(te ? 'GST:' : 'GST:'),
                for (final bp in const [0, 500, 1200, 1800])
                  ChoiceChip(
                    label: Text('${bp ~/ 100}%'),
                    selected: l.rateBp == bp && !l.askRate,
                    onSelected: (_) => setState(() {
                      l.rateBp = bp;
                      l.askRate = false;
                    }),
                  ),
              ]),
          ]),
        ),
        if (l.qtyMilli == null || l.pricePaise == null)
          IconButton(
            tooltip: askodoxWords(te, 'సరి చేయండి', 'Fix'),
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _editLine(l),
          ),
      ]),
    );
  }

  Future<void> _editLine(CameraSaleLine l) async {
    final te = _te;
    final qty = TextEditingController(text: l.qtyMilli == null ? '' : askodoxQty(l.qtyMilli!, ''));
    final price = TextEditingController(text: l.pricePaise == null ? '' : (l.pricePaise! / 100).toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l.name),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: qty,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: te ? 'ఎన్ని (${l.unit})' : askodoxFill('Quantity ({0})', [l.unit]))),
          TextField(
              controller: price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: askodoxWords(te, 'ఒక్కదాని ధర ₹', 'Price each ₹'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() {
        l.qtyMilli = askodoxParseMilli(qty.text) ?? l.qtyMilli;
        l.pricePaise = askodoxParsePaise(price.text) ?? l.pricePaise;
      });
    }
    qty.dispose();
    price.dispose();
  }

  List<Widget> _returnView(bool te) {
    final read = _read;
    final warn = Theme.of(context).colorScheme.error;
    final caution = '${read['rules_caution'] ?? ''}';
    final refundTotal = _ret.fold<int>(0, (a, l) {
      final src = askodoxPosList(read['lines'])
          .firstWhere((m) => askodoxPosInt(m['line_no']) == l.lineNo, orElse: () => const {});
      return a + (askodoxPosInt(src['unit_price_paise']) * l.qtyMilli / 1000).round();
    });
    return [
      Text(te
          ? 'బిల్లు ${read['number'] ?? ''} (${read['date'] ?? ''})${'${read['customer'] ?? ''}'.isNotEmpty ? ', ${read['customer']}' : ''}'
          : askodoxFill('Bill {0} ({1}){2}', [read['number'] ?? '', read['date'] ?? '', '${read['customer'] ?? ''}'.isNotEmpty ? ', ${read['customer']}' : ''])),
      if (read['nothing_left'] == true)
        Text(askodoxWords(te, 'ఈ బిల్లులో అన్నీ ఇప్పటికే రిటర్న్ అయ్యాయి.', 'Everything on this bill was already returned.'),
            style: TextStyle(color: warn)),
      if (read['open_return'] != null)
        Text(
            askodoxWords(te, 'ఈ బిల్లుకు ఒక రిటర్న్ రిక్వెస్ట్ ఇప్పటికే ఉంది.', 'A return request is already open for this bill.'),
            style: TextStyle(color: warn)),
      if (caution == 'returns_off')
        Text(askodoxWords(te, 'షాప్ రిటర్న్ రూల్స్‌లో రిటర్న్స్ ఆఫ్‌లో ఉన్నాయి.', 'Returns are off in the shop\'s return rules.'),
            style: TextStyle(color: warn)),
      if (caution.startsWith('days:'))
        Text(
            te
                ? 'బిల్లు ${read['days_old']} రోజుల పాతది (రూల్: ${askodoxHowMany(caution.substring(5), 'రోజు', 'రోజులు')}).'
                : askodoxFill('The bill is {0} days old (rule: {1} days).', [read['days_old'], caution.substring(5)]),
            style: TextStyle(color: warn)),
      for (final l in _ret)
        if (l.leftMilli > 0)
          Row(key: ValueKey('askodoxCameraWorkReturnLine-${l.lineNo}'), children: [
            Checkbox(value: l.qtyMilli > 0, onChanged: (v) => setState(() => l.qtyMilli = v == true ? l.leftMilli : 0)),
            Expanded(child: Text('${l.name}: ${askodoxQty(l.qtyMilli, '')} / ${askodoxQty(l.leftMilli, l.unit)}')),
            if (l.qtyMilli > 0)
              TextButton(
                onPressed: () => setState(() => l.restock = !l.restock),
                child: Text(l.restock ? (askodoxWords(te, 'స్టాక్‌లోకి', 'Back to stock')) : (askodoxWords(te, 'పాడైంది', 'Damaged'))),
              ),
          ]),
      const SizedBox(height: 8),
      Text(
        read['walk_in'] == true || _refund
            ? (te
                ? '${askodoxPaise(refundTotal)} కస్టమర్‌కు వెనక్కి ఇస్తాం.'
                : askodoxFill('We will give {0} back to the customer.', [askodoxPaise(refundTotal)]))
            : (te
                ? '${askodoxPaise(refundTotal)} కస్టమర్ బాకీలో తగ్గిస్తాం.'
                : askodoxFill("{0} will be taken off the customer's dues.", [askodoxPaise(refundTotal)])),
        key: const ValueKey('askodoxCameraWorkRefund'),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      // The middle answer swaps money back / dues; a walk-in customer has no dues to swap to.
      _choices(
          yes: read['open_return'] != null
              ? (askodoxWords(te, 'రిటర్న్స్ పేజీ తెరువు', 'Open the returns page'))
              : (askodoxWords(te, 'అవును, రిటర్న్ చేయి', 'Yes, record the return')),
          edit: _refund ? (askodoxWords(te, 'బాకీలో తగ్గించు', 'Take it off the dues')) : (askodoxWords(te, 'డబ్బు వెనక్కి ఇవ్వు', 'Give the money back')),
          noEdit: read['walk_in'] == true),
    ];
  }

  List<Widget> _videoView(bool te) {
    if (_reelStage == 'made') {
      return [
        Text(
            _reelVoiced
                ? (askodoxWords(te, 'వాయిస్‌తో వీడియో రెడీ.', 'The video with voice is ready.'))
                : (askodoxWords(te, 'వీడియో రెడీ.', 'The video is ready.')),
            key: const ValueKey('askodoxCameraWorkReelReady')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          FilledButton.icon(
            key: const ValueKey('askodoxCameraWorkReelPlay'),
            onPressed: () => askodoxOpenVideo(context, _videoUri(_reelPath), title: askodoxWords(te, 'షాప్ వీడియో', 'Shop video')),
            icon: const Icon(Icons.play_circle_outline_rounded),
            label: Text(askodoxWords(te, 'చూడండి', 'Watch')),
          ),
          OutlinedButton(
            key: const ValueKey('askodoxCameraWorkReelShare'),
            onPressed: _share,
            child: Text(askodoxWords(te, 'షేర్ చేయండి', 'Share')),
          ),
          TextButton(onPressed: () => setState(() => _card = null), child: Text(askodoxWords(te, 'అయిపోయింది', 'Done'))),
        ]),
        Text(askodoxWords(te, 'ఈ వీడియో 24 గంటలు ఉంటుంది. మీరే షేర్ చేయాలి, నేను ఎక్కడా పోస్ట్ చేయను.', 'This video is kept for 24 hours. You share it yourself; I never post it.')),
      ];
    }
    if (_reelStage == 'ask') {
      return [
        Text(askodoxWords(te, 'వీడియోలో మంచి సీన్స్ కట్ చేసి ఒక వీడియోగా చేయాలా?', 'Cut the best scenes into one video?'),
            key: const ValueKey('askodoxCameraWorkReelAsk')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton(
            key: const ValueKey('askodoxCameraWorkReelVoice'),
            onPressed: _busy ? null : () => _makeReel(true),
            child: Text(askodoxWords(te, 'వాయిస్‌తో వీడియో', 'Video with voice')),
          ),
          OutlinedButton(
            key: const ValueKey('askodoxCameraWorkReelPlain'),
            onPressed: _busy ? null : () => _makeReel(false),
            child: Text(askodoxWords(te, 'వాయిస్ లేకుండా', 'Without voice')),
          ),
          TextButton(
            key: const ValueKey('askodoxCameraWorkReelNone'),
            onPressed: _busy ? null : _stop,
            child: Text(askodoxWords(te, 'వద్దు', 'No video')),
          ),
        ]),
        Text(askodoxWords(te, 'వాయిస్‌తో వీడియోకి 1 AI క్రెడిట్ పడుతుంది.', 'A video with voice uses 1 AI Credit.')),
      ];
    }
    return [
      Text(askodoxWords(te, 'వీడియోలో ఇవి కనిపించాయి. క్యాటలాగ్‌లో జోడించాలా?', 'These were in the video. Add them to the catalog?')),
      for (var i = 0; i < _videoItems.length; i++)
        CheckboxListTile(
          key: ValueKey('askodoxCameraWorkVideoItem-$i'),
          value: !_skip.contains(i),
          onChanged: (v) => setState(() => v == true ? _skip.remove(i) : _skip.add(i)),
          title: Text('${_videoItems[i]['name'] ?? ''}'),
          subtitle: _editVideo
              ? TextField(
                  key: ValueKey('askodoxCameraWorkVideoPrice-$i'),
                  controller: _price[i],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(prefixText: '₹', hintText: askodoxWords(te, 'ధర', 'Price'), isDense: true),
                )
              : Text(askodoxPosInt(_videoItems[i]['price_paise']) > 0
                  ? askodoxPaise(askodoxPosInt(_videoItems[i]['price_paise']))
                  : (askodoxWords(te, 'ధర కనిపించలేదు', 'No price seen'))),
        ),
      _choices(no: askodoxWords(te, 'కాదు, వీడియో మాత్రమే', 'No, just the video')),
    ];
  }
}

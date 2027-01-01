import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/api/file_upload.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../services/media_picker.dart';
import '../../fast_bill/fast_bill_widgets.dart' show AskodoxHoldMic;
import '../../fast_bill/held_card.dart';
import '../../fast_bill/quick_items_logic.dart';
import '../../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../../../shared/widgets/video_viewer.dart' show askodoxOpenVideo;
import '../../pos/application/catalog_video_handoff.dart';
import '../../pos/data/pos_repository.dart';
import '../../shop_plans/shop_plan_data.dart';
import '../../shop_plans/shop_plan_limit.dart';
import '../../pos/domain/pos_commands.dart' show AskodoxPosItemRef;
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_frontdesk_staff_screens.dart' show AskodoxMasterThumb;
import '../../pos/domain/shop_forms.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/async/shown_at_once.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/widgets/more_note.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 (3-step design, batch 16): the shop's menu `/desk/:id/menu`. Top = how many items, middle = ONE list
/// (tap = out today / back, today only, change name and price, remove), bottom = ONE big button that adds items in 2 steps
/// (say or type them with prices -> check -> save).
///
/// Owner 2026-12-11 (tester advice 25, the old page is gone): step 1 also reads a MENU PHOTO (`?photo=1` opens it at
/// once, from the hub's "Menu photo" tile) and a SHELF / counter photo (every pack with its own photo and MRP) into the
/// same step-2 check; the menu ⋮ opens AI sections (`/biz/:id/menu/sort`) and an item's sheet opens its page for the
/// section and the veg mark (`/biz/:id/menu/item/:pid`).
///
/// Owner 2026-12-04: step 1 also takes ONE shop video -- every product in it comes back with its own photo, variant,
/// condition and the price shown / said (else "Price?"); the shop's phone / area the video shows is offered after the
/// save with one yes. [startVideo] (`?video=1`, opened by the chat): the video the person just sent in the chat is read
/// at once, without picking it again.
class AskodoxDeskMenuStepsScreen extends ConsumerStatefulWidget {
  const AskodoxDeskMenuStepsScreen(
      {super.key, required this.businessId, this.startVideo = false, this.startSite, this.startPhoto = false, this.startAdd = false});
  final String businessId;
  final bool startVideo;

  /// `?photo=1`: ask for the menu photo at once.
  final bool startPhoto;

  /// `?add=1`: an "Add item" button opened this page -> the typing step at once, never the list first (owner phone
  /// 2026-12-16: "I tap Add item and have to tap Add item again").
  final bool startAdd;

  /// Owner 2026-12-04 (`?site=` from the chat): the person's words holding their website link -> read it at once.
  final String? startSite;

  @override
  ConsumerState<AskodoxDeskMenuStepsScreen> createState() => _DeskMenuState();
}

class _DeskMenuState extends ConsumerState<AskodoxDeskMenuStepsScreen> {
  List<AskodoxJson>? _items;
  Object? _error;
  late int _step = widget.startAdd ? 1 : 0; // 0 = the list, 1 = say / type, 2 = check, 3 = done
  final _text = TextEditingController();
  final _search = TextEditingController();
  final _editName = TextEditingController();
  final _editPrice = TextEditingController();
  List<AskodoxJson> _preview = const [];
  bool _gst = false;
  int _rateBp = 0;
  bool _busy = false;
  String _saved = '';
  bool _readingVideo = false;
  String _reading = ''; // what is being read: video / site / photo / shelf
  AskodoxJson _shop = const {};
  bool _shopAsked = false;
  // Website items (owner 2026-12-04): the link, whether it is proven the owner's, and the code to put on it.
  String _siteUrl = '';
  bool _siteVerified = false;
  String _siteCode = '';

  // Items by voice (owner 2026-12-16): said -> held 5 seconds -> saved, no check page when everything was clear.
  static const _barPattern = '/desk/:id/menu';
  _HeldItems? _held;
  bool _listening = false;

  /// This shop's own kind (Business Kit): the example and the first unit follow it, never idli in a clothes shop.
  AskodoxShopForms? get _forms => AskodoxShopForms.of(ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull);
  String get _example => _forms?.example(_te) ?? '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.takeQuick(_barPattern, _fromBar);
    unawaited(_load());
    if (widget.startVideo) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_video(fromChat: true));
      });
    } else if (widget.startPhoto) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_photoFrom());
      });
    }
    final said = askodoxSiteLinkIn(widget.startSite ?? '');
    if (said.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_site(said));
      });
    } else if (widget.startSite != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_askSite());
      });
    }
  }

  /// "Website link" button: ask the link (one box), then read it.
  Future<void> _askSite() async {
    final te = _te;
    final box = TextEditingController(text: _siteUrl);
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'మీ షాప్ వెబ్‌సైట్ లింక్', 'Your shop website link')),
        content: TextField(
          key: const Key('askodoxDeskMenuStepsSiteUrl'),
          controller: box,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'myshop.in'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxDeskMenuStepsSiteRead'),
              onPressed: () => Navigator.pop(ctx, box.text.trim()),
              child: Text(askodoxWords(te, 'చదువు', 'Read'))),
        ],
      ),
    );
    box.dispose();
    if (url == null || url.isEmpty || !mounted) return;
    await _site(url);
  }

  /// The shop's own website -> every item on it as the step-2 list.
  Future<void> _site(String url) async {
    final te = _te;
    setState(() {
      _step = 1;
      _busy = true;
      _readingVideo = true;
      _reading = 'site';
      _siteUrl = url;
    });
    AskodoxJson? out;
    var note = '';
    try {
      out = await _repo.deskMenuSite(widget.businessId, url);
    } on AskodoxPosException catch (e) {
      note = e.message(te);
    }
    if (!mounted) return;
    final items = out == null ? const <AskodoxJson>[] : askodoxPosList(out['items']);
    if (out != null && items.isEmpty) {
      note = out['blocked'] == true
          ? (askodoxWords(te, 'మీ వెబ్‌సైట్ ASKODOX ని లోపలికి రానివ్వలేదు. ఐటమ్స్ Excel / CSV గా ఉంటే అవి పేస్ట్ చేయండి.', 'Your website did not let ASKODOX in. Paste your items from Excel / CSV instead.'))
          : (askodoxWords(te, 'ఈ వెబ్‌సైట్‌లో అమ్మే ఐటమ్స్ కనపడలేదు. ఒక ఐటమ్ పేజీ లింక్ పెట్టి చూడండి.', 'No items for sale found on this website. Try one item page link.'));
    }
    setState(() {
      _busy = false;
      _readingVideo = false;
      _reading = '';
      if (items.isNotEmpty) {
        _preview = items;
        _gst = out?['gst'] == true;
        _siteVerified = out?['verified'] == true;
        _siteCode = '${out?['verify_code'] ?? ''}';
        _step = 2;
      }
    });
    if (note.isNotEmpty) askodoxPosSnack(context, note);
  }

  /// Camera or gallery for the menu photo (the old page's two buttons, now one sheet).
  Future<void> _photoFrom() async {
    final te = _te;
    final source = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'మెనూ బోర్డు / రేట్ల లిస్ట్ ఫోటో', 'Photo of the menu board / price list'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(askodoxWords(te, 'పేర్లు, రేట్లు అన్నీ చదివి చూపిస్తాను. మీరు చూసి సేవ్ చేసే వరకు ఏదీ సేవ్ కాదు.', 'I read every name and price. Nothing is saved before you check.'),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 12),
            FilledButton.icon(
                key: const Key('askodoxDeskMenuPhotoCamera'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: () => Navigator.pop(ctx, 'camera'),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(askodoxWords(te, 'ఫోటో తీయి', 'Take photo'))),
            const SizedBox(height: 8),
            OutlinedButton.icon(
                key: const Key('askodoxDeskMenuPhotoGallery'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: () => Navigator.pop(ctx, 'photos'),
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(askodoxWords(te, 'గ్యాలరీ నుంచి', 'From gallery'))),
          ]),
        ),
      ),
    );
    if (source == null || !mounted) return;
    await _photo('photo', source);
  }

  /// A menu photo (names + the prices printed on it) or a SHELF / counter photo (every pack with its own photo, brand,
  /// pack and MRP) -> the step-2 check. Nothing is saved before the owner checks it (owner 2026-11-16 / 2026-11-24).
  Future<void> _photo(String what, String source) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    if (picked.any((a) => a.bytes.length > 4400000)) {
      askodoxPosSnack(context, askodoxWords(te, 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.', 'That photo is too large. Use a smaller one.'));
      return;
    }
    setState(() {
      _step = 1;
      _busy = true;
      _readingVideo = true;
      _reading = what;
    });
    final images = [for (final a in picked.take(4)) {'data': base64Encode(a.bytes), 'mime': a.mimeType}];
    AskodoxJson? out;
    var note = '';
    try {
      out = what == 'shelf'
          ? await _repo.deskMenuShelf(widget.businessId, images)
          : await _repo.deskMenuPhoto(widget.businessId, images);
    } on AskodoxPosException catch (e) {
      if (e.code == 'PLAN_LIMIT' && mounted) unawaited(askodoxShowPlanLimit(context, widget.businessId, 'photo'));
      note = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
          ? (askodoxWords(te, 'AI Credits అయిపోయాయి. ఐటమ్స్ చెప్పండి లేదా రాయండి.', 'AI Credits are used up. Say or type the items.'))
          : e.retryable
              ? (askodoxWords(te, 'మెనూ చదవడం పూర్తి కాలేదు — నెట్ బాగున్నచోట మళ్ళీ ఫోటో పంపండి, లేదా ఐటమ్స్ చెప్పండి.', 'Could not finish reading the menu — try the photo again on a better network, or say the items.'))
              : e.message(te);
    }
    if (!mounted) return;
    final items = out == null ? const <AskodoxJson>[] : askodoxPosList(out['items']);
    if (out != null && items.isEmpty) {
      note = what == 'shelf'
          ? (askodoxWords(te, 'షెల్ఫ్ ఫోటో నుంచి ఏ ప్యాకెట్ చదవలేకపోయాను. దగ్గరగా, వెలుతురులో తీయండి.', 'Could not read any pack. Take the photo closer, in good light.'))
          : (askodoxWords(te, 'ఫోటో నుంచి చదవలేకపోయాను. స్పష్టమైన ఫోటో తీయండి లేదా చెప్పండి.', 'Could not read that photo. Take a clearer one, or say the items.'));
    }
    setState(() {
      _busy = false;
      _readingVideo = false;
      _reading = '';
      if (items.isNotEmpty) {
        _preview = items;
        _gst = out?['gst'] == true;
        _siteUrl = '';
        _step = 2;
      }
    });
    if (note.isNotEmpty) askodoxPosSnack(context, note);
  }

  /// The pack photo of a previewed item: cut out of the shelf photo, or a pack photo ASKODOX already has.
  Widget? _previewThumb(AskodoxJson m) {
    final own = '${m['photo_b64'] ?? ''}';
    if (own.isNotEmpty) {
      try {
        return ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(base64Decode(own), width: 44, height: 44, fit: BoxFit.cover, gaplessPlayback: true));
      } catch (_) {
        return null;
      }
    }
    final photoRef = '${m['photo'] ?? ''}';
    return photoRef.isEmpty ? null : AskodoxMasterThumb(photoRef: photoRef);
  }

  /// ONE shop video -> every product in it as the step-2 list (nothing saved before the owner checks it).
  Future<void> _video({bool fromChat = false}) async {
    final te = _te;
    final Uint8List bytes;
    final String mime;
    final handed = ref.read(askodoxCatalogVideoProvider);
    if (fromChat && handed != null && handed.fresh) {
      bytes = handed.bytes;
      mime = handed.mimeType;
    } else {
      final picked = (await ref.read(askodoxMediaPickerProvider).pick('video')).where((a) => a.isVideo).toList();
      if (picked.isEmpty || !mounted) return;
      bytes = picked.first.bytes;
      mime = picked.first.mimeType;
    }
    ref.read(askodoxCatalogVideoProvider.notifier).state = null;
    if (bytes.length > 60 * 1024 * 1024) {
      askodoxPosSnack(context, askodoxWords(te, 'వీడియో చాలా పెద్దది. 3 నిమిషాల లోపు వీడియో పెట్టండి.', 'That video is too large. Use one under 3 minutes.'));
      return;
    }
    setState(() {
      _step = 1;
      _busy = true;
      _readingVideo = true;
      _reading = 'video';
    });
    AskodoxJson? out;
    var note = '';
    try {
      out = await _repo.deskMenuVideo(widget.businessId, AskodoxUpload.bytes(bytes, mime: mime));
    } on AskodoxPosException catch (e) {
      if (e.code == 'PLAN_LIMIT' && mounted) unawaited(askodoxShowPlanLimit(context, widget.businessId, 'video_catalogue'));
      note = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
          ? (askodoxWords(te, 'AI Credits అయిపోయాయి. ఐటమ్స్ చెప్పండి లేదా రాయండి.', 'AI Credits are used up. Say or type the items.'))
          : e.detail == 'VIDEO_TOO_LARGE'
              ? (askodoxWords(te, 'వీడియో చాలా పెద్దది. 3 నిమిషాల లోపు వీడియో పెట్టండి.', 'That video is too large. Use one under 3 minutes.'))
              : e.retryable
                  ? (askodoxWords(te, 'వీడియో చదవడం పూర్తి కాలేదు — నెట్ బాగున్నచోట మళ్ళీ పెట్టండి.', 'Could not finish reading the video — try again on a better network.'))
                  : e.message(te);
    }
    if (!mounted) return;
    final items = out == null ? const <AskodoxJson>[] : askodoxPosList(out['items']);
    final hints = [for (final h in (out?['hints'] is List ? out!['hints'] as List : const [])) '$h'];
    if (out != null && items.isEmpty) {
      note = hints.contains('unreadable')
          ? (askodoxWords(te, 'ఈ వీడియో తెరవలేకపోయాను. ఫోన్ కెమెరాతో తీసిన వీడియో పెట్టండి.', 'Could not open that video. Use one recorded on the phone camera.'))
          : (askodoxWords(te, 'వీడియోలో అమ్మే ఐటమ్స్ కనపడలేదు. ఒక్కో ఐటమ్ దగ్గరగా చూపించి, పేరు-రేటు చెబుతూ తీయండి.', 'No items for sale found. Show each item up close and say its name and price.'));
    }
    setState(() {
      _busy = false;
      _readingVideo = false;
      _reading = '';
      if (items.isNotEmpty) {
        _preview = items;
        _gst = out?['gst'] == true;
        _siteUrl = '';
        _shop = askodoxPosMap(out?['shop']);
        _shopAsked = false;
        _step = 2;
      }
    });
    if (note.isNotEmpty) askodoxPosSnack(context, note);
    if (items.isNotEmpty && hints.contains('too_long')) {
      askodoxPosSnack(context, askodoxWords(te, 'మొదటి 3 నిమిషాలే చదివాను. మిగతావి ఇంకో వీడియోగా పెట్టండి.', 'Only the first 3 minutes were read. Add the rest as another video.'));
    }
  }

  /// Offers the video showed go on the shop's own page, never over what the owner wrote (owner 2026-12-04): EMI and
  /// the like stay the shop's own deal -- buyers call the shop about it; courier words go to "delivery" (the shop then
  /// gives each parcel's AWB on the order).
  Future<Object?> _saveOffers(List<String> offers) async {
    final state = await _repo.shopState(widget.businessId);
    final fields = askodoxPosMap(askodoxPosMap(state['profile'])['fields']);
    final ship = RegExp(r'courier|parcel|dtdc|rtc|post|delivery|shipping|కొరియర్|పార్సెల్', caseSensitive: false);
    String join(String old, Iterable<String> add, int max) {
      final parts = [if (old.trim().isNotEmpty) old.trim(), for (final a in add) if (!old.toLowerCase().contains(a.toLowerCase())) a];
      final text = parts.join(' · ');
      return text.length > max ? text.substring(0, max) : text;
    }
    final next = <String, Object?>{
      ...fields,
      'offers': join('${fields['offers'] ?? ''}', offers.where((o) => !ship.hasMatch(o)), 300),
      'delivery': join('${fields['delivery'] ?? ''}', offers.where(ship.hasMatch), 120),
    };
    return _repo.saveShopProfile(widget.businessId, next);
  }

  /// An item's own reel cut from the video, played before saving (the draft lives 3 hours).
  void _playDraftClip(String token, String name) {
    final base = ref.read(appConfigProvider).apiBaseUrl;
    if (base == null) return;
    askodoxOpenVideo(context, base.resolve('/api/pos/businesses/${widget.businessId}/desk/menu/clip/$token'), title: name);
  }

  List<AskodoxJson> get _shopQa => [
        for (final q in (_shop['qa'] is List ? _shop['qa'] as List : const []))
          if (q is Map && '${q['question'] ?? ''}'.isNotEmpty && '${q['answer'] ?? ''}'.isNotEmpty)
            {'question': '${q['question']}', 'answer': '${q['answer']}'},
      ];

  /// The shop's phone / area from the video -> the shop's own details, after one yes (owner rule: we fill, they confirm).
  Future<void> _saveShop(bool yes) async {
    final name = '${_shop['name'] ?? ''}';
    final phone = '${_shop['phone'] ?? ''}';
    final area = '${_shop['area'] ?? ''}';
    if (yes) {
      var ok = true;
      if ([name, phone, area].any((v) => v.isNotEmpty)) {
        ok = await _do(() => _repo.updateBusinessDetails(widget.businessId,
            name: name.isEmpty ? null : name, phone: phone.isEmpty ? null : phone, address: area.isEmpty ? null : area));
      }
      final offers = [for (final o in (_shop['offers'] is List ? _shop['offers'] as List : const [])) '$o'];
      if (ok && offers.isNotEmpty) ok = await _do(() => _saveOffers(offers));
      // What the seller SAID about the shop (delivery places, warranty ...) answers buyers' questions from now on.
      if (ok && _shopQa.isNotEmpty) ok = await _do(() => _repo.deskMenuVideoQa(widget.businessId, _shopQa));
      if (!mounted) return;
      if (ok) askodoxPosSnack(context, askodoxWords(_te, 'షాప్ వివరాలు పెట్టాను.', 'Shop details saved.'));
    }
    setState(() => _shopAsked = true);
  }

  List<AskodoxPosItemRef> _refs() => [
        for (final m in _items ?? const <AskodoxJson>[])
          AskodoxPosItemRef.fromJson(m, itemNo: askodoxPosInt(m['item_no'])),
      ];

  AskodoxJson? _byId(String id) => (_items ?? const <AskodoxJson>[]).where((m) => '${m['id']}' == id).firstOrNull;

  /// The bottom bar's words: rates and "over today" are done here; anything else goes to the page help.
  bool _fromBar(String words) {
    if (_busy || _step > 1 || _items == null) return false;
    if (!askodoxHasRates(words) && askodoxHearStock(words, _refs()) == null) return false;
    unawaited(_said(words, true));
    return true;
  }

  /// "Tea 10, coffee 15, samosa 12" / "tea 12" (a rate change) / "samosa is over today".
  Future<void> _said(String words, bool complete) async {
    final te = _te;
    if (words.trim().isEmpty || _busy) return;
    final stock = askodoxHearStock(words, _refs());
    if (stock != null && complete) {
      setState(() {
        _step = 0;
        _held = _HeldItems(
          title: stock.available ? (askodoxWords(te, 'మళ్లీ ఉన్నాయి', 'Back on the menu')) : (askodoxWords(te, 'ఈ రోజు లేవు', 'Not available today')),
          lines: [for (final i in stock.items) te && i.nameTe.isNotEmpty ? i.nameTe : i.name],
          save: (repo) async {
            for (final i in stock.items) {
              await repo.deskAvailability(widget.businessId, i.id, stock.available);
            }
          },
        );
      });
      return;
    }
    if (!askodoxHasRates(words)) {
      // Names with no rate: the check page reads them and asks the rates.
      setState(() {
        _text.text = words;
        _step = 1;
      });
      await _check();
      return;
    }
    setState(() => _busy = true);
    final text = askodoxRatesText(words);
    AskodoxJson? out;
    await _do(() async => out = await _repo.deskMenuParse(widget.businessId, text));
    if (!mounted) return;
    final refs = _refs();
    final rows = <AskodoxJson>[
      for (final m in askodoxPosList(out?['items']))
        () {
          // "టీ" when the shop has "Tea" is that item, never a second one.
          final same = askodoxSameItem('${m['name']}', refs);
          final had = same == null ? null : _byId(same.id);
          return had == null
              ? m
              : {...m, 'name': had['name'], 'unit': had['unit'], 'exists': true, 'old_price_paise': askodoxPosInt(had['price_paise'])};
        }(),
      for (final name in askodoxNamesWithoutRate(text)) {'name': name, 'price_paise': 0, 'unit': _forms?.units.firstOrNull ?? 'pcs'},
    ];
    setState(() => _busy = false);
    if (rows.isEmpty) {
      if (out != null) askodoxPosSnack(context, te ? 'అర్థం కాలేదు: "$words". ఇలా చెప్పండి: టీ 10, కాఫీ 15' : askodoxFill('Not understood: "{0}". Say it like: tea 10, coffee 15', [words]));
      return;
    }
    final clear = complete &&
        out?['gst'] != true && // a GST shop picks the rate on the check page
        askodoxRatesClear([
          for (final m in rows)
            (name: '${m['name']}', pricePaise: askodoxPosInt(m['price_paise']), oldPaise: askodoxPosInt(m['old_price_paise'])),
        ]);
    void toCheck() => setState(() {
          _held = null;
          _preview = rows;
          _gst = out?['gst'] == true;
          _siteUrl = '';
          _step = 2;
        });
    if (!clear) {
      toCheck();
      return;
    }
    setState(() {
      _step = 0;
      _held = _HeldItems(
        title: askodoxWords(te, 'సేవ్ చేస్తున్నాను', 'Saving…'),
        lines: [
          for (final m in rows)
            askodoxPosInt(m['old_price_paise']) > 0
                ? '${m['name']}  ${_rupees(askodoxPosInt(m['old_price_paise']))} → ${_rupees(askodoxPosInt(m['price_paise']))}'
                : '${m['name']}  ${_rupees(askodoxPosInt(m['price_paise']))}${askodoxWords(te, ' · కొత్తది', ' · new')}',
        ],
        save: (repo) => repo.deskMenuImport(widget.businessId, rows),
        change: toCheck,
      );
    });
  }

  /// The held change is saved (time over, the next words, or the page was left).
  Future<void> _saveHeld(_HeldItems held, AskodoxPosRepository repo) async {
    try {
      await held.save(repo);
      if (!mounted) return;
      if (identical(_held, held)) setState(() => _held = null);
      askodoxPosSnack(context, '✓ ${held.lines.join(', ')}');
      unawaited(ref.read(askodoxShopPlanDeskProvider).usedVoice(widget.businessId, askodoxNewTxnId())); // said, then saved
      await _load();
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (identical(_held, held)) setState(() => _held = null);
      askodoxPosSnack(context, '${askodoxWords(_te, 'సేవ్ కాలేదు', 'Not saved')}: ${held.lines.join(', ')}. ${e.message(_te)}');
    }
  }

  /// Hold to talk, beside the page's own button.
  Widget _voiceRow(bool te, Widget button) => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        // The new look: no white strip, the mic stands on the page itself.
        decoration: AskodoxLook.fresh ? null : BoxDecoration(color: AskodoxLook.sheet, border: Border(top: BorderSide(color: AskodoxLook.line))),
        child: Row(children: [
          SizedBox(
            width: 84,
            height: 84,
            child: AskodoxHoldMic(
              businessId: widget.businessId,
              onWords: (words, complete) => unawaited(_said(words, complete)),
              onListening: (on) => setState(() => _listening = on),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(
                  _listening
                      ? (askodoxWords(te, 'వేలు తీస్తే చేర్చేస్తాను', 'Lift your finger and it is done'))
                      : (askodoxWords(te, 'పట్టుకుని చెప్పండి: "టీ 10, కాఫీ 15" లేదా "సమోసా ఈరోజు లేదు"', 'Hold and say: "tea 10, coffee 15" or "samosa is over today"')),
                  key: const Key('askodoxDeskMenuVoiceHint'),
                  style: TextStyle(fontSize: 14, height: 1.35, fontWeight: FontWeight.w700, color: askodoxStepInk)),
              const SizedBox(height: 6),
              button,
            ]),
          ),
        ]),
      );

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseQuick(_barPattern, _fromBar);
    _text.dispose();
    _search.dispose();
    _editName.dispose();
    _editPrice.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    try {
      final m = await _repo.deskMenu(widget.businessId);
      if (mounted) {
        setState(() {
          _items = askodoxPosList(m['items']);
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _items == null) setState(() => _error = e);
    }
  }

  Future<bool> _do(Future<Object?> Function() action) async {
    try {
      await action();
      return true;
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
      return false;
    }
  }

  /// "Finished for today" / "back on the menu", seen at once while it is being saved.
  late final _now = AskodoxShownAtOnce<bool>(() {
    if (mounted) setState(() {});
  });

  AskodoxJson _shown(AskodoxJson m) => _now.of('${m['id']}') == null ? m : {...m, 'available': _now.of('${m['id']}')};

  String _rupees(int paise) => askodoxPaise(paise);

  Future<void> _item(AskodoxJson m) async {
    final te = _te;
    final id = '${m['id']}';
    final on = m['available'] == true;
    final today = m['today_only_flag'] == true;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${m['name']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text(_rupees(askodoxPosInt(m['price_paise'])), style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 12),
            FilledButton(
                key: Key('askodoxDeskMenuStepsAvail-$id'),
                style: FilledButton.styleFrom(backgroundColor: on ? askodoxStepWarn : askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(on ? askodoxStepWarn : askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                onPressed: () => Navigator.pop(ctx, 'avail'),
                child: Text(on ? (askodoxWords(te, 'ఈ రోజు అయిపోయింది', 'Finished for today')) : (askodoxWords(te, 'మళ్లీ ఉంది', 'Back on the menu')))),
            const SizedBox(height: 10),
            FilledButton(
                key: Key('askodoxDeskMenuStepsEdit-$id'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: () => Navigator.pop(ctx, 'edit'),
                child: Text(askodoxWords(te, 'పేరు / రేటు మార్చు', 'Change name / price'))),
            const SizedBox(height: 10),
            OutlinedButton(
                key: Key('askodoxDeskMenuStepsMore-$id'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () => Navigator.pop(ctx, 'more'),
                child: Text(askodoxWords(te, 'విభాగం, వెజ్ / నాన్-వెజ్, ఫోటో', 'Section, veg / non-veg, photo'))),
            const SizedBox(height: 10),
            OutlinedButton(
                key: Key('askodoxDeskMenuStepsToday-$id'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () => Navigator.pop(ctx, 'today'),
                child: Text(today ? (askodoxWords(te, 'రోజూ ఉంచు', 'Keep daily')) : (askodoxWords(te, 'ఈ రోజు మాత్రమే', 'Today only')))),
            const SizedBox(height: 10),
            OutlinedButton(
                key: Key('askodoxDeskMenuStepsRemove-$id'),
                style: OutlinedButton.styleFrom(foregroundColor: askodoxStepBad, minimumSize: const Size.fromHeight(50)),
                onPressed: () => Navigator.pop(ctx, 'remove'),
                child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
          ]),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'avail') {
      final repo = _repo;
      await _now.tap(id, !on, () async {
        await repo.deskAvailability(widget.businessId, id, !on);
        await _load();
      }, refused: (e) {
        if (mounted) askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(_te));
      }, lane: id);
    } else if (action == 'today') {
      await _do(() => _repo.deskTodayOnly(widget.businessId, id, !today));
      await _load();
    } else if (action == 'edit') {
      await _editItem(m);
    } else if (action == 'more') {
      await context.push('/biz/${widget.businessId}/menu/item/$id');
      await _load();
    } else if (action == 'remove') {
      await _do(() => _repo.updateProduct(widget.businessId, id, {'active': false}));
      await _load();
      if (!mounted) return;
      // The Undo button can be tapped after the page is closed (8 s): keep the repository, never `ref` then.
      final repo = _repo;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(te ? '"${m['name']}" తీసేశాం' : askodoxFill('"{0}" removed', [m['name']])),
        action: SnackBarAction(
          label: askodoxWords(te, 'తిరిగి తెచ్చు', 'Undo'),
          onPressed: () => unawaited(() async {
            try {
              await repo.updateProduct(widget.businessId, id, {'active': true});
            } on AskodoxPosException catch (_) {
              return;
            }
            if (mounted) await _load();
          }()),
        ),
      ));
    }
  }

  Future<void> _editItem(AskodoxJson m) async {
    final te = _te;
    final paise = askodoxPosInt(m['price_paise']);
    _editName.text = '${m['name']}';
    _editPrice.text = (paise / 100).toStringAsFixed(paise % 100 == 0 ? 0 : 2);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'ఐటమ్ మార్చండి', 'Change item')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('askodoxDeskMenuStepsName'), controller: _editName, decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'))),
          TextField(
              key: const Key('askodoxDeskMenuStepsPrice'),
              controller: _editPrice,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: askodoxWords(te, 'రేటు (₹)', 'Price (₹)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxDeskMenuStepsEditSave'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final name = _editName.text.trim();
    final rupees = double.tryParse(_editPrice.text.trim());
    if (name.isEmpty || rupees == null || rupees < 0) return;
    await _do(() => _repo.updateProduct(widget.businessId, '${m['id']}', {'name': name, 'price_paise': (rupees * 100).round()}));
    await _load();
  }

  Future<void> _check() async {
    if (_text.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final ok = await _do(() async {
      final out = await _repo.deskMenuParse(widget.businessId, _text.text);
      if (!mounted) return null;
      setState(() {
        _preview = askodoxPosList(out['items']);
        _gst = out['gst'] == true;
      });
      return null;
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok && _preview.isNotEmpty) {
        _step = 2;
      } else if (ok) {
        askodoxPosSnack(context,
            askodoxWords(_te, 'ఐటమ్స్ అర్థం కాలేదు. ఒక్కో ఐటమ్ పేరు చెప్పండి, రేటు తెలిస్తే పక్కన: చికెన్ 240, మటన్ 800', 'Could not read the items. Say each name, with the rate if you know it: Chicken 240, Mutton 800'));
      }
    });
  }

  Future<void> _editPreviewRow(int i) async {
    final te = _te;
    final row = _preview[i];
    final paise = askodoxPosInt(row['price_paise']);
    _editName.text = '${row['name']}';
    final guess = askodoxPosInt(row['suggested_price_paise']);
    final shown = paise > 0 ? paise : guess; // owner 2026-12-08: never an empty box -- ASKODOX's estimate first (2026-12-17: never "other shops' rate")
    _editPrice.text = shown > 0 ? (shown / 100).toStringAsFixed(shown % 100 == 0 ? 0 : 2) : '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'ఐటమ్ సరిచేయండి', 'Fix the item')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('askodoxDeskMenuStepsPvName'), controller: _editName, decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'))),
          TextField(
              key: const Key('askodoxDeskMenuStepsPvPrice'),
              controller: _editPrice,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: askodoxWords(te, 'రేటు (₹)', 'Price (₹)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxDeskMenuStepsPvSave'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'సరే', 'OK'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final name = _editName.text.trim();
    final rupees = double.tryParse(_editPrice.text.trim());
    if (name.isEmpty) return;
    setState(() {
      final next = [..._preview];
      next[i] = {...row, 'name': name, 'price_paise': rupees == null ? 0 : (rupees * 100).round()};
      _preview = next;
    });
  }

  Future<void> _save() async {
    final te = _te;
    final ready = [for (final m in _preview) if (askodoxDeskMenuSavable(m)) m];
    if (ready.isEmpty) {
      askodoxPosSnack(context, askodoxWords(te, 'ఏ ఐటమ్‌కీ రేటు లేదు. రేట్లు రాయండి.', 'No item has a price yet. Add the prices.'));
      return;
    }
    setState(() => _busy = true);
    AskodoxJson? out;
    if (_siteUrl.isNotEmpty && !_siteVerified) {
      setState(() => _busy = false);
      askodoxPosSnack(context, askodoxWords(te, 'ముందు ఇది మీ వెబ్‌సైట్ అని చూపించండి (పైన కోడ్).', 'First show this website is yours (the code above).'));
      return;
    }
    final ok = await _do(() async {
      out = _siteUrl.isNotEmpty
          ? await _repo.deskMenuSiteImport(widget.businessId, ready, rateBp: _rateBp)
          : await _repo.deskMenuImport(widget.businessId, ready, rateBp: _rateBp);
      return null;
    });
    if (!mounted) return;
    if (ok) {
      final skipped = _preview.length - ready.length;
      _saved = te ? '${out?['created'] ?? 0} కొత్త, ${out?['updated'] ?? 0} మార్పు' : askodoxFill('{0} new, {1} updated', [out?['created'] ?? 0, out?['updated'] ?? 0]);
      if (skipped > 0) {
        askodoxPosSnack(context, te ? '$skipped ఐటమ్‌లకు రేటు లేదు, వదిలేశాను.' : askodoxFill('{0} items had no price and were left out.', [skipped]));
      }
      _preview = const [];
      _text.clear();
      await _load();
    }
    if (mounted) {
      setState(() {
        _busy = false;
        if (ok) _step = 3;
      });
    }
  }

  List<AskodoxStepMore> _more() {
    final te = _te;
    return [
      AskodoxStepMore('askodoxDeskMenuStepsSort', askodoxWords(te, 'AI తో విభాగాలు, వెజ్ / నాన్-వెజ్', 'AI sections, veg / non-veg'), Icons.auto_awesome,
          () => context.push('/biz/${widget.businessId}/menu/sort')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'మెనూ', 'Menu');
    if (_step == 1) {
      return AskodoxStepScaffold(
        key: const Key('askodoxDeskMenuSteps1'),
        title: title,
        step: 1,
        total: 2,
        question: askodoxWords(te, 'ఏ ఐటమ్స్ చేర్చాలి?', 'Which items to add?'),
        hint: _example.isEmpty
            ? askodoxWords(te, 'పేరు, రేటుతో చెప్పండి లేదా రాయండి. ఉదా: ఇడ్లీ 30, దోస 50. మీరు సరిచూసే వరకు ఏదీ సేవ్ కాదు.', 'Say or type name and price. Like: Idli 30, Dosa 50. Nothing is saved before you check.')
            : te
                ? 'పేరు, రేటుతో చెప్పండి లేదా రాయండి. ఉదా: $_example 200. మీరు సరిచూసే వరకు ఏదీ సేవ్ కాదు.'
                : askodoxFill('Say or type name and price. Like: {0} 200. Nothing is saved before you check.', [_example]),
        onBack: () {
          // Opened straight on this step and nothing saved yet: back goes to the page the person came from.
          if (widget.startAdd && _saved.isEmpty && Navigator.canPop(context)) {
            Navigator.pop(context);
          } else {
            setState(() => _step = 0);
          }
        },
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          // Owner 2027-01-01: nobody types each item; ASKODOX fills the whole shop.
          FilledButton(
              key: const Key('askodoxDeskMenuStepsReady'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
              onPressed: _busy ? null : () => context.push('/pos/${widget.businessId}/ready'),
              child: Text(askodoxWords(te, 'షాప్ అంతా నింపు', 'Fill my shop'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                  key: const Key('askodoxDeskMenuStepsPhoto'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: _busy ? null : () => unawaited(_photoFrom()),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(askodoxWords(te, 'మెనూ ఫోటో', 'Menu photo'), textAlign: TextAlign.center)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                  key: const Key('askodoxDeskMenuShelf'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: _busy ? null : () => unawaited(_photo('shelf', 'camera')),
                  icon: const Icon(Icons.shelves),
                  label: Text(askodoxWords(te, 'షెల్ఫ్ ఫోటో', 'Shelf photo'), textAlign: TextAlign.center)),
            ),
          ]),
          const SizedBox(height: 8),
          OutlinedButton.icon(
              key: const Key('askodoxDeskMenuStepsVideo'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : () => unawaited(_video()),
              icon: const Icon(Icons.video_library_outlined),
              label: Text(askodoxWords(te, 'షాప్ వీడియో పెట్టండి — అన్ని ఐటమ్స్ ఫోటోలతో', 'Add a shop video — every item with its photo'))),
          const SizedBox(height: 8),
          OutlinedButton.icon(
              key: const Key('askodoxDeskMenuStepsSite'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : () => unawaited(_askSite()),
              icon: const Icon(Icons.language_rounded),
              label: Text(askodoxWords(te, 'మీ వెబ్‌సైట్ లింక్ — అక్కడి ఐటమ్స్ అన్నీ', 'Your website link — all its items'))),
          if (_readingVideo) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(key: Key('askodoxDeskMenuStepsVideoReading')),
            const SizedBox(height: 6),
            Text(
                switch (_reading) {
                  'site' => askodoxWords(te, 'మీ వెబ్‌సైట్ చదువుతున్నాను… 1-2 నిమిషాలు పడుతుంది.', 'Reading your website… this takes 1-2 minutes.'),
                  'photo' => askodoxWords(te, 'మెనూ ఫోటో చదువుతున్నాను… పేర్లు, రేట్లు.', 'Reading the menu photo… names and prices.'),
                  'shelf' => askodoxWords(te, 'షెల్ఫ్ ఫోటోలో ప్యాకెట్లు చదువుతున్నాను…', 'Reading the packs on the shelf photo…'),
                  _ => askodoxWords(te, 'వీడియో చూస్తున్నాను, మాటలు వింటున్నాను… 1-2 నిమిషాలు పడుతుంది.', 'Watching the video and listening… this takes 1-2 minutes.'),
                },
                key: const Key('askodoxDeskMenuReadingText'),
                style: TextStyle(color: askodoxStepMuted)),
          ],
          const SizedBox(height: 12),
          TextField(
              key: const Key('askodoxDeskMenuStepsText'),
              controller: _text,
              minLines: 4,
              maxLines: 8,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(border: const OutlineInputBorder(), hintText: _example.isEmpty
                  ? askodoxWords(te, 'ఇడ్లీ 30\nదోస 50\nఈ రోజు మాత్రమే: పూరీ 40', 'Idli 30\nDosa 50\nToday only: Puri 40')
                  : '$_example 200')),
          const SizedBox(height: 6),
          // Owner 2026-11-19: bulk upload -- rows copied from Excel / Google Sheets / a CSV file are read as a table.
          AskodoxMoreNote(key: const Key('askodoxDeskMenuBulkHint'), te: te, title: askodoxWords(te, 'ఎక్కువ ఐటమ్స్ ఉన్నాయా?', 'Many items?'), lines: [
            askodoxWords(te, 'ఎక్కువ ఐటమ్స్ ఉంటే: Excel / Google Sheets నుంచి వరుసలు (పేరు, ధర, యూనిట్, కేటగిరీ) కాపీ చేసి ఇక్కడ పేస్ట్ చేయండి — ఒకేసారి 200 వరకు.', 'Many items? Copy rows (name, price, unit, category) from Excel / Google Sheets and paste here — up to 200 at once.'),
          ]),
        ]),
        bottom: _voiceRow(
          te,
          FilledButton(
            key: const Key('askodoxDeskMenuStepsCheck'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _busy || _text.text.trim().isEmpty ? null : _check,
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                : Text(askodoxWords(te, 'చూడండి', 'Check'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ),
      );
    }
    if (_step == 2) {
      final ready = _preview.where(askodoxDeskMenuSavable).length;
      final asking = _preview.any((m) => m['ask_price'] == true);
      return AskodoxStepScaffold(
        key: const Key('askodoxDeskMenuSteps2'),
        title: title,
        step: 2,
        total: 2,
        question: te ? '${askodoxHowMany(_preview.length, 'ఐటమ్', 'ఐటమ్స్')} సరిగ్గా ఉన్నాయా?' : askodoxFill('Are these {0} items right?', [_preview.length]),
        hint: asking
            ? (askodoxWords(te, 'ఐటమ్ నొక్కి సరిచేయండి. వీడియోలో రేటు లేనివి "ధర అడగండి" గా పెడతాను.', 'Tap an item to fix it. Items the video showed without a price are added as "ask the price".'))
            : (askodoxWords(te, 'ఐటమ్ నొక్కి సరిచేయండి. రేటు లేనివి సేవ్ కావు.', 'Tap an item to fix it. Items without a price are not saved.')),
        onBack: () => setState(() => _step = 1),
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          if (_siteUrl.isNotEmpty && !_siteVerified)
            Card(
              key: const Key('askodoxDeskMenuStepsSiteProve'),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(askodoxWords(te, 'ఇది మీ వెబ్‌సైట్ అని ఒక్కసారి చూపించండి', 'Prove once that this website is yours'),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(askodoxWords(te, 'మీ ASKODOX నంబర్ వెబ్‌సైట్‌లో ఉండాలి, లేదా ఈ కోడ్‌ని అందులో (footer / About) పెట్టండి. వేరేవాళ్ళు మీ షాప్‌ని కాపీ చేయకుండా.', 'Your ASKODOX number must be on the website, or put this code on it (footer / About). This is so that nobody can copy another shop.')),
                  const SizedBox(height: 8),
                  SelectableText(_siteCode, key: const Key('askodoxDeskMenuStepsSiteCode'),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1)),
                  const SizedBox(height: 8),
                  OutlinedButton(
                      key: const Key('askodoxDeskMenuStepsSiteRecheck'),
                      onPressed: _busy ? null : () => unawaited(_site(_siteUrl)),
                      child: Text(askodoxWords(te, 'పెట్టాను — మళ్లీ చెక్ చేయి', 'Done — check again'))),
                ]),
              ),
            ),
          if (_preview.any(_hasGuess))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FilledButton.tonalIcon(
                key: const Key('askodoxDeskMenuStepsUseGuesses'),
                onPressed: () => setState(() => _preview = askodoxDeskMenuUseGuesses(_preview)),
                icon: const Icon(Icons.auto_fix_high_rounded),
                label: Text(askodoxWords(te, 'రేటు లేనివాటికి అంచనా రేటు పెట్టు', 'Use the estimated rate where missing')),
              ),
            ),
          for (final (i, m) in _preview.indexed)
            AskodoxStepPersonRow(
              key: Key('askodoxDeskMenuStepsPv-$i'),
              action: '${m['clip'] ?? ''}'.isEmpty
                  ? _previewThumb(m)
                  : IconButton(
                      key: Key('askodoxDeskMenuStepsClip-$i'),
                      tooltip: askodoxWords(te, 'ఈ ఐటమ్ వీడియో', 'This item\'s reel'),
                      icon: const Icon(Icons.play_circle_outline_rounded, size: 24),
                      onPressed: () => _playDraftClip('${m['clip']}', '${m['name']}'),
                    ),
              name: '${m['name']}',
              sub: [
                if ('${m['pack'] ?? ''}'.isNotEmpty) '${m['pack']}',
                if (m['options'] is List && (m['options'] as List).isNotEmpty) '🎨 ${(m['options'] as List).join(', ')}',
                if ('${m['about'] ?? ''}'.isNotEmpty) '${m['about']}',
                if ('${m['photo_b64'] ?? ''}'.isNotEmpty || '${m['photo'] ?? ''}'.isNotEmpty) askodoxWords(te, 'ఫోటోతో', 'with photo'),
                if ('${m['brand'] ?? ''}'.isNotEmpty) '${m['brand']}',
                if (m['price_from'] == 'mrp') askodoxWords(te, 'ధర = ప్యాక్ మీది MRP', 'price = MRP on the pack'),
                if ('${m['credit'] ?? ''}'.isNotEmpty) '${m['credit']}',
                if (m['exists'] == true) askodoxWords(te, 'ఇప్పటికే ఉంది — రేటు మారుతుంది', 'already there — price updates'),
                if (m['today_only'] == true) askodoxWords(te, 'ఈ రోజు మాత్రమే', 'Today only'),
                if (askodoxPosInt(m['price_paise']) <= 0 && askodoxPosInt(m['suggested_price_paise']) > 0)
                  te
                      ? 'అంచనా ${_rupees(askodoxPosInt(m['suggested_price_paise']))}'
                      : askodoxFill('estimate: {0}', [_rupees(askodoxPosInt(m['suggested_price_paise']))]),
              ].join(' · '),
              amount: askodoxPosInt(m['price_paise']) > 0
                  ? _rupees(askodoxPosInt(m['price_paise']))
                  : m['ask_price'] == true ? (askodoxWords(te, 'ధర అడగండి', 'Ask price')) : (askodoxWords(te, 'రేటు?', 'Price?')),
              amountColor: askodoxPosInt(m['price_paise']) > 0
                  ? askodoxStepInk
                  : m['ask_price'] == true ? askodoxStepMuted : askodoxStepBad,
              onTap: () => _editPreviewRow(i),
            ),
          if (_gst) ...[
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'ఈ ఐటమ్స్‌కి GST % (మీరే ఎంచుకోండి)', 'GST % for these items (your choice)'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final bp in const [0, 500, 1200, 1800])
                ChoiceChip(
                  key: Key('askodoxDeskMenuStepsGst-$bp'),
                  label: Text('${bp ~/ 100}%'),
                  selected: _rateBp == bp,
                  onSelected: (_) => setState(() => _rateBp = bp),
                ),
            ]),
          ],
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxDeskMenuStepsSave'),
          label: askodoxWords(te, 'మెనూలో సేవ్', 'Save to the menu'),
          icon: Icons.check_rounded,
          busy: _busy,
          onPressed: ready == 0 ? null : _save,
        ),
      );
    }
    if (_step == 3) {
      return AskodoxStepScaffold(
        key: const Key('askodoxDeskMenuSteps3'),
        title: title,
        step: 2,
        total: 2,
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
          const Center(child: AskodoxStepDoneMark()),
          const SizedBox(height: 26),
          AskodoxStepBigNumber(_saved, label: askodoxWords(te, 'మెనూలో సేవ్ అయింది', 'Saved to the menu'), size: 30),
          if (!_shopAsked &&
              ([_shop['name'], _shop['phone'], _shop['area']].any((v) => '${v ?? ''}'.isNotEmpty) ||
                  (_shop['offers'] is List && (_shop['offers'] as List).isNotEmpty) ||
                  _shopQa.isNotEmpty)) ...[
            const SizedBox(height: 22),
            Card(
              key: const Key('askodoxDeskMenuStepsShop'),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(askodoxWords(te, 'వీడియోలో షాప్ వివరాలు కనిపించాయి. షాప్‌లో పెట్టనా?', 'The video shows your shop details. Save them to the shop?'),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  for (final line in [
                    if ('${_shop['name'] ?? ''}'.isNotEmpty) '🏪 ${_shop['name']}',
                    if ('${_shop['phone'] ?? ''}'.isNotEmpty) '📞 ${_shop['phone']}',
                    if ('${_shop['area'] ?? ''}'.isNotEmpty) '📍 ${_shop['area']}',
                    for (final o in (_shop['offers'] is List ? _shop['offers'] as List : const [])) '🏷️ $o',
                    for (final qa in _shopQa) '💬 ${qa['question']} — ${qa['answer']}',
                  ])
                    Text(line),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                        child: FilledButton(
                            key: const Key('askodoxDeskMenuStepsShopYes'),
                            onPressed: () => unawaited(_saveShop(true)),
                            child: Text(askodoxWords(te, 'అవును', 'Yes')))),
                    const SizedBox(width: 8),
                    Expanded(
                        child: OutlinedButton(
                            key: const Key('askodoxDeskMenuStepsShopNo'),
                            onPressed: () => unawaited(_saveShop(false)),
                            child: Text(askodoxWords(te, 'వద్దు', 'No')))),
                  ]),
                ]),
              ),
            ),
          ],
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxDeskMenuStepsDone'),
          label: askodoxWords(te, 'మెనూకి', 'Back to the menu'),
          icon: Icons.check_rounded,
          onPressed: () => setState(() => _step = 0),
        ),
      );
    }
    if (_error != null) {
      return AskodoxStepScaffold(title: title, body: AskodoxPosError(error: _error!, onRetry: _load));
    }
    final items = _items == null ? null : [for (final m in _items!) _shown(m)];
    if (items == null) return AskodoxStepScaffold(title: title, body: const AskodoxPageLoading());
    final q = _search.text.trim().toLowerCase();
    final shown = [for (final m in items) if (q.isEmpty || '${m['name']}'.toLowerCase().contains(q) || '#${m['item_no']}' == q) m];
    final out = items.where((m) => m['available'] != true).length;
    final held = _held;
    final repo = _repo; // the held change is saved even after this page is gone
    return AskodoxStepScaffold(
      key: const Key('askodoxDeskMenuSteps'),
      title: title,
      more: _more(),
      body: Column(children: [
        if (_busy) const LinearProgressIndicator(),
        if (held != null)
          AskodoxHeldCard(
            key: ObjectKey(held),
            title: held.title,
            lines: held.lines,
            te: te,
            onDone: () => unawaited(_saveHeld(held, repo)),
            onCancel: () => setState(() => _held = null),
            onChange: held.change,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: AskodoxStepBigNumber('${items.length}',
              label: out > 0 ? (te ? 'ఐటమ్స్ · $out ఈ రోజు లేవు' : askodoxFill('items · {0} out today', [out])) : (te ? 'ఐటమ్స్' : askodoxWordsFor('items'))),
        ),
        if (items.length > 6)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AskodoxStepSearch(
              controller: _search,
              fieldKey: const Key('askodoxDeskMenuStepsSearch'),
              hint: askodoxWords(te, 'ఐటమ్ వెతకండి', 'Find an item'),
              onChanged: (_) => setState(() {}),
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? Center(child: Text(askodoxWords(te, 'ఇంకా ఐటమ్స్ లేవు. కింద బటన్ నొక్కండి.', 'No items yet. Tap the button below.')))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                  for (final m in shown)
                    AskodoxStepPersonRow(
                      key: Key('askodoxDeskMenuStepsItem-${m['id']}'),
                      name: '${m['name']}',
                      sub: [
                        if (askodoxPosInt(m['item_no']) > 0) '#${m['item_no']}',
                        if ('${m['menu_group'] ?? ''}'.isNotEmpty) '${m['menu_group']}',
                        if (m['available'] != true) askodoxWords(te, 'ఈ రోజు లేదు', 'Not available today'),
                        if (m['today_only_flag'] == true) askodoxWords(te, 'ఈ రోజు మాత్రమే', 'Today only'),
                      ].join(' · '),
                      amount: _rupees(askodoxPosInt(m['price_paise'])),
                      amountColor: m['available'] == true ? askodoxStepInk : askodoxStepMuted,
                      onTap: () => _item(m),
                    ),
                ]),
        ),
      ]),
      bottom: _voiceRow(
        te,
        FilledButton.icon(
          key: const Key('askodoxDeskMenuStepsAdd'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _busy ? null : () => setState(() => _step = 1),
          icon: const Icon(Icons.add_rounded),
          label: Text(askodoxWords(te, 'ఐటమ్స్ చేర్చు', 'Add items'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ),
      ),
    );
  }
}


/// A change said by voice, not yet saved.
class _HeldItems {
  _HeldItems({required this.title, required this.lines, required this.save, this.change});
  final String title;
  final List<String> lines;
  final Future<void> Function(AskodoxPosRepository repo) save;
  final VoidCallback? change;
}

/// The first web address in the person's words ("naa website shop.example.in, items pettu" -> 'shop.example.in').
String askodoxSiteLinkIn(String words) {
  final m = RegExp(r'((https?://)?([a-z0-9-]+\.)+[a-z]{2,}(/[^\s]*)?)', caseSensitive: false).firstMatch(words);
  return m == null ? '' : m.group(1)!;
}


/// Owner 2026-12-04: an item goes to the menu when it has a price, or when the video showed it with none ("ask the
/// price": buyers see it and ask the shop; it is never billed at Rs 0).
bool _hasGuess(AskodoxJson m) => askodoxPosInt(m['price_paise']) <= 0 && askodoxPosInt(m['suggested_price_paise']) > 0;

/// Owner 2026-12-08: one yes puts ASKODOX's estimated rate (3+ shops, rounded; 2026-12-17) on every item that has none (the owner can
/// still tap any row to change it). Items that already have a rate keep it.
List<AskodoxJson> askodoxDeskMenuUseGuesses(List<AskodoxJson> rows) => [
      for (final m in rows)
        _hasGuess(m) ? {...m, 'price_paise': askodoxPosInt(m['suggested_price_paise'])} : m,
    ];

bool askodoxDeskMenuSavable(AskodoxJson m) => askodoxPosInt(m['price_paise']) > 0 || m['ask_price'] == true;

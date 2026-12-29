import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/ui_switches.dart';
import '../../services/media_picker.dart';
import '../../shared/widgets/video_viewer.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import 'reel_machine_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/shared/widgets/askodox_page_chat_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/net_picture.dart';
import '../../core/net/kept_http.dart' show askodoxFetchTo;
import '../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';

const _device = MethodChannel('com.askodox.app/device');

/// Reel Machine / ఆటో రీల్స్ (owner 2026-12-07): the person says WHEN (and what) in words; ASKODOX makes the reel from
/// the shop's own items and prices (or the person's photos) before that time, and it goes out only after the person's
/// అవును. Words on the bottom bar (eye bar) come here while the page is in front: అవును / సరిచెయ్యి / కాదు answer the card or
/// the reel on screen, anything else is a new plan. Design + Goldfish reviews: docs/designs/reel-machine/.
class AskodoxReelMachineScreen extends ConsumerStatefulWidget {
  const AskodoxReelMachineScreen({super.key, this.say = '', this.draftId = '', this.businessId = ''});
  final String say;
  final String draftId;
  final String businessId;

  @override
  ConsumerState<AskodoxReelMachineScreen> createState() => _ReelState();
}

class _ReelState extends ConsumerState<AskodoxReelMachineScreen> {
  static const _pattern = '/reels/auto';
  Map<String, Object?>? _data;
  Object? _error;
  String _side = 'shop';
  String _shop = '';
  AskodoxReelCard? _card;
  bool _busy = false;
  String _note = '';
  String _priceChanged = ''; // draft id whose yes was refused because a price changed
  late final _poll = AskodoxWhileInFront(const Duration(seconds: 8), _load, page: this);
  bool _spokeIntro = false;
  final _box = TextEditingController();

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang => Localizations.localeOf(context).languageCode;

  @override
  void initState() {
    super.initState();
    _shop = widget.businessId;
    AskodoxEyeBarWords.take(_pattern, _onWords);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load(first: true)));
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.release(_pattern, _onWords);
    _poll.stop();
    _box.dispose();
    super.dispose();
  }

  List<Map> get _shops => (_data?['shops'] as List?)?.whereType<Map>().toList() ?? const [];
  List<Map> get _plans => (_data?['plans'] as List?)?.whereType<Map>().toList() ?? const [];
  List<AskodoxReelDraft> get _drafts => askodoxReelDrafts(_data?['drafts']);
  bool get _on => askodoxReelMachineOn(_data);

  /// The person's ONE ON / OFF switch for the whole Reel Machine (plans are kept while OFF).
  Future<void> _setOn(bool on) async {
    setState(() => _busy = true);
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/reels/auto/switch',
        body: {'on': on});
    if (!mounted) return;
    setState(() => _busy = false);
    if (out is ApiSuccess<Map<String, Object?>>) {
      unawaited(_speak(askodoxReelSwitchLine(on: on, te: _te)));
      await _load();
    } else {
      setState(() => _note = askodoxWords(_te, 'ఇప్పుడు మార్చలేకపోయాం. నెట్ చూసి మళ్ళీ నొక్కండి.', 'Could not change it now. Check the internet and try again.'));
    }
  }

  Widget _switchCard() => Container(
        key: const Key('askodoxReelSwitchCard'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        decoration: BoxDecoration(
          color: _on ? AskodoxLook.tealTint : AskodoxLook.cardA,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AskodoxLook.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(_on ? Icons.movie_filter_rounded : Icons.pause_circle_rounded,
                color: _on ? AskodoxLook.accentText : AskodoxLook.muted, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _te ? (_on ? 'రీల్ మెషీన్: ఆన్' : 'రీల్ మెషీన్: ఆఫ్') : (_on ? 'Reel Machine: ON' : 'Reel Machine: OFF'),
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text),
              ),
            ),
            Transform.scale(
              scale: 1.25,
              child: Switch(
                key: const Key('askodoxReelSwitch'),
                value: _on,
                onChanged: _busy ? null : (v) => unawaited(_setOn(v)),
              ),
            ),
          ]),
          const SizedBox(height: 4),
          Text(askodoxReelSwitchLine(on: _on, te: _te),
              style: TextStyle(fontSize: 15, height: 1.4, color: AskodoxLook.muted)),
        ]),
      );

  Future<void> _load({bool first = false}) async {
    try {
      final out = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/reels/auto');
      if (!mounted) return;
      if (out is! ApiSuccess<Map<String, Object?>>) {
        setState(() => _error = 'load');
        return;
      }
      setState(() {
        _data = out.data;
        _error = null;
        if (_shop.isEmpty && _shops.isNotEmpty) _shop = '${_shops.first['id']}';
        if (_shops.isEmpty) _side = 'me';
      });
      _pollWhileMaking();
      if (!first) return;
      if (!_spokeIntro) {
        _spokeIntro = true;
        unawaited(_speak(askodoxReelIntro(te: _te, hasShop: _shops.isNotEmpty)));
      }
      if (widget.say.trim().isNotEmpty) {
        unawaited(_fromWords(widget.say));
      } else if (_on && _plans.isEmpty && _side == 'shop' && _shop.isNotEmpty) {
        unawaited(_fromWords('')); // a first plan filled from the shop by itself (tell, show, do)
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _pollWhileMaking() {
    _drafts.any((d) => d.making) ? _poll.start() : _poll.stop();
  }

  Future<void> _speak(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await ref.read(askodoxGuideSpeakerProvider)(text, _te ? 'te' : 'en');
    } catch (_) {}
  }

  void _onWords(String text) {
    final choice = askodoxReelChoiceOf(text);
    final ready = _drafts.where((d) => d.ready).toList();
    if (choice.isNotEmpty && _card != null) {
      unawaited(_answerCard(choice));
    } else if (choice == 'edit' && ready.isNotEmpty) {
      // "మార్చు, రైతా ముందు పెట్టు": the words after it change that reel; the word alone opens the change box
      final rest = text.trim().split(RegExp(r'[\s,.!?]+')).skip(1).join(' ').trim();
      unawaited(rest.isEmpty ? _askChange(ready.first) : _changeDraft(ready.first, rest));
    } else if (choice.isNotEmpty && ready.isNotEmpty) {
      unawaited(_answerDraft(ready.first, choice));
    } else if (_card == null && ready.isNotEmpty) {
      // A reel is waiting for an answer: other words change THAT reel ("Raita first, no biryani").
      unawaited(_changeDraft(ready.first, text));
    } else {
      unawaited(_fromWords(text));
    }
  }

  Future<void> _fromWords(String text) async {
    setState(() {
      _busy = true;
      _note = '';
    });
    try {
      final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/reels/auto/plan/words',
          body: {'text': text.trim(), 'shop': _side == 'shop' ? _shop : '', 'side': _side, 'lang': _lang});
      if (!mounted) return;
      if (out is ApiSuccess<Map<String, Object?>>) {
        final card = AskodoxReelCard.from(out.data);
        setState(() => _card = card);
        if (card != null) unawaited(_speak(card.speech(te: _te)));
      } else if (out is ApiError<Map<String, Object?>>) {
        setState(() => _note = out.failure.localizedMessage(_lang));
      }
    } catch (_) {
      if (mounted) setState(() => _note = askodoxWords(_te, 'ఇంటర్నెట్ చూసి మళ్ళీ చెప్పండి.', 'Check the internet and say it again.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _answerCard(String choice) async {
    final card = _card;
    if (card == null) return;
    if (choice == 'edit') {
      // సరిచెయ్యి: the plan's own words come back in the box to change and send again
      setState(() {
        _card = null;
        _box.text = card.words;
      });
      unawaited(_speak(askodoxWords(_te, 'సరే. మార్చి మళ్ళీ చెప్పండి.', 'OK. Change it and say it again.')));
      return;
    }
    if (choice != 'yes') {
      setState(() => _card = null);
      unawaited(_speak(askodoxWords(_te, 'సరే, ఈ ప్లాన్ వద్దు.', 'OK, not this plan.')));
      return;
    }
    setState(() => _busy = true);
    try {
      final out = await ref
          .read(askodoxSignedApiProvider)
          .post<Map<String, Object?>>('/api/me/reels/auto/plans', body: card.toSave(businessId: _shop));
      if (!mounted) return;
      if (out is ApiSuccess<Map<String, Object?>>) {
        final makingNow = out.data['making_now'] == true;
        setState(() {
          _card = null;
          _note = makingNow
              ? (askodoxWords(_te, 'మొదటి రీల్ ఇప్పుడే తయారవుతోంది. 2-3 నిమిషాల్లో ఇక్కడే చూడొచ్చు.', 'The first reel is being made now. See it here in 2-3 minutes.'))
              : (askodoxWords(_te, 'సెట్ అయింది. టైమ్‌కి రీల్ రెడీ అవుతుంది.', 'Set. The reel will be ready at its time.'));
        });
        unawaited(_speak(_note));
        await _load();
      } else if (out is ApiError<Map<String, Object?>>) {
        setState(() => _note = out.failure.localizedMessage(_lang));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _answerDraft(AskodoxReelDraft d, String choice) async {
    if (choice == 'edit') {
      // సరిచెయ్యి: today's prices when they moved, else "what should change?"
      return _priceChanged == d.id ? _changeDraft(d, '') : _askChange(d);
    }
    setState(() => _busy = true);
    try {
      final out = await ref
          .read(askodoxSignedApiProvider)
          .post<Map<String, Object?>>('/api/me/reels/auto/drafts/${d.id}/answer', body: {'answer': choice});
      if (!mounted) return;
      if (out is ApiSuccess<Map<String, Object?>>) {
        if (choice == 'yes') {
          final share = '${out.data['share_text'] ?? d.caption}';
          final published = out.data['published'] == true;
          setState(() => _note = (askodoxWords(_te, 'బయటికి పంపుతున్నాను. WhatsApp తెరిస్తే "My status" నొక్కండి. క్యాప్షన్ కాపీ అయింది, పేస్ట్ చేయండి.', 'Sending it out. In WhatsApp tap "My status". The caption is copied, paste it.')) +
              (published ? (askodoxWords(_te, ' ASKODOX Videos కి కూడా పంపాను (చెక్ అయ్యాక కనిపిస్తుంది).', ' Also sent to ASKODOX Videos (shows after review).')) : ''));
          unawaited(_speak(_note));
          await Clipboard.setData(ClipboardData(text: share));
          await _shareVideo('${out.data['video_path'] ?? d.videoPath}');
        } else {
          setState(() => _note = askodoxWords(_te, 'సరే, ఈ రీల్ వద్దు. తర్వాతి టైమ్‌కి కొత్తది వస్తుంది.', 'OK, not this one. A new one comes next time.'));
          unawaited(_speak(_note));
        }
        await _load();
      } else if (out is ApiError<Map<String, Object?>>) {
        if (askodoxReelPriceChanged(out.failure.statusCode, out.failure.message)) {
          setState(() {
            _priceChanged = d.id;
            _note = (askodoxWords(_te, 'ఈ రీల్ చేశాక ధర / ఐటమ్ మారింది, అందుకే పంపలేదు. ఈ రోజు ధరలతో మళ్ళీ చేయనా? ', 'A price / item changed after this reel was made, so it was not sent. Make it again with today\'s prices? ')) +
                (out.failure.message ?? '');
          });
          unawaited(_speak(askodoxWords(_te, 'ధర మారింది. ఈ రోజు ధరలతో మళ్ళీ చేయనా?', 'A price changed. Make it again with today\'s prices?')));
        } else {
          setState(() => _note = out.failure.localizedMessage(_lang));
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Change it": a new reel of the same plan with these words for this reel only. Empty words = same reel with
  /// today's prices.
  Future<void> _changeDraft(AskodoxReelDraft d, String words) async {
    setState(() {
      _busy = true;
      _priceChanged = '';
    });
    try {
      final out = await ref
          .read(askodoxSignedApiProvider)
          .post<Map<String, Object?>>('/api/me/reels/auto/drafts/${d.id}/change', body: {'words': words.trim()});
      if (!mounted) return;
      if (out is ApiSuccess<Map<String, Object?>>) {
        setState(() => _note = askodoxWords(_te, 'సరే, మార్చి మళ్ళీ చేస్తున్నాను. 2-3 నిమిషాల్లో ఇక్కడే చూడొచ్చు.', 'OK, making it again with the change. See it here in 2-3 minutes.'));
        unawaited(_speak(_note));
        await _load();
      } else if (out is ApiError<Map<String, Object?>>) {
        setState(() => _note = out.failure.message ?? out.failure.localizedMessage(_lang));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _askChange(AskodoxReelDraft d) async {
    final box = TextEditingController();
    final words = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(_te, 'ఏం మార్చాలి?', 'What should change?')),
        content: TextField(
          key: const Key('askodoxReelChangeBox'),
          controller: box,
          autofocus: true,
          maxLines: 3,
          decoration: InputDecoration(
              hintText: askodoxWords(_te, 'ఉదా: రైతా ముందు పెట్టు, బిర్యానీ వద్దు', 'e.g. Raita first, leave out biryani')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(askodoxWords(_te, 'వద్దు', 'Cancel'))),
          FilledButton(
            key: const Key('askodoxReelChangeSend'),
            onPressed: () => Navigator.of(ctx).pop(box.text),
            child: Text(askodoxWords(_te, 'మార్చి చేయి', 'Make it')),
          ),
        ],
      ),
    );
    box.dispose();
    if (words != null && words.trim().isNotEmpty && mounted) await _changeDraft(d, words);
  }

  Uri _videoUri(String path) {
    final base = ref.read(appConfigProvider).apiBaseUrl;
    return base == null ? Uri.parse(path) : base.resolve(path);
  }

  /// The person's OWN share sheet (WhatsApp status, Instagram, YouTube...): ASKODOX never posts for them.
  Future<void> _shareVideo(String path) async {
    if (path.isEmpty) return;
    try {
      final tmp = await getTemporaryDirectory();
      final file = File('${tmp.path}/askodox-reel-${DateTime.now().millisecondsSinceEpoch}.mp4');
      await askodoxFetchTo(file, _videoUri(path));
      await _device.invokeMethod<bool>('shareFile', {
        'path': file.path,
        'mime': 'video/mp4',
        'title': askodoxWords(_te, 'రీల్ షేర్', 'Share reel'),
      });
    } catch (_) {
      if (mounted) setState(() => _note = askodoxWords(_te, 'వీడియో షేర్ కాలేదు. మళ్ళీ ప్రయత్నించండి.', 'Could not share the video. Try again.'));
    }
  }

  Future<void> _status(Map plan, String status) async {
    await ref
        .read(askodoxSignedApiProvider)
        .post<Map<String, Object?>>('/api/me/reels/auto/plans/${plan['id']}/status', body: {'status': status});
    await _load();
  }

  Future<void> _makeNow(Map plan) async {
    final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/reels/auto/plans/${plan['id']}/now');
    if (!mounted) return;
    setState(() => _note = out is ApiSuccess
        ? (askodoxWords(_te, 'రీల్ తయారవుతోంది, 2-3 నిమిషాలు.', 'Making the reel, 2-3 minutes.'))
        : (out is ApiError<Map<String, Object?>> ? out.failure.localizedMessage(_lang) : ''));
    await _load();
  }

  Future<void> _addPhotos(Map plan) async {
    final picked = await ref.read(askodoxMediaPickerProvider).pick('photos');
    final photos = picked.where((p) => p.isImage).take(6).toList();
    final lost = <int>[];
    for (final (i, photo) in photos.indexed) {
      if (!mounted) return;
      final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(
          '/api/me/reels/auto/plans/${plan['id']}/photos',
          body: {'data': base64Encode(photo.bytes)});
      if (out is! ApiSuccess) lost.add(i + 1);
    }
    if (lost.isNotEmpty && mounted) {
      setState(() => _note = _te
          ? 'ఫోటో ${lost.join(', ')} వెళ్ళలేదు (మొత్తం ${photos.length}). ఆ ఫోటో మళ్ళీ ఎంచుకోండి.'
          : askodoxFill('Photo {0} of {1} did not go. Please choose it again.', [lost.join(', '), photos.length]));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(te, 'ఆటో రీల్స్', 'Auto reels')),
        actions: [
          IconButton(
            key: const Key('askodoxReelHear'),
            tooltip: askodoxWords(te, 'మళ్ళీ వినిపించు', 'Hear it again'),
            onPressed: () => unawaited(_speak(_card?.speech(te: te) ?? askodoxReelIntro(te: te, hasShop: _shops.isNotEmpty))),
            icon: const Icon(Icons.volume_up_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: _body(te)),
          if (!askodoxEyeBarOn) _typeBox(te),
        ]),
      ),
    );
  }

  Widget _body(bool te) {
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(askodoxWords(te, 'రీల్స్ పేజీ తెరవలేకపోయాం.', 'Could not open reels.')),
          const SizedBox(height: 10),
          FilledButton(onPressed: () => unawaited(_load()), child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      );
    }
    if (_data == null) return const AskodoxPageLoading();
    final ready = _drafts.where((d) => d.ready).toList()
      ..sort((a, b) => (b.id == widget.draftId ? 1 : 0) - (a.id == widget.draftId ? 1 : 0));
    final making = _drafts.where((d) => d.making).toList();
    final problems = _drafts.where((d) => const {'empty', 'no_credits', 'failed'}.contains(d.status)).take(1).toList();
    if (!_on) {
      // OFF: only the switch (plans are kept on the server and come back when it is switched ON).
      return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 20), children: [
        _switchCard(),
        if (_note.isNotEmpty) Text(_note, style: TextStyle(fontSize: 15, color: AskodoxLook.warnText)),
        if (_plans.isNotEmpty)
          Text(te ? 'ఆగిన ప్లాన్‌లు: ${_plans.length}' : askodoxFill('Paused plans: {0}', [_plans.length]),
              style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
      ]);
    }
    return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 20), children: [
      _switchCard(),
      Text(askodoxReelIntro(te: te, hasShop: _shops.isNotEmpty),
          style: TextStyle(fontSize: 14, height: 1.45, color: AskodoxLook.muted)),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in _shops)
          ChoiceChip(
            key: Key('askodoxReelShop-${s['id']}'),
            label: Text('${s['name'] ?? ''}'),
            selected: _side == 'shop' && _shop == '${s['id']}',
            onSelected: (_) => setState(() {
              _side = 'shop';
              _shop = '${s['id']}';
            }),
          ),
        ChoiceChip(
          key: const Key('askodoxReelSide-me'),
          label: Text(askodoxWords(te, 'నా ఫోటోలతో', 'My photos')),
          selected: _side == 'me',
          onSelected: (_) => setState(() => _side = 'me'),
        ),
      ]),
      const SizedBox(height: 12),
      if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
      if (_note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(_note, key: const Key('askodoxReelNote'), style: TextStyle(fontSize: 15, color: AskodoxLook.text)),
        ),
      if (_card != null) _planCard(_card!, te),
      for (final d in ready) _readyCard(d, te),
      if (making.isNotEmpty)
        _box2(
          key: const Key('askodoxReelMaking'),
          child: Row(children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: 12),
            Expanded(child: Text(askodoxWords(te, 'రీల్ తయారవుతోంది…', 'Making the reel…'), style: const TextStyle(fontSize: 15))),
          ]),
        ),
      for (final d in problems) _problemCard(d, te),
      if (_plans.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(askodoxWords(te, 'నా రీల్ ప్లాన్‌లు', 'My reel plans'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        for (final p in _plans) _planRow(p, te),
      ],
    ]);
  }

  Widget _box2({required Widget child, Key? key, bool strong = false}) => Container(
        key: key,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: AskodoxLook.cardA,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: strong ? AskodoxLook.accentText : AskodoxLook.line, width: strong ? 2 : 1)),
        child: child,
      );

  /// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). కాదు = 'no' (this one only; a plan is ended from its row).
  Widget _yesEditNo({required String prefix, required void Function(String) on}) => Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton(key: Key('$prefix-yes'), onPressed: _busy ? null : () => on('yes'), child: Text(askodoxWords(_te, 'అవును', 'Yes'))),
        OutlinedButton(key: Key('$prefix-edit'), onPressed: _busy ? null : () => on('edit'), child: Text(askodoxWords(_te, 'సరిచెయ్యి', 'Change'))),
        TextButton(key: Key('$prefix-no'), onPressed: _busy ? null : () => on('no'), child: Text(askodoxWords(_te, 'కాదు', 'No'))),
      ]);

  Widget _planCard(AskodoxReelCard c, bool te) => _box2(
        key: const Key('askodoxReelCard'),
        strong: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(c.what, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('🕘 ${c.when}', style: const TextStyle(fontSize: 15)),
          if (c.wish.isNotEmpty) Text('💬 ${c.wish}', style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          const SizedBox(height: 6),
          ..._concept(c, te),
          Text(c.how, style: TextStyle(fontSize: 13, height: 1.4, color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          _yesEditNo(prefix: 'askodoxReelCard', on: (choice) => unawaited(_answerCard(choice))),
        ]),
      );

  /// The concept before the yes (tester 2026-12-11 "concept అయినా చూపించాలి కదా"): how the reel goes and its first
  /// items with their own photo and price; nothing to show yet = the plain reason and the page that fixes it.
  List<Widget> _concept(AskodoxReelCard c, bool te) {
    if (c.preview.isEmpty && c.previewReason.isEmpty) return const [];
    if (c.preview.isEmpty) {
      final (line, route) = askodoxReelWayOut(
          AskodoxReelDraft(id: 'preview', planId: '', status: 'empty', reason: c.previewReason, caption: '', videoPath: ''),
          te: te,
          shopId: _shop);
      return [
        const SizedBox(height: 8),
        Text(line, key: const Key('askodoxReelConceptEmpty'), style: const TextStyle(fontSize: 14, height: 1.4)),
        if (route.isNotEmpty)
          TextButton(
            key: const Key('askodoxReelConceptFix'),
            onPressed: () => unawaited(context.push(route)),
            child: Text(askodoxWords(te, 'ఇక్కడ సరిచేయండి', 'Fix it here')),
          ),
        const SizedBox(height: 4),
      ];
    }
    return [
      const SizedBox(height: 8),
      if (c.flow.isNotEmpty) Text(c.flow, style: const TextStyle(fontSize: 14, height: 1.4)),
      const SizedBox(height: 8),
      Text(askodoxWords(te, 'మొదట వచ్చేవి:', 'It starts with:'),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AskodoxLook.muted)),
      const SizedBox(height: 6),
      for (final (i, item) in c.preview.indexed)
        Padding(
          key: Key('askodoxReelConcept-$i'),
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 52,
                height: 52,
                child: item.photo.isEmpty
                    ? ColoredBox(color: AskodoxLook.line)
                    : AskodoxNetPicture(_videoUri(item.photo).toString(),
                        width: 52, height: 52, fallback: ColoredBox(color: AskodoxLook.line)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(item.line, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
          ]),
        ),
      const SizedBox(height: 4),
    ];
  }

  Widget _readyCard(AskodoxReelDraft d, bool te) => _box2(
        key: Key('askodoxReelReady-${d.id}'),
        strong: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'మీ రీల్ రెడీ — చూసి చెప్పండి', 'Your reel is ready — watch it and tell us'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: Key('askodoxReelPlay-${d.id}'),
            onPressed: () => unawaited(askodoxOpenVideo(context, _videoUri(d.videoPath), title: askodoxWords(te, 'రీల్', 'Reel'))),
            icon: const Icon(Icons.play_circle_fill_rounded),
            label: Text(askodoxWords(te, 'రీల్ చూడండి', 'Watch the reel')),
          ),
          const SizedBox(height: 8),
          Text(d.caption, style: const TextStyle(fontSize: 14, height: 1.4)),
          const SizedBox(height: 6),
          Text(askodoxWords(te, 'అవును అంటే: మీ WhatsApp / Instagram లో షేర్‌కి తెరుస్తాను, ASKODOX Videos కి కూడా పంపుతాను.', 'Yes = your own share sheet opens (WhatsApp / Instagram), and it goes to ASKODOX Videos too.'),
              style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          _yesEditNo(prefix: 'askodoxReelDraft-${d.id}', on: (choice) => unawaited(_answerDraft(d, choice))),
          const SizedBox(height: 8),
          if (_priceChanged == d.id)
            FilledButton.icon(
              key: Key('askodoxReelRemake-${d.id}'),
              onPressed: _busy ? null : () => unawaited(_changeDraft(d, '')),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(askodoxWords(te, 'ఈ రోజు ధరలతో మళ్ళీ చేయి', 'Make again with today\'s prices')),
            )
          else
            // the change itself is the సరిచెయ్యి button above; this line only tells the other way to say it
            Text(askodoxWords(te, 'మార్చాలంటే "సరిచెయ్యి" నొక్కండి, లేదా కింద బార్‌లో ఏం మార్చాలో చెప్పండి.', 'To change it tap "Change", or say what to change in the bar below.'),
                key: Key('askodoxReelChange-${d.id}'), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
        ]),
      );

  Widget _problemCard(AskodoxReelDraft d, bool te) {
    final (line, route) = askodoxReelWayOut(d, te: te, shopId: _shop);
    return _box2(
      key: Key('askodoxReelProblem-${d.id}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(line, style: const TextStyle(fontSize: 15, height: 1.4)),
        if (route.isNotEmpty) ...[
          const SizedBox(height: 8),
          FilledButton(
            key: Key('askodoxReelFix-${d.id}'),
            onPressed: () => unawaited(context.push(route)),
            child: Text(askodoxWords(te, 'ఇక్కడ సరిచేయండి', 'Fix it here')),
          ),
        ],
      ]),
    );
  }

  Widget _planRow(Map p, bool te) {
    final card = p['card'] is Map ? p['card'] as Map : const {};
    final on = '${p['status']}' == 'on';
    final me = '${p['side']}' == 'me';
    return _box2(
      key: Key('askodoxReelPlan-${p['id']}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${card['what'] ?? ''}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        Text('${card['when'] ?? ''}${on ? '' : (askodoxWords(te, ' · విరామంలో ఉంది', ' · paused'))}',
            style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
        if (me) Text(te ? 'ఫోటోలు: ${p['photos'] ?? 0}' : askodoxFill('Photos: {0}', [p['photos'] ?? 0]), style: const TextStyle(fontSize: 13)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          ActionChip(
            key: Key('askodoxReelNow-${p['id']}'),
            label: Text(askodoxWords(te, 'ఇప్పుడే చేసి చూపించు', 'Make one now')),
            onPressed: () => unawaited(_makeNow(p)),
          ),
          if (me)
            ActionChip(
              key: Key('askodoxReelPhotos-${p['id']}'),
              label: Text(askodoxWords(te, 'ఫోటోలు పెట్టు', 'Add photos')),
              onPressed: () => unawaited(_addPhotos(p)),
            ),
          ActionChip(
            key: Key('askodoxReelToggle-${p['id']}'),
            label: Text(on ? (askodoxWords(te, 'కాసేపు విరామం', 'Pause')) : (askodoxWords(te, 'మళ్ళీ ఆన్', 'Switch on'))),
            onPressed: () => unawaited(_status(p, on ? 'paused' : 'on')),
          ),
          ActionChip(
            key: Key('askodoxReelStop-${p['id']}'),
            label: Text(askodoxWords(te, 'పూర్తిగా ముగించు', 'End for good')),
            onPressed: () => unawaited(_status(p, 'stopped')),
          ),
        ]),
      ]),
    );
  }

  Widget _typeBox(bool te) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        // The Claude-style chat bar (owner 2026-12-12): mic words show live above, Stop puts them in the box.
        child: AskodoxPageChatBar(
          keyPrefix: 'askodoxReelBar',
          fieldKey: const Key('askodoxReelWords'),
          controller: _box,
          lang: te ? 'te' : 'en',
          hint: askodoxWords(te, 'ఎప్పుడు, ఏ రీల్ కావాలో చెప్పండి', 'Say when and what reel you want'),
          talk: false,
          onSend: _onWords,
        ),
      );
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/ui/askodox_breakpoints.dart';
import '../../services/media_picker.dart';
import '../agents/agent_picker.dart' show askodoxShowNewShop;
import '../growth/data/growth_repository.dart' show AskodoxPlace;
import '../home/presentation/question_mic.dart';
import '../location/application/location_controller.dart';
import '../location/presentation/map_pin_picker.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../shops/domain/shop_pin.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop, askodoxAskYesNoStop;
import 'auto_setup_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/maps/place_row.dart';
import '../../shared/widgets/teach_card.dart';

/// Shop auto-setup (owner 2026-12-04, design canvas Jd4WhnpPWB6PiWtrCrt4nG; skill askodox-auto-fill-yes-no): the person
/// says only the shop's name (or shows its board) -> ASKODOX fills category, description, hours, place, State ->
/// ONE preview -> "అవును" makes the shop and its details at once. Any line can be changed by speaking. After yes,
/// every filled line has one-tap undo. Nothing is created before yes.
class AskodoxAutoSetupScreen extends ConsumerStatefulWidget {
  const AskodoxAutoSetupScreen({super.key});

  @override
  ConsumerState<AskodoxAutoSetupScreen> createState() => _AutoSetupState();
}

class _AutoSetupState extends ConsumerState<AskodoxAutoSetupScreen> {
  AskodoxAutoSetupStage _stage = AskodoxAutoSetupStage.name;
  AskodoxAutoSetupDraft? _draft;
  int _filled = 0;
  Timer? _tick;
  bool _busy = false;
  String _error = '';
  Map<String, String> _states = const {};

  /// The place did not tell the State: it is shown on the preview to pick (or check).
  bool _askState = false;

  /// The place on the map was answered (yes, or chosen by the person): no more question under it.
  bool _placeSure = false;

  /// They said the shop is not where the phone is: the map does not offer that place again.
  bool _elsewhere = false;
  String _shopId = '';
  final Set<String> _undone = {};

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String get _place => ref.read(locationControllerProvider).displayLocation ?? '';

  Future<void> _fromName(String name, {String words = ''}) async {
    final said = name.trim();
    if (said.isEmpty && words.isEmpty) return;
    setState(() {
      _stage = AskodoxAutoSetupStage.filling;
      _filled = 0;
      _error = '';
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 450), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _filled = (_filled + 1).clamp(0, askodoxAutoSetupSteps.length));
      if (_filled >= askodoxAutoSetupSteps.length) t.cancel();
    });
    try {
      final loc = ref.read(locationControllerProvider);
      final out = await _repo.autoSetupGuess(said, place: _place, words: words);
      var draft = AskodoxAutoSetupDraft.fromGuess(out,
          lat: loc.hasPlace ? loc.centre.latitude : null, lng: loc.hasPlace ? loc.centre.longitude : null);
      _askState = draft.stateCode.isEmpty;
      if (_askState) {
        await _loadStates();
        // Someone who already has a shop: that shop's State is filled in, still shown to change.
        final here = await _shopState();
        if (_states.containsKey(here)) draft = draft.withState(here);
      }
      // Let the ticks finish so the person sees what was filled (a fast answer still shows every line).
      while (mounted && _filled < askodoxAutoSetupSteps.length) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      if (!mounted) return;
      setState(() {
        _draft = draft;
        _placeSure = false;
        _stage = AskodoxAutoSetupStage.preview;
      });
    } on AskodoxPosException catch (e) {
      _tick?.cancel();
      if (mounted) {
        setState(() {
          _error = e.message(_te);
          _stage = AskodoxAutoSetupStage.name;
        });
      }
    }
  }

  Future<String> _shopState() async {
    try {
      final shops = await _repo.businesses();
      return [for (final s in shops) if ('${s['role']}' == 'owner') '${s['state_code'] ?? ''}'].firstOrNull ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _loadStates() async {
    try {
      final meta = await _repo.meta();
      _states = {for (final e in askodoxPosMap(meta['states']).entries) e.key: '${e.value}'};
    } catch (_) {}
  }

  Future<void> _board() async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('camera')).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final out = await _repo.autoSetupBoard(base64Encode(picked.first.bytes), picked.first.mimeType);
      final name = '${out['name'] ?? ''}';
      if (!mounted) return;
      if (name.isEmpty) {
        setState(() => _error = askodoxWords(_te, 'బోర్డ్ మీద పేరు కనబడలేదు. పేరు చెప్పండి.', 'Could not read a name on the board. Say the name.'));
      } else {
        await _fromName(name, words: '${out['words'] ?? ''}');
      }
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _typeName() async {
    var typed = ''; // no controller: disposing one here broke the box while the dialog was still closing
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(_te, 'షాప్ పేరు', 'Shop name')),
        content: TextField(key: const Key('askodoxAutoSetupNameBox'), onChanged: (v) => typed = v, autofocus: true, maxLength: 80),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(ctx, typed), child: Text(askodoxWords(_te, 'సరే', 'OK'))),
        ],
      ),
    );
    if (name != null) await _fromName(name);
  }

  Future<void> _yes() async {
    final d = _draft;
    if (d == null || _busy) return;
    if (d.stateCode.isEmpty) {
      askodoxPosSnack(context, askodoxWords(_te, 'మీ రాష్ట్రం ఎంచుకోండి.', 'Choose your State.'));
      return;
    }
    if (!await _placeAnswered(d) || !mounted) return;
    setState(() => _busy = true);
    try {
      // "Is your shop here?" was answered no: a place the phone finds later is asked about first.
      final out = await _repo.autoSetupCreate({..._draft!.toCreate(te: _te), if (_elsewhere && _draft!.lat == null) 'not_here': true});
      if (!mounted) return;
      final id = '${out['id'] ?? ''}';
      // The shop just made is the one in view, also for someone who already has shops.
      await askodoxShowNewShop(ref, id);
      if (!mounted) return;
      setState(() {
        _shopId = id;
        _stage = AskodoxAutoSetupStage.done;
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The big yes is not an answer to "Is your shop here?": the person may sit at home, and customers would be sent there.
  /// Asked once more, alone. False = nothing is made yet: another place is looked at on the preview first.
  Future<bool> _placeAnswered(AskodoxAutoSetupDraft d) async {
    if (d.lat == null || d.lng == null || _placeSure) return true;
    final answer = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxAutoSetupHere',
        title: _hereAsk(_te),
        text: d.place.isEmpty ? askodoxWords(_te, 'మ్యాప్‌లో చూపించిన చోటు', 'The place shown on the map') : d.place);
    if (!mounted) return false;
    switch (answer) {
      case 'yes':
        setState(() => _placeSure = true);
        return true;
      case 'edit':
        await _pickPlace();
      case 'no':
        _notHere();
    }
    return false;
  }

  String _hereAsk(bool te) => askodoxWords(te, 'మీ షాప్ ఇక్కడేనా?', 'Is your shop here?');

  void _notHere() {
    _elsewhere = true;
    setState(() => _draft = _draft?.notHere());
    unawaited(_checkState());
  }

  /// The State was read from the phone's place: for another place it is shown to check, and filled when the map's words
  /// name it.
  Future<void> _checkState([String label = '']) async {
    if (_states.isEmpty) await _loadStates();
    if (!mounted) return;
    final parts = {for (final p in label.toLowerCase().split(',')) p.trim()};
    final code = [for (final e in _states.entries) if (parts.contains(e.value.toLowerCase())) e.key].firstOrNull;
    setState(() {
      _askState = true;
      if (code != null) _draft = _draft?.withState(code);
    });
  }

  /// One tap undo of a filled line after yes: the shop's details are saved again without it.
  Future<void> _undo(String field) async {
    final d = _draft;
    if (d == null || _shopId.isEmpty) return;
    // Marked at the tap: another line undone while this one travels leaves this one out too.
    setState(() => _undone.add(field));
    final next = {..._undone};
    try {
      await _repo.saveShopProfile(_shopId, d.toProfile(te: _te, without: next));
      // The place he takes back is not put there again by itself (owner 2026-12-27).
      if (field == 'address') await _repo.removeShopPin(_shopId);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      setState(() => _undone.remove(field));
      askodoxPosSnack(context, e.message(_te));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'షాప్ సెటప్', 'Shop setup'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            // Tablet / iPad: the steps stay a readable column in the middle.
            constraints: BoxConstraints(maxWidth: askodoxIsWide(context) ? 560 : double.infinity),
            child: switch (_stage) {
              AskodoxAutoSetupStage.name => _nameStep(te),
              AskodoxAutoSetupStage.filling => _fillingStep(te),
              AskodoxAutoSetupStage.preview => _previewStep(te),
              AskodoxAutoSetupStage.done => _doneStep(te),
            },
          ),
        ),
      ),
    );
  }

  Widget _nameStep(bool te) => SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(AskodoxLook.fresh ? askodoxWords(te, 'స్టెప్ 1 / 3', 'Step 1 / 3') : 'STEP 1 / 3',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1, color: AskodoxLook.accentText)),
          const SizedBox(height: 6),
          Text(askodoxWords(te, 'మీ షాప్ పేరు చెప్పండి.\nమిగతాది మేమే చేస్తాం.', 'Say your shop\'s name.\nWe do the rest.'),
              key: const Key('askodoxAutoSetupTitle'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, height: 1.3)),
          const SizedBox(height: 22),
          Row(children: [
            Expanded(
              child: Container(
                height: 150,
                decoration: BoxDecoration(color: AskodoxLook.accent, borderRadius: BorderRadius.circular(20)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Transform.scale(
                    scale: 1.8,
                    child: IconTheme(
                      data: const IconThemeData(color: AskodoxLook.onAccent),
                      child: AskodoxQuestionMic(
                          key: const Key('askodoxAutoSetupMic'),
                          onText: (t) => unawaited(_fromName(t)),
                          lang: te ? 'te' : 'en',
                          followCentre: false,
                          always: true),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(askodoxWords(te, 'పేరు చెప్పండి', 'Say the name'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AskodoxLook.onAccent)),
                ]),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 150,
                child: OutlinedButton(
                  key: const Key('askodoxAutoSetupBoard'),
                  style: OutlinedButton.styleFrom(
                      side: BorderSide(color: AskodoxLook.accentText, width: 2),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                  onPressed: _busy ? null : _board,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    _busy
                        ? const SizedBox(width: 32, height: 32, child: CircularProgressIndicator(strokeWidth: 3))
                        : Icon(Icons.photo_camera_rounded, size: 40, color: AskodoxLook.accentText),
                    const SizedBox(height: 12),
                    Text(askodoxWords(te, 'బోర్డ్ ఫోటో', 'Board photo'),
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AskodoxLook.accentText)),
                  ]),
                ),
              ),
            ),
          ]),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(_error, style: TextStyle(color: AskodoxLook.warnStrong)),
          ],
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AskodoxLook.tealTint, borderRadius: BorderRadius.circular(16)),
            child: Text(
                askodoxWords(te, 'టైప్ చేయక్కర్లేదు. లొకేషన్, ఫోన్ నంబర్ మేమే తీసుకుంటాం. చివర్లో మీరు అవును అంటేనే షాప్ తయారవుతుంది.', 'No typing needed. We take the location and phone number ourselves. The shop is made only when you say yes.'),
                style: TextStyle(fontSize: 13, height: 1.45, color: AskodoxLook.text)),
          ),
          const SizedBox(height: 6),
          TextButton(
              key: const Key('askodoxAutoSetupType'),
              onPressed: _typeName,
              child: Text(askodoxWords(te, 'మాట్లాడలేకపోతే: పేరు టైప్ చేయండి', 'Cannot speak now? Type the name'))),
        ]),
      );

  Widget _fillingStep(bool te) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(AskodoxLook.fresh ? askodoxWords(te, 'స్టెప్ 2 / 3 · మీరేమీ చేయక్కర్లేదు', 'Step 2 / 3 · nothing to do') : askodoxWords(te, 'స్టెప్ 2 / 3 · మీరేమీ చేయక్కర్లేదు', 'STEP 2 / 3 · nothing to do'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1, color: AskodoxLook.accentText)),
          const SizedBox(height: 6),
          Text(askodoxWords(te, 'అంతా సెట్ చేస్తున్నాం…', 'Setting everything up…'),
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
                key: const Key('askodoxAutoSetupBar'),
                minHeight: 12,
                value: _filled / askodoxAutoSetupSteps.length,
                color: AskodoxLook.accentText,
                backgroundColor: AskodoxLook.line),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < askodoxAutoSetupSteps.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Icon(i < _filled ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: i < _filled ? AskodoxLook.accentText : AskodoxLook.line),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(te ? askodoxAutoSetupSteps[i].$2 : askodoxInWords(askodoxAutoSetupSteps[i].$1),
                      style: TextStyle(fontSize: 15, fontWeight: i < _filled ? FontWeight.w700 : FontWeight.w400)),
                ),
              ]),
            ),
        ]),
      );

  Widget _line(String field, String label, String value, bool te, {bool micToChange = true}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 92, child: Text(label, style: TextStyle(color: AskodoxLook.muted))),
          Expanded(
            child: Text(value.isEmpty ? '—' : value,
                key: Key('askodoxAutoSetupLine-$field'), style: const TextStyle(fontWeight: FontWeight.w600, height: 1.4)),
          ),
          if (micToChange)
            AskodoxQuestionMic(
                key: Key('askodoxAutoSetupChange-$field'),
                onText: (t) => setState(() => _draft = _draft?.withSaid(field, t, te: te, marked: _placeSure)),
                lang: te ? 'te' : 'en',
                followCentre: false,
                always: true),
        ]),
      );

  Future<void> _pickPlace() async {
    final te = _te, d = _draft;
    if (d == null) return;
    final here = ref.read(locationControllerProvider);
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(te, 'మీ షాప్ ఎక్కడ ఉంది?', 'Where is your shop?'),
        initial: d.lat == null || d.lng == null ? null : AskodoxPlace(latitude: d.lat!, longitude: d.lng!, label: d.place),
        center: here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null, here: !_elsewhere);
    if (place == null || !mounted) return;
    setState(() {
      _draft = _draft?.withPin(place.latitude, place.longitude, label: askodoxShopAddress(place.label));
      _placeSure = true;
    });
    unawaited(_checkState(place.label));
  }

  /// The phone's present place is only a guess for the shop (the person may sit at home): it is SHOWN and asked.
  Widget _placeOnMap(AskodoxAutoSetupDraft d, bool te) {
    final at = d.lat == null || d.lng == null ? null : LatLng(d.lat!, d.lng!);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (at != null) ...[
          AskodoxStillMap(
              key: const Key('askodoxAutoSetupPlace'),
              at: at,
              onTap: () => unawaited(_pickPlace()),
              semantics: askodoxWords(te, 'మ్యాప్‌లో షాప్ చోటు', "The shop's place on the map")),
          const SizedBox(height: 8),
        ],
        if (at != null && !_placeSure) ...[
          Text(_hereAsk(te), style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          AskodoxYesNoStop(
            keyPrefix: 'askodoxAutoSetupPlace',
            onYes: () => setState(() => _placeSure = true),
            onEdit: () => unawaited(_pickPlace()),
            onNo: _notHere,
          ),
        ] else ...[
          if (d.place.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                  at == null
                      ? askodoxWords(te, 'షాప్ ఎక్కడ ఉంది? మైక్ నొక్కి చెప్పండి, లేదా మ్యాప్‌లో చూపించండి.', 'Where is the shop? Tap the mic and say it, or show it on the map.')
                      : askodoxWords(te, 'ఈ చోటు పేరు మ్యాప్‌కి తెలియదు. మైక్ నొక్కి వీధి, ఊరు పేరు చెప్పండి.', 'The map has no name for this place. Tap the mic and say the street and the town.'),
                  key: const Key('askodoxAutoSetupPlaceHint'),
                  style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
            ),
          OutlinedButton.icon(
            key: const Key('askodoxAutoSetupPlaceMap'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => unawaited(_pickPlace()),
            icon: const Icon(Icons.map_outlined, size: 20),
            label: Text(at == null
                ? askodoxWords(te, 'మ్యాప్‌లో చూపించు', 'Show it on the map')
                : askodoxWords(te, 'మ్యాప్‌లో చోటు మార్చు', 'Change it on the map')),
          ),
        ],
      ]),
    );
  }

  Widget _previewStep(bool te) {
    final d = _draft!;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(AskodoxLook.fresh ? askodoxWords(te, 'స్టెప్ 3 / 3', 'Step 3 / 3') : 'STEP 3 / 3',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1, color: AskodoxLook.accentText)),
        const SizedBox(height: 6),
        Text(askodoxWords(te, 'మీ షాప్ ఇలా ఉంటుంది. సరేనా?', 'Your shop will look like this. OK?'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        const SizedBox(height: 14),
        Container(
          key: const Key('askodoxAutoSetupPreview'),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'రకం — సరైనది నొక్కండి', 'Kind — tap the right one'), style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in d.choices)
                ChoiceChip(
                  key: Key('askodoxAutoSetupKind-${c.key}'),
                  label: Text(te ? c.te : askodoxInWords(c.en)),
                  selected: d.subcategory == c.key,
                  onSelected: (_) => setState(() => _draft = d.withKind(c.key)),
                ),
            ]),
            const Divider(height: 24),
            _line('description', askodoxWords(te, 'వివరణ', 'About'), d.description(te: te), te),
            _line('hours', askodoxWords(te, 'సమయం', 'Hours'), d.hours, te),
            _line('place', askodoxWords(te, 'చోటు', 'Place'), d.place, te),
            _placeOnMap(d, te),
            if (_askState && _states.isNotEmpty)
              DropdownButtonFormField<String>(isExpanded: true, 
                key: const Key('askodoxAutoSetupState'),
                initialValue: _states.containsKey(d.stateCode) ? d.stateCode : null,
                decoration: InputDecoration(labelText: askodoxWords(te, 'రాష్ట్రం', 'State')),
                items: [
                  for (final e in _states.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _draft = d.withState(v ?? '')),
              ),
          ]),
        ),
        const SizedBox(height: 10),
        AskodoxTeach(
          id: 'auto-setup',
          te: te,
          child: Text(askodoxWords(te, 'ఏదైనా తప్పయితే ఆ లైన్ పక్కన మైక్ నొక్కి చెప్పండి.', 'Something wrong? Tap the mic beside that line and say it.'),
              style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
        ),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              key: const Key('askodoxAutoSetupAgain'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(58)),
              onPressed: () => setState(() => _stage = AskodoxAutoSetupStage.name),
              child: Text(askodoxWords(te, 'పేరు మార్చు', 'Other name')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: FilledButton(
              key: const Key('askodoxAutoSetupYes'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(58), backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
              onPressed: _busy ? null : _yes,
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(askodoxWords(te, 'అవును', 'Yes'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _doneStep(bool te) {
    final d = _draft!;
    final rows = [
      ('category', te ? 'రకం: ${d.kindLabel(te: true)}' : askodoxFill('Kind: {0}', [d.kindLabel(te: false)])),
      ('description', askodoxWords(te, 'వివరణ', 'About')),
      ('hours', te ? 'సమయం ${d.hours}' : askodoxFill('Hours {0}', [d.hours])),
      if (d.place.isNotEmpty || d.lat != null) ('address', askodoxWords(te, 'చోటు', 'Place')),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(children: [
        Icon(Icons.check_circle_rounded, size: 88, color: AskodoxLook.accentText),
        const SizedBox(height: 8),
        Text(askodoxWords(te, 'మీ షాప్ రెడీ!', 'Your shop is ready!'),
            key: const Key('askodoxAutoSetupDone'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
        const SizedBox(height: 16),
        Container(
          decoration: BoxDecoration(
              color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(18), border: Border.all(color: AskodoxLook.line)),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: Text(askodoxWords(te, 'మేము నింపినవి — ఏదైనా ఒక్క నొక్కుతో వెనక్కి', 'What we filled — undo any with one tap'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.muted)),
            ),
            for (final (field, label) in rows)
              ListTile(
                dense: true,
                title: Text(label,
                    style: TextStyle(decoration: _undone.contains(field) ? TextDecoration.lineThrough : null)),
                trailing: field == 'category' || _undone.contains(field)
                    ? null
                    : TextButton(
                        key: Key('askodoxAutoSetupUndo-$field'),
                        onPressed: () => unawaited(_undo(field)),
                        child: Text(askodoxWords(te, 'వెనక్కి', 'Undo'))),
              ),
          ]),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 56,
          child: FilledButton(
            key: const Key('askodoxAutoSetupOpen'),
            style: FilledButton.styleFrom(backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
            // A new shop has nothing to meet about yet: its items come first (audit 2026-12-26).
            onPressed: _shopId.isEmpty ? null : () => context.go('/pos/$_shopId/ready'),
            child: Text(askodoxWords(te, 'ఐటమ్స్, రేట్లు చూడండి', 'See your items and rates'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          key: const Key('askodoxAutoSetupDesk'),
          onPressed: _shopId.isEmpty ? null : () => context.go('/pos/$_shopId/desk-phone'),
          child: Text(askodoxWords(te, 'ASKODOX Desk పెట్టు', 'Set up ASKODOX Desk')),
        ),
      ]),
    );
  }
}

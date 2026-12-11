import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/live_scan_screen.dart';
import '../yield/yield_math.dart';
import '../yield/yield_store.dart';
import 'eyes_camera_phone.dart';
import 'eyes_crypto.dart';
import 'eyes_helper_phone.dart';
import 'eyes_logic.dart';
import 'eyes_store.dart';
import 'eyes_widgets.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

/// The yield page item an eyes item is written under (country chicken is a chicken lot).
String askodoxEyesYieldItem(String eyesItem) => switch (eyesItem) {
      'mutton' => 'mutton',
      'fish' => 'fish',
      _ => 'chicken',
    };

/// Counts the owner might really have had, around the camera's estimate (the "కాదు" chips).
List<int> askodoxEyesCountChips(int estimate) {
  final step = estimate >= 100 ? 10 : 5;
  return [
    for (final d in [-2, -1, 1, 2])
      if (estimate + d * step > 0) estimate + d * step
  ];
}

/// CAMERA EYES (owner 2026-12-10): one page, two sides. The shop's spare phone is the CAMERA PHONE (it watches the
/// DVR); the owner's phone reads the sealed counts and answers each line with అవును / కాదు / ఆపు.
class AskodoxCameraEyesScreen extends ConsumerStatefulWidget {
  const AskodoxCameraEyesScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxCameraEyesScreen> createState() => _AskodoxCameraEyesScreenState();
}

class _AskodoxCameraEyesScreenState extends ConsumerState<AskodoxCameraEyesScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  bool _loading = true, _syncing = false;
  String _side = ''; // 'camera' (main shop phone) | 'helper' (an old phone = one more camera) | 'owner' | ''
  Map<String, Object?> _plan = const {};
  String _key = '';
  AskodoxEyesBook _book = AskodoxEyesBook();
  List<Map<String, Object?>> _alerts = const [];
  bool _quietTonight = false, _listening = true;
  int? _bills;
  String _note = '';
  final Set<String> _seenAlerts = {};
  String? _askingCount;
  final Set<String> _savedLots = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      _plan = await _repo.eyesPlan(widget.businessId);
      _listening = _plan['listening'] != false;
    } catch (_) {
      _note = _te
          ? 'కెమెరా కళ్ళు తెరవలేకపోయాను (ఓనర్ / మేనేజర్ మాత్రమే, నెట్ చూడండి).'
          : 'Could not open camera eyes (owner / manager only; check the net).';
    }
    final phone = AskodoxEyesPhone.fromJson(await askodoxEyesRead(askodoxEyesPhonePrefs, widget.businessId));
    _key = '${(await askodoxEyesRead(askodoxEyesKeyPrefs, widget.businessId))['key'] ?? ''}';
    _book = AskodoxEyesBook.fromJson(await askodoxEyesRead(askodoxEyesBookPrefs, widget.businessId));
    final helperPaired = await askodoxEyesHelperPaired();
    if (phone.registered) {
      _side = 'camera';
    } else if (helperPaired) {
      _side = 'helper';
    } else if (_key.isNotEmpty) {
      _side = 'owner';
    }
    if (mounted) setState(() => _loading = false);
    if (_side == 'owner') unawaited(_sync());
  }

  // ---------------------------------------------------------------------------------------------- owner side

  Future<void> _pairScan() async {
    final code = await Navigator.of(context).push<Object?>(MaterialPageRoute(builder: (_) => const AskodoxLiveScanScreen()));
    final parsed = code is String ? askodoxEyesParseQr(code) : null;
    if (!mounted) return;
    if (parsed == null || parsed.$1 != widget.businessId) {
      setState(() => _note = _te ? 'ఈ షాప్ కెమెరా ఫోన్ QR కాదు. మళ్ళీ scan చేయండి.' : 'Not this shop\'s camera phone QR. Scan again.');
      return;
    }
    _key = parsed.$3;
    await askodoxEyesWrite(askodoxEyesKeyPrefs, widget.businessId, {'key': parsed.$3, 'kid': parsed.$2});
    setState(() {
      _side = 'owner';
      _note = _te ? 'జత అయ్యింది ✓' : 'Paired ✓';
    });
    await _sync();
  }

  Future<void> _sync() async {
    if (_syncing || _key.isEmpty) return;
    setState(() => _syncing = true);
    var otherKey = false;
    try {
      var after = _book.cursor;
      for (var round = 0; round < 10; round++) {
        final out = await _repo.eyesBoxes(widget.businessId, after);
        for (final b in (out['boxes'] is List ? out['boxes'] as List : const [])) {
          if (b is! Map) continue;
          final opened = await askodoxEyesOpen('${b['box']}', keyB64: _key, businessId: widget.businessId);
          if (opened.payload != null) {
            _book.add(opened.payload!, opened.seq);
          } else if (opened.fail == AskodoxEyesOpenFail.otherKey) {
            otherKey = true;
          }
        }
        after = int.tryParse('${out['last']}') ?? after;
        if (out['more'] != true) break;
      }
      _book.cursor = after;
      await askodoxEyesWrite(askodoxEyesBookPrefs, widget.businessId, _book.toJson());
      if (otherKey) {
        _note = _te
            ? 'కెమెరా ఫోన్ కొత్త QR తో జత అయ్యింది. కొత్త QR scan చేయండి.'
            : 'The camera phone was paired again. Scan its new QR.';
      }
    } catch (_) {
      // shown again on the next open
    }
    try {
      final a = await _repo.eyesAlerts(widget.businessId);
      _alerts = [for (final r in (a['alerts'] is List ? a['alerts'] as List : const [])) if (r is Map) Map<String, Object?>.from(r)];
      _quietTonight = a['quiet_tonight'] == true;
    } catch (_) {}
    try {
      final day = await _repo.reportDay(widget.businessId);
      _bills = int.tryParse('${(day['sales'] as Map?)?['bills']}');
    } catch (_) {
      _bills = null; // accountant / no reports permission: the door line shows without bills
    }
    if (mounted) setState(() => _syncing = false);
  }

  Future<void> _saveBook() => askodoxEyesWrite(askodoxEyesBookPrefs, widget.businessId, _book.toJson());

  Future<void> _yes(AskodoxEyesBookArrival a, int birds, int? ratePaise) async {
    final item = askodoxEyesYieldItem(a.item);
    if (ratePaise != null && ratePaise > 0) {
      final day = DateTime.tryParse(a.at) ?? DateTime.now();
      await ref.read(askodoxYieldProvider.notifier).saveBatch(
          widget.businessId,
          AskodoxYieldBatch(
            id: 'eyes_${a.id}',
            item: item,
            day: askodoxYieldDayKey(day),
            liveGrams: (a.kg * 1000).round(),
            ratePaise: ratePaise,
            count: birds,
          ));
      _savedLots.add(a.id);
    }
    _book.answer(a.id, 'yes');
    await _saveBook();
    if (!mounted) return;
    setState(() {});
    if (ratePaise == null || ratePaise <= 0) unawaited(context.push('/pos/${widget.businessId}/yield'));
  }

  Future<void> _real(AskodoxEyesBookArrival a, int real) async {
    _book.answer(a.id, 'no', real: real);
    await _saveBook();
    if (mounted) setState(() => _askingCount = null);
  }

  Future<void> _stopArrivals(AskodoxEyesBookArrival a) async {
    _book.answer(a.id, 'stop');
    await _saveBook();
    if (mounted) setState(() {});
  }

  Future<void> _quiet() async {
    try {
      await _repo.eyesQuiet(widget.businessId);
      setState(() => _quietTonight = true);
    } catch (_) {
      setState(() => _note = _te ? 'ఆపలేకపోయాను. నెట్ చూడండి.' : 'Could not stop it. Check the net.');
    }
  }

  Future<void> _listen(bool on) async {
    try {
      await _repo.eyesListen(widget.businessId, on);
      setState(() => _listening = on);
    } catch (_) {
      setState(() => _note = _te ? 'మార్చలేకపోయాను. నెట్ చూడండి.' : 'Could not change it. Check the net.');
    }
  }

  String _clock(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final local = t.toUtc().add(const Duration(hours: 5, minutes: 30));
    final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
    return '$h:${local.minute.toString().padLeft(2, '0')} ${local.hour < 12 ? 'AM' : 'PM'}';
  }

  List<Widget> _ownerSide(bool te) {
    final out = <Widget>[];
    if (_key.isEmpty) {
      out.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesOwnerPair'),
        te: te,
        title: te ? 'కెమెరా ఫోన్ తో జత' : 'Pair with the camera phone',
        line: te
            ? 'కెమెరా ఫోన్ లో కనిపిస్తున్న QR ని scan చేయనా?'
            : 'Scan the QR shown on the camera phone?',
        yesLabel: te ? 'QR scan' : 'Scan QR',
        yes: _pairScan,
        stop: () => setState(() => _side = ''),
      ));
      return out;
    }
    final yieldBook = ref.watch(askodoxYieldProvider).book(widget.businessId);
    final factor = _book.factor;
    for (final a in _book.waiting.take(5)) {
      final item = askodoxEyesItem(a.item);
      final birds = askodoxEyesBirds(a.trips, a.perTrip, factor);
      final lots = yieldBook.of(askodoxEyesYieldItem(a.item));
      final rate = lots.isEmpty ? null : lots.last.ratePaise;
      final asking = _askingCount == a.id;
      out.add(AskodoxEyesAsk(
        key: ValueKey('askodoxEyesArrival-${a.id}'),
        te: te,
        title: te ? 'సరుకు వచ్చింది · ${_clock(a.at)}' : 'Stock arrived · ${_clock(a.at)}',
        line: asking
            ? (te ? 'నిజానికి ఎన్ని ${item.te}? (దీనితో లెక్క నేర్చుకుంటాను)' : 'How many ${item.en} really? (I learn from this)')
            : askodoxEyesArrivalLine(
                kg: a.kg,
                birds: birds,
                trips: a.trips,
                item: item,
                ratePaise: rate,
                sane: askodoxEyesSane(a.kg, birds, item),
                aiRead: a.ai,
                te: te),
        yes: asking ? null : () => _yes(a, birds, rate),
        no: asking ? null : () => setState(() => _askingCount = a.id),
        stop: asking ? () => setState(() => _askingCount = null) : () => _stopArrivals(a),
        chips: asking
            ? [
                for (final n in askodoxEyesCountChips(birds))
                  ActionChip(key: ValueKey('askodoxEyesReal-$n'), label: Text('$n'), onPressed: () => _real(a, n)),
              ]
            : const [],
      ));
    }
    final saved = _book.arrivals.where((a) => _savedLots.contains(a.id)).toList();
    if (saved.isNotEmpty) {
      out.add(Card(
        key: const ValueKey('askodoxEyesSaved'),
        margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(
          leading: const Icon(Icons.check_circle_outline, color: AskodoxLook.good),
          title: Text(te ? 'Lot లో రాశాను ✓' : 'Saved as a lot ✓'),
          subtitle: Text(te ? 'Chicken yield guide తెరవండి' : 'Open the Chicken yield guide'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/pos/${widget.businessId}/yield'),
        ),
      ));
    }
    if (_book.arrivalsOff) {
      out.add(TextButton(
        key: const ValueKey('askodoxEyesArrivalsOn'),
        onPressed: () async {
          _book.arrivalsOff = false;
          await _saveBook();
          setState(() {});
        },
        child: Text(te ? 'సరుకు లైన్లు మళ్ళీ చూపించు' : 'Show stock lines again'),
      ));
    }

    // door vs bills
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final today = askodoxYieldDayKey(now);
    final door = _book.doorIn(today);
    if (door > 0) {
      out.add(Card(
        key: const ValueKey('askodoxEyesDoor'),
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Text(_bills == null
              ? (te ? 'ఈ రోజు door దగ్గర సుమారు $door మంది లోపలికి వచ్చారు.' : 'About $door came in at the door today.')
              : (te
                  ? 'ఈ రోజు door దగ్గర సుమారు $door మంది లోపలికి, $_bills bills. (కెమెరా అంచనా: ఒకరే రెండుసార్లు రావచ్చు)'
                  : 'About $door came in at the door today, $_bills bills. (Camera estimate: one person may come twice)')),
        ),
      ));
    }

    // night
    final tonight = _alerts.where((a) => !_seenAlerts.contains('${a['id']}')).take(6).toList();
    if (tonight.isNotEmpty) {
      out.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesAlerts'),
        te: te,
        title: te ? 'రాత్రి కాపలా' : 'Night guard',
        line: [
          for (final a in tonight)
            te ? '${_clock('${a['at']}')} · ${a['cam_name']} లో కదలిక' : '${_clock('${a['at']}')} · movement at ${a['cam_name']}'
        ].join('\n'),
        yesLabel: te ? 'చూశాను, సరే' : 'Seen, OK',
        yes: () => setState(() => _seenAlerts.addAll([for (final a in tonight) '${a['id']}'])),
        no: _quietTonight ? null : _quiet,
        stop: _listening ? () => _listen(false) : null,
        child: _quietTonight ? Text(te ? 'ఈ రాత్రికి alert లు ఆపాను.' : 'Alerts are off for tonight.') : null,
      ));
      out.add(Text(
          te ? 'కాదు = ఈ రాత్రికి ఆపు · ఆపు = alert లు ఆపు (మళ్ళీ కింద on చేయవచ్చు)' : 'No = stop for tonight · Stop = alerts off (turn on again below)',
          style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
    }
    for (final o in _book.offline.reversed.take(3)) {
      final parts = o.split('|');
      final at = parts.length > 1 && parts[1].length >= 16 ? parts[1].substring(11, 16) : '';
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
            te
                ? '⚠ ${parts.first} $at నుండి Wi-Fi లో లేదు (ఛార్జింగ్ / Wi-Fi చూడండి). ఆ సమయం లెక్కలు రావు.'
                : '⚠ ${parts.first} off the Wi-Fi since $at (check its charger / Wi-Fi). No counts for that time.',
            key: ValueKey('askodoxEyesOffline-$o')),
      ));
    }
    if (_book.practice > 0) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
            te
                ? 'Practice రాత్రి ${_book.practice} సార్లు alert మోగేది. ఈ రాత్రి నుండి నిజంగా మోగుతుంది.'
                : 'On the practice night the alert would have rung ${_book.practice} times. From tonight it rings for real.',
            key: const ValueKey('askodoxEyesPractice')),
      ));
    }
    out.add(SwitchListTile(
      key: const ValueKey('askodoxEyesListen'),
      contentPadding: EdgeInsets.zero,
      value: _listening,
      onChanged: _listen,
      title: Text(te ? 'రాత్రి alert ఈ ఫోన్ లో' : 'Night alert on this phone'),
      subtitle: Text(te ? 'గట్టిగా మోగుతుంది, call కాదు. రాత్రికి 6 సార్లు మించదు.' : 'Rings loud, not a call. Never more than 6 a night.'),
    ));
    if (_book.arrivals.isEmpty && door == 0 && _alerts.isEmpty) {
      out.add(Text(te ? 'ఇంకా కెమెరా ఫోన్ నుండి లెక్క రాలేదు.' : 'No counts from the camera phone yet.',
          key: const ValueKey('askodoxEyesEmpty')));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final body = <Widget>[];
    if (_side == '') {
      body.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesWhich'),
        te: te,
        title: te ? 'ఈ ఫోన్ ఏది?' : 'Which phone is this?',
        line: te
            ? 'షాప్ లో ఉంచే పాత ఫోన్ (DVR చూసేది) అయితే అవును. మీ సొంత ఫోన్ (లెక్కలు, alert లు) అయితే కాదు.'
            : 'Yes if this is the spare phone kept at the shop (it watches the DVR). No if this is your own phone (counts and alerts).',
        yesLabel: te ? 'కెమెరా ఫోన్' : 'Camera phone',
        yes: () => setState(() => _side = 'camera'),
        no: () {
          setState(() => _side = 'owner');
          unawaited(_sync());
        },
        chips: [
          ActionChip(
            key: const ValueKey('askodoxEyesHelperChoice'),
            avatar: const Icon(Icons.phone_android_rounded, size: 18),
            label: Text(te ? 'ఇది పాత ఫోన్: ఇంకో కెమెరా' : 'This is an old phone: one more camera'),
            onPressed: () => setState(() => _side = 'helper'),
          ),
        ],
      ));
      body.add(Text(
          te
              ? 'ఫోటోలు, వీడియో, ముఖాలు షాప్ ఫోన్ / DVR లోనే ఉంటాయి. ASKODOX కి లెక్కలు మాత్రమే, తాళం వేసి వస్తాయి.'
              : 'Photos, video and faces stay on the shop phone / DVR. ASKODOX only gets numbers, locked.',
          style: const TextStyle(color: AskodoxLook.muted, fontSize: 12)));
    } else if (_side == 'camera') {
      body.add(AskodoxEyesCameraPhone(businessId: widget.businessId, plan: _plan));
    } else if (_side == 'helper') {
      body.add(AskodoxEyesHelperPhone(onStop: () => setState(() => _side = '')));
    } else {
      body.addAll(_ownerSide(te));
    }
    if (_note.isNotEmpty) body.add(Text(_note, key: const ValueKey('askodoxEyesScreenNote')));
    return Scaffold(
      appBar: AskodoxAppBar(
        title: Text(te ? 'కెమెరా కళ్ళు' : 'Camera eyes'),
        actions: [
          if (_side == 'owner')
            IconButton(
              key: const ValueKey('askodoxEyesSync'),
              tooltip: te ? 'కొత్త లెక్కలు' : 'New counts',
              onPressed: _syncing ? null : _sync,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _sync,
              child: ListView(padding: const EdgeInsets.all(16), children: body),
            ),
    );
  }
}

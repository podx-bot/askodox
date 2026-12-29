import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider, askodoxAnswerTextWait, askodoxHushGuide;
import '../growth/data/growth_repository.dart' show AskodoxPlace;
import '../home/presentation/question_mic.dart';
import '../location/application/location_controller.dart';
import '../location/domain/geo_models.dart' show LocationPermissionStatus;
import '../location/presentation/map_pin_picker.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../trips/presentation/trip_card.dart' show askodoxOpenOutsideApp;
import 'hear_all.dart';
import 'trip_slip.dart';

/// The people of one patient's way, in the order they come (`care_talk.SIDES`).
const askodoxCareSides = ['patient', 'desk', 'doctor', 'helper', 'lab', 'shop', 'manager'];

String askodoxCareSide(bool te, String side) => switch (side) {
      'patient' => askodoxWords(te, 'పేషెంట్', 'Patient'),
      'desk' => askodoxWords(te, 'ఓపీ డెస్క్', 'OP desk'),
      'doctor' => askodoxWords(te, 'డాక్టర్', 'Doctor'),
      'helper' => askodoxWords(te, 'అసిస్టెంట్', 'Assistant'),
      'lab' => askodoxWords(te, 'ల్యాబ్', 'Lab'),
      'shop' => askodoxWords(te, 'మందుల షాపు', 'Medical shop'),
      _ => askodoxWords(te, 'మేనేజ్‌మెంట్', 'Management'),
    };

/// One patient from the first word at home until well (owner 2026-12-25). A demo: the tester speaks as each person in turn, each with their own talk;
/// ASKODOX carries the one case between them. Only the papers are fixed. Design: docs/designs/care-journey/.
class AskodoxCareTalkScreen extends ConsumerStatefulWidget {
  const AskodoxCareTalkScreen({super.key, this.top, this.fromJoin = '', this.demand = false, this.real = false, this.job = '', this.say = ''});

  /// Their own words from the chat, so that nothing is told twice.
  final String say;

  /// Something needed now instead of a patient (owner 2026-12-25): a ride, a parcel, an order, a work at home. The people of the job come from the server.
  /// Design: docs/designs/demand-demo/.
  final bool demand;

  /// For real (owner 2026-12-26, docs/designs/full-setup part F): the person speaks as themselves, the other side is a real phone. Only staff + testers.
  final bool real;

  /// The work a push opened: the server knows whether this person asked for it or is asked to come.
  final String job;

  /// The choice between the demos, under the bar.
  final Widget? top;

  /// The joining talk whose hospital this is; empty = the practice hospital.
  final String fromJoin;

  @override
  ConsumerState<AskodoxCareTalkScreen> createState() => _AskodoxCareTalkScreenState();
}

class _Line {
  const _Line(this.mine, this.text, {this.paper, this.photo = false});
  final bool mine;
  final String text;
  final Map<String, Object?>? paper;
  final bool photo;
}

class _AskodoxCareTalkScreenState extends ConsumerState<AskodoxCareTalkScreen> {
  final _box = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _talks = <String, List<_Line>>{};
  List<Map<String, Object?>> _papers = const [];
  List<Map<String, Object?>> _waiting = const []; // questions for this person's yes / own words (`care_talk.box`)
  String _aim = ''; // the question the next words answer
  Map<String, Object?>? _guide;
  late String _side = _first;
  List<(String, String)> _people = const []; // of a job needed now, as the server names them
  String _talk = '';
  String _place = '';
  String _note = '';
  bool _busy = false;
  late bool _opening = widget.demand && widget.real; // looking where the phone stands, before the first word
  bool _spoke = false;
  bool _byVoice = false;
  bool _listening = false;
  int _visit = 0;
  late bool _real = widget.demand && widget.real;
  Map<String, Object?> _now = const {}; // what stands beside a real talk: seconds left, a place to mark, shops, apps, the amount to pay
  Timer? _clock;
  int _beat = 0;
  int _left = 0;
  final _tripKey = GlobalKey(), _lastKey = GlobalKey();
  bool _toCard = false; // the card is what is new, not an answer in words
  LatLng? _stands;
  DateTime _stoodAt = DateTime(2000);
  Map<String, Object?>? _unsent; // set on the card, but it never arrived: nothing is booked before it does
  (Map<String, Object?>, String)? _later; // set on the trip card while an answer was still coming

  /// A ride or a parcel that is not booked yet: drawn as a card with a map instead of a paper (owner 2026-12-27).
  Map<String, Object?>? get _trip => _real && _now['trip'] is Map ? (_now['trip'] as Map).cast<String, Object?>() : null;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _first => widget.demand ? 'customer' : 'patient';
  List<(String, String)> _sides(bool te) => _real
      ? [for (final p in const [('customer', ''), ('worker', '')]) p]
      : widget.demand
      ? (_people.isEmpty ? [('customer', askodoxWords(te, 'కస్టమర్', 'Customer'))] : _people)
      : [for (final s in askodoxCareSides) (s, askodoxCareSide(te, s))];
  List<_Line> get _lines => _talks.putIfAbsent(_side, () => []);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Where the phone stands, asked now: a place kept from yesterday is no pick-up. A slow answer fills the card later.
      if (_real) await _stand().timeout(const Duration(milliseconds: 1500), onTimeout: () {});
      if (mounted) setState(() => _opening = false);
      if (mounted) unawaited(widget.say.trim().isEmpty ? _send('', enter: true) : _send(widget.say));
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _hush();
    _box.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _hush() {
    if (_spoke) askodoxHushGuide();
    _spoke = false;
  }

  /// Once a second: the time left on an offer; every fifth one a look whether something happened on the other phone.
  void _keepLooking(bool live) {
    if (!_real || !live) {
      _clock?.cancel();
      _clock = null;
      return;
    }
    _clock ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_left > 0) setState(() => _left--);
      if (++_beat % 5 == 0 && !_busy && _talk.isNotEmpty) unawaited(_look());
    });
  }

  Future<void> _look() async {
    final visit = _visit, talk = _talk, heard = _lines.length;
    try {
      final got = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/demand-talk',
          body: {'talk_id': talk, 'language': Localizations.localeOf(context).languageCode, 'real': true, 'tick': true}, options: const ApiRequestOptions(timeout: Duration(seconds: 20)));
      if (!mounted || visit != _visit || got is! ApiSuccess<Map<String, Object?>>) return;
      final data = got.data;
      if (data['quiet'] == true) {
        if (!_busy) _keepLooking(data['live'] == true);
        return;
      }
      final reply = '${data['reply'] ?? ''}';
      setState(() => _take(data, reply, before: _busy ? heard : null)); // their own words, just sent, stay last
      _toEnd();
      if (_byVoice && !_busy && !_listening && reply.isNotEmpty) {
        _spoke = true;
        unawaited(ref.read(askodoxAnswerSpeakerProvider)(askodoxAloud(data, reply), Localizations.localeOf(context).languageCode).catchError((_) {}));
      }
    } catch (_) {
      // No net for a moment: the next look tells it.
    }
  }

  void _take(Map<String, Object?> data, String reply, {int? before}) {
    final paper = data['paper'], papers = data['papers'];
    _talk = '${data['talk_id'] ?? _talk}';
    _side = '${data['side'] ?? _side}'; // the page of the work decides who this person is
    _now = data;
    _left = (data['seconds'] as num?)?.toInt() ?? 0;
    _papers = (papers as List?)?.whereType<Map>().map((p) => p.cast<String, Object?>()).toList() ?? const [];
    if (reply.isNotEmpty) {
      final line = _Line(false, reply, paper: paper is Map && data['trip'] is! Map ? paper.cast<String, Object?>() : null);
      final at = before == null || before > _lines.length ? _lines.length : before;
      _lines.insert(at, line);
    }
    _keepLooking(data['live'] == true);
  }

  Map<String, Object?>? get _here {
    final place = ref.read(locationControllerProvider);
    if (_hereExact) {
      final at = _stands!, near = place.hasPlace && const Distance()(LatLng(place.centre.latitude, place.centre.longitude), at) < 1500;
      return {'lat': at.latitude, 'lng': at.longitude, 'address': near ? place.displayLocation ?? '' : ''};
    }
    return place.hasPlace ? {'lat': place.centre.latitude, 'lng': place.centre.longitude, 'address': place.displayLocation ?? ''} : null;
  }

  /// The phone stands there now: not a town picked by hand, not an old or a rough place.
  bool get _hereExact => _stands != null && DateTime.now().difference(_stoodAt) < const Duration(minutes: 5);

  /// Reads the phone's place once. Nobody is asked for a permission here: the map has its own button for it.
  Future<void> _stand() async {
    try {
      final gate = ref.read(deviceLocationGatewayProvider);
      if (await gate.checkPermission() != LocationPermissionStatus.granted || await gate.isApproximate()) return;
      final p = await gate.getCurrentPosition();
      if (p == null || (p.accuracyM ?? 0) > 100 || !mounted) return;
      _stands = LatLng(p.latitude, p.longitude);
      _stoodAt = DateTime.now();
      final trip = _trip, from = trip?['from'];
      if (trip != null && from is Map && from['lat'] == null && !_busy) await _set({'way': trip['way'] == 'parcel' ? 'parcel' : 'ride'});
    } catch (_) {
      // No place from the phone: From is shown on the map.
    }
  }

  /// From or To on the trip card: the map opens where the pin is, else near them.
  Future<void> _pickEnd(String which) async {
    final te = _te, parcel = _trip?['way'] == 'parcel';
    final now = AskodoxTripSlip.pointOf(_trip?[which]), other = AskodoxTripSlip.pointOf(_trip?[which == 'from' ? 'to' : 'from']);
    final end = _trip?[which], here = ref.read(locationControllerProvider);
    final near = other != null ? (other.latitude, other.longitude) : here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null;
    final AskodoxPlace? got = await AskodoxMapPinPicker.open(context,
        title: which == 'from'
            ? (parcel ? askodoxWords(te, 'ఎక్కడ తీసుకోవాలి?', 'Where to pick it up?') : askodoxWords(te, 'ఎక్కడి నుంచి?', 'From where?'))
            : (parcel ? askodoxWords(te, 'ఎక్కడ ఇవ్వాలి?', 'Where to hand it over?') : askodoxWords(te, 'ఎక్కడికి?', 'To where?')),
        initial: now == null ? null : AskodoxPlace(latitude: now.latitude, longitude: now.longitude, label: end is Map ? '${end['label'] ?? ''}' : ''),
        here: which == 'from' && (end is! Map || '${end['words'] ?? ''}'.trim().isEmpty), // a named start the map does not know is not where they stand
        center: near);
    if (got == null || !mounted) return;
    await _set({'mark': which, 'marked': {'lat': got.latitude, 'lng': got.longitude, 'address': got.label}});
  }

  /// Something set with a finger: no words in the talk, the card itself changes.
  Future<void> _set(Map<String, Object?> what) async {
    if (_busy) {
      _later = (what, _talk);
      return;
    }
    await _send('', set: what);
  }

  String _vehicleName(Map<String, Object?> trip) => '${(trip['vehicles'] as List?)?.whereType<Map>().where((v) => v['id'] == trip['vehicle']).firstOrNull?['name'] ?? ''}';

  /// "Change": which end, or in their own words. Vehicle and payment lie open on the card.
  Future<void> _changeTrip() async {
    final te = _te;
    final what = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const Key('askodoxTripChange-from'), title: Text(askodoxWords(te, 'ఎక్కడి నుంచి మార్చాలి', 'Change where it starts')), onTap: () => Navigator.of(context).pop('from')),
          ListTile(key: const Key('askodoxTripChange-to'), title: Text(askodoxWords(te, 'ఎక్కడికి మార్చాలి', 'Change where it goes')), onTap: () => Navigator.of(context).pop('to')),
          ListTile(key: const Key('askodoxTripChange-say'), title: Text(askodoxWords(te, 'మాటల్లో చెప్తాను', 'I will say it')), onTap: () => Navigator.of(context).pop('say')),
        ]),
      ),
    );
    if (what == null || !mounted) return;
    what == 'say' ? _focus.requestFocus() : await _pickEnd(what);
  }

  /// A place the map does not know by its name: they show it themselves.
  Future<void> _mark(Map<Object?, Object?> pin) async {
    final here = ref.read(locationControllerProvider);
    final AskodoxPlace? got = await AskodoxMapPinPicker.open(context, title: '${pin['words'] ?? ''}', center: here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null);
    if (got == null || !mounted) return;
    await _send(got.label, mark: '${pin['which']}', marked: {'lat': got.latitude, 'lng': got.longitude, 'address': got.label});
  }

  void _changeWay() {
    setState(() => _real = !_real);
    _again();
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          if (_trip != null) {
            // An answer is read from its first word, with the card under it; after a tap the card from its top.
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final card = (_toCard ? _tripKey : _lastKey).currentContext ?? _tripKey.currentContext;
              if (mounted && card != null && card.mounted) unawaited(Scrollable.ensureVisible(card, alignment: 0));
            });
            return;
          }
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });

  Future<void> _send(String words, {bool enter = false, bool step = false, bool spoken = false, bool yes = false, String photo = '', String ask = '', String pick = '', bool no = false, String mark = '', Map<String, Object?>? marked, Map<String, Object?>? set}) async {
    final text = words.trim();
    if (!mounted || _busy || (text.isEmpty && !enter && !step && photo.isEmpty && set == null)) return;
    _hush();
    final te = _te;
    final lang = Localizations.localeOf(context).languageCode;
    final visit = _visit, side = _side;
    final own = !enter && !step && set == null;
    final aim = ask.isNotEmpty ? ask : (own && !yes ? _aim : '');
    final mine = _Line(true, text, photo: photo.isNotEmpty);
    final keptAim = pick.isEmpty ? aim : _aim, keptWords = pick.isEmpty ? text : (_aim.isEmpty ? '' : _box.text);
    _byVoice = spoken || (_byVoice && !(own && !yes && photo.isEmpty));
    setState(() {
      _busy = true;
      _note = '';
      if (own) {
        _lines.add(mine);
        if (pick.isEmpty || _aim.isNotEmpty) _box.clear(); // words begun for one question are not left for another
        _aim = '';
      }
    });
    _toEnd();
    ApiResult<Map<String, Object?>>? result;
    try {
      result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(widget.demand ? '/api/me/demand-talk' : '/api/me/care-talk',
          body: {
            'talk_id': _talk,
            'side': side,
            'text': mark.isEmpty ? text : '',
            'language': lang,
            if (!widget.demand) 'box': true,
            if (aim.isNotEmpty) 'ask': aim,
            if (pick.isNotEmpty) 'pick': pick,
            if (enter) 'enter': true,
            if (step) 'step': true,
            if (yes) 'yes': true,
            if (photo.isNotEmpty) 'photo': photo,
            if (_real) ...{
              'real': true,
              if (no) 'no': true,
              if ((yes || no) && _openCard.isNotEmpty) 'card': _openCard,
              if (enter && widget.job.isNotEmpty) 'job': widget.job,
              if (_here != null) ...{'here': _here, 'here_exact': _hereExact},
              ...?set,
              if (mark.isNotEmpty) ...{'mark': mark, 'marked': marked},
            },
            if (_talk.isEmpty && widget.fromJoin.isNotEmpty) 'from_join': widget.fromJoin,
          },
          options: const ApiRequestOptions(timeout: Duration(seconds: 90)));
    } catch (_) {
      result = null;
    }
    if (!mounted || visit != _visit) return;
    if (result is ApiSuccess<Map<String, Object?>>) {
      final data = result.data;
      final reply = '${data['reply'] ?? ''}';
      final paper = data['paper'], guide = data['guide'], papers = data['papers'];
      final waiting = (data['box'] as List?)?.whereType<Map>().map((q) => q.cast<String, Object?>()).toList() ?? const <Map<String, Object?>>[];
      final aloud = reply.isEmpty && waiting.isNotEmpty ? '${waiting.first['words']}. ${waiting.first['draft']}' : askodoxAloud(data, reply);
      if (_byVoice && aloud.isNotEmpty && set == null) {
        _spoke = true;
        try {
          await ref.read(askodoxAnswerSpeakerProvider)(aloud, lang).timeout(askodoxAnswerTextWait);
        } catch (_) {
          // Slower than that: the words show now and the voice follows.
        }
        if (!mounted || visit != _visit) return;
      }
      if (_real) {
        setState(() {
          _busy = false;
          _unsent = null;
          _toCard = set != null || own && mine.text == widget.say;
          _take(data, set != null && data['trip'] is Map ? '' : reply); // the card shows what was set
        });
        _toEnd();
        final later = _later;
        _later = null;
        if (later != null && _trip != null && (later.$2.isEmpty || later.$2 == _talk)) await _set(later.$1);
        return;
      }
      setState(() {
        _busy = false;
        _talk = '${data['talk_id'] ?? _talk}';
        _place = '${data['place'] ?? _place}';
        final now = '${data['side'] ?? side}';
        if (widget.demand) {
          _people = [for (final p in (data['sides'] as List?)?.whereType<Map>() ?? const <Map>[]) ('${p['id']}', '${p['words']}')];
        }
        _side = _sides(te).any((s) => s.$1 == now) ? now : side; // time passed: the patient (the customer) hears it
        if (_side != side) _dropAim();
        _guide = guide is Map ? guide.cast<String, Object?>() : null;
        _papers = (papers as List?)?.whereType<Map>().map((p) => p.cast<String, Object?>()).toList() ?? const [];
        _waiting = waiting;
        if (reply.isNotEmpty) _lines.add(_Line(false, reply, paper: paper is Map ? paper.cast<String, Object?>() : null));
      });
      _toEnd();
      return;
    }
    final late = _later?.$1;
    _later = null;
    final failure = result is ApiError<Map<String, Object?>> ? result.failure : null;
    setState(() {
      _busy = false;
      if (_trip != null && (set ?? late) != null) _unsent = {...?set, ...?late};
      if (own) {
        _lines.remove(mine); // not heard: the words go back to the box
        if (_box.text.isEmpty) _box.text = keptWords;
        _aim = keptAim;
      }
      _note = switch (failure?.statusCode) {
        403 => askodoxWords(te, 'ఈ డెమో ASKODOX స్టాఫ్, టెస్టర్లకు మాత్రమే.', 'This demo is only for ASKODOX staff and testers.'),
        404 when _real && widget.job.isNotEmpty => askodoxWords(te, 'ఈ పని ఇప్పుడు మీ దగ్గర లేదు.', 'This work is not with you now.'),
        409 when _real => askodoxWords(te, 'ఒక్క క్షణం, మళ్ళీ పంపండి.', 'One moment, send it again.'),
        404 || 409 => askodoxWords(te, 'ఈ సంభాషణ ముగిసింది. పైన "మళ్ళీ మొదలు" నొక్కండి.', 'This talk is over. Tap "Start again" at the top.'),
        422 when photo.isNotEmpty => askodoxWords(te, 'ఆ ఫోటో చదవలేకపోయాను. దగ్గరగా, వెలుతురులో ఇంకోటి తీయండి.', 'That photo could not be read. Take another one, near and in good light.'),
        _ => askodoxWords(te, 'జవాబు రాలేదు. మళ్ళీ పంపండి.', 'No answer came. Send it again.'),
      };
    });
  }

  /// What was laid ready for the doctor goes with him: the next one must not find it in the box and send it as their own words.
  void _dropAim() {
    if (_aim.isNotEmpty) _box.clear();
    _aim = '';
  }

  /// The paper that waits now: a yes is for this one, never for one that changed meanwhile.
  String get _openCard {
    if (_trip case final trip?) return '${trip['card'] ?? ''}';
    for (final line in _lines.reversed) {
      final paper = line.paper;
      if (paper != null) return paper['state'] == 'open' ? '${paper['card'] ?? ''}' : '';
    }
    return '';
  }

  /// Somebody else speaks now; ASKODOX tells them first what is new for them.
  void _become(String side) {
    if (_busy || side == _side || !_sides(_te).any((s) => s.$1 == side)) return;
    setState(() {
      _dropAim();
      _side = side;
      _papers = const [];
      _waiting = const [];
      _guide = null;
    });
    unawaited(_send('', enter: true));
  }

  /// Own words for a question that waits: what lies ready is in the box to change, or it is said.
  void _ownWords(String ask, String draft) {
    _hush();
    setState(() {
      _aim = ask;
      _box.text = draft;
      _box.selection = TextSelection.collapsed(offset: draft.length);
    });
    _focus.requestFocus();
  }

  void _next() {
    final guide = _guide;
    if (guide == null || _busy) return;
    if (guide['time'] == true) {
      unawaited(_send('', step: true));
    } else if (guide['side'] == _side) {
      unawaited(_send('', enter: true)); // the next person near by, in the same place
    } else {
      _become('${guide['side']}');
    }
  }

  void _again() {
    _hush();
    _clock?.cancel();
    _clock = null;
    setState(() {
      _now = const {};
      _later = null;
      _unsent = null;
      _left = 0;
      _visit++;
      _talks.clear();
      _papers = const [];
      _waiting = const [];
      _dropAim();
      _guide = null;
      _side = _first;
      _people = const [];
      _talk = '';
      _note = '';
      _busy = false;
      _byVoice = false;
    });
    unawaited(_send('', enter: true));
  }

  /// A lab report, an old prescription: shown once, what it tells is written down.
  Future<void> _photo() async {
    final te = _te;
    _hush();
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const Key('askodoxCareCamera'), title: Text(askodoxWords(te, 'ఫోటో తీస్తాను', 'Take a photo')), onTap: () => Navigator.of(context).pop('camera')),
          ListTile(key: const Key('askodoxCareGallery'), title: Text(askodoxWords(te, 'ఫోన్‌లో ఉన్న ఫోటో', 'A photo on this phone')), onTap: () => Navigator.of(context).pop('photos')),
        ]),
      ),
    );
    if (source == null || !mounted) return;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    await _send(_box.text, photo: base64Encode(picked.first.bytes));
  }

  void _showPapers() => unawaited(showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
              for (final p in _papers) Padding(padding: const EdgeInsets.only(bottom: 12), child: AskodoxCarePaper(paper: p, real: _real)),
            ]),
          ),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final last = _lines.lastIndexWhere((l) => l.paper != null);
    final guide = _guide;
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0; // a small phone: the talk keeps its room while the keyboard is up
    return Scaffold(
      appBar: AskodoxAppBar(
        title: Text(widget.demand
            ? askodoxWords(te, 'రైడ్, డెలివరీ, పని', 'Ride, delivery, work')
            : _place.isEmpty
                ? askodoxWords(te, 'హాస్పిటల్', 'Hospital')
                : _place),
        actions: [
          TextButton(
            key: const Key('askodoxCareAgain'),
            onPressed: _talk.isEmpty ? null : _again,
            child: Text(askodoxWords(te, 'మళ్ళీ మొదలు', 'Start again'), style: TextStyle(color: _talk.isEmpty ? AskodoxLook.muted : AskodoxLook.accentText)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (widget.top != null && !typing) widget.top!,
          if (!typing) Container(
            width: double.infinity,
            color: AskodoxLook.warnBg,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(
                _real
                    ? askodoxWords(te, 'ఇది నిజం: ASKODOX టెస్టర్లను నిజంగా పిలుస్తుంది. డబ్బు నేరుగా వచ్చినవాళ్ళకే. ప్రమాదం అయితే 112.', 'This is real: people in the ASKODOX test team are really called. Money goes straight to the person who comes. In danger, call 112.')
                    : widget.demand
                    ? askodoxWords(te, 'డెమో: నిజంగా ఎవరూ రారు, డబ్బు పోదు. ప్రమాదం అయితే 112 కి ఫోన్ చేయండి.', 'Demo: nobody really comes and no money goes. In danger call 112.')
                    : askodoxWords(te, 'డెమో: నిజమైన వైద్యం కాదు. ఎమర్జెన్సీ అయితే 108 కి ఫోన్ చేయండి.', 'Demo: not real treatment. In an emergency call 108.'),
                style: TextStyle(color: AskodoxLook.warnText, fontSize: 13)),
          ),
          if (widget.demand && widget.job.isEmpty && widget.say.isEmpty && !typing)
            TextButton(
              key: const Key('askodoxDemandReal'),
              onPressed: _busy ? null : _changeWay,
              child: Text(_real ? askodoxWords(te, 'డెమోకి వెళ్ళండి', 'Go to the demo') : askodoxWords(te, 'నిజంగా ఎవరైనా రావాలా? ఇక్కడ నొక్కండి', 'Need someone to really come? Tap here')),
            ),
          if (!typing && !_real) Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(askodoxWords(te, 'ఇప్పుడు మీరు:', 'Now you are:'), style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
              for (final (side, words) in _sides(te))
                InkWell(
                  key: Key('askodoxCareSide-$side'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: _busy ? null : () => _become(side),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                        color: side == _side ? AskodoxLook.raised : null,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: side == _side ? AskodoxLook.accentText : AskodoxLook.line, width: side == _side ? 2 : 1)),
                    child: Text(words,
                        style: TextStyle(color: side == _side ? AskodoxLook.text : AskodoxLook.muted, fontSize: 14, fontWeight: side == _side ? FontWeight.w800 : FontWeight.w600)),
                  ),
                ),
            ]),
          ),
          if (_papers.isNotEmpty && _trip == null && !typing)
            TextButton(
              key: const Key('askodoxCarePapers'),
              onPressed: _showPapers,
              child: Text('${askodoxWords(te, 'కాగితాలు', 'Papers')} (${_papers.length})'),
            ),
          Expanded(
            child: ListView(
              key: const Key('askodoxCareList'),
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              children: [
                for (final (i, line) in _lines.indexed)
                  if (_trip == null || i < _lines.length - 1) _line(line, i == last),
                for (final q in _waiting)
                  AskodoxDoctorBox(
                    question: q,
                    busy: _busy,
                    onYes: () => unawaited(_send(askodoxWords(te, 'అవును', 'Yes'), ask: '${q['id']}', pick: 'yes')),
                    onOwn: () => _ownWords('${q['id']}', '${q['draft'] ?? ''}'),
                    onNo: () => unawaited(_send(askodoxWords(te, 'కాదు', 'No'), ask: '${q['id']}', pick: 'no')),
                    onPass: () => unawaited(_send(askodoxWords(te, 'దీన్ని అసిస్టెంట్ చూస్తారు', 'The assistant answers this'), ask: '${q['id']}', pick: 'pass')),
                  ),
                if (_trip case final trip?)
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    // One piece with the last thing said, so that both can be brought into sight.
                    if (_lines.isNotEmpty) KeyedSubtree(key: _lastKey, child: _line(_lines.last, false)),
                    AskodoxTripSlip(key: _tripKey, trip: trip, busy: _busy, onPlace: (which) => unawaited(_pickEnd(which)), onSet: (what) => unawaited(_set(what)), onWhat: _focus.requestFocus),
                  ]),
                if (_real && !_busy) ..._beside(te),
                if (_busy || _opening)
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                  ),
              ],
            ),
          ),
          if (_trip case final trip? when trip['open'] == true && _unsent == null && !typing)
            Container(
              key: const Key('askodoxTripBook'),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: AskodoxLook.line))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(askodoxWords(te, '${_vehicleName(trip)} ₹${trip['rupees']}. బుక్ చేయమంటారా?', '${_vehicleName(trip)} ₹${trip['rupees']}. Shall I book it?'), style: TextStyle(color: AskodoxLook.text, fontSize: 18, fontWeight: FontWeight.w800)),
                Text(
                    askodoxWords(te, 'ఎంతసేపట్లో వస్తారో ఒకరు ఒప్పుకోగానే చెప్తాను. ఇంతకంటే ఎక్కువ అడిగితే ముందు మిమ్మల్నే అడుగుతాను.',
                        'When somebody takes it I tell you how soon they come. If they ask for more, I ask you first.'),
                    style: TextStyle(color: AskodoxLook.muted, fontSize: 13, height: 1.35)),
                const SizedBox(height: 8),
                AskodoxYesNoStop(
                  keyPrefix: 'askodoxCare',
                  busy: _busy,
                  onYes: () => unawaited(_send(askodoxWords(te, 'అవును', 'Yes'), yes: true)),
                  onEdit: () => unawaited(_changeTrip()),
                  onNo: () => unawaited(_send(askodoxWords(te, 'కాదు, ఇప్పుడు వద్దు', 'No, not now'), no: true)),
                ),
              ]),
            ),
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(_note, key: const Key('askodoxCareNote'), style: TextStyle(color: AskodoxLook.bad)),
            ),
          if (_unsent case final what?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: FilledButton(
                key: const Key('askodoxTripResend'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _busy ? null : () => unawaited(_set(what)),
                child: Text(askodoxWords(te, 'మళ్ళీ ప్రయత్నించు', 'Try again')),
              ),
            ),
          if (_aim.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(askodoxWords(te, 'మీ జవాబు చెప్పండి. మీరు చెప్పినట్టే వెళ్తుంది.', 'Say your answer. It goes as you say it.'),
                  key: const Key('askodoxDoctorBoxAim'), style: TextStyle(color: AskodoxLook.accentText, fontSize: 14)),
            ),
          if (guide != null && !_real && !_busy && !typing)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: OutlinedButton(
                key: const Key('askodoxCareNext'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _next,
                child: Text('${guide['words'] ?? ''}', textAlign: TextAlign.center),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (!widget.demand)
                TextButton(
                  key: const Key('askodoxCarePhoto'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: _busy ? null : () => unawaited(_photo()),
                  child: Text(askodoxWords(te, 'ఫోటో', 'Photo')),
                ),
              Expanded(
                child: TextField(
                  key: const Key('askodoxCareBox'),
                  controller: _box,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (words) => unawaited(_send(words)),
                  decoration: InputDecoration(
                      hintText: _real && _side == 'worker' && _left > 0 ? askodoxWords(te, 'వేరే ధర అయితే ఇక్కడ', 'Another price? Say it here') : askodoxWords(te, 'ఇక్కడ చెప్పండి', 'Say it here')),
                ),
              ),
              const SizedBox(width: 6),
              AskodoxQuestionMic(
                key: const Key('askodoxCareMic'),
                lang: Localizations.localeOf(context).languageCode,
                always: true,
                followCentre: false,
                onPhase: (phase) => _listening = phase != 'idle', // news never talks into an open mic
                onText: (words) => unawaited(_send(words, spoken: true)),
              ),
              IconButton(
                key: const Key('askodoxCareSend'),
                tooltip: askodoxWords(te, 'పంపు', 'Send'),
                onPressed: _busy ? null : () => unawaited(_send(_box.text)),
                icon: Icon(Icons.send_rounded, color: AskodoxLook.accentInk),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Only what the person can do now: mark a place, open a shop's own seller, another app, pay the one who came.
  List<Widget> _beside(bool te) {
    final pin = _now['pin'], pay = _now['pay'];
    List<Map<String, Object?>> rows(String key) => (_now[key] as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];
    Widget button(String key, String words, VoidCallback tap) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: OutlinedButton(key: Key(key), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), onPressed: tap, child: Text(words, textAlign: TextAlign.center)),
        );
    return [
      if (_left > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(askodoxWords(te, 'ఇంకా $_left సెకన్లు', '$_left seconds left'), key: const Key('askodoxDemandLeft'), style: TextStyle(color: AskodoxLook.accentText, fontSize: 15, fontWeight: FontWeight.w700)),
        ),
      if (pin is Map && _trip == null) button('askodoxDemandPin', '${askodoxWords(te, 'మ్యాప్‌లో చూపించండి', 'Show it on the map')}: ${pin['words'] ?? ''}', () => unawaited(_mark(pin))),
      for (final d in rows('doors')) button('askodoxDemandDoor-${d['id']}', '${d['words'] ?? ''}', () => unawaited(context.push<Object?>('${d['route']}'))),
      if (pay is Map)
        button('askodoxDemandPay', '₹${pay['rupees']} ${askodoxWords(te, 'ఆన్‌లైన్‌లో కట్టండి', 'pay online')}', () async {
          try {
            await launchUrl(Uri.parse('${pay['upi_link']}'), mode: LaunchMode.externalApplication);
          } catch (_) {
            // No payment app on this phone: they pay the way they agree.
          }
        }),
      for (final a in rows('apps')) button('askodoxDemandApp-${a['id']}', '${a['name'] ?? ''}', () => unawaited(askodoxOpenOutsideApp(ref, a))),
    ];
  }

  Widget _line(_Line line, bool last) {
    final te = _te;
    if (line.mine) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Container(
          margin: const EdgeInsetsDirectional.only(start: 48, bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(16)),
          child: Text([if (line.photo) askodoxWords(te, '[ఫోటో చూపించారు]', '[a photo]'), if (line.text.isNotEmpty) line.text].join('\n'),
              style: TextStyle(color: AskodoxLook.text, fontSize: 16, height: 1.4)),
        ),
      );
    }
    final paper = line.paper;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (line.text.isNotEmpty) Text(line.text, style: TextStyle(color: AskodoxLook.text, fontSize: 16, height: 1.5)),
        AskodoxHearAll(text: line.text),
        if (paper != null) ...[
          const SizedBox(height: 10),
          AskodoxCarePaper(paper: paper, real: _real),
          if (last && _trip == null && paper['state'] == 'open') ...[
            const SizedBox(height: 10),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxCare',
              busy: _busy,
              onYes: () => unawaited(_send(askodoxWords(te, 'అవును', 'Yes'), yes: true)),
              onEdit: () => _real && paper['which'] == 'offer' ? _focus.requestFocus() : unawaited(_send(askodoxWords(te, 'ఇందులో కొంచెం మార్చాలి', 'I want to change something in this'))),
              onNo: () => unawaited(_send(askodoxWords(te, 'కాదు, ఇప్పుడు వద్దు', 'No, not now'), no: _real)),
            ),
          ],
        ],
      ]),
    );
  }
}

/// One question that waits for the doctor (or the assistant): an answer that is ready goes with one tap, own words, or the assistant (owner 2026-12-25).
class AskodoxDoctorBox extends StatelessWidget {
  const AskodoxDoctorBox({super.key, required this.question, required this.onYes, required this.onOwn, required this.onNo, required this.onPass, this.busy = false});
  final Map<String, Object?> question;
  final VoidCallback onYes, onOwn, onNo, onPass;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    String of(String key) => '${question[key] ?? ''}';
    final urgent = question['urgent'] == true, draft = of('draft');
    final soft = TextStyle(color: AskodoxLook.muted, fontSize: 14, height: 1.4);
    return Container(
      key: Key('askodoxDoctorBox-${of('id')}'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: urgent ? AskodoxLook.bad : AskodoxLook.accentText, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (urgent) Text(askodoxWords(te, 'అర్జెంట్', 'Urgent'), style: TextStyle(color: AskodoxLook.bad, fontSize: 14, fontWeight: FontWeight.w800)),
        Text([of('who'), of('about')].where((w) => w.isNotEmpty).join(' · '), style: soft),
        const SizedBox(height: 4),
        Text(of('words'), style: TextStyle(color: AskodoxLook.text, fontSize: 17, height: 1.4, fontWeight: FontWeight.w700)),
        if (of('taking').isNotEmpty) Text('${askodoxWords(te, 'ఇప్పుడు వాడుతున్నవి', 'Using now')}: ${of('taking')}', style: soft),
        const SizedBox(height: 10),
        if (draft.isNotEmpty) ...[
          Text(askodoxWords(te, 'ఇలా చెప్పనా?', 'Shall I say this?'), style: soft),
          Text(draft, style: TextStyle(color: AskodoxLook.text, fontSize: 16, height: 1.4)),
          const SizedBox(height: 10),
          AskodoxYesNoStop(keyPrefix: 'askodoxDoctorBox', busy: busy, onYes: onYes, onEdit: onOwn, onNo: onNo),
        ] else
          FilledButton(
            key: const Key('askodoxDoctorBoxSay'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: busy ? null : onOwn,
            child: Text(askodoxWords(te, 'నేను జవాబు చెప్తాను', 'I will answer')),
          ),
        if (question['can_pass'] == true)
          TextButton(
            key: const Key('askodoxDoctorBoxPass'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: busy ? null : onPass,
            child: Text(askodoxWords(te, 'అసిస్టెంట్‌కి పంపండి', 'Send it to the assistant')),
          ),
      ]),
    );
  }
}

/// An OP slip, a prescription, a report, a medicine bill: rows as the server wrote them.
class AskodoxCarePaper extends StatelessWidget {
  const AskodoxCarePaper({super.key, required this.paper, this.real = false});
  final bool real;
  final Map<String, Object?> paper;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final rows = (paper['rows'] as List?)?.whereType<Map>().toList() ?? const [];
    final open = paper['state'] == 'open';
    final soft = TextStyle(color: AskodoxLook.muted, fontSize: 14, height: 1.4);
    return Container(
      key: Key('askodoxCarePaper-${paper['which']}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: open ? AskodoxLook.accentText : AskodoxLook.good, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${paper['title'] ?? ''}', style: TextStyle(color: AskodoxLook.text, fontSize: 19, fontWeight: FontWeight.w800)),
        Text(real ? '${paper['place'] ?? ''}' : '${paper['place'] ?? ''}  •  ${askodoxWords(te, 'డెమో', 'demo')}', style: soft),
        const Divider(height: 18),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 2, child: Text('${r['left'] ?? ''}', style: soft)),
              const SizedBox(width: 8),
              Expanded(flex: 3, child: Text('${r['right'] ?? ''}', style: TextStyle(color: AskodoxLook.text, fontSize: 15, height: 1.4, fontWeight: FontWeight.w600))),
            ]),
          ),
        if ('${paper['note'] ?? ''}'.isNotEmpty) ...[const SizedBox(height: 6), Text('${paper['note']}', style: soft)],
      ]),
    );
  }
}

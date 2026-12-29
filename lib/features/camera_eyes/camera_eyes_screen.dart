import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../guide/in_app_guide.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/live_scan_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../yield/clip_watch.dart';
import '../yield/yield_math.dart';
import '../yield/yield_store.dart';
import 'eyes_camera_phone.dart';
import 'eyes_fill.dart';
import 'eyes_helper_phone.dart';
import 'eyes_logic.dart';
import 'eyes_spots.dart';
import 'eyes_store.dart';
import 'eyes_sync.dart';
import 'eyes_widgets.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/how_many.dart';
import '../../shared/widgets/teach_card.dart';

/// The yield page item an eyes item is written under (country chicken is a chicken lot).
String askodoxEyesYieldItem(String eyesItem) => switch (eyesItem) {
      'mutton' => 'mutton',
      'fish' => 'fish',
      _ => 'chicken',
    };

/// Counts the owner might really have had, around the camera's estimate (the "సరిచెయ్యి" chips).
List<int> askodoxEyesCountChips(int estimate) {
  final step = estimate >= 100 ? 10 : 5;
  return [
    for (final d in [-2, -1, 1, 2])
      if (estimate + d * step > 0) estimate + d * step
  ];
}

/// Owner 2026-12-20 (no ఆపు): కాదు is the short "not now"; the third కాదు in a row (the newest three answers) turns
/// those cards off, as the old long quiet did (each kind has its "show again" button). [byKey] orders the answers
/// by their key (a day 'YYYY-MM-DD'); otherwise they are taken in the map's own order (oldest first).
bool askodoxEyesThirdNo(Map<String, String> answers, {bool byKey = true}) {
  final keys = answers.keys.toList();
  if (byKey) keys.sort();
  if (keys.length < 3) return false;
  return keys.skip(keys.length - 3).every((k) => answers[k] == 'no');
}

/// CAMERA EYES (owner 2026-12-10): one page, two sides. The shop's spare phone is the CAMERA PHONE (it watches the
/// DVR); the owner's phone reads the sealed counts and answers each line with అవును / సరిచెయ్యి / కాదు (owner
/// 2026-12-20: no ఆపు; కాదు already means stop).
class AskodoxCameraEyesScreen extends ConsumerStatefulWidget {
  const AskodoxCameraEyesScreen({super.key, required this.businessId, this.card = '', this.on = '', this.job = ''});
  final String businessId;

  /// 'sales' = open straight on the sales scale card's rows (from the day close).
  final String card;

  /// From the one camera page (owner 2026-12-25): which side to open -- 'phone' | 'oldPhone' | 'dvr' (this phone's camera,
  /// old phones, the recorder), 'helper' (this IS the old phone), 'owner' (the counts) -- and the job he chose there.
  final String on, job;

  @override
  ConsumerState<AskodoxCameraEyesScreen> createState() => _AskodoxCameraEyesScreenState();
}

class _AskodoxCameraEyesScreenState extends ConsumerState<AskodoxCameraEyesScreen> {
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _lang => switch (Localizations.localeOf(context).languageCode) { 'te' => 'te', 'hi' => 'hi', _ => 'en' };

  /// Phase 3 D: stock that comes in turns into a yield lot only in a meat / fish shop (an unknown plan keeps the
  /// phase 1 behaviour); every shop gets the purchase-bill card.
  bool get _meatShop => _plan['kind'] == null || _plan['kind'] == 'meat_fish';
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

  /// "Open the yield page?" put off: that arrival is asked again when the page is opened next.
  final Set<String> _laterLots = {};

  // phase 2 fills (design section 4)
  AskodoxEyesSalesCard? _salesCard;
  bool _salesShowing = false, _salesBusy = false, _openBusy = false;
  String _salesNote = '', _openNote = '', _reportNote = '';
  AskodoxEyesOpenCard? _openCard;
  String _startTime = '';

  // owner 2026-12-20: what ASKODOX saw in each video recorded with this phone (text only, kept on this phone)
  List<AskodoxClipRecord> _clips = const [];
  bool _clipsAll = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _loadClips() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final clips = askodoxClipList(prefs.getString(askodoxClipPrefs(widget.businessId)));
      if (mounted) setState(() => _clips = clips);
    } catch (_) {}
  }

  /// "What ASKODOX saw in your videos": the newest 3 (or all), each with the gallery clip's name.
  List<Widget> _clipRecords(bool te) {
    if (_clips.isEmpty) return const [];
    String when(DateTime t) =>
        '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final shown = _clipsAll ? _clips : _clips.take(3).toList();
    return [
      const SizedBox(height: 12),
      Text(askodoxWords(te, 'మీ ఫోన్ వీడియోల్లో ASKODOX చూసింది', 'What ASKODOX saw in your videos'),
          key: const ValueKey('askodoxEyesClips'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
      for (final c in shown)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${when(c.at)} · ${AskodoxClipRecord.clock(c.seconds)}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            for (final l in c.lines(te)) Text(l),
            if (c.typedTrips > 0) Text(te ? 'మీరు నొక్కిన ట్రిప్పులు: ${c.typedTrips}' : askodoxFill('Trips you typed: {0}', [c.typedTrips])),
            Text(te ? 'గ్యాలరీలో: ${c.clip}' : askodoxFill('In the gallery: {0}', [c.clip]),
                style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
          ]),
        ),
      if (_clips.length > 3 && !_clipsAll)
        TextButton(
            key: const ValueKey('askodoxEyesClipsAll'),
            onPressed: () => setState(() => _clipsAll = true),
            child: Text(te ? 'అన్నీ చూపించు (${_clips.length})' : askodoxFill('Show all ({0})', [_clips.length]))),
    ];
  }

  Future<void> _load() async {
    unawaited(_loadClips());
    try {
      _plan = await _repo.eyesPlan(widget.businessId);
      _listening = _plan['listening'] != false;
    } catch (_) {
      _note = askodoxWords(_te, 'కెమెరా తెరవలేకపోయాను (ఓనర్ / మేనేజర్ మాత్రమే, నెట్ చూడండి).', 'Could not open the camera page (owner / manager only; check the internet).');
    }
    final phone = AskodoxEyesPhone.fromJson(await askodoxEyesRead(askodoxEyesPhonePrefs, widget.businessId));
    _key = '${(await askodoxEyesRead(askodoxEyesKeyPrefs, widget.businessId))['key'] ?? ''}';
    _book = await AskodoxEyesBookStore.load(widget.businessId);
    final helperPaired = await askodoxEyesHelperPaired();
    if (askodoxEyesOnCamera.contains(widget.on)) {
      _side = 'camera';
    } else if (widget.on == 'helper' || widget.on == 'owner') {
      _side = widget.on;
    } else if (widget.card == 'sales' && _key.isNotEmpty) {
      _side = 'owner'; // from the day close: the fills view, even on a one-phone shop's camera phone
    } else if (phone.registered) {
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
      setState(() => _note = askodoxWords(_te, 'ఇది ఈ షాప్ కెమెరా ఫోన్ QR కాదు. మళ్ళీ స్కాన్ చేయండి.', "This is not this shop's camera phone QR. Scan again."));
      return;
    }
    _key = parsed.$3;
    await askodoxEyesWrite(askodoxEyesKeyPrefs, widget.businessId, {'key': parsed.$3, 'kid': parsed.$2});
    setState(() {
      _side = 'owner';
      _note = askodoxWords(_te, 'జత అయ్యింది ✓', 'Paired ✓');
    });
    await _sync();
  }

  Future<void> _sync() async {
    if (_syncing || _key.isEmpty) return;
    setState(() => _syncing = true);
    try {
      final otherKey = await AskodoxEyesBookStore.sync(_repo, widget.businessId, _key);
      if (otherKey) {
        _note = askodoxWords(_te, 'కెమెరా ఫోన్ కొత్త QR తో జత అయ్యింది. కొత్త QR స్కాన్ చేయండి.', 'The camera phone was paired again. Scan its new QR.');
      }
    } catch (_) {
      // shown again on the next open
    }
    await _fills();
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

  Future<void> _saveBook() => AskodoxEyesBookStore.save(widget.businessId);

  // ---------------------------------------------------------------------------------------------- phase 2 fills

  /// IST wall time as a local DateTime (the camera logic builds its windows from local fields).
  DateTime get _nowIst {
    final u = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    return DateTime(u.year, u.month, u.day, u.hour, u.minute, u.second);
  }

  /// Today's working day (the night window splits the days; a 24-hour shop uses the date).
  String get _today {
    final night = _plan['night'] is Map ? _plan['night'] as Map : const {};
    final ist = _nowIst;
    final biz = askodoxEyesBusinessDay('${night['from'] ?? '22:00'}', '${night['to'] ?? '06:00'}', ist);
    return biz?.day ?? askodoxYieldDayKey(ist);
  }

  Map<String, Map<String, Object?>> get _productsKg => {
        for (final p in (_plan['products_kg'] is List ? _plan['products_kg'] as List : const []))
          if (p is Map) '${p['id']}': Map<String, Object?>.from(p)
      };

  Map<String, (String, String)> get _placeNames => {
        for (final p in (_plan['places'] is List ? _plan['places'] as List : const []))
          if (p is Map) '${p['key']}': ('${p['te'] ?? p['key']}', '${p['en'] ?? p['key']}')
      };

  /// Builds the F1 sales card and the F3 check-in card from the book and the day's records.
  Future<void> _fills() async {
    final today = _today;
    _book.tidySales(today);
    _salesCard = null;
    if (!_book.salesOff) {
      final days = askodoxEyesSalesDays(
          sales: _book.sales, answers: _book.salesAnswers, reported: _book.reports.keys.toSet(), today: today);
      // from the day close: today's card even before the camera phone's day report came
      if (widget.card == 'sales' &&
          !days.contains(today) &&
          !_book.salesAnswers.containsKey(today) &&
          _book.sales.any((x) => x.day == today)) {
        days.insert(0, today);
      }
      for (final day in days.take(3)) {
        try {
          final out = await _repo.eyesWeighed(widget.businessId, day);
          final card = askodoxEyesSalesCardFor(
            day: day,
            sales: _book.sales,
            lines: AskodoxEyesBillLine.list(out['lines']),
            closed: out['closed'] == true,
            learning: askodoxEyesSalesLearning(day, _book.scaleSince, _book.learnYes),
          );
          if (card == null) {
            // camera and bills agree: nothing to ask for an earlier day (today's last rows may still come)
            if (day != today) _book.salesAnswers[day] = 'match';
            continue;
          }
          _salesCard = card;
          if (widget.card == 'sales' && card.mode == AskodoxEyesSalesMode.offer) _salesShowing = true;
          break;
        } catch (_) {
          break; // no reports permission / no net: asked again on the next refresh
        }
      }
    }
    _openCard = null;
    final opened = _book.opens[today];
    if (opened != null && !_book.attendanceOff && !_book.openAnswers.containsKey(today)) {
      try {
        final att = await _repo.attendanceToday(widget.businessId);
        _startTime = '${(att['settings'] as Map?)?['start_time'] ?? ''}';
        _openCard = askodoxEyesOpenCardFor(openedWall: opened, today: att, nowIst: _nowIst);
      } catch (_) {
        _openCard = null; // no staff page for this role
      }
    }
    await _saveBook();
  }

  Future<void> _salesAnswer(String answer, {String note = ''}) async {
    final c = _salesCard;
    if (c == null) return;
    if (answer == 'stop') {
      _book.salesOff = true;
    } else {
      _book.salesAnswers[c.day] = answer;
      // "leave this day" three days in a row = sales scale cards off ("Show sales scale cards again" brings them back)
      if (answer == 'no' && askodoxEyesThirdNo(_book.salesAnswers)) _book.salesOff = true;
    }
    await _saveBook();
    if (!mounted) return;
    setState(() {
      _salesCard = null;
      _salesShowing = false;
      _salesNote = note;
    });
  }

  String _rowItem(AskodoxEyesBookSale s) => _book.rowItems[s.key] ?? s.productId;

  /// Makes bills for [rows] (each with its item) paid by [method]; rows with no item are skipped.
  Future<void> _bill(List<AskodoxEyesBookSale> rows, String method) async {
    final c = _salesCard;
    if (c == null || _salesBusy) return;
    final ready = [for (final s in rows) if (_rowItem(s).isNotEmpty) s];
    if (ready.isEmpty) return;
    setState(() => _salesBusy = true);
    var made = 0, failed = 0;
    var closed = false;
    try {
      for (var i = 0; i < ready.length; i += 200) {
        final part = ready.sublist(i, i + 200 > ready.length ? ready.length : i + 200);
        final out = await _repo.eyesSalesBills(
            widget.businessId, c.day, [for (final s in part) askodoxEyesBillRow(s, _rowItem(s), method)]);
        final ok = {
          for (final m in (out['made'] is List ? out['made'] as List : const []))
            if (m is Map) '${m['key']}',
          for (final k in (out['already'] is List ? out['already'] as List : const [])) '$k',
        };
        for (final s in part) {
          if (ok.contains(s.key)) {
            _book.rowAnswers[s.key] = method;
            made++;
          } else {
            failed++;
          }
        }
      }
    } on AskodoxPosException catch (e) {
      closed = e.code == 'day_closed';
      if (!closed) _salesNote = e.message(_te);
    } catch (_) {
      _salesNote = askodoxWords(_te, 'Bills చేయలేకపోయాను. నెట్ చూడండి.', 'Could not make the bills. Check the internet.');
    }
    if (made > 0) {
      _salesNote = _te
          ? '$made ${method == 'upi' ? 'UPI' : 'క్యాష్'} బిల్లులు చేశాను (కెమెరా కాటా).${failed > 0 ? ' $failed కాలేదు.' : ''}'
          : askodoxFill('Made {0} {1} bills (camera weighing).{2}', [made, method == 'upi' ? 'UPI' : askodoxWordsFor('cash'), failed > 0 ? askodoxFill(' {0} failed.', [failed]) : '']);
    }
    if (c.missing.every((s) => _book.rowAnswers.containsKey(s.key))) _book.salesAnswers[c.day] = 'yes';
    await _saveBook();
    if (closed) await _fills();
    if (!mounted) return;
    setState(() {
      _salesBusy = false;
      if (_book.salesAnswers[c.day] == 'yes') {
        _salesCard = null;
        _salesShowing = false;
      }
      if (closed) {
        _salesNote = askodoxWords(_te, 'ఈ రోజు ముగింపు అయిపోయింది, ఇక బిల్లులు చేయలేను.', 'This day is closed: camera weighings can no longer become bills.');
      }
    });
  }

  Future<void> _notSale(AskodoxEyesBookSale s) async {
    final c = _salesCard;
    if (c == null) return;
    _book.rowAnswers[s.key] = 'no';
    if (c.missing.every((x) => _book.rowAnswers.containsKey(x.key))) _book.salesAnswers[c.day] = 'yes';
    await _saveBook();
    if (!mounted) return;
    setState(() {
      if (_book.salesAnswers[c.day] == 'yes') {
        _salesCard = null;
        _salesShowing = false;
      }
    });
  }

  Future<void> _remind() async {
    final today = _today;
    setState(() => _openBusy = true);
    try {
      final out = await _repo.attendanceRemind(widget.businessId);
      _book.openAnswers[today] = 'yes';
      _openNote = askodoxEyesRemindLine(out, _te);
      _openCard = null;
    } on AskodoxPosException catch (e) {
      _openNote = switch (e.code) {
        'too_early' => askodoxWords(_te, 'ఇంకా హాజరు సమయం కాలేదు.', 'Check-in time has not passed yet.'),
        'holiday' => askodoxWords(_te, 'ఈ రోజు షాప్ సెలవు.', 'Today is the shop\'s holiday.'),
        _ => e.message(_te),
      };
      if (e.code == 'holiday') {
        _book.openAnswers[today] = 'holiday';
        _openCard = null;
      }
    } catch (_) {
      _openNote = askodoxWords(_te, 'పంపలేకపోయాను. నెట్ చూడండి.', 'Could not send. Check the internet.');
    }
    await _saveBook();
    if (mounted) setState(() => _openBusy = false);
  }

  /// కాదు = not today; the third కాదు in a row (three days) = check-in cards off ("Show check-in cards again" brings
  /// them back).
  Future<void> _openAnswer(String answer) async {
    if (answer == 'stop') {
      _book.attendanceOff = true;
    } else {
      _book.openAnswers[_today] = answer;
      if (askodoxEyesThirdNo(_book.openAnswers)) _book.attendanceOff = true;
    }
    await _saveBook();
    if (mounted) setState(() => _openCard = null);
  }

  void _say(String text) {
    if (text.isEmpty) return;
    unawaited(ref.read(askodoxGuideSpeakerProvider)(text, _te ? 'te' : 'en').catchError((_) {}));
  }

  Future<void> _reportAnswer(String day, String answer) async {
    if (answer == 'stop') {
      _book.reportsOff = true;
    } else if (!_book.reportSeen.contains(day)) {
      _book.reportSeen.add(day);
      if (_book.reportSeen.length > 40) _book.reportSeen.removeRange(0, _book.reportSeen.length - 40);
    }
    await _saveBook();
    if (!mounted) return;
    setState(() => _reportNote = answer == 'no'
        ? (askodoxWords(_te, 'సరే. లెక్క తప్పుగా ఉంటే కెమెరా ఫోన్‌లో "చోట్లు" మళ్ళీ సరిచేయండి (ఖాళీ ఫోటో మళ్ళీ తీయండి).', 'OK. If the numbers are off, fix the spots again on the camera phone (take the empty picture again).'))
        : '');
  }

  List<Widget> _fillCards(bool te) {
    final out = <Widget>[];
    final today = _today;
    // F3 open + check-in
    final oc = _openCard;
    if (oc != null) {
      out.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesOpenCard'),
        te: te,
        title: askodoxWords(te, 'షాప్ తెరిచారు · హాజరు', 'Shop open · check-in'),
        line: askodoxEyesOpenLine(oc, te),
        yesLabel: askodoxWords(te, 'గుర్తుచేయి', 'Remind them'),
        noLabel: askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now'),
        busy: _openBusy,
        yes: _remind,
        no: () => _openAnswer('no'),
      ));
    } else if (_book.opens[today] != null) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
            te
                ? 'ఈ రోజు షాప్ ${askodoxEyesWallClock(_book.opens[today]!)} కి తెరిచారు (కెమెరా).'
                : askodoxFill('The shop opened at {0} today (camera).', [askodoxEyesWallClock(_book.opens[today]!)]),
            key: const ValueKey('askodoxEyesOpened')),
      ));
    }
    if (_openNote.isNotEmpty) {
      out.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_openNote, key: const ValueKey('askodoxEyesOpenNote'))));
    }
    if (_book.attendanceOff) {
      out.add(TextButton(
        key: const ValueKey('askodoxEyesAttendanceOn'),
        onPressed: () async {
          _book.attendanceOff = false;
          await _saveBook();
          await _fills();
          if (mounted) setState(() {});
        },
        child: Text(askodoxWords(te, 'హాజరు గుర్తు కార్డులు మళ్ళీ చూపించు', 'Show check-in cards again')),
      ));
    }

    // F1 counter sales
    final sc = _salesCard;
    if (sc != null) out.add(_salesCardWidget(sc, te, today));
    if (_salesNote.isNotEmpty) {
      out.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_salesNote, key: const ValueKey('askodoxEyesSalesNote'))));
    }
    if (_book.salesOff) {
      out.add(TextButton(
        key: const ValueKey('askodoxEyesSalesOn'),
        onPressed: () async {
          _book.salesOff = false;
          await _saveBook();
          await _fills();
          if (mounted) setState(() {});
        },
        child: Text(askodoxWords(te, 'సేల్స్ కాటా కార్డులు మళ్ళీ చూపించు', 'Show sales scale cards again')),
      ));
    }

    // F8 waiting at the counter
    final waits = askodoxEyesWaitTimes(_book.waits, today);
    if (waits.isNotEmpty) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
            te
                ? '⏱ కౌంటర్ దగ్గర వేచి ఉన్నారు, స్టాఫ్ చోట ఎవరూ లేరు: ${waits.join(', ')}'
                : askodoxFill('⏱ People waited at the counter with nobody at the staff spot: {0}', [waits.join(', ')]),
            key: const ValueKey('askodoxEyesWaits')),
      ));
    }

    // F7 the day report
    final days = _book.reports.keys.toList()..sort((a, b) => b.compareTo(a));
    final fresh = _book.reportsOff ? null : days.where((d) => !_book.reportSeen.contains(d)).firstOrNull;
    if (fresh != null) {
      final lines = askodoxEyesDayLines(_book.reports[fresh]!, te: te, names: _placeNames, startTime: _startTime);
      out.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesReportCard'),
        te: te,
        title: te
            ? '${fresh == today ? 'ఈ రోజు' : askodoxEyesDayName(fresh, te)} కెమెరా రిపోర్ట్'
            : askodoxFill('Camera report · {0}', [fresh == today ? askodoxWordsFor('today') : askodoxEyesDayName(fresh, te)]),
        line: lines.isEmpty
            ? (askodoxWords(te, 'ఈ రోజు కెమెరాకి పెద్దగా కదలిక కనబడలేదు. సరేనా?', 'The camera saw little today. OK?'))
            : (askodoxWords(te, 'ఇవి కెమెరా అంచనాలు. సరిగ్గా ఉన్నాయా?', 'These are camera estimates. Do they look right?')),
        yesLabel: askodoxWords(te, 'సరే, చూశాను', 'OK, seen'),
        editLabel: askodoxWords(te, 'తప్పుగా ఉన్నాయి', 'They are wrong'),
        noLabel: askodoxWords(te, 'రిపోర్ట్‌లు వద్దు', 'No reports'),
        yes: () => _reportAnswer(fresh, 'yes'),
        // wrong numbers: how to fix the spots on the camera phone; no reports = day report cards off
        // ("Show day report cards again" brings them back)
        edit: () => _reportAnswer(fresh, 'no'),
        no: () => _reportAnswer(fresh, 'stop'),
        chips: [
          if (lines.isNotEmpty)
            ActionChip(
              key: const ValueKey('askodoxEyesReportSay'),
              avatar: const Icon(Icons.volume_up_rounded, size: 18),
              label: Text(askodoxWords(te, 'వినిపించు', 'Read it out')),
              onPressed: () => _say(askodoxEyesDaySay(fresh, lines, te)),
            ),
        ],
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final l in lines)
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $l')),
        ]),
      ));
    }
    if (_reportNote.isNotEmpty) {
      out.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_reportNote, key: const ValueKey('askodoxEyesReportNote'))));
    }
    final past = [for (final d in days) if (d != fresh) d].take(7).toList();
    if (past.isNotEmpty) {
      out.add(ExpansionTile(
        key: const ValueKey('askodoxEyesPastReports'),
        tilePadding: EdgeInsets.zero,
        title: Text(askodoxWords(te, 'గత కెమెరా రిపోర్టులు', 'Earlier camera reports')),
        children: [
          for (final d in past)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(askodoxEyesDayName(d, te)),
              subtitle: Text(askodoxEyesDayLines(_book.reports[d]!, te: te, names: _placeNames).join('\n')),
              trailing: IconButton(
                tooltip: askodoxWords(te, 'వినిపించు', 'Read it out'),
                icon: const Icon(Icons.volume_up_rounded),
                onPressed: () => _say(askodoxEyesDaySay(d, askodoxEyesDayLines(_book.reports[d]!, te: te, names: _placeNames), te)),
              ),
            ),
        ],
      ));
    }
    if (_book.reportsOff) {
      out.add(TextButton(
        key: const ValueKey('askodoxEyesReportsOn'),
        onPressed: () async {
          _book.reportsOff = false;
          await _saveBook();
          if (mounted) setState(() {});
        },
        child: Text(askodoxWords(te, 'రోజు రిపోర్ట్ కార్డులు మళ్ళీ చూపించు', 'Show day report cards again')),
      ));
    }
    return out;
  }

  Widget _salesCardWidget(AskodoxEyesSalesCard c, bool te, String today) {
    final line = askodoxEyesSalesLine(c, te: te, today: today);
    const key = ValueKey('askodoxEyesSalesCard');
    final title = askodoxWords(te, 'సేల్స్ కాటా / బిల్లులు', 'Sales scale vs bills');
    switch (c.mode) {
      case AskodoxEyesSalesMode.learn:
        return AskodoxEyesAsk(
          key: key,
          te: te,
          title: title,
          line: line,
          yesLabel: askodoxWords(te, 'సరిగ్గా ఉంది', 'Right'),
          editLabel: askodoxWords(te, 'తప్పు', 'Wrong'),
          noLabel: askodoxWords(te, 'ఇవి చూపించొద్దు', 'Do not show these'),
          yes: () => _salesAnswer('ok',
              note: askodoxWords(te, 'సరే ✓ ఇలా ఇంకొన్ని రోజులు సరిచూస్తాను.', 'OK ✓ I will check like this for a few more days.')),
          // wrong = the camera was wrong (it learns; check the display box); the last one = these cards off
          edit: () => _salesAnswer('notok',
              note: askodoxWords(te, 'సరే, నేర్చుకుంటాను. కాటా డిస్‌ప్లే బాక్స్ సరిగ్గా ఉందో కెమెరా ఫోన్‌లో చూడండి.', 'OK, I will learn. Check the scale display box on the camera phone.')),
          no: () => _salesAnswer('stop'),
        );
      case AskodoxEyesSalesMode.report:
        return AskodoxEyesAsk(
          key: key,
          te: te,
          title: title,
          line: line,
          yesLabel: askodoxWords(te, 'సరే, చూశాను', 'OK, seen'),
          noLabel: askodoxWords(te, 'ఇవి చూపించొద్దు', 'Do not show these'),
          yes: () => _salesAnswer('seen'),
          no: () => _salesAnswer('stop'),
        );
      case AskodoxEyesSalesMode.offer:
        if (!_salesShowing) {
          return AskodoxEyesAsk(
            key: key,
            te: te,
            title: title,
            line: line,
            yesLabel: askodoxWords(te, 'చూపించు', 'Show them'),
            noLabel: askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now'),
            yes: () => setState(() => _salesShowing = true),
            no: () => _salesAnswer('no', note: askodoxWords(te, 'సరే, ఈ రోజు వదిలేస్తాను.', 'OK, I will skip this day.')),
          );
        }
        final products = _productsKg;
        final open = [for (final s in c.missing) if (!_book.rowAnswers.containsKey(s.key)) s];
        final shown = open.take(30).toList();
        return AskodoxEyesAsk(
          key: key,
          te: te,
          title: title,
          line: te
              ? 'బిల్లు లేని కాటాలు ${open.length}. ప్రతి దానికి: క్యాష్ బిల్లు / UPI బిల్లు / అమ్మకం కాదు. (బిల్లులో "కెమెరా కాటా" అని ఉంటుంది)'
              : askodoxFill('{0} weighings with no bill. For each: cash bill / UPI bill / not a sale. (The bill says "camera weighing")', [open.length]),
          yesLabel: askodoxWords(te, 'అన్నీ క్యాష్ బిల్లులు', 'All cash bills'),
          noLabel: askodoxWords(te, 'మిగతావి వదిలేయి', 'Leave the rest'),
          busy: _salesBusy,
          yes: open.any((s) => _rowItem(s).isNotEmpty) ? () => _bill(open, 'cash') : null,
          no: () => _salesAnswer('yes', note: askodoxWords(te, 'సరే, మిగతావి వదిలేశాను.', 'OK, I left the rest.')),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final s in shown) _saleRow(s, products, te),
            if (open.length > shown.length)
              Text(te ? '+ ఇంకా ${open.length - shown.length}' : askodoxFill('+ {0} more', [open.length - shown.length]),
                  style: TextStyle(color: AskodoxLook.muted)),
          ]),
        );
    }
  }

  Widget _saleRow(AskodoxEyesBookSale s, Map<String, Map<String, Object?>> products, bool te) {
    final pid = _rowItem(s);
    final p = products[pid];
    final item = p != null ? '${p['name']}' : s.productName;
    final price = int.tryParse('${p?['price_paise'] ?? ''}');
    return Padding(
      key: ValueKey('askodoxEyesSaleRow-${s.key}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(askodoxEyesSaleRowLine(s, item: item, pricePaise: price, unit: '${p?['unit'] ?? 'kg'}')),
        if (pid.isEmpty)
          Wrap(spacing: 6, children: [
            for (final e in products.entries.take(8))
              ActionChip(
                key: ValueKey('askodoxEyesSaleItem-${s.key}-${e.key}'),
                label: Text('${e.value['name']}'),
                onPressed: () async {
                  _book.rowItems[s.key] = e.key;
                  await _saveBook();
                  if (mounted) setState(() {});
                },
              ),
          ])
        else
          Wrap(spacing: 6, children: [
            OutlinedButton(
                key: ValueKey('askodoxEyesSaleCash-${s.key}'),
                onPressed: _salesBusy ? null : () => _bill([s], 'cash'),
                child: Text(askodoxWords(te, 'క్యాష్ బిల్లు', 'Cash bill'))),
            OutlinedButton(
                key: ValueKey('askodoxEyesSaleUpi-${s.key}'),
                onPressed: _salesBusy ? null : () => _bill([s], 'upi'),
                child: Text(askodoxWords(te, 'UPI బిల్లు', 'UPI bill'))),
            TextButton(
                key: ValueKey('askodoxEyesSaleNo-${s.key}'),
                onPressed: _salesBusy ? null : () => _notSale(s),
                child: Text(askodoxWords(te, 'అమ్మకం కాదు', 'Not a sale'))),
          ]),
      ]),
    );
  }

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

  /// అవును: the purchase steps open with the camera's note and the bill photo; the arrival is asked again once the
  /// next day if no purchase was saved from it.
  Future<void> _purchaseYes(AskodoxEyesBookArrival a) async {
    _book.purchase(a.id, 'opened', day: askodoxYieldDayKey(_nowIst));
    await _saveBook();
    if (!mounted) return;
    setState(() {});
    await context.push('/pos/${widget.businessId}/purchase/new?eyes=${Uri.encodeQueryComponent(a.id)}');
    if (mounted) setState(() {});
  }

  /// కాదు = not stock; the third కాదు in a row = purchase-bill cards off ("Show purchase-bill lines again").
  Future<void> _purchaseAnswer(AskodoxEyesBookArrival a, String answer) async {
    _book.purchase(a.id, answer);
    if (answer == 'no' &&
        askodoxEyesThirdNo({
          for (final x in _book.arrivals)
            if (x.purchase.isNotEmpty) x.id: x.purchase
        }, byKey: false)) {
      _book.purchase(a.id, 'stop');
    }
    await _saveBook();
    if (mounted) setState(() {});
  }

  /// 'no' = this arrival only; 'stop' = no stock lines any more ("Show stock lines again" brings them back).
  Future<void> _endArrival(AskodoxEyesBookArrival a, String answer) async {
    _book.answer(a.id, answer);
    await _saveBook();
    if (mounted) setState(() {});
  }

  Future<void> _quiet() async {
    try {
      await _repo.eyesQuiet(widget.businessId);
      setState(() => _quietTonight = true);
    } catch (_) {
      setState(() => _note = askodoxWords(_te, 'ఆఫ్ చేయలేకపోయాను. నెట్ చూడండి.', 'Could not turn it off. Check the internet.'));
    }
  }

  Future<void> _listen(bool on) async {
    try {
      await _repo.eyesListen(widget.businessId, on);
      setState(() => _listening = on);
    } catch (_) {
      setState(() => _note = askodoxWords(_te, 'మార్చలేకపోయాను. నెట్ చూడండి.', 'Could not change it. Check the internet.'));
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
        title: askodoxWords(te, 'కెమెరా ఫోన్‌తో జత', 'Pair with the camera phone'),
        line: askodoxWords(te, 'కెమెరా ఫోన్‌లో కనిపిస్తున్న QR ని స్కాన్ చేయనా?', 'Scan the QR shown on the camera phone?'),
        yesLabel: askodoxWords(te, 'QR స్కాన్ చేయి', 'Scan QR'),
        noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
        yes: _pairScan,
        no: () => setState(() => _side = ''),
      ));
      return out;
    }
    final yieldBook = ref.watch(askodoxYieldProvider).book(widget.businessId);
    final factor = _book.factor;
    for (final a in _book.waiting.where((a) => _meatShop && a.kg > 0 && !_laterLots.contains(a.id)).take(5)) {
      final item = askodoxEyesItem(a.item);
      final birds = askodoxEyesBirds(a.trips, a.perTrip, factor);
      final lots = yieldBook.of(askodoxEyesYieldItem(a.item));
      final rate = lots.isEmpty ? null : lots.last.ratePaise;
      final asking = _askingCount == a.id;
      final sane = askodoxEyesSane(a.kg, birds, item);
      out.add(AskodoxEyesAsk(
        key: ValueKey('askodoxEyesArrival-${a.id}'),
        te: te,
        title: te ? 'సరుకు వచ్చింది · ${askodoxEyesArrivalClock(a.at)}' : askodoxFill('Stock arrived · {0}', [askodoxEyesArrivalClock(a.at)]),
        line: asking
            ? (te ? 'నిజానికి ఎన్ని ${item.te}? (దీనితో లెక్క నేర్చుకుంటాను)' : askodoxFill('How many {0} really? (I learn from this)', [item.en]))
            : askodoxEyesArrivalLine(
                kg: a.kg,
                birds: birds,
                trips: a.trips,
                item: item,
                ratePaise: rate,
                sane: sane,
                aiRead: a.ai,
                te: te),
        // a count that looks wrong is never written as a lot: it is an offer to open the yield page
        yesLabel: sane ? null : askodoxWords(te, 'తెరువు', 'Open'),
        noLabel: asking
            ? askodoxWords(te, 'వెనక్కి', 'Back')
            : (sane ? null : askodoxWords(te, 'తర్వాత', 'Later')),
        yes: asking ? null : () => _yes(a, birds, sane ? rate : null),
        // సరిచెయ్యి = say the real count (the chips); కాదు = not this arrival; its own button = no stock lines any more
        edit: asking ? null : () => setState(() => _askingCount = a.id),
        no: asking
            ? () => setState(() => _askingCount = null)
            : (sane ? () => _endArrival(a, 'no') : () => setState(() => _laterLots.add(a.id))),
        chips: asking
            ? [
                for (final n in askodoxEyesCountChips(birds))
                  ActionChip(key: ValueKey('askodoxEyesReal-$n'), label: Text('$n'), onPressed: () => _real(a, n)),
              ]
            : [
                ActionChip(
                    key: ValueKey('askodoxEyesArrivalsOff-${a.id}'),
                    label: Text(askodoxWords(te, 'ఇవి చూపించొద్దు', 'Do not show these')),
                    onPressed: () => _endArrival(a, 'stop')),
              ],
      ));
    }
    for (final a in _book.purchaseWaiting(askodoxYieldDayKey(_nowIst)).take(3)) {
      out.add(AskodoxEyesAsk(
        key: ValueKey('askodoxEyesPurchase-${a.id}'),
        te: te,
        title: te
            ? 'కొనుగోలు బిల్లు · ${askodoxEyesArrivalClock(a.at)}'
            : askodoxFill('Purchase bill · {0}', [askodoxEyesArrivalClock(a.at)]),
        line: _meatShop && a.kg > 0
            ? askodoxEyesMeatPurchaseLine(_lang)
            : askodoxEyesPurchaseAsk(trips: a.trips, kg: a.kg, at: a.at, last: a.last, lang: _lang),
        yesLabel: askodoxWords(te, 'అవును, రాయి', 'Yes, write it'),
        yes: () => _purchaseYes(a),
        no: () => _purchaseAnswer(a, 'no'),
      ));
    }
    if (_book.purchaseOff) {
      out.add(TextButton(
        key: const ValueKey('askodoxEyesPurchaseOn'),
        onPressed: () async {
          _book.purchaseOff = false;
          await _saveBook();
          setState(() {});
        },
        child: Text(askodoxWords(te, 'కొనుగోలు బిల్లు లైన్లు మళ్ళీ చూపించు', 'Show purchase-bill lines again')),
      ));
    }
    final saved = _book.arrivals.where((a) => _savedLots.contains(a.id)).toList();
    if (saved.isNotEmpty) {
      out.add(Card(
        key: const ValueKey('askodoxEyesSaved'),
        margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(
          leading: Icon(Icons.check_circle_outline, color: AskodoxLook.good),
          title: Text(askodoxWords(te, 'లాట్‌లో రాశాను ✓', 'Saved as a lot ✓')),
          subtitle: Text(askodoxWords(te, 'చికెన్ యీల్డ్ గైడ్ తెరవండి', 'Open the Chicken yield guide')),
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
        child: Text(askodoxWords(te, 'సరుకు లైన్లు మళ్ళీ చూపించు', 'Show stock lines again')),
      ));
    }

    out.addAll(_fillCards(te));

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
              ? (te ? 'ఈ రోజు తలుపు దగ్గర సుమారు $door మంది లోపలికి వచ్చారు.' : askodoxFill('About {0} came in at the door today.', [door]))
              : (te
                  ? 'ఈ రోజు తలుపు దగ్గర సుమారు $door మంది లోపలికి, ${askodoxHowMany(_bills, 'బిల్లు', 'బిల్లులు')}. (కెమెరా అంచనా: ఒకరే రెండుసార్లు రావచ్చు)'
                  : askodoxFill('About {0} came in at the door today, {1} bills. (Camera estimate: one person may come twice)', [door, _bills]))),
        ),
      ));
    }

    // night
    final tonight = _alerts.where((a) => !_seenAlerts.contains('${a['id']}')).take(6).toList();
    if (tonight.isNotEmpty) {
      out.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesAlerts'),
        te: te,
        title: askodoxWords(te, 'రాత్రి కాపలా', 'Night guard'),
        line: [
          for (final a in tonight)
            if (a['kind'] == 'rush')
              te
                  ? '${_clock('${a['at']}')} · రద్దీ: ${a['cam_name']} మంది (ఫోన్ వీడియో)'
                  : askodoxFill('{0} · rush: {1} people (phone video)', [_clock('${a['at']}'), a['cam_name']])
            else
              te ? '${_clock('${a['at']}')} · ${a['cam_name']} లో కదలిక' : askodoxFill('{0} · movement at {1}', [_clock('${a['at']}'), a['cam_name']])
        ].join('\n'),
        yesLabel: askodoxWords(te, 'చూశాను, సరే', 'Seen, OK'),
        noLabel: askodoxWords(te, 'ఈ రాత్రికి అలర్ట్‌లు వద్దు', 'No alerts tonight'),
        yes: () => setState(() => _seenAlerts.addAll([for (final a in tonight) '${a['id']}'])),
        no: _quietTonight ? null : _quiet,
        child: _quietTonight ? Text(askodoxWords(te, 'ఈ రాత్రికి అలర్ట్‌లు ఆఫ్ చేశాను.', 'Alerts are off for tonight.')) : null,
      ));
      // quiet tonight is a button; every night off = the "Night alert on this phone" switch below
      out.add(AskodoxTeach(
        id: 'camera-eyes',
        te: te,
        child: Text(
          askodoxWords(te, 'ఎప్పటికీ వద్దంటే కింద "రాత్రి అలర్ట్ ఈ ఫోన్‌లో" ఆఫ్ చేయండి', 'For every night, turn off "Night alert on this phone" below'),
          key: const ValueKey('askodoxEyesAlertsHelp'),
          style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
      ));
    }
    for (final o in _book.offline.reversed.take(3)) {
      final parts = o.split('|');
      final at = parts.length > 1 && parts[1].length >= 16 ? parts[1].substring(11, 16) : '';
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
            parts.length > 2 && parts[2] == 'stopped'
                ? (te
                    ? '⚠ ${parts.first} $at నుండి చూడటం లేదు (ఆ ఫోన్‌లో ASKODOX కెమెరా పేజీ తెరవండి). ఆ సమయం లెక్కలు రావు.'
                    : askodoxFill('⚠ {0} not watching since {1} (open the ASKODOX camera page on that phone). No counts for that time.', [parts.first, at]))
                : (te
                    ? '⚠ ${parts.first} $at నుండి Wi-Fi లో లేదు (ఛార్జింగ్ / Wi-Fi చూడండి). ఆ సమయం లెక్కలు రావు.'
                    : askodoxFill('⚠ {0} off the Wi-Fi since {1} (check its charger / Wi-Fi). No counts for that time.', [parts.first, at])),
            key: ValueKey('askodoxEyesOffline-$o')),
      ));
    }
    final yesterday = DateTime.now().subtract(const Duration(days: 1)).toIso8601String().substring(0, 16);
    for (final b in _book.blind.reversed.take(3)) {
      final parts = b.split('|');
      if (parts.length < 4 || parts[1].length < 16 || parts[1].compareTo(yesterday) < 0) continue;
      final at = parts[1].substring(11, 16), end = parts[3].length >= 16 ? parts[3].substring(11, 16) : '';
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
            end.isEmpty
                ? '⚠ ${parts.first} · $at · ${askodoxEyesBlindWords(parts[2], te)}'
                : te
                    ? '${parts.first}: $at నుండి $end వరకు కనిపించలేదు. ఇప్పుడు కనిపిస్తోంది.'
                    : askodoxFill('{0}: nothing seen from {1} to {2}. It sees again now.', [parts.first, at, end]),
            key: ValueKey('askodoxEyesBlind-$b')),
      ));
    }
    if (_book.practice > 0) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
            te
                ? 'ప్రాక్టీస్ రాత్రి ${_book.practice} సార్లు అలర్ట్ మోగేది. ఈ రాత్రి నుండి నిజంగా మోగుతుంది.'
                : askodoxFill('On the practice night the alert would have rung {0} times. From tonight it rings for real.', [_book.practice]),
            key: const ValueKey('askodoxEyesPractice')),
      ));
    }
    out.add(SwitchListTile(
      key: const ValueKey('askodoxEyesListen'),
      contentPadding: EdgeInsets.zero,
      value: _listening,
      onChanged: _listen,
      title: Text(askodoxWords(te, 'రాత్రి అలర్ట్ ఈ ఫోన్‌లో', 'Night alert on this phone')),
      subtitle: Text(askodoxWords(te, 'గట్టిగా మోగుతుంది, కాల్ కాదు. రాత్రికి 6 సార్లు మించదు.', 'Rings loud, not a call. Never more than 6 a night.')),
    ));
    if (_book.arrivals.isEmpty && door == 0 && _alerts.isEmpty && _book.sales.isEmpty && _book.reports.isEmpty &&
        _book.opens.isEmpty) {
      out.add(Text(askodoxWords(te, 'ఇంకా కెమెరా ఫోన్ నుండి లెక్క రాలేదు.', 'No counts from the camera phone yet.'),
          key: const ValueKey('askodoxEyesEmpty')));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final body = <Widget>[];
    if (_side == '') {
      // Owner 2026-12-16: the person's OWN phone first; a phone that stays at the shop as a camera is the extra.
      body.add(Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // owner 2026-12-20: any video (shop, counter, people, unloading, rack…), not only unloading
            Text(askodoxWords(te, 'మీ ఫోన్‌తో లైవ్‌లో చూపించండి', 'Show it live with your own phone'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            AskodoxTeach(
              id: 'camera-eyes',
              te: te,
              child: Text(
                  askodoxWords(te, 'మనుషులు, వస్తువులు, కాటా ఎక్కడున్నాయో లైవ్‌లో చూసి చెప్తాను. వీడియో కూడా తీయొచ్చు: ముగించగానే ఏం జరిగిందో చెప్తాను.', 'I look live and tell where the people, the things and the scale are. You can record too: when you stop, I tell you what happened.'),
                  style: const TextStyle(fontSize: 16)),
            ),
            Text(askodoxWords(te, 'వీడియో మీ గ్యాలరీలోనే ఉంటుంది.', 'The video stays in your gallery.'), style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const ValueKey('askodoxEyesMyPhone'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: () async {
                await context.push('/pos/${widget.businessId}/unload-live?look=1');
                await _loadClips();
              },
              icon: const Icon(Icons.videocam_rounded),
              label: Text(askodoxWords(te, 'నా ఫోన్‌తో చూపిస్తాను', 'Use my phone'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            ..._clipRecords(te),
          ]),
        ),
      ));
      body.add(AskodoxEyesAsk(
        key: const ValueKey('askodoxEyesWhich'),
        te: te,
        title: askodoxWords(te, 'రోజంతా చూసే కెమెరా', 'A camera that watches all day'),
        line: askodoxWords(te, 'ఇది షాప్‌లోనే ఉంచే ఫోనా?', 'Is this the phone that stays at the shop?'),
        yesLabel: askodoxWords(te, 'అవును, ఇదే', 'Yes, this one'),
        noLabel: askodoxWords(te, 'కాదు, లెక్కలు చూస్తాను', 'No, I will see the counts'),
        yes: () => setState(() => _side = 'camera'),
        no: () {
          setState(() => _side = 'owner');
          unawaited(_sync());
        },
        chips: [
          ActionChip(
            key: const ValueKey('askodoxEyesHelperChoice'),
            avatar: const Icon(Icons.phone_android_rounded, size: 18),
            label: Text(askodoxWords(te, 'ఇది పాత ఫోన్: ఇంకో కెమెరా', 'This is an old phone: one more camera')),
            onPressed: () => setState(() => _side = 'helper'),
          ),
        ],
      ));
      body.add(Text(
          askodoxWords(te, 'ఫోటోలు, వీడియో, ముఖాలు షాప్ ఫోన్ / DVR లోనే ఉంటాయి. ASKODOX కి లెక్కలు మాత్రమే, తాళం వేసి వస్తాయి.', 'Photos, video and faces stay on the shop phone / DVR. ASKODOX only gets numbers, locked.'),
          style: TextStyle(color: AskodoxLook.muted, fontSize: 12)));
    } else if (_side == 'camera') {
      body.add(AskodoxEyesCameraPhone(businessId: widget.businessId, plan: _plan, on: widget.on, job: widget.job));
    } else if (_side == 'helper') {
      body.add(AskodoxEyesHelperPhone(onStop: () => setState(() => _side = '')));
    } else {
      body.addAll(_ownerSide(te));
    }
    if (_note.isNotEmpty) body.add(Text(_note, key: const ValueKey('askodoxEyesScreenNote')));
    return Scaffold(
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(te, 'కెమెరా', 'Camera')),
        actions: [
          if (_side == 'owner')
            IconButton(
              key: const ValueKey('askodoxEyesSync'),
              tooltip: askodoxWords(te, 'కొత్త లెక్కలు', 'New counts'),
              onPressed: _syncing ? null : _sync,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: _loading
          ? const AskodoxPageLoading()
          : RefreshIndicator(
              onRefresh: _sync,
              child: ListView(padding: const EdgeInsets.all(16), children: body),
            ),
    );
  }
}

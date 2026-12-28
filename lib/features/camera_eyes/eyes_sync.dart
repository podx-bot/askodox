import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../guide/in_app_guide.dart';
import '../pos/data/pos_repository.dart';
import '../yield/yield_math.dart';
import 'eyes_crypto.dart';
import 'eyes_fill.dart';
import 'eyes_spots.dart';
import 'eyes_store.dart';
import '../../core/i18n/app_words.dart';

// Camera eyes phase 3 B (design docs/designs/camera-eyes-3/): the owner's book is read and synced in ONE place, so the
// camera eyes page and the day close share it; the day close shows up to two camera lines (sales scale vs bills,
// drawer openings vs cash bills). They never fill the counted cash and never block the close.

/// One in-memory owner book per business, shared by every screen of this app process.
class AskodoxEyesBookStore {
  AskodoxEyesBookStore._();

  static final Map<String, AskodoxEyesBook> _books = {};
  static final Map<String, Future<bool>> _syncing = {};

  static Future<AskodoxEyesBook> load(String businessId) async =>
      _books[businessId] ??= AskodoxEyesBook.fromJson(await askodoxEyesRead(askodoxEyesBookPrefs, businessId));

  static Future<void> save(String businessId) async {
    final b = _books[businessId];
    if (b != null) await askodoxEyesWrite(askodoxEyesBookPrefs, businessId, b.toJson());
  }

  /// The shop said no to the camera trial: this phone's copy of the book goes (the saved one is removed by the caller).
  static void drop(String businessId) {
    _books.remove(businessId);
    _syncing.remove(businessId);
  }

  /// Tests only.
  @visibleForTesting
  static void forget() {
    _books.clear();
    _syncing.clear();
  }

  /// Reads new sealed boxes into the book. Returns true when a box was sealed with another key (the camera phone was
  /// paired again). Two screens asking at once share one sync.
  static Future<bool> sync(AskodoxPosRepository repo, String businessId, String keyB64) {
    final running = _syncing[businessId];
    if (running != null) return running;
    final f = _sync(repo, businessId, keyB64).whenComplete(() {
      _syncing.remove(businessId); // (a block: returning the removed future would wait on itself)
    });
    _syncing[businessId] = f;
    return f;
  }

  static Future<bool> _sync(AskodoxPosRepository repo, String businessId, String keyB64) async {
    final book = await load(businessId);
    var otherKey = false;
    var after = book.cursor;
    for (var round = 0; round < 10; round++) {
      final out = await repo.eyesBoxes(businessId, after);
      for (final b in (out['boxes'] is List ? out['boxes'] as List : const [])) {
        if (b is! Map) continue;
        final opened = await askodoxEyesOpen('${b['box']}', keyB64: keyB64, businessId: businessId);
        if (opened.payload != null) {
          book.add(opened.payload!, opened.seq);
        } else if (opened.fail == AskodoxEyesOpenFail.otherKey) {
          otherKey = true;
        }
      }
      after = int.tryParse('${out['last']}') ?? after;
      if (out['more'] != true) break;
    }
    book.cursor = after;
    await save(businessId);
    return otherKey;
  }
}

/// About how many times the cash drawer was opened on [day]: the day report when it came, else the live counts.
/// Null when the shop has no drawer spot (the owner never said yes to it).
int? askodoxEyesDrawerOn(AskodoxEyesBook book, String day) {
  final report = book.reports[day];
  final reported = report == null ? null : int.tryParse('${report['drawer'] ?? ''}');
  final live = _liveDrawer(book, day);
  if (reported == null) return live;
  if (live == null) return reported;
  return reported > live ? reported : live;
}

int? _liveDrawer(AskodoxEyesBook book, String day) {
  final cams = book.days[day];
  if (cams == null) return null;
  int? n;
  for (final row in cams.values) {
    if (row is Map && row['place'] == 'drawer') n = (n ?? 0) + (int.tryParse('${row['visits']}') ?? 0);
  }
  return n;
}

/// The drawer line, or null when there is nothing honest to say. [cashBills] null = the server does not tell yet.
String? askodoxEyesDrawerLine({required int? drawer, required int? cashBills, required String lang}) {
  if (drawer == null || drawer <= 0) return null;
  switch (lang) {
    case 'te':
      return 'కెమెరా: డ్రాయర్ సుమారు $drawer సార్లు తెరిచారు (చిల్లర, ఖర్చులు కూడా కలిపి)${cashBills == null ? '' : ' · cash bills $cashBills'}';
    case 'hi':
      return 'कैमरा: drawer लगभग $drawer बार खुला (छुट्टे, खर्चे भी मिलाकर)${cashBills == null ? '' : ' · cash bills $cashBills'}';
    default:
      return 'Camera: the drawer opened about $drawer times (change and expenses too)${cashBills == null ? '' : ' · cash bills $cashBills'}';
  }
}

/// The sales scale line for the day close (today only).
String askodoxEyesDayCloseSalesLine(AskodoxEyesSalesCard c, String lang) {
  final cam = askodoxEyesKg(c.cameraKg), bill = askodoxEyesKg(c.billKg), n = c.missing.length;
  final learn = c.mode == AskodoxEyesSalesMode.learn;
  switch (lang) {
    case 'te':
      return 'కెమెరా: ఈ రోజు కాటా $cam kg, బిల్లులు $bill kg · $n కాటాలు బిల్లులో లేవు${learn ? '. సరైనదేనా?' : ''}';
    case 'hi':
      return 'कैमरा: आज तराज़ू $cam kg, bills $bill kg · $n तौल bill में नहीं${learn ? '. सही है?' : ''}';
    default:
      return 'Camera: today the scale saw $cam kg, bills have $bill kg · $n weighings have no bill${learn ? '. Is this right?' : ''}';
  }
}

/// Today's working day for the shop's night window, India time.
String askodoxEyesTodayFor(Map<String, Object?> plan, DateTime nowUtc) {
  final night = plan['night'] is Map ? plan['night'] as Map : const {};
  final u = nowUtc.toUtc().add(const Duration(hours: 5, minutes: 30));
  final ist = DateTime(u.year, u.month, u.day, u.hour, u.minute, u.second);
  final biz = askodoxEyesBusinessDay('${night['from'] ?? '22:00'}', '${night['to'] ?? '06:00'}', ist);
  return biz?.day ?? askodoxYieldDayKey(ist);
}

/// The camera lines at the top of the day close. Shows nothing on a phone that is not paired to the camera eyes,
/// when offline, or once the day is closed.
class AskodoxEyesDayCloseLines extends ConsumerStatefulWidget {
  const AskodoxEyesDayCloseLines({super.key, required this.businessId, required this.cashBills, this.onBack});
  final String businessId;

  /// Today's cash bills from the day summary (null: an older server).
  final int? cashBills;

  /// Called after the person comes back from the camera eyes page (bills may have been made there).
  final VoidCallback? onBack;

  @override
  ConsumerState<AskodoxEyesDayCloseLines> createState() => _AskodoxEyesDayCloseLinesState();
}

class _AskodoxEyesDayCloseLinesState extends ConsumerState<AskodoxEyesDayCloseLines> {
  AskodoxEyesSalesCard? _card;
  int? _drawer;
  String _note = '';
  bool _ready = false;

  String get _lang {
    final l = Localizations.localeOf(context).languageCode;
    return l == 'te' || l == 'hi' ? l : 'en';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final id = widget.businessId;
    final key = '${(await askodoxEyesRead(askodoxEyesKeyPrefs, id))['key'] ?? ''}';
    if (key.isEmpty) return; // not paired: no camera lines at all
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      final plan = await repo.eyesPlan(id).timeout(const Duration(seconds: 6));
      await AskodoxEyesBookStore.sync(repo, id, key).timeout(const Duration(seconds: 6));
      final book = await AskodoxEyesBookStore.load(id);
      final today = askodoxEyesTodayFor(plan, DateTime.now());
      _drawer = askodoxEyesDrawerOn(book, today);
      _card = null;
      if (!book.salesOff && !book.salesAnswers.containsKey(today) && book.sales.any((s) => s.day == today)) {
        final out = await repo.eyesWeighed(id, today).timeout(const Duration(seconds: 6));
        final card = askodoxEyesSalesCardFor(
          day: today,
          sales: book.sales,
          lines: AskodoxEyesBillLine.list(out['lines']),
          closed: out['closed'] == true,
          learning: askodoxEyesSalesLearning(today, book.scaleSince, book.learnYes),
        );
        // a closed day shows no line (it is closed); a report card belongs to the camera eyes page
        if (card != null && card.mode != AskodoxEyesSalesMode.report) _card = card;
      }
    } catch (_) {
      // offline / no permission: the close goes on without camera lines
    }
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _learnAnswer(String code) async {
    final c = _card;
    if (c == null) return;
    final book = await AskodoxEyesBookStore.load(widget.businessId);
    book.salesAnswers[c.day] = code;
    await AskodoxEyesBookStore.save(widget.businessId);
    if (!mounted) return;
    final te = _lang == 'te';
    setState(() {
      _card = null;
      _note = code == 'ok'
          ? (te ? 'సరే ✓' : askodoxWordsFor('OK ✓'))
          : (te ? 'సరే, నేర్చుకుంటాను. కాటా డిస్‌ప్లే బాక్స్ కెమెరా ఫోన్‌లో చూడండి.' : askodoxWordsFor('OK, I will learn. Check the scale display box on the camera phone.'));
    });
  }

  Future<void> _show() async {
    await context.push('/pos/${widget.businessId}/camera-eyes?card=sales');
    widget.onBack?.call();
    if (mounted) await _load();
  }

  void _say(String line) =>
      unawaited(ref.read(askodoxGuideSpeakerProvider)(line, _lang).catchError((_) {}));

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();
    final lang = _lang, te = lang == 'te', hi = lang == 'hi';
    final c = _card;
    final sales = c == null ? null : askodoxEyesDayCloseSalesLine(c, lang);
    final drawer = askodoxEyesDrawerLine(drawer: _drawer, cashBills: widget.cashBills, lang: lang);
    if (sales == null && drawer == null && _note.isEmpty) return const SizedBox.shrink();
    final say = te ? 'చెప్పు' : (hi ? 'बताएँ' : 'Say it');
    Widget line(String text, Key key, List<Widget> buttons) => Container(
          key: key,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          decoration: BoxDecoration(
            color: AskodoxLook.warnStrong.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            Wrap(spacing: 4, children: [
              ...buttons,
              TextButton(onPressed: () => _say(text), child: Text(say)),
            ]),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (sales != null && c != null)
        line(
            sales,
            const Key('askodoxEyesDayCloseSales'),
            c.mode == AskodoxEyesSalesMode.learn
                ? [
                    TextButton(
                        key: const Key('askodoxEyesDayCloseSalesYes'),
                        onPressed: () => _learnAnswer('ok'),
                        child: Text(te ? 'అవును' : (hi ? 'हाँ' : 'Yes'))),
                    TextButton(
                        key: const Key('askodoxEyesDayCloseSalesNo'),
                        onPressed: () => _learnAnswer('notok'),
                        child: Text(te ? 'కాదు' : (hi ? 'नहीं' : 'No'))),
                  ]
                : [
                    TextButton(
                        key: const Key('askodoxEyesDayCloseSalesShow'),
                        onPressed: _show,
                        child: Text(te ? 'చూపించు' : (hi ? 'दिखाएँ' : 'Show'))),
                  ]),
      if (drawer != null) line(drawer, const Key('askodoxEyesDayCloseDrawer'), const []),
      if (_note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_note, key: const Key('askodoxEyesDayCloseNote'), style: TextStyle(color: AskodoxLook.muted)),
        ),
    ]);
  }
}

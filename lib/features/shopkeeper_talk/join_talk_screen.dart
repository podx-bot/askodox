import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider, askodoxAnswerTextWait, askodoxHushGuide;
import '../home/presentation/question_mic.dart';
import '../pos/data/pos_hardware.dart' show askodoxDecodeBarcodePixels, askodoxDecodeForScan;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import 'hear_all.dart';
import 'shopkeeper_talk_screen.dart' show askodoxTalkRupees;

/// A business joins ASKODOX by talking (owner 2026-12-25): no form, no question list, no cards. Only the last paper is fixed. A demo: nothing real
/// is opened. Design: docs/designs/join-talk/. `real` (owner 2026-12-26): the yes makes the shop, its owner tries it, then it opens.
class AskodoxJoinTalkScreen extends ConsumerStatefulWidget {
  const AskodoxJoinTalkScreen({super.key, this.top, this.onGoIn, this.real = false});

  /// Not the practice: the shop is really made.
  final bool real;

  /// The choice between the two demos, under the bar.
  final Widget? top;

  /// "Come in as a patient": opens this very place, a hospital with its whole way of a patient (`care`), any other in the buyer demo.
  final void Function(String talk, {required bool care})? onGoIn;

  @override
  ConsumerState<AskodoxJoinTalkScreen> createState() => _AskodoxJoinTalkScreenState();
}

/// The UPI QR on a photo, read on the phone ('' = there is none).
final askodoxUpiQrProvider = Provider<Future<String> Function(List<int>)>((ref) => (bytes) async {
      try {
        final code = await compute(askodoxDecodeBarcodePixels, await askodoxDecodeForScan(Uint8List.fromList(bytes)));
        return code != null && code.toLowerCase().startsWith('upi://') ? code : '';
      } catch (_) {
        return '';
      }
    });

class _Line {
  const _Line(this.mine, this.text, {this.paper, this.photo = false});
  final bool mine;
  final String text;
  final Map<String, Object?>? paper;
  final bool photo;
}

class _AskodoxJoinTalkScreenState extends ConsumerState<AskodoxJoinTalkScreen> {
  final _box = TextEditingController();
  final _scroll = ScrollController();
  final _lines = <_Line>[];
  Map<String, Object?> _file = const {};
  String _talk = '';
  String _code = ''; // the made shop, for its owner's own test order
  String _note = '';
  bool _busy = false;
  bool _spoke = false;
  bool _byVoice = false;
  int _visit = 0;
  Timer? _goIn;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_send('', enter: true)));
  }

  @override
  void dispose() {
    _goIn?.cancel();
    _hush();
    _box.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _hush() {
    if (_spoke) askodoxHushGuide();
    _spoke = false;
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });

  Future<void> _send(String words, {bool enter = false, bool spoken = false, bool yes = false, String photo = '', String qr = ''}) async {
    final text = words.trim();
    if (!mounted || _busy || (text.isEmpty && !enter && photo.isEmpty) || (enter && _lines.isNotEmpty)) return;
    _hush();
    final te = _te;
    final lang = Localizations.localeOf(context).languageCode;
    final visit = _visit;
    final mine = _Line(true, text, photo: photo.isNotEmpty);
    _byVoice = spoken || (_byVoice && (yes || photo.isNotEmpty));
    setState(() {
      _busy = true;
      _note = '';
      if (!enter) {
        _lines.add(mine);
        _box.clear();
      }
    });
    _toEnd();
    ApiResult<Map<String, Object?>>? result;
    try {
      result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/join-talk',
          body: {
            'talk_id': _talk,
            'text': text,
            'language': lang,
            if (enter) 'enter': true,
            if (yes) 'yes': true,
            if (photo.isNotEmpty) 'photo': photo,
            if (widget.real) 'real': true,
            if (widget.real && qr.isNotEmpty) 'qr': qr,
          },
          options: const ApiRequestOptions(timeout: Duration(seconds: 90)));
    } catch (_) {
      result = null;
    }
    if (!mounted || visit != _visit) return;
    if (result is ApiSuccess<Map<String, Object?>>) {
      final data = result.data;
      final reply = '${data['reply'] ?? ''}';
      final paper = data['paper'], file = data['file'];
      if (_byVoice && reply.isNotEmpty) {
        _spoke = true;
        try {
          await ref.read(askodoxAnswerSpeakerProvider)(askodoxAloud(data, reply), lang).timeout(askodoxAnswerTextWait);
        } catch (_) {
          // Slower than that: the words show now and the voice follows.
        }
        if (!mounted || visit != _visit) return;
      }
      setState(() {
        _busy = false;
        _talk = '${data['talk_id'] ?? _talk}';
        _code = '${data['code'] ?? ''}';
        if (file is Map) _file = file.cast<String, Object?>();
        _lines.add(_Line(false, reply, paper: paper is Map ? paper.cast<String, Object?>() : null));
      });
      _toEnd();
      // Long enough to read "your place opens now".
      if (data['go'] == true) _goIn = Timer(const Duration(milliseconds: 1500), _in);
      return;
    }
    final failure = result is ApiError<Map<String, Object?>> ? result.failure : null;
    setState(() {
      _busy = false;
      if (enter) return; // the page waits quietly for the person's own words
      _lines.remove(mine); // not heard: the words go back to the box
      if (_box.text.isEmpty) _box.text = text;
      _note = switch (failure?.statusCode) {
        403 => askodoxWords(te, 'ఈ డెమో ASKODOX స్టాఫ్, టెస్టర్లకు మాత్రమే.', 'This demo is only for ASKODOX staff and testers.'),
        404 || 409 => askodoxWords(te, 'ఈ సంభాషణ ముగిసింది. పైన "మళ్ళీ మొదలు" నొక్కండి.', 'This talk is over. Tap "Start again" at the top.'),
        422 when photo.isNotEmpty => askodoxWords(te, 'ఆ ఫోటో చదవలేకపోయాను. దగ్గరగా, వెలుతురులో ఇంకోటి తీయండి.', 'That photo could not be read. Take another one, near and in good light.'),
        _ => askodoxWords(te, 'జవాబు రాలేదు. మళ్ళీ పంపండి.', 'No answer came. Send it again.'),
      };
    });
  }

  void _in() {
    if (mounted && widget.real && _code.isNotEmpty) {
      _hush();
      unawaited(context.push('/shopkeeper-talk?code=${Uri.encodeQueryComponent(_code)}'));
      return;
    }
    if (mounted && _talk.isNotEmpty) widget.onGoIn?.call(_talk, care: _file['care'] == true);
  }

  void _again() {
    _hush();
    _goIn?.cancel();
    setState(() {
      _visit++;
      _lines.clear();
      _file = const {};
      _talk = '';
      _code = '';
      _note = '';
      _busy = false;
      _byVoice = false;
    });
    unawaited(_send('', enter: true));
  }

  /// The doctors' board, the rate list: shown once, written down from there.
  Future<void> _photo() async {
    final te = _te;
    _hush();
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const Key('askodoxJoinCamera'), title: Text(askodoxWords(te, 'ఫోటో తీస్తాను', 'Take a photo')), onTap: () => Navigator.of(context).pop('camera')),
          ListTile(key: const Key('askodoxJoinGallery'), title: Text(askodoxWords(te, 'ఫోన్‌లో ఉన్న ఫోటో', 'A photo on this phone')), onTap: () => Navigator.of(context).pop('photos')),
        ]),
      ),
    );
    if (source == null || !mounted) return;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    final qr = widget.real ? await ref.read(askodoxUpiQrProvider)(picked.first.bytes) : '';
    if (!mounted) return;
    await _send(_box.text, photo: base64Encode(picked.first.bytes), qr: qr);
  }

  void _showFile() => unawaited(showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
            child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: AskodoxJoinPaper(paper: _file, real: widget.real)),
          ),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final last = _lines.lastIndexWhere((l) => l.paper != null);
    final name = '${_file['name'] ?? ''}';
    return Scaffold(
      appBar: AskodoxAppBar(
        title: Text(name.isEmpty ? askodoxWords(te, 'ASKODOX లో చేరడం', 'Joining ASKODOX') : name),
        actions: [
          TextButton(
            key: const Key('askodoxJoinAgain'),
            onPressed: _lines.isEmpty ? null : _again,
            child: Text(askodoxWords(te, 'మళ్ళీ మొదలు', 'Start again'), style: TextStyle(color: _lines.isEmpty ? AskodoxLook.muted : AskodoxLook.accentText)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (widget.top != null) widget.top!,
          Container(
            width: double.infinity,
            color: AskodoxLook.warnBg,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(widget.real
                ? askodoxWords(te, 'మాట్లాడేది ASKODOX AI. మీ "అవును" తో షాపు తయారవుతుంది; మీరు చూసుకున్నాకే కస్టమర్లకు తెరుచుకుంటుంది.',
                    'ASKODOX\'s AI is talking. Your yes makes the shop; it opens to customers only after you have tried it.')
                : askodoxWords(te, 'డెమో: మాట్లాడేది ASKODOX AI. నిజమైన రిజిస్ట్రేషన్ కాదు.', 'Demo: ASKODOX\'s AI is talking. Not a real registration.'),
                style: TextStyle(color: AskodoxLook.warnText, fontSize: 13)),
          ),
          if (askodoxJoinCount(_file) > 0)
            TextButton(
              key: const Key('askodoxJoinWritten'),
              onPressed: _showFile,
              child: Text('${askodoxWords(te, 'ఇప్పటివరకు రాసుకున్నది', 'Written so far')} (${askodoxJoinCount(_file)})'),
            ),
          Expanded(
            child: ListView(
              key: const Key('askodoxJoinList'),
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              children: [
                for (final (i, line) in _lines.indexed) _line(line, i == last),
                if (_busy)
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                  ),
              ],
            ),
          ),
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(_note, key: const Key('askodoxJoinNote'), style: TextStyle(color: AskodoxLook.bad)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              TextButton(
                key: const Key('askodoxJoinPhoto'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 6)),
                onPressed: _busy ? null : () => unawaited(_photo()),
                child: Text(askodoxWords(te, 'ఫోటో', 'Photo')),
              ),
              Expanded(
                child: TextField(
                  key: const Key('askodoxJoinBox'),
                  controller: _box,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (words) => unawaited(_send(words)),
                  decoration: InputDecoration(hintText: askodoxWords(te, 'ఇక్కడ చెప్పండి', 'Say it here')),
                ),
              ),
              const SizedBox(width: 6),
              AskodoxQuestionMic(
                key: const Key('askodoxJoinMic'),
                lang: Localizations.localeOf(context).languageCode,
                always: true,
                followCentre: false,
                onText: (words) => unawaited(_send(words, spoken: true)),
              ),
              IconButton(
                key: const Key('askodoxJoinSend'),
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
    final called = '${paper?['customer_called'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (line.text.isNotEmpty) Text(line.text, style: TextStyle(color: AskodoxLook.text, fontSize: 16, height: 1.5)),
        AskodoxHearAll(text: line.text),
        if (paper != null) ...[
          const SizedBox(height: 10),
          AskodoxJoinPaper(paper: paper, real: widget.real),
          if (last && paper['state'] == 'open') ...[
            const SizedBox(height: 10),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxJoin',
              busy: _busy,
              onYes: () => unawaited(_send(askodoxWords(te, 'అవును', 'Yes'), yes: true)),
              onEdit: () => unawaited(_send(askodoxWords(te, 'ఇందులో కొంచెం మార్చాలి', 'I want to change something in this'))),
              onNo: () => unawaited(_send(askodoxWords(te, 'కాదు, ఇప్పుడు వద్దు', 'No, not now'))),
            ),
          ],
          if (last && paper['state'] == 'done' && paper['opened'] != true && widget.real && _code.isNotEmpty) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              key: const Key('askodoxJoinOrders'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => unawaited(context.push('/desk/${paper['shop']}')),
              child: Text(askodoxWords(te, 'వచ్చిన పరీక్ష ఆర్డర్ ఒప్పుకోండి', 'Accept the test order that came')),
            ),
          ],
          if (last && paper['state'] == 'done' && paper['opened'] != true && widget.onGoIn != null) ...[
            const SizedBox(height: 10),
            FilledButton(
              key: const Key('askodoxJoinGoIn'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _in,
              child: Text(te ? '${called.isEmpty ? 'కస్టమర్' : called}\u200cగా లోపలికి వెళ్ళి చూడండి' : askodoxFill('Go in and see it as a {0}', [called.isEmpty ? askodoxWordsFor('customer') : called]), textAlign: TextAlign.center),
            ),
          ],
        ],
      ]),
    );
  }
}

/// How many things stand in the file.
int askodoxJoinCount(Map<String, Object?> file) =>
    ['name', 'kind', 'place', 'hours'].where((k) => '${file[k] ?? ''}'.isNotEmpty).length +
    ['people', 'things', 'facts', 'answers'].fold(0, (n, k) => n + ((file[k] as List?)?.length ?? 0));

/// Everything that was written, always in the same order: the one fixed thing of this talk.
class AskodoxJoinPaper extends StatelessWidget {
  const AskodoxJoinPaper({super.key, required this.paper, this.real = false});
  final Map<String, Object?> paper;

  /// The shop is really made: the word demo has no place on it.
  final bool real;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    String of(Map<String, Object?> m, String k) => '${m[k] ?? ''}';
    int n(Map<String, Object?> m, String k) => m[k] is num ? (m[k]! as num).round() : 0;
    List<Map<String, Object?>> rows(String k) => (paper[k] as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];
    List<String> words(String k) => (paper[k] as List?)?.map((e) => '$e').toList() ?? const [];
    final strong = TextStyle(color: AskodoxLook.text, fontSize: 16, fontWeight: FontWeight.w700, height: 1.4);
    final plain = TextStyle(color: AskodoxLook.text, fontSize: 15, height: 1.4);
    final soft = TextStyle(color: AskodoxLook.muted, fontSize: 14, height: 1.4);
    Widget pair(String left, String right) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 2, child: Text(left, style: soft)),
            const SizedBox(width: 8),
            Expanded(flex: 3, child: Text(right, style: plain)),
          ]),
        );
    final done = paper['state'] == 'done';
    final open = words('open'), wishes = words('wishes');
    final fee = n(paper, 'delivery_fee');
    return Container(
      key: const Key('askodoxJoinPaper'),
      padding: const EdgeInsets.all(14),
      decoration:
          BoxDecoration(color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: done ? AskodoxLook.good : AskodoxLook.accentText, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            done
                ? (real ? askodoxWords(te, 'రిజిస్టర్ అయింది', 'Registered') : askodoxWords(te, 'రిజిస్టర్ అయింది (డెమో)', 'Registered (demo)'))
                : paper['state'] == 'open'
                    ? (real ? askodoxWords(te, 'ఇలా రిజిస్టర్ చేయనా?', 'Shall I register it like this?') : askodoxWords(te, 'ఇలా రిజిస్టర్ చేయనా? (డెమో)', 'Shall I register it like this? (demo)'))
                    : askodoxWords(te, 'ఇప్పటివరకు రాసుకున్నది', 'Written so far'),
            style: TextStyle(color: done ? AskodoxLook.good : AskodoxLook.muted, fontSize: 14, fontWeight: FontWeight.w700)),
        if (of(paper, 'name').isNotEmpty) Text(of(paper, 'name'), style: TextStyle(color: AskodoxLook.text, fontSize: 20, fontWeight: FontWeight.w800)),
        if (of(paper, 'kind').isNotEmpty || of(paper, 'place').isNotEmpty)
          Text([of(paper, 'kind'), of(paper, 'place')].where((t) => t.isNotEmpty).join('  •  '), style: soft),
        if (of(paper, 'hours').isNotEmpty) pair(askodoxWords(te, 'టైమింగ్స్', 'Hours'), of(paper, 'hours')),
        for (final p in rows('people')) ...[
          const Divider(height: 20),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(of(p, 'name'), style: strong)),
            if (n(p, 'fee') > 0) Text(askodoxTalkRupees(n(p, 'fee')), style: strong),
          ]),
          if (of(p, 'what').isNotEmpty) Text(of(p, 'what'), style: plain),
          Text(
              [
                of(p, 'days'),
                of(p, 'hours'),
                if (n(p, 'minutes') > 0) te ? 'ఒక్కొక్కరికి ${n(p, 'minutes')} నిమిషాలు' : askodoxFill('{0} minutes each', [n(p, 'minutes')]),
                if (of(p, 'room').isNotEmpty) '${askodoxWords(te, 'రూమ్', 'Room')} ${of(p, 'room')}',
                of(p, 'note'),
              ].where((t) => t.isNotEmpty).join('  •  '),
              style: soft),
        ],
        if (rows('things').isNotEmpty) const Divider(height: 20),
        for (final t in rows('things'))
          pair([of(t, 'name'), of(t, 'note')].where((w) => w.isNotEmpty).join('\n'),
              n(t, 'price') > 0 ? [askodoxTalkRupees(n(t, 'price')), of(t, 'unit')].where((w) => w.isNotEmpty).join(' / ') : askodoxWords(te, 'ధర తర్వాత', 'price later')),
        if (paper['delivery_fee'] is num && fee >= 0)
          pair(askodoxWords(te, 'ఇంటికి పంపడం', 'Home delivery'), fee == 0 ? askodoxWords(te, 'ఉచితం', 'Free') : askodoxTalkRupees(fee)),
        if (rows('facts').isNotEmpty) const Divider(height: 20),
        for (final f in rows('facts')) pair(of(f, 'label'), of(f, 'value')),
        if (rows('answers').isNotEmpty) ...[
          const Divider(height: 20),
          Text(askodoxWords(te, 'అడిగితే ఇలా చెప్తాను', 'When asked, I will say'), style: soft),
          for (final a in rows('answers')) pair(of(a, 'question'), of(a, 'answer')),
        ],
        if (rows('troubles').isNotEmpty) ...[
          const Divider(height: 20),
          Text(askodoxWords(te, 'మీ ఇబ్బందులు, ASKODOX చేసేది', 'Your troubles, and what ASKODOX does'), style: soft),
          for (final t in rows('troubles')) pair(of(t, 'trouble'), of(t, 'help').isEmpty ? askodoxWords(te, 'ఇంకా లేదు', 'Not yet') : of(t, 'help')),
        ],
        if (wishes.isNotEmpty) ...[
          const Divider(height: 20),
          Text(askodoxWords(te, 'ASKODOX లో ఇంకా లేవు. అవును అంటే మా టీమ్‌కి చెప్తాను', 'Not in ASKODOX yet. With your yes our team hears of it'), style: soft),
          for (final w in wishes) Text(w, style: plain),
        ],
        if (open.isNotEmpty) ...[
          const Divider(height: 20),
          Text(askodoxWords(te, 'ఇవి తర్వాత చెప్పినా చాలు', 'You can tell these later'), style: soft),
          for (final o in open) Text(o, style: soft),
        ],
      ]),
    );
  }
}

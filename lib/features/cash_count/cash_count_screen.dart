import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../services/media_picker.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../native_video/video_commerce.dart' show askodoxShareTextProvider;
import '../pos/data/pos_repository.dart';
import 'cash_count_logic.dart';
import 'cash_count_store.dart';
import 'cash_live_screen.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/teach_card.dart';

/// Cash count (owner 2026-12-01, design canvas "ASKODOX క్యాష్ లెక్క"): a photo of notes / coins spread out -> how many
/// of each value and the total -> fix by hand with - / + -> share the slip on WhatsApp or keep it on this phone.
/// More money? Take another photo: it is ADDED to the count. The photo is never kept.
/// Owner 2026-12-02: also a VIDEO of notes counted by hand (approximate total with a range) and a LIVE counter (one note
/// at a time in a box, like a counting machine); photos open a short "how to take it" guide (fan the notes).
class AskodoxCashCountScreen extends ConsumerStatefulWidget {
  const AskodoxCashCountScreen({super.key, this.startPhoto = ''});

  /// 'camera' / 'gallery': open straight on the photo picker (from the chat); 'video' / 'live': the video / live count.
  final String startPhoto;

  @override
  ConsumerState<AskodoxCashCountScreen> createState() => _AskodoxCashCountScreenState();
}

class _AskodoxCashCountScreenState extends ConsumerState<AskodoxCashCountScreen> {
  List<AskodoxCashLine> _lines = const [];
  List<String> _hints = const [];
  bool _reading = false;
  String _note = '';
  String _slipId = '';
  AskodoxCashVideoResult? _video;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    final first = widget.startPhoto;
    if (first == 'camera' || first == 'gallery') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fromPhoto(first);
      });
    } else if (first == 'video' || first == 'live') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) first == 'video' ? _fromVideo('cashvideo') : _live();
      });
    }
  }

  Future<void> _fromPhoto(String source) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    final photo = picked.first;
    if (photo.bytes.length > 4400000) {
      setState(() => _note = askodoxWords(te, 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.', 'That photo is too large. Use a smaller one.'));
      return;
    }
    setState(() {
      _reading = true;
      _note = '';
    });
    var note = '';
    var hints = <String>[];
    var added = <AskodoxCashLine>[];
    try {
      final out = await ref
          .read(askodoxPosRepositoryProvider)
          .cashCountRead({'data': base64Encode(photo.bytes), 'mime': photo.mimeType});
      added = askodoxCashLinesFrom(out['lines']);
      hints = [for (final h in (out['hints'] is List ? out['hints'] as List : const [])) '$h'];
      if (added.isEmpty && !hints.contains('not_money')) {
        note = askodoxWords(te, 'లెక్క చదవలేకపోయాను. నోట్లు విడివిడిగా పరిచి మళ్ళీ తీయండి.', 'Could not count that. Spread the currency notes apart and try again.');
      }
    } on AskodoxPosException catch (e) {
      note = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
          ? (askodoxWords(te, 'AI Credits అయిపోయాయి. - / + తో చేత్తో లెక్క వేయండి.', 'AI Credits are used up. Count by hand with - / +.'))
          : (askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.'));
    } catch (_) {
      note = askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.');
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      _note = note;
      _hints = hints;
      _lines = askodoxCashMerge(_lines, added);
      if (added.isNotEmpty) _slipId = '';
    });
    if (added.isNotEmpty) {
      unawaited(ref.read(askodoxGuideSpeakerProvider)(askodoxCashSpoken(_lines, te), te ? 'te' : 'en'));
    }
  }

  /// A video of notes counted by hand -> approximate total + range (the server cuts it into frames).
  Future<void> _fromVideo(String source) async {
    final te = _te;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isVideo).toList();
    if (picked.isEmpty || !mounted) return;
    final clip = picked.first;
    if (clip.bytes.length > 60 * 1024 * 1024) {
      setState(() => _note = askodoxWords(te, 'వీడియో చాలా పెద్దది. 2 నిమిషాల లోపు తీయండి, లేదా రెండు వీడియోలుగా కలపండి.', 'That video is too large. Keep it under 2 minutes, or add it as two videos.'));
      return;
    }
    setState(() {
      _reading = true;
      _note = '';
    });
    var note = '';
    var hints = <String>[];
    AskodoxCashVideoResult? result;
    try {
      final out = await ref
          .read(askodoxPosRepositoryProvider)
          .cashCountVideo({'data': base64Encode(clip.bytes), 'mime': clip.mimeType});
      result = AskodoxCashVideoResult.from(out);
      hints = [for (final h in (out['hints'] is List ? out['hints'] as List : const [])) '$h'];
      if (result.lines.isEmpty && !hints.contains('not_money') && !hints.contains('unreadable')) {
        note = askodoxWords(te, 'వీడియోలో లెక్క చదవలేకపోయాను. నోటు మూల అంకె కనిపించేలా కొంచెం నెమ్మదిగా తిప్పి మళ్ళీ తీయండి.', 'Could not count from that video. Flip a little slower so the corner number of each currency note shows, and try again.');
      }
    } on AskodoxPosException catch (e) {
      note = e.code == 'AI_CREDITS_LOW' || e.detail == 'AI_CREDITS_LOW'
          ? (askodoxWords(te, 'AI Credits అయిపోయాయి. - / + తో చేత్తో లెక్క వేయండి.', 'AI Credits are used up. Count by hand with - / +.'))
          : e.detail == 'VIDEO_TOO_LARGE'
              ? (askodoxWords(te, 'వీడియో చాలా పెద్దది. చిన్న వీడియోలుగా కలపండి.', 'That video is too large. Add it as shorter videos.'))
              : (askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.'));
    } catch (_) {
      note = askodoxWords(te, 'నెట్ సమస్య. మళ్ళీ ప్రయత్నించండి.', 'Network problem. Try again.');
    }
    if (!mounted) return;
    final added = result?.lines ?? const <AskodoxCashLine>[];
    setState(() {
      _reading = false;
      _note = note;
      _hints = [for (final h in hints) if (h != 'unclear') h];
      _lines = askodoxCashMerge(_lines, added);
      _video = added.isNotEmpty ? result : _video;
      if (added.isNotEmpty) _slipId = '';
    });
    if (added.isNotEmpty) {
      unawaited(ref.read(askodoxGuideSpeakerProvider)(
          '${askodoxWords(te, 'సుమారు', 'About')} ${askodoxCashSpoken(_lines, te)}', te ? 'te' : 'en'));
    }
  }

  /// Unread notes from the video, added as the value they most likely are (the person says yes).
  void _addUnclear() {
    final v = _video;
    if (v == null || v.unclear <= 0 || v.likelyValue <= 0) return;
    setState(() {
      _lines = askodoxCashMerge(_lines, [AskodoxCashLine(kind: 'note', value: v.likelyValue, count: v.unclear)]);
      _video = null;
      _slipId = '';
    });
  }

  Future<void> _live() async {
    final lines = await Navigator.of(context)
        .push<List<AskodoxCashLine>>(MaterialPageRoute(builder: (_) => const AskodoxCashLiveScreen()));
    if (lines == null || lines.isEmpty || !mounted) return;
    setState(() {
      _lines = askodoxCashMerge(_lines, lines);
      _slipId = '';
    });
  }

  /// "How to take the photo" first (owner 2026-12-02): fan the notes like playing cards so every corner number shows.
  Future<void> _photoGuide() async {
    final te = _te;
    final source = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            _CashPhotoHow(
              te: te,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 12),
                for (final (i, (title, body)) in [
                  te
                      ? ('పేక ముక్కల్లా విప్పండి', 'ప్రతి నోటు మూల అంకె కనిపించాలి. ఒక ఫోటోలో 20–30 నోట్లు.')
                      : ('Fan them like playing cards', 'Every note\'s corner number must show. 20-30 notes per photo.'),
                  te
                      ? ('మెట్ల లాగా టేబుల్ మీద', 'అంకెలు మాత్రమే కనిపిస్తే చాలు. 30–40 నోట్లు.')
                      : ('Step them on a table', 'Only the numbers need to show. 30-40 notes.'),
                  te
                      ? ('ఎక్కువ ఉంటే — గుత్తికి ఒక ఫోటో', 'ప్రతి ఫోటో లెక్క పాత మొత్తానికి కలుస్తుంది.')
                      : ('More money: one photo per bunch', 'Each photo is added to the total.'),
                ].indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      CircleAvatar(
                          radius: 14,
                          backgroundColor: AskodoxLook.tealTint,
                          child: Text('${i + 1}', style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w800))),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text(body, style: TextStyle(color: AskodoxLook.muted)),
                        ]),
                      ),
                    ]),
                  ),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(14)),
                  child: Text(
                      askodoxWords(te, 'కట్ట పక్క నుంచి తీసినా, నోట్లు పూర్తిగా ఒకదాని మీద ఒకటి ఉన్నా లెక్క రాదు. 100 కంటే ఎక్కువ నోట్లు అయితే వీడియో మేలు.', 'A bundle of notes photographed from the side, or notes fully on top of each other, cannot be counted. Over 100 notes: use a video.'),
                      style: TextStyle(color: AskodoxLook.warnText)),
                ),
              ]),
            ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                  child: OutlinedButton(
                      key: const Key('askodoxCashGuideGallery'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: () => Navigator.of(context).pop('gallery'),
                      child: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery')))),
              const SizedBox(width: 10),
              Expanded(
                  flex: 2,
                  child: FilledButton(
                      key: const Key('askodoxCashGuideCamera'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: () => Navigator.of(context).pop('camera'),
                      child: Text(askodoxWords(te, 'ఫోటో తీయండి', 'Take a photo')))),
            ]),
          ]),
        ),
      ),
    );
    if (source != null && mounted) await _fromPhoto(source);
  }

  Widget _mode(Key key, IconData icon, String title, String body, VoidCallback onTap, {bool main = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: AskodoxLook.cardA,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: main ? AskodoxLook.accentText : AskodoxLook.line, width: main ? 2 : 1)),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(16),
            onTap: _reading ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                CircleAvatar(
                    radius: 22,
                    backgroundColor: main ? AskodoxLook.tealTint : AskodoxLook.raised,
                    child: Icon(icon, color: AskodoxLook.accentText)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(body, style: TextStyle(color: AskodoxLook.muted, fontSize: 13.5)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );

  void _set(String kind, int value, int count) => setState(() {
        _lines = askodoxCashSet(_lines, kind, value, count < 0 ? 0 : count);
        _slipId = '';
      });

  Future<void> _addByHand() async {
    final te = _te;
    final picked = await showModalBottomSheet<AskodoxCashLine>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(askodoxWords(te, 'నోట్లు', 'Notes'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final v in askodoxCashNoteValues)
                  ActionChip(
                      key: Key('askodoxCashAdd-note-$v'),
                      label: Text(askodoxCashRupees(v * 100)),
                      onPressed: () => Navigator.of(context).pop(AskodoxCashLine(kind: 'note', value: v, count: 1))),
              ]),
              const SizedBox(height: 14),
              Text(askodoxWords(te, 'నాణేలు', 'Coins'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final v in askodoxCashCoinValues)
                  ActionChip(
                      key: Key('askodoxCashAdd-coin-$v'),
                      label: Text(askodoxCashRupees(v * 100)),
                      onPressed: () => Navigator.of(context).pop(AskodoxCashLine(kind: 'coin', value: v, count: 1))),
              ]),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _lines = askodoxCashMerge(_lines, [picked]);
      _slipId = '';
    });
  }

  Future<void> _share() async {
    final te = _te;
    final now = ref.read(askodoxCashClockProvider)();
    await ref.read(askodoxShareTextProvider)(askodoxCashSlipText(_lines, te, now), subject: askodoxWords(te, 'క్యాష్ లెక్క', 'Cash count'));
  }

  Future<void> _save() async {
    final te = _te;
    final now = ref.read(askodoxCashClockProvider)();
    final id = _slipId.isNotEmpty ? _slipId : 'c${now.microsecondsSinceEpoch}';
    await ref.read(askodoxCashSlipsProvider.notifier).save(AskodoxCashSlip(id: id, at: now.toIso8601String(), lines: _lines));
    if (!mounted) return;
    setState(() {
      _slipId = id;
      _note = askodoxWords(te, 'ఈ ఫోన్‌లో సేవ్ అయింది.', 'Saved on this phone.');
    });
  }

  Future<void> _openSaved() async {
    final te = _te;
    final slip = await showModalBottomSheet<AskodoxCashSlip>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Consumer(builder: (context, ref, _) {
        final slips = ref.watch(askodoxCashSlipsProvider);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
            child: slips.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(askodoxWords(te, 'ఇంకా ఏదీ సేవ్ చేయలేదు.', 'Nothing saved yet.'), style: TextStyle(color: AskodoxLook.muted)))
                : ListView(shrinkWrap: true, children: [
                    for (final s in slips)
                      ListTile(
                        key: Key('askodoxCashSlip-${s.id}'),
                        title: Text(askodoxCashRupees(askodoxCashTotalPaise(s.lines)),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures)),
                        subtitle: Text(
                            '${askodoxCashWhen(DateTime.tryParse(s.at) ?? DateTime(2000))} · ${askodoxCashPieces(s.lines)} ${te ? 'పీసులు' : askodoxWordsFor('pieces')}'),
                        trailing: IconButton(
                          tooltip: askodoxWords(te, 'తీసేయి', 'Remove'),
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => ref.read(askodoxCashSlipsProvider.notifier).remove(s.id),
                        ),
                        onTap: () => Navigator.of(context).pop(s),
                      ),
                  ]),
          ),
        );
      }),
    );
    if (slip == null || !mounted) return;
    setState(() {
      _lines = slip.lines;
      _slipId = slip.id;
      _hints = const [];
      _note = '';
    });
  }

  Widget _line(AskodoxCashLine l, bool te) {
    final name = '${askodoxCashRupees(l.value * 100)}${l.kind == 'coin' ? (te ? ' నాణెం' : ' coin') : ''}';
    return Container(
      key: Key('askodoxCashLine-${l.kind}-${l.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
      child: Row(children: [
        Expanded(
            child: Text(name,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures))),
        IconButton(
            key: Key('askodoxCashMinus-${l.kind}-${l.value}'),
            tooltip: askodoxWords(te, 'ఒకటి తక్కువ', 'One less'),
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: () => _set(l.kind, l.value, l.count - 1)),
        SizedBox(
            width: 40,
            child: Text('${l.count}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, fontFeatures: AskodoxLook.figures))),
        IconButton(
            key: Key('askodoxCashPlus-${l.kind}-${l.value}'),
            tooltip: askodoxWords(te, 'ఒకటి ఎక్కువ', 'One more'),
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => _set(l.kind, l.value, l.count + 1)),
        SizedBox(
            width: 86,
            child: Text(askodoxCashRupees(l.amountPaise),
                textAlign: TextAlign.right,
                style: TextStyle(color: AskodoxLook.muted, fontFeatures: AskodoxLook.figures))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final total = askodoxCashTotalPaise(_lines);
    final pieces = askodoxCashPieces(_lines);
    final hasCount = _lines.isNotEmpty;
    final saved = ref.watch(askodoxCashSlipsProvider).length;
    return Scaffold(
      key: const Key('askodoxCashCount'),
      appBar: AskodoxAppBar(
        title: Text(askodoxWords(te, 'క్యాష్ లెక్క', 'Cash count')),
        actions: [
          IconButton(
            key: const Key('askodoxCashNoteCheck'),
            tooltip: askodoxWords(te, 'నోటు చెక్', 'Currency note check'),
            onPressed: () => context.push('/me/note-check'),
            icon: const Icon(Icons.verified_outlined),
          ),
          TextButton.icon(
            key: const Key('askodoxCashSaved'),
            onPressed: _openSaved,
            icon: const Icon(Icons.history),
            label: Text(te ? 'సేవ్ ($saved)' : askodoxFill('Saved ({0})', [saved])),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: AskodoxLook.cardA,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AskodoxLook.line)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: Text(
                        hasCount
                            ? '$pieces ${te ? 'పీసులు' : askodoxWordsFor('pieces')}'
                            : (askodoxWords(te, 'ఎలా లెక్క పెడతారు? కింద ఒకటి ఎంచుకోండి.', 'How will you count? Pick one below.')),
                        style: TextStyle(color: AskodoxLook.muted)),
                  ),
                  Text(askodoxCashRupees(total),
                      key: const Key('askodoxCashTotal'),
                      style: TextStyle(
                          fontSize: 30, fontWeight: FontWeight.w900, color: AskodoxLook.accentText, fontFeatures: AskodoxLook.figures)),
                ]),
              ),
              if (_reading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(children: [
                    const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(askodoxWords(te, 'లెక్క పెడుతోంది… వీడియో అయితే ఒక నిమిషం పట్టొచ్చు.', 'Counting… a video can take a minute.'))),
                  ]),
                ),
              for (final h in _hints)
                if (askodoxCashHintText(h, te).isNotEmpty)
                  Container(
                    key: Key('askodoxCashHint-$h'),
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(14)),
                    child: Text(askodoxCashHintText(h, te)),
                  ),
              if (_video != null && hasCount && _video!.range().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                      te
                          ? 'వీడియో లెక్క సుమారు మాత్రమే: ${_video!.range()} మధ్య ఉండొచ్చు. పెద్ద మొత్తం అయితే - / + తో సరిచేయండి.'
                          : askodoxFill('A count from a video is not exact: likely {0}. For big amounts, fix it with - / +.', [_video!.range()]),
                      key: const Key('askodoxCashVideoRange'),
                      style: TextStyle(color: AskodoxLook.muted)),
                ),
              if (_video != null && _video!.unclear > 0 && _video!.likelyValue > 0)
                Container(
                  key: const Key('askodoxCashVideoUnclear'),
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(14)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                        te
                            ? '${_video!.unclear} నోట్ల అంకె కనిపించలేదు (వేగంగా తిప్పారు). రంగుని బట్టి ${askodoxCashRupees(_video!.likelyValue * 100)} లా ఉన్నాయి — కలపాలా?'
                            : askodoxFill('{0} notes could not be read (flipped fast). They look like {1} — add them?', [_video!.unclear, askodoxCashRupees(_video!.likelyValue * 100)]),
                        style: TextStyle(color: AskodoxLook.warnText)),
                    const SizedBox(height: 8),
                    Row(children: [
                      FilledButton(
                          key: const Key('askodoxCashVideoUnclearAdd'),
                          style: FilledButton.styleFrom(backgroundColor: AskodoxLook.warnStrong, foregroundColor: AskodoxLook.inkOn(AskodoxLook.warnStrong)),
                          onPressed: _addUnclear,
                          child: Text(askodoxWords(te, 'అవును, కలుపు', 'Yes, add'))),
                      const SizedBox(width: 8),
                      TextButton(
                          key: const Key('askodoxCashVideoUnclearSkip'),
                          onPressed: () => setState(() => _video = null),
                          child: Text(askodoxWords(te, 'వద్దు', 'No'))),
                    ]),
                  ]),
                ),
              if (!hasCount && !_reading) ...[
                const SizedBox(height: 14),
                _mode(const Key('askodoxCashModeVideo'), Icons.videocam_outlined, askodoxWords(te, 'వీడియో తీసి లెక్క', 'Count from a video'),
                    askodoxWords(te, 'చేతితో నోట్లు లెక్కపెడుతూ వీడియో తీయండి (2 నిమిషాల వరకు). సుమారు మొత్తం చెబుతుంది.', 'Record yourself counting cash notes by hand (up to 2 minutes). It tells you roughly how much.'),
                    () => _fromVideo('cashvideo'),
                    main: true),
                _mode(const Key('askodoxCashModeLive'), Icons.center_focus_strong_outlined,
                    askodoxWords(te, 'లైవ్ — ఒక్కొక్కటి చూపించండి', 'Live — show one at a time'),
                    askodoxWords(te, 'కెమెరా ముందు నోటు పెట్టి తీయండి. ప్రతి నోటుకు విలువ చెప్పి మొత్తం పెరుగుతుంది.', 'Hold each currency note up to the camera; it says the value and adds it.'),
                    _live),
                _mode(const Key('askodoxCashModePhoto'), Icons.photo_camera_outlined,
                    askodoxWords(te, 'ఫోటో — పేక ముక్కల్లా విప్పి', 'Photo — fanned like cards'),
                    askodoxWords(te, '100 నోట్ల వరకు. ఎలా తీయాలో ముందు చూపిస్తుంది.', 'Up to 100 notes. First it shows how to take the photo.'),
                    _photoGuide),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('askodoxCashVideoGallery'),
                    onPressed: () => _fromVideo('video'),
                    icon: const Icon(Icons.video_library_outlined),
                    label: Text(askodoxWords(te, 'గ్యాలరీ నుంచి వీడియో', 'Video from the gallery')),
                  ),
                ),
              ],
              if (_note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_note, key: const Key('askodoxCashNote'), style: TextStyle(color: AskodoxLook.accentText)),
                ),
              const SizedBox(height: 12),
              for (final l in _lines) _line(l, te),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('askodoxCashAddByHand'),
                  onPressed: _addByHand,
                  icon: const Icon(Icons.add),
                  label: Text(askodoxWords(te, 'చేత్తో కలపండి', 'Add by hand')),
                ),
              ),
              Text(
                  askodoxWords(te, 'ఫోటో / వీడియో ఎక్కడా సేవ్ అవ్వదు. నకిలీ నోటో కాదో ఫోన్ ఖాయంగా చెప్పలేదు; పెద్ద మొత్తాలకు బ్యాంక్ లెక్కే ఫైనల్.', 'The photo / video is never kept. A phone cannot confirm a fake note; for large amounts the bank\'s count is final.'),
                  style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (hasCount)
                Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('askodoxCashCamera'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: _reading ? null : () => _fromVideo('cashvideo'),
                      icon: const Icon(Icons.videocam_outlined),
                      label: Text(askodoxWords(te, 'ఇంకా — వీడియో', 'More — video')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    key: const Key('askodoxCashMoreLive'),
                    tooltip: 'Live',
                    onPressed: _reading ? null : _live,
                    icon: const Icon(Icons.center_focus_strong_outlined),
                  ),
                  const SizedBox(width: 6),
                  IconButton.outlined(
                    key: const Key('askodoxCashGallery'),
                    tooltip: askodoxWords(te, 'ఫోటో', 'Photo'),
                    onPressed: _reading ? null : _photoGuide,
                    icon: const Icon(Icons.photo_camera_outlined),
                  ),
                ]),
              if (hasCount) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          key: const Key('askodoxCashShare'),
                          onPressed: _share,
                          icon: const Icon(Icons.share_outlined),
                          label: Text(askodoxWords(te, 'వాట్సాప్', 'WhatsApp')))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: OutlinedButton.icon(
                          key: const Key('askodoxCashSave'),
                          onPressed: _save,
                          icon: const Icon(Icons.bookmark_add_outlined),
                          label: Text(askodoxWords(te, 'సేవ్', 'Save')))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: TextButton(
                          key: const Key('askodoxCashClear'),
                          onPressed: () => setState(() {
                                _lines = const [];
                                _video = null;
                                _hints = const [];
                                _note = '';
                                _slipId = '';
                              }),
                          child: Text(askodoxWords(te, 'కొత్త లెక్క', 'New count')))),
                ]),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

/// "How to take the photo", above the camera / gallery choice: after అవును or "take this card away" the choice comes alone,
/// and one line opens the words again.
class _CashPhotoHow extends StatelessWidget {
  const _CashPhotoHow({required this.te, required this.child});
  final bool te;
  final Widget child;

  static const id = 'cash-photo';

  @override
  Widget build(BuildContext context) {
    final title = askodoxWords(te, 'ఫోటో ఎలా తీయాలి', 'How to take the photo');
    return ListenableBuilder(
      listenable: AskodoxTeachBook.instance,
      builder: (context, _) => AskodoxTeachBook.instance.of(id) == AskodoxTeachState.gone
          ? TextButton(
              key: const Key('askodoxCashPhotoHow'),
              onPressed: () => AskodoxTeachBook.instance.set(id, AskodoxTeachState.open),
              child: Text(title, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)))
          : AskodoxTeach(
              id: id,
              te: te,
              title: title,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                child,
              ]),
            ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import 'eye_bar.dart' show askodoxGuideSayProvider;
import 'guide_help.dart' show askodoxGuideHelpProvider;
import 'in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import 'page_questions.dart';
import 'screen_help.dart';
import '../../core/i18n/app_words.dart';

/// What the person chose to do next on the page itself.
enum AskodoxPageHelpNext {
  /// "చూపించు": light the page's boxes / buttons.
  show,

  /// Their own question: the cursor goes to the bottom bar (the only text box).
  type,

  /// Still not clear after the explanation: say what is unclear (page_feedback.dart).
  tell,
}

/// One word of an answer appears every this long (like very fast typing; the words are already on the phone).
const askodoxTypeEvery = Duration(milliseconds: 32);

/// "ఈ పేజీ గురించి అడగండి" (owner 2026-12-16, help modes): ready questions, the answer typed out at once. Opens only when the
/// person asks for it. [here] = the page is the one under the sheet (then "show me" and "type" make sense).
Future<AskodoxPageHelpNext?> askodoxOpenPageHelp(BuildContext context,
        {required String pattern,
        required String lang,
        bool here = true,
        bool canShow = false,
        bool canTell = false,
        AskodoxPageQuestion? first}) =>
    showModalBottomSheet<AskodoxPageHelpNext>(
      context: context,
      backgroundColor: AskodoxLook.sheet,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => AskodoxPageHelpSheet(pattern: pattern, lang: lang, here: here, canShow: canShow, canTell: canTell, first: first),
    );

class AskodoxPageHelpSheet extends ConsumerStatefulWidget {
  const AskodoxPageHelpSheet(
      {super.key, required this.pattern, required this.lang, this.here = true, this.canShow = false, this.canTell = false, this.first});

  final String pattern;
  final String lang;
  final bool here;
  final bool canShow;
  final bool canTell;
  final AskodoxPageQuestion? first;

  @override
  ConsumerState<AskodoxPageHelpSheet> createState() => _AskodoxPageHelpSheetState();
}

class _AskodoxPageHelpSheetState extends ConsumerState<AskodoxPageHelpSheet> {
  late final List<AskodoxPageQuestion> _all = askodoxQuestionsFor(widget.pattern);
  AskodoxPageQuestion? _q;
  int _shown = 0;
  Timer? _typing;

  /// English sentence -> the same in the screen's language (kept on the server; English shows until it comes).
  final Map<String, String> _other = {};

  bool get _te => widget.lang == 'te';
  bool get _own => widget.lang == 'te' || widget.lang == 'en';

  String _say(String en, String te) => _te ? te : (_other[en] ?? en);

  @override
  void initState() {
    super.initState();
    if (!_own) unawaited(_translate([for (final q in _all) q.askEn]));
    final first = widget.first;
    if (first != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(first);
      });
    }
  }

  @override
  void dispose() {
    _typing?.cancel();
    askodoxHushGuide(); // a closed sheet never keeps talking
    super.dispose();
  }

  Future<void> _translate(List<String> lines) async {
    for (final en in lines) {
      if (_other.containsKey(en)) continue;
      final said = await ref.read(askodoxGuideSayProvider)(en, widget.lang);
      if (!mounted) return;
      if (said.isNotEmpty) setState(() => _other[en] = said);
    }
  }

  String _lead(AskodoxPageQuestion q) => _say(q.leadEn, q.leadTe);
  List<String> _steps(AskodoxPageQuestion q) =>
      [for (var i = 0; i < q.stepsEn.length; i++) _say(q.stepsEn[i], i < q.stepsTe.length ? q.stepsTe[i] : q.stepsEn[i])];

  int _words(AskodoxPageQuestion q) =>
      [_lead(q), ..._steps(q)].fold(0, (n, s) => n + s.split(' ').length);

  void _open(AskodoxPageQuestion q) {
    _typing?.cancel();
    askodoxHushGuide();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    setState(() {
      _q = q;
      _shown = still ? 1 << 20 : 1;
    });
    if (!still) {
      _typing = Timer.periodic(askodoxTypeEvery, (t) {
        if (!mounted || _shown >= _words(q)) {
          t.cancel();
          return;
        }
        setState(() => _shown++);
      });
    }
    if (!_own) unawaited(_translate([q.leadEn, ...q.stepsEn]));
    if (ref.read(askodoxGuideHelpProvider).voice) _hear(q);
  }

  void _hear(AskodoxPageQuestion q) => unawaited(ref
      .read(askodoxGuideSpeakerProvider)([_lead(q), ..._steps(q)].join(' '), widget.lang)
      .catchError((Object _) {}));

  void _back() {
    _typing?.cancel();
    askodoxHushGuide();
    setState(() => _q = null);
  }

  /// The first [_shown] words of the answer, line by line (the lead, then each step).
  List<String> _typed(AskodoxPageQuestion q) {
    var left = _shown;
    final out = <String>[];
    for (final line in [_lead(q), ..._steps(q)]) {
      if (left <= 0) break;
      final words = line.split(' ');
      out.add(words.take(left).join(' '));
      left -= words.length;
    }
    return out;
  }

  Widget _questions() => Column(key: const Key('askodoxPageHelpQuestions'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_say('What do you need?', 'ఏం కావాలి?'),
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        const SizedBox(height: 10),
        for (final (i, q) in _all.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: AskodoxLook.raised,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                key: Key('askodoxPageHelpQ-$i'),
                borderRadius: BorderRadius.circular(16),
                onTap: () => _open(q),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                  child: Row(children: [
                    Expanded(
                      child: Text(_say(q.askEn, q.askTe),
                          style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w600, color: AskodoxLook.text)),
                    ),
                    Icon(Icons.chevron_right_rounded, color: AskodoxLook.accentText),
                  ]),
                ),
              ),
            ),
          ),
      ]);

  Widget _answer(AskodoxPageQuestion q) {
    final lines = _typed(q);
    return Column(key: const Key('askodoxPageHelpAnswer'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
        alignment: Alignment.centerRight,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(16)),
          child: Text(_say(q.askEn, q.askTe), style: TextStyle(fontSize: 15.5, color: AskodoxLook.sheet)),
        ),
      ),
      const SizedBox(height: 14),
      // A tap shows the whole answer at once.
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _shown = 1 << 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (lines.isNotEmpty)
            Text(lines.first,
                key: const Key('askodoxPageHelpLead'),
                style: TextStyle(fontSize: 17, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          for (final (i, s) in lines.skip(1).indexed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: AskodoxLook.accentText, shape: BoxShape.circle),
                  child: Text('${i + 1}', style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.sheet)),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(s, style: TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text))),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (widget.here && widget.canShow)
          FilledButton.icon(
            key: const Key('askodoxPageHelpShow'),
            onPressed: () => Navigator.of(context).pop(AskodoxPageHelpNext.show),
            icon: const Icon(Icons.touch_app_rounded, size: 18),
            label: Text(_say('Show me', 'చూపించు')),
          ),
        OutlinedButton.icon(
          key: const Key('askodoxPageHelpHear'),
          onPressed: () => _hear(q),
          icon: const Icon(Icons.volume_up_rounded, size: 18),
          label: Text(_say('Hear it', 'వినిపించు')),
        ),
        if (widget.canTell)
          OutlinedButton.icon(
            key: const Key('askodoxPageHelpTell'),
            onPressed: () => Navigator.of(context).pop(AskodoxPageHelpNext.tell),
            icon: const Icon(Icons.mic_rounded, size: 18),
            label: Text(_say('Still not clear, I will tell you', 'ఇంకా అర్థం కాలేదు, చెప్తాను')),
          ),
        TextButton(
          key: const Key('askodoxPageHelpBack'),
          onPressed: _back,
          child: Text(_say('Another question', 'వేరే ప్రశ్న')),
        ),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final help = askodoxEyeHelpFor(widget.pattern);
    final q = _q;
    return SafeArea(
      child: ConstrainedBox(
        key: const Key('askodoxPageHelp'),
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.help_outline_rounded, color: AskodoxLook.accentText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(help == null ? '' : _say(help.titleEn, help.titleTe),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.muted)),
              ),
              IconButton(
                key: const Key('askodoxPageHelpClose'),
                tooltip: askodoxWords(_te, 'మూసేయి', 'Close'),
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: AskodoxLook.muted),
              ),
            ]),
            const SizedBox(height: 4),
            q == null ? _questions() : _answer(q),
            if (widget.here) ...[
              const SizedBox(height: 10),
              TextButton.icon(
                key: const Key('askodoxPageHelpType'),
                onPressed: () => Navigator.of(context).pop(AskodoxPageHelpNext.type),
                icon: const Icon(Icons.keyboard_rounded, size: 18),
                label: Text(_say('Type or say your own question', 'మీ సొంత ప్రశ్న రాయండి / చెప్పండి')),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

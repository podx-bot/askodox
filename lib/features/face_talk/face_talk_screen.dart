import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import '../home/application/conversation_archive.dart';
import '../home/presentation/question_mic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// Languages offered for the other person (the phone's own language is always one of the two sides).
const askodoxFaceTalkLanguages = <String, String>{
  'te': 'తెలుగు',
  'hi': 'हिंदी',
  'en': 'English',
  'ta': 'தமிழ்',
  'kn': 'ಕನ್ನಡ',
  'ml': 'മലയാളം',
  'mr': 'मराठी',
  'bn': 'বাংলা',
  'gu': 'ગુજરાતી',
  'pa': 'ਪੰਜਾਬੀ',
  'or': 'ଓଡ଼ିଆ',
  'ur': 'اردو',
};

/// One spoken line: who said it, their words, and the words said again for the other side.
class AskodoxFaceLine {
  const AskodoxFaceLine({required this.mine, required this.said, this.other = ''});
  final bool mine;
  final String said;
  final String other;
}

/// The text the chat gets when the talk ends: every line in order, then what to pull out of it (owner 2026-12-01:
/// order / money / due / time / next work, ask only what is missing, then "save?"). Any topic, any business.
String askodoxFaceTalkSummaryAsk(List<AskodoxFaceLine> lines, {required bool te}) {
  final talk = lines.map((l) => '${l.mine ? (askodoxWords(te, 'నేను', 'Me')) : (askodoxWords(te, 'ఎదుటివారు', 'The other person'))}: ${l.said}').join('\n');
  return te
      ? 'ఇప్పుడే ఫేస్ టు ఫేస్ మాట్లాడుకున్నాం. ఈ మాటల్లో తేలినవి (order, డబ్బు, అప్పు, టైం, తర్వాత చేయాల్సిన పని) '
          'చిన్న summary గా చెప్పు; లేని వివరం ఒక్కటే అడుగు; తర్వాత save చేయనా అని అడుగు.\n$talk'
      : askodoxFill('We just talked face to face. Give a short summary of what was settled (order, money, dues, time, next work); ask only for a missing detail; then ask whether to save it.\n{0}', [talk]);
}

/// Face-to-face talk (owner 2026-12-01): the phone lies between two people. The top half faces the other person
/// (turned round), the bottom half faces the owner of the phone. Each side taps their own mic and speaks their own
/// language; ASKODOX writes it and says it again in the other side's language. Starts only after both agree that
/// the words are being written down. "End" sends the whole talk to the chat for the summary.
class AskodoxFaceTalkScreen extends ConsumerStatefulWidget {
  const AskodoxFaceTalkScreen({super.key, this.other = ''});

  /// The other person's language code (from a link / the chat); empty = choose on the screen.
  final String other;

  @override
  ConsumerState<AskodoxFaceTalkScreen> createState() => _AskodoxFaceTalkScreenState();
}

class _AskodoxFaceTalkScreenState extends ConsumerState<AskodoxFaceTalkScreen> {
  final List<AskodoxFaceLine> _lines = [];
  String _other = '';
  bool _agreed = false;
  bool _busy = false;

  String get _mine {
    final code = Localizations.localeOf(context).languageCode;
    return askodoxFaceTalkLanguages.containsKey(code) ? code : 'en';
  }

  bool get _te => _mine == 'te';
  String _t(String te, String en) => _te ? te : askodoxInWords(en);

  @override
  void initState() {
    super.initState();
    _other = askodoxFaceTalkLanguages.containsKey(widget.other) ? widget.other : '';
  }

  Future<void> _heard(String text, {required bool mine}) async {
    final to = mine ? _other : _mine;
    setState(() {
      _busy = true;
      _lines.add(AskodoxFaceLine(mine: mine, said: text));
    });
    var other = text;
    if (to != (mine ? _mine : _other)) {
      try {
        final result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/in-app/face-talk/translate',
            body: {'text': text, 'to': to});
        if (result is ApiSuccess<Map<String, Object?>>) other = '${result.data['text'] ?? text}';
      } catch (_) {
        // No net: the line stays as it was said.
      }
    }
    if (!mounted) return;
    setState(() {
      _lines[_lines.length - 1] = AskodoxFaceLine(mine: mine, said: text, other: other);
      _busy = false;
    });
    unawaited(ref.read(askodoxAnswerSpeakerProvider)(other, to).catchError((_) {}));
  }

  void _end() {
    if (_lines.isEmpty) {
      context.pop();
      return;
    }
    ref.read(askodoxChatRequestProvider.notifier).state =
        AskodoxChatRequest.ask(askodoxFaceTalkSummaryAsk(_lines, te: _te));
    context.go('/');
  }

  Widget _bubble(String text, {required bool own}) => Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: own ? AskodoxLook.raised : AskodoxLook.sheet,
          border: Border.all(color: AskodoxLook.line),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(text, style: TextStyle(fontSize: 16, color: AskodoxLook.text)),
      );

  /// One half: [mine] = the phone owner's half (bottom), else the other person's half (top, turned round).
  Widget _half({required bool mine}) {
    final lang = mine ? _mine : _other;
    final shown = _lines.reversed.take(3).toList().reversed.map((l) {
      final own = l.mine == mine;
      return _bubble(own ? l.said : (l.other.isEmpty ? '…' : l.other), own: own);
    }).toList();
    return Container(
      color: mine ? AskodoxLook.bg : AskodoxLook.raised,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                  mine
                      ? _t('మీరు · ${askodoxFaceTalkLanguages[lang]}', 'You · ${askodoxFaceTalkLanguages[lang]}')
                      : '${askodoxFaceTalkLanguages[lang]}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
            ),
            if (_agreed)
              DecoratedBox(
                decoration: BoxDecoration(color: AskodoxLook.sheet, shape: BoxShape.circle),
                child: AskodoxQuestionMic(
                  key: Key(mine ? 'askodoxFaceTalkMicMine' : 'askodoxFaceTalkMicOther'),
                  lang: lang,
                  always: true,
                  followCentre: false,
                  onText: (text) => unawaited(_heard(text, mine: mine)),
                ),
              ),
          ]),
          Expanded(child: ListView(reverse: false, children: shown)),
        ],
      ),
    );
  }

  Widget _chooser() => ListView(
        key: const Key('askodoxFaceTalkChooser'),
        padding: const EdgeInsets.all(20),
        children: [
          Text(_t('ఎదుటివారి భాష ఏది?', 'Which language does the other person speak?'),
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final entry in askodoxFaceTalkLanguages.entries)
              ChoiceChip(
                key: Key('askodoxFaceTalkLang-${entry.key}'),
                label: Text(entry.value),
                selected: _other == entry.key,
                onSelected: (_) => setState(() => _other = entry.key),
              ),
          ]),
          const SizedBox(height: 24),
          Text(
              _t('ఫోన్ ఇద్దరి మధ్య పెట్టండి. పై భాగం ఎదుటివారి వైపు తిరిగి ఉంటుంది. ఒక్కొక్కరు తమ మైక్ నొక్కి మాట్లాడండి.',
                  'Put the phone between you. The top half faces the other person. Each taps their own mic and speaks.'),
              style: TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 16),
          Text(
              _t('మాటలు రాసుకుంటాం. ఇద్దరూ ఒప్పుకుంటేనే మొదలుపెట్టండి.',
                  'The words are written down. Start only when both of you agree.'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('askodoxFaceTalkAgree'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: _other.isEmpty ? null : () => setState(() => _agreed = true),
            child: Text(_t('ఇద్దరూ ఒప్పుకున్నాం · మొదలుపెట్టు', 'We both agree · Start')),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(_t('ఫేస్ టు ఫేస్', 'Face to face'))),
      body: !_agreed
          ? _chooser()
          : Column(children: [
              Expanded(child: RotatedBox(quarterTurns: 2, child: _half(mine: false))),
              Container(
                color: AskodoxLook.accentText,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(children: [
                  Icon(Icons.translate_rounded, color: AskodoxLook.sheet),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        _busy
                            ? _t('అనువాదం చేస్తోంది…', 'Translating…')
                            : _t('ASKODOX మధ్యలో · రాసుకుంటోంది', 'ASKODOX in the middle · writing it down'),
                        style: TextStyle(color: AskodoxLook.sheet, fontSize: 13)),
                  ),
                  FilledButton.tonal(
                    key: const Key('askodoxFaceTalkEnd'),
                    onPressed: _end,
                    child: Text(_t('ముగించు', 'End')),
                  ),
                ]),
              ),
              Expanded(child: _half(mine: true)),
            ]),
    );
  }
}

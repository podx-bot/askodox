import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../shared/widgets/askodox_mascot.dart';
import '../home/application/conversation_archive.dart';
import 'command_mic.dart';
import 'in_app_guide.dart';
import 'screen_help.dart';
import '../../shared/widgets/askodox_page_chat_bar.dart';
import 'guide_pages.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/ui/ui_switches.dart' show askodoxOneSetupOn;
import '../../services/in_app_assistant_service.dart' show askodoxPlaceOnTop;

/// Answers "how do I ...?" about the app, grounded on THIS screen's help and the guide list
/// (backend `/api/in-app/guide/ask`). "" when no answer came (the sheet says so honestly).
typedef AskodoxGuideAnswerer = Future<String> Function(
    String question, String screen, List<String> steps, List<String> guides, String locale);

final askodoxGuideAnswererProvider = Provider<AskodoxGuideAnswerer>((ref) => (question, screen, steps, guides, locale) async {
      final pick = ref.read(askodoxGuidePagePickProvider);
      try {
        final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/in-app/guide/ask', body: {
          'question': question,
          'screen': screen,
          'steps': steps,
          'guides': guides,
          'locale': locale,
          if (pick.offered.isNotEmpty)
            'pages': [for (final p in pick.offered) {'key': p.key, 'name': '${p.en} / ${p.te}'}],
          if (pick.shop.isNotEmpty) 'business_id': pick.shop,
          if (askodoxOneSetupOn) 'one_setup': true,
          if (askodoxPlaceOnTop) 'place_on_top': true,
        });
        if (out case ApiSuccess<Map<String, Object?>>(:final data)) {
          if (data['page'] case final Map<Object?, Object?> page) {
            pick
              ..key = '${page['key'] ?? ''}'
              ..open = page['open'] == true;
          }
          return '${data['answer'] ?? ''}'.trim();
        }
      } catch (_) {}
      return '';
    });

/// "I did not understand" (owner 2026-11-24: fewer sales executives -- the app explains itself): the same screen help
/// said again in simpler words with an example (backend `/api/in-app/guide/ask` mode `simpler`). "" = no answer.
typedef AskodoxGuideSimpler = Future<String> Function(String screen, List<String> steps, String locale);

final askodoxGuideSimplerProvider = Provider<AskodoxGuideSimpler>((ref) => (screen, steps, locale) async {
      try {
        final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/in-app/guide/ask', body: {
          'question': 'I did not understand this screen.',
          'screen': screen,
          'steps': steps,
          'guides': const <String>[],
          'locale': locale,
          'mode': 'simpler',
        });
        if (out case ApiSuccess<Map<String, Object?>>(:final data)) return '${data['answer'] ?? ''}'.trim();
      } catch (_) {}
      return '';
    });

/// Counts a guide step per page pattern (no person): understood / not_understood / simpler / shown / told.
final askodoxGuideFeedbackProvider = Provider<void Function(String path, String step)>((ref) => (path, step) {
      unawaited(ref
          .read(askodoxSignedApiProvider)
          .post<Map<String, Object?>>('/api/in-app/guide/feedback', body: {'path': path, 'step': step})
          .then((_) => null, onError: (_) => null));
    });

/// "అర్థం కాలేదు" / "not understood" typed or said into the guide's ask box.
bool askodoxSaysNotUnderstood(String text) => RegExp(
        r'అర్థం\s*కాలేదు|అర్ధం\s*కాలేదు|అర్థం\s*కావట్లేదు|తెలియట్లేదు|ardham\s*kaledu|samajh\s*nahi|समझ\s*नहीं|'
        r"(did\s*n[o']?t|do\s*n[o']?t|not)\s*(understand|get\s*it)|confus",
        caseSensitive: false)
    .hasMatch(text);

/// The ladder after "not understood": 1 = simpler words, 2 = shown on the screen (a walkthrough), 3 = say it, I do it.
int askodoxGuideNextRung(int notUnderstoodTimes, {required bool hasWalkthrough}) => switch (notUnderstoodTimes) {
      1 => 1,
      2 => hasWalkthrough ? 2 : 3,
      _ => 3,
    };

/// The guide reads out loud by default (the person may not read); the speaker button turns it off for the session.
bool askodoxGuideVoiceOn = true;

/// Walkthroughs that END on this screen (its own "show me"), never ones that only pass through it.
/// (The screen of a flow = where its last step that names a screen happens.)
List<AskodoxGuideFlow> askodoxFlowsOwnedBy(String path) => [
      for (final f in askodoxGuideFlows)
        if ((f.steps.lastWhere((s) => s.route != null, orElse: () => f.steps.first).route ?? '').split('?').first == path) f,
    ];

/// A flow the question names (its keywords or title), or null.
AskodoxGuideFlow? askodoxFlowForQuestion(String question) {
  final q = question.toLowerCase();
  final howTo = askodoxGuideFor(q);
  if (howTo != null && askodoxGuideAvailable(howTo)) return howTo;
  for (final f in askodoxGuideFlows.where(askodoxGuideAvailable)) {
    if (f.keywords.any(q.contains) || q.contains(f.titleEn.toLowerCase()) || q.contains(f.titleTe)) return f;
  }
  return null;
}

/// What the guide button opens: this screen's help, READ ALOUD, a box (and mic) to ASK the guide anything
/// about the app, "show me" walkthroughs for this screen, and every other guide.
class AskodoxGuideSheet extends ConsumerStatefulWidget {
  const AskodoxGuideSheet({super.key, required this.help, required this.path, required this.te, this.welcome = false});
  final AskodoxScreenHelp help;
  final String path;
  final bool te;
  final bool welcome;

  @override
  ConsumerState<AskodoxGuideSheet> createState() => _AskodoxGuideSheetState();
}

class _AskodoxGuideSheetState extends ConsumerState<AskodoxGuideSheet> {
  static const _device = MethodChannel('com.askodox.app/device');
  final _ask = TextEditingController();
  String? _answer;
  AskodoxGuideFlow? _answerFlow;
  bool _asking = false;
  bool _speaking = false;
  int _notUnderstood = 0;
  bool _understood = false;
  bool _tellMe = false;

  bool get _te => widget.te;

  @override
  void initState() {
    super.initState();
    if (askodoxGuideVoiceOn) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _say(_screenText()));
    }
  }

  @override
  void dispose() {
    _ask.dispose();
    if (_speaking) _device.invokeMethod<bool>('stopSpeaking').catchError((_) => null);
    super.dispose();
  }

  String _screenText() => [
        if (widget.welcome)
          askodoxWords(_te, 'ASKODOX కి స్వాగతం. ఏ పేజీలోనైనా సందేహం వస్తే గైడ్ బటన్ నొక్కండి.', 'Welcome to ASKODOX. Whenever you are unsure, press the Guide button.'),
        widget.help.title(_te),
        ...widget.help.steps(_te),
      ].join('. ');

  Future<void> _say(String text) async {
    if (!mounted) return;
    setState(() => _speaking = true);
    try {
      await ref.read(askodoxGuideSpeakerProvider)(text, _te ? 'te' : 'en');
    } catch (_) {}
    if (mounted) setState(() => _speaking = false);
  }

  Future<void> _toggleVoice() async {
    if (_speaking) {
      askodoxGuideVoiceOn = false;
      try {
        await _device.invokeMethod<bool>('stopSpeaking');
      } catch (_) {}
      if (mounted) setState(() => _speaking = false);
    } else {
      askodoxGuideVoiceOn = true;
      unawaited(_say(_answer ?? _screenText()));
    }
  }

  void _feedback(String step) => ref.read(askodoxGuideFeedbackProvider)(widget.path, step);

  void _gotIt() {
    _feedback('understood');
    setState(() => _understood = true);
  }

  /// One more "not understood": simpler words, then shown on the screen, then "say it and I do it".
  Future<void> _notClear(List<AskodoxGuideFlow> own) async {
    _feedback('not_understood');
    _notUnderstood++;
    switch (askodoxGuideNextRung(_notUnderstood, hasWalkthrough: own.isNotEmpty)) {
      case 1:
        setState(() {
          _asking = true;
          _answer = null;
          _answerFlow = null;
        });
        final simpler = await ref.read(askodoxGuideSimplerProvider)(
            widget.help.title(_te), widget.help.steps(_te), _te ? 'te' : 'en');
        if (!mounted) return;
        _feedback('simpler');
        final shown = simpler.isNotEmpty
            ? simpler
            : (askodoxWords(_te, 'సరే, ఈ పేజీలో ఏం జరుగుతుందో స్క్రీన్‌పై చూపిస్తాను — ఇంకోసారి "అర్థం కాలేదు" నొక్కండి.', 'OK, let me show it on the screen — tap "Not clear" once more.'));
        setState(() {
          _asking = false;
          _answer = shown;
        });
        if (askodoxGuideVoiceOn) unawaited(_say(shown));
      case 2:
        _feedback('shown');
        _start(own.first);
      default:
        setState(() => _tellMe = true);
        final line = askodoxWords(_te, 'ఏం చేయాలనుకుంటున్నారో నోటితో చెప్పండి — నేనే చేసి పెడతాను.', 'Just say what you want to do — I will do it for you.');
        if (askodoxGuideVoiceOn) unawaited(_say(line));
    }
  }

  Future<void> _askNow([String? spoken]) async {
    final question = (spoken ?? _ask.text).trim();
    if (question.isEmpty || _asking) return;
    if (askodoxSaysNotUnderstood(question) && question.length < 40) {
      if (spoken != null) _ask.text = spoken;
      await _notClear(askodoxFlowsOwnedBy(widget.path).where(askodoxGuideAvailable).toList());
      return;
    }
    if (spoken != null) _ask.text = spoken;
    setState(() {
      _asking = true;
      _answer = null;
      _answerFlow = askodoxFlowForQuestion(question);
    });
    final guides = [
      for (final f in askodoxGuideFlows)
        if ((f.listed || f.id.startsWith('screen_')) && askodoxGuideAvailable(f)) f.title(_te),
    ];
    final answer = await ref.read(askodoxGuideAnswererProvider)(
        question, widget.help.title(_te), widget.help.steps(_te), guides, _te ? 'te' : 'en');
    if (!mounted) return;
    final shown = answer.isNotEmpty
        ? answer
        : (_answerFlow != null
            ? (askodoxWords(_te, 'దీనికి గైడ్ ఉంది — కింద "చూపించు" నొక్కండి.', 'There is a guide for this — tap "Show me" below.'))
            : (askodoxWords(_te, 'ఇప్పుడు జవాబు రాలేదు. ASKODOX చాట్‌లో అడగండి, లేదా కింద ఉన్న గైడ్‌లు చూడండి.', 'No answer came right now. Ask in ASKODOX chat, or look at the guides below.')));
    setState(() {
      _asking = false;
      _answer = shown;
    });
    if (askodoxGuideVoiceOn) unawaited(_say(shown));
  }

  void _start(AskodoxGuideFlow flow) => Navigator.pop(context, flow);

  /// A spoken command: the ASKODOX chat takes it (opens the named page, or does the job and asks a ✓ for risky ones).
  void _command(String words) {
    if (_tellMe) _feedback('told');
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(words);
    final router = GoRouter.maybeOf(context);
    Navigator.pop(context);
    router?.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    // Only guides this release phase offers (a Phase 2 screen's walkthrough is not shown in Phase 1).
    final own = askodoxFlowsOwnedBy(widget.path).where(askodoxGuideAvailable).toList();
    final others = [for (final f in askodoxGuideFlows) if (f.listed && !own.contains(f) && askodoxGuideAvailable(f)) f];
    return SafeArea(
      child: Padding(
        key: const Key('askodoxScreenHelpSheet'),
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const AskodoxMascot(size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(askodoxWords(te, 'ఇక్కడ ఏం చేయాలి', 'What to do here'), style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF57432F)))),
                  Text(widget.help.title(te), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ]),
              ),
              IconButton(
                key: const Key('askodoxGuideSpeak'),
                tooltip: _speaking ? (askodoxWords(te, 'ముగించు', 'Stop')) : (askodoxWords(te, 'చదివి వినిపించు', 'Read aloud')),
                onPressed: _toggleVoice,
                icon: Icon(_speaking ? Icons.stop_circle_rounded : Icons.volume_up_outlined),
              ),
            ]),
            // Owner 2026-11-24: second tap = "చెప్పు" -- say a command; it is sent by itself after a short quiet and
            // the chat opens the page / does the job.
            const SizedBox(height: 10),
            AskodoxCommandMic(lang: te ? 'te' : 'en', onSend: _command),
            if (widget.welcome)
              Container(
                key: const Key('askodoxWelcomeGuide'),
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFEBD9BF)), borderRadius: BorderRadius.circular(10)),
                child: Text(
                  askodoxWords(te, 'ASKODOX కి స్వాగతం! ఏ పేజీలోనైనా సందేహం వస్తే ఎడమ వైపు ఉన్న ఈ "చెప్పు" బటన్ నొక్కండి — ఆ పేజీలో ఏం చేయాలో చెబుతుంది; పైన మైక్ నొక్కి ఏం కావాలో చెబితే అదే చేస్తుంది.', 'Welcome to ASKODOX! Whenever you are unsure on any page, press the "Tell" button on the left — it tells you what to do there; tap its mic and say what you want, and it does it.'),
                  style: const TextStyle(fontSize: 13.5, height: 1.35),
                ),
              ),
            const SizedBox(height: 12),
            for (final (i, step) in widget.help.steps(te).indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: AskodoxLook.adapt(const Color(0xFFEBD9BF)),
                    child: Text('${i + 1}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AskodoxLook.adapt(const Color(0xFF0F5E63)))),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(step, style: const TextStyle(fontSize: 14.5, height: 1.35))),
                ]),
              ),
            // Owner 2026-11-24: after the guide, "Got it" / "Not clear" -- no sales executive needed to explain.
            if (!_understood)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('askodoxGuideUnderstood'),
                      onPressed: _gotIt,
                      icon: Icon(Icons.check_circle_outline, color: AskodoxLook.adapt(const Color(0xFF29843E))),
                      label: Text(askodoxWords(te, 'అర్థమైంది', 'Got it')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('askodoxGuideNotUnderstood'),
                      style: FilledButton.styleFrom(backgroundColor: AskodoxLook.adapt(const Color(0xFFC15315)), foregroundColor: AskodoxLook.sheet),
                      onPressed: _asking ? null : () => _notClear(own),
                      icon: const Icon(Icons.help_outline),
                      label: Text(askodoxWords(te, 'అర్థం కాలేదు', 'Not clear')),
                    ),
                  ),
                ]),
              ),
            if (_tellMe)
              Container(
                key: const Key('askodoxGuideTellMe'),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFF1E9E0)), borderRadius: BorderRadius.circular(10)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(askodoxWords(te, 'ఏం చేయాలనుకుంటున్నారో చెప్పండి — నేనే చేస్తాను.', 'Say what you want to do — I will do it.'),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  AskodoxCommandMic(lang: te ? 'te' : 'en', onSend: _command, autoStart: true),
                ]),
              ),
            // Ask the guide: type or speak (owner 2026-12-12: the same Claude-style bar as every chat box).
            AskodoxPageChatBar(
              keyPrefix: 'askodoxGuideAsk',
              fieldKey: const Key('askodoxGuideAskField'),
              sendKey: const Key('askodoxGuideAskGo'),
              controller: _ask,
              lang: te ? 'te' : 'en',
              enabled: !_asking,
              clearOnSend: false,
              hint: askodoxWords(te, 'గైడ్‌ని అడగండి… ఉదా: పావు కిలో ధర ఎలా పెట్టాలి?', 'Ask the guide… e.g. how do I set a ¼ kg rate?'),
              onSend: (text) => _askNow(text),
            ),
            if (_answer != null)
              Container(
                key: const Key('askodoxGuideAnswer'),
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFEBD9BF)), borderRadius: BorderRadius.circular(10)),
                child: Text(_answer!, style: const TextStyle(fontSize: 14.5, height: 1.35)),
              ),
            if (_answerFlow != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.icon(
                  key: ValueKey('askodoxGuideAnswerFlow-${_answerFlow!.id}'),
                  onPressed: () => _start(_answerFlow!),
                  icon: const Icon(Icons.touch_app_outlined),
                  label: Text('${askodoxWords(te, 'స్క్రీన్‌పై చూపించు', 'Show me')}: ${_answerFlow!.title(te)}'),
                ),
              ),
            const SizedBox(height: 10),
            for (final flow in own.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: FilledButton.tonalIcon(
                  key: own.first == flow ? const Key('askodoxScreenHelpShowMe') : ValueKey('askodoxGuideFlow-${flow.id}'),
                  onPressed: () => _start(flow),
                  icon: const Icon(Icons.touch_app_outlined),
                  label: Text('${askodoxWords(te, 'స్క్రీన్‌పై చూపించు', 'Show me on the screen')}: ${flow.title(te)}'),
                ),
              ),
            if (others.isNotEmpty)
              ExpansionTile(
                key: const Key('askodoxGuideMore'),
                tilePadding: EdgeInsets.zero,
                title: Text(askodoxWords(te, 'ఇంకా ఏమి నేర్చుకోవాలి?', 'Learn something else')),
                children: [
                  for (final f in others)
                    ListTile(
                      key: ValueKey('askodoxGuideOther-${f.id}'),
                      dense: true,
                      leading: const Icon(Icons.play_circle_outline),
                      title: Text(f.title(te)),
                      onTap: () => _start(f),
                    ),
                ],
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => Navigator.pop(context), child: Text(askodoxWords(te, 'సరే', 'OK'))),
            ),
          ]),
        ),
      ),
    );
  }
}

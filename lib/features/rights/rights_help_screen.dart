import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../home/presentation/question_mic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/talk_lines.dart';
import '../../shared/widgets/guess_chips.dart';

/// Rights help (owner 2026-12-01): say what is happening with police / an officer, and see the law points side by
/// side -- your rights, what the officer may do, what you must do, what never to do. Answers come from the law
/// library on the server (free, no AI); every point names its act + section.
class AskodoxRightsHelpScreen extends ConsumerStatefulWidget {
  const AskodoxRightsHelpScreen({super.key, this.say = '', this.situation = ''});

  /// Words to read at once (from the chat / a link).
  final String say;

  /// A situation id to open at once.
  final String situation;

  @override
  ConsumerState<AskodoxRightsHelpScreen> createState() => _AskodoxRightsHelpScreenState();
}

class _AskodoxRightsHelpScreenState extends ConsumerState<AskodoxRightsHelpScreen> {
  final _text = TextEditingController();
  Map<String, Object?>? _card;
  List<Map<String, Object?>> _situations = const [];
  bool _busy = false;
  bool _noMatch = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String te, String en) => _te ? te : en;

  @override
  void initState() {
    super.initState();
    _text.text = widget.say;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.say.isNotEmpty || widget.situation.isNotEmpty) {
        unawaited(_ask(situation: widget.situation));
      } else {
        unawaited(_loadSituations());
      }
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  List<Map<String, Object?>> _maps(Object? list) =>
      (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];

  Future<void> _loadSituations() async {
    try {
      final result = await ref.read(apiClientProvider).get<Map<String, Object?>>('/api/rights/situations',
          options: ApiRequestOptions(query: {'language': _te ? 'te' : 'en'}));
      if (!mounted || result is! ApiSuccess<Map<String, Object?>>) return;
      setState(() => _situations = _maps(result.data['situations']));
    } catch (_) {
      // Offline: typing still works once the net is back.
    }
  }

  Future<void> _ask({String situation = ''}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref.read(apiClientProvider).post<Map<String, Object?>>('/api/rights/help',
          body: {'text': _text.text.trim(), 'language': _te ? 'te' : 'en', 'situation': situation});
      if (!mounted) return;
      if (result is ApiSuccess<Map<String, Object?>>) {
        final data = result.data;
        setState(() {
          _situations = _maps(data['situations']);
          _noMatch = data['matched'] != true;
          _card = data['matched'] == true ? data : null;
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_t(askodoxTalk('ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి.'),
            'Check the internet and try again.'))));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_t(askodoxTalk('ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి.'),
            'Check the internet and try again.'))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _speak(Map<String, Object?> side) {
    final points = _maps(side['points']).map((p) => '${p['text']}').join(' ');
    unawaited(ref.read(askodoxGuideSpeakerProvider)('${side['title']}. $points', _te ? 'te' : 'en').catchError((_) {}));
  }

  Widget _input() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_t('ఏం జరుగుతోంది? చెప్పండి లేదా రాయండి', 'What is happening? Say it or type it'),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('askodoxRightsInput'),
                    controller: _text,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                        hintText: _t('ఉదా: ట్రాఫిక్ పోలీస్ బండి ఆపి లైసెన్స్ అడిగారు', 'e.g. traffic police stopped my bike')),
                  ),
                ),
                const SizedBox(width: 8),
                AskodoxQuestionMic(
                  key: const ValueKey('askodoxRightsMic'),
                  lang: _te ? 'te' : 'en',
                  always: true,
                  followCentre: false,
                  onText: (words) {
                    _text.text = words;
                    unawaited(_ask());
                  },
                ),
              ],
            ),
            AskodoxGuessChips(box: _text, te: _te, guesses: const [
              ('ట్రాఫిక్ పోలీస్ బండి ఆపారు', 'Traffic police stopped my bike'),
              ('షాప్‌కి తనిఖీ వచ్చింది', 'An officer came to check my shop'),
              ('పోలీస్ స్టేషన్‌కి రమ్మన్నారు', 'I was asked to come to the police station'),
            ]),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                key: const ValueKey('askodoxRightsAsk'),
                onPressed: _busy ? null : () => _ask(),
                child: Text(_busy ? _t('చూస్తున్నాం...', 'Looking...') : _t('చట్టం ఏం చెబుతోంది?', 'What does the law say?')),
              ),
            ),
            if (_situations.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in _situations)
                    ActionChip(
                      key: ValueKey('askodoxRightsSituation-${s['id']}'),
                      label: Text('${s['title']}'),
                      onPressed: () => _ask(situation: '${s['id']}'),
                    ),
                ],
              ),
            ],
            if (_noMatch) ...[
              const SizedBox(height: 10),
              Text(_t('ఏ సందర్భమో తెలియలేదు. పైన ఒకటి ఎంచుకోండి.', 'Could not tell which case. Pick one above.'),
                  style: TextStyle(color: AskodoxLook.muted)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sides(Map<String, Object?> card) {
    final sides = _maps(card['sides']);
    return DefaultTabController(
      length: sides.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${card['title']}', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          TabBar(
            key: const ValueKey('askodoxRightsTabs'),
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final s in sides) Tab(text: '${s['title']}')],
          ),
          SizedBox(
            height: 360,
            child: TabBarView(
              children: [
                for (final side in sides)
                  ListView(
                    padding: const EdgeInsets.only(top: 10),
                    children: [
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: ValueKey('askodoxRightsSpeak-${side['id']}'),
                          onPressed: () => _speak(side),
                          icon: const Icon(Icons.volume_up_outlined, size: 18),
                          label: Text(_t('వినండి', 'Listen')),
                        ),
                      ),
                      for (final p in _maps(side['points']))
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${p['text']}', style: const TextStyle(fontSize: 15, height: 1.35)),
                                const SizedBox(height: 6),
                                Text('${p['law']} · ${p['section']}',
                                    style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final h in _maps(card['help']))
                ActionChip(
                  key: ValueKey('askodoxRightsCall-${h['id']}'),
                  avatar: const Icon(Icons.call_outlined, size: 18),
                  label: Text('${h['number']} · ${h['label']}'),
                  onPressed: () => unawaited(launchUrl(Uri.parse('tel:${h['number']}'))),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text('${card['note'] ?? ''}', style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(_t('హక్కుల సహాయం', 'Rights help'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _input(),
          if (card != null) ...[const SizedBox(height: 14), _sides(card)],
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../home/presentation/question_mic.dart';
import 'phone_os.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';

/// What the write page shows (pure, so tests can check it).
class AskodoxWritten {
  const AskodoxWritten({this.text = '', this.to = ''});
  final String text;
  final String to;

  factory AskodoxWritten.from(Map<String, Object?> data) =>
      AskodoxWritten(text: '${data['text'] ?? ''}'.trim(), to: '${data['to'] ?? ''}'.trim());
}

/// Write for another app (owner 2026-12-08): the ASKODOX bubble opens this page ALREADY LISTENING. The person says
/// what to write ("రాజుకి రేపు 10 గంటలకు వస్తాను అని రాయి"); ASKODOX writes the message; then ONE choice
/// (owner 2026-12-20: అవును / సరిచెయ్యి / కాదు, no ఆపు):
///  - అవును = copy and go back to the app they were in (long-press the box there -> Paste),
///  - సరిచెయ్యి = the message box opens for typing the change (or say it again on the mic),
///  - WhatsApp / SMS = that app opens with the message filled (they press Send there),
///  - కాదు = nothing is kept.
/// ASKODOX never sends anything by itself. Nothing is stored.
class AskodoxWriteForAppScreen extends ConsumerStatefulWidget {
  const AskodoxWriteForAppScreen({super.key});

  @override
  ConsumerState<AskodoxWriteForAppScreen> createState() => _WriteState();
}

class _WriteState extends ConsumerState<AskodoxWriteForAppScreen> {
  static const _device = MethodChannel('com.askodox.app/device');
  final _box = TextEditingController();
  final _boxFocus = FocusNode();
  String _to = '';
  bool _busy = false;
  bool _heard = false;

  String get _lang => Localizations.localeOf(context).languageCode;
  bool get _te => _lang == 'te';

  @override
  void dispose() {
    _box.dispose();
    _boxFocus.dispose();
    super.dispose();
  }

  Future<void> _say(String text) async {
    try {
      await ref.read(askodoxGuideSpeakerProvider)(text, _te ? 'te' : 'en');
    } catch (_) {}
  }

  Future<void> _heardWords(String words) async {
    if (words.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _heard = true;
      _box.text = words.trim(); // shown at once; replaced by the written message
    });
    try {
      final out = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/in-app/write-for-app',
          body: {'words': words.trim()});
      if (!mounted) return;
      if (out is ApiSuccess<Map<String, Object?>>) {
        final w = AskodoxWritten.from(out.data);
        if (w.text.isNotEmpty) _box.text = w.text;
        _to = w.to;
      }
    } catch (_) {
      // Offline / signed out: the spoken words stay in the box; the person can still copy them.
    }
    if (!mounted) return;
    setState(() => _busy = false);
    unawaited(_say(askodoxWords(_te, 'రాశాను. సరిగ్గా ఉంటే అవును నొక్కండి.', 'Written. Tap Yes if it is right.')));
  }

  Future<void> _copyAndBack() async {
    final text = _box.text.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(askodoxWords(_te, 'కాపీ అయింది. అక్కడ బాక్స్‌ని నొక్కి పట్టుకుని Paste నొక్కండి.', 'Copied. Long-press the box there and tap Paste.'))));
    final back = await ref.read(askodoxPhoneOsProvider.notifier).backToPrevious();
    if (!back && mounted) Navigator.of(context).maybePop();
  }

  Future<void> _share({bool sms = false}) async {
    final text = _box.text.trim();
    if (text.isEmpty) return;
    try {
      await _device.invokeMethod<bool>('shareText', <String, Object?>{
        'text': text,
        'title': 'Send',
        if (sms) 'sms': true,
        if (!sms) 'packages': const ['com.whatsapp', 'com.whatsapp.w4b'],
      });
    } catch (_) {}
  }

  void _stop() {
    _box.clear();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final ready = _heard && !_busy && _box.text.trim().isNotEmpty;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ASKODOX రాసి ఇస్తుంది', 'ASKODOX writes it'))),
      body: SafeArea(
        child: ListView(key: const Key('askodoxWriteForApp'), padding: const EdgeInsets.all(16), children: [
          Text(
              askodoxWords(te, 'ఏం రాయాలో చెప్పండి. ఉదా: "రాజుకి రేపు 10 గంటలకు వస్తాను అని రాయి". అయ్యాక మైక్ మళ్ళీ నొక్కండి.', 'Say what to write, e.g. "Tell Raju I will come at 10 tomorrow". Tap the mic again when done.'),
              style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 12),
          Center(
            child: AskodoxQuestionMic(
              key: const Key('askodoxWriteMic'),
              lang: _lang,
              followCentre: false,
              always: true,
              autoStart: true,
              onText: (t) => unawaited(_heardWords(t)),
            ),
          ),
          const SizedBox(height: 12),
          if (_to.isNotEmpty)
            Text(te ? '$_to కి' : askodoxFill('To {0}', [_to]), key: const Key('askodoxWriteTo'), style: const TextStyle(fontWeight: FontWeight.w700)),
          TextField(
            key: const Key('askodoxWriteBox'),
            controller: _box,
            focusNode: _boxFocus,
            minLines: 2,
            maxLines: 6,
            onChanged: (_) => setState(() => _heard = _box.text.trim().isNotEmpty),
            decoration: InputDecoration(
                labelText: 'Message',
                hintText: askodoxWords(te, 'ఇక్కడ రాసింది కనిపిస్తుంది. మార్చొచ్చు.', 'The message shows here. You can change it.')),
          ),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
          const SizedBox(height: 16),
          if (ready) ...[
            Text(askodoxWords(te, 'ఇలా సరిగ్గా ఉందా? కాపీ చేసి వెనక్కి వెళ్ళనా?', 'Is this right? Copy it and go back?'),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                  child: FilledButton(
                      key: const Key('askodoxWriteYes'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      onPressed: _copyAndBack,
                      child: Text(askodoxWords(te, 'అవును', 'Yes')))),
              const SizedBox(width: 8),
              // సరిచెయ్యి: the message box opens for the change (the old "No" job, so its key stays on it)
              Expanded(
                  child: KeyedSubtree(
                      key: const Key('askodoxWriteEdit'),
                      child: OutlinedButton(
                          key: const Key('askodoxWriteNo'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                          onPressed: () {
                            _boxFocus.requestFocus();
                            _box.selection = TextSelection.collapsed(offset: _box.text.length);
                          },
                          child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))))),
              const SizedBox(width: 8),
              // కాదు: nothing is kept (the old "Stop" job, so its key stays on it)
              Expanded(
                  child: OutlinedButton(
                      key: const Key('askodoxWriteStop'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      onPressed: _stop,
                      child: Text(askodoxWords(te, 'కాదు', 'No')))),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                  key: const Key('askodoxWriteWhatsApp'),
                  onPressed: () => unawaited(_share()),
                  icon: const Icon(Icons.chat_outlined),
                  label: Text(askodoxWords(te, 'WhatsApp లో పెట్టు', 'Put in WhatsApp'))),
              OutlinedButton.icon(
                  key: const Key('askodoxWriteSms'),
                  onPressed: () => unawaited(_share(sms: true)),
                  icon: const Icon(Icons.sms_outlined),
                  label: Text(askodoxWords(te, 'SMS లో పెట్టు', 'Put in SMS'))),
            ]),
          ],
          const SizedBox(height: 16),
          Text(
              askodoxWords(te, 'ASKODOX తనంతట తాను ఏదీ పంపదు. పంపు మీరే నొక్కుతారు. మీ మాటలు ఎక్కడా దాచం.', 'ASKODOX never sends anything by itself; you press Send. Your words are not kept.'),
              style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
        ]),
      ),
    );
  }
}

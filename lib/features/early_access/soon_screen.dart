import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/ui_switches.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../../shared/widgets/askodox_page_chat_bar.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import '../guide/screen_help.dart';
import '../page_feedback/page_feedback.dart';
import 'ready_for_you.dart';
import '../../core/i18n/app_words.dart';
import '../../core/share/own_copies.dart';
import '../../core/share/too_big.dart' show askodoxSayTooBig;
import '../../services/media_picker.dart' show askodoxReadWithin;

/// The route pattern of a real path from the screen-help table (`/pos/b1/dues` -> `/pos/:id/dues`); the path itself
/// when no help entry matches.
String askodoxSoonPattern(String path) {
  final clean = path.split('?').first;
  for (final key in askodoxScreenHelp.keys) {
    final re = RegExp('^${key.split('/').map((p) => p.startsWith(':') ? '[^/]+' : RegExp.escape(p)).join('/')}\$');
    if (re.hasMatch(clean)) return key;
  }
  return clean;
}

/// The 🚧 page's own first line when the AI gave none: being built -> what the page will do (its first help line) ->
/// the first question. Never only the question (tester advice 2026-12-13: "first tell me what you do").
String askodoxSoonFirstLine(String title, List<String> steps, {required bool te}) {
  final does = steps.isEmpty ? '' : steps.first.trim();
  if (te) {
    return '$title పేజీ ఇప్పుడు తయారవుతోంది, త్వరలో వస్తుంది. '
        '${does.isEmpty ? '' : 'ఈ పేజీ చేసేది: $does '}'
        'మీకు ఎలా కావాలో మీ మాటలతోనే చేస్తాం. '
        'ఈ పని మీరు ఇప్పుడు ఎలా చేస్తున్నారు? నోట్ బుక్, కాగితం, వేరే యాప్, లేక గుర్తుపెట్టుకుని?';
  }
  return 'The $title page is being built and is coming soon. '
      '${does.isEmpty ? '' : 'What it will do: $does '}'
      'We build it from what you tell us. '
      'How do you do this work today? A notebook, paper, another app, or from memory?';
}

/// EARLY ACCESS page (owner 2026-12-09): "🚧 this page is being built". ASKODOX says what the page will do, then
/// interviews the person -- how they do this work today, numbers in their words, what goes wrong, what the page must
/// do, a reference photo / video. The talk goes to the owner's page-feedback list (kind `page_wish`).
/// The eye bar's words come here (it is this page's chat room); the page also has its own box when the bar is off.
class AskodoxSoonScreen extends ConsumerStatefulWidget {
  const AskodoxSoonScreen({super.key, required this.to});

  /// The page the person wanted (path + query).
  final String to;

  @override
  ConsumerState<AskodoxSoonScreen> createState() => _AskodoxSoonScreenState();
}

class _AskodoxSoonScreenState extends ConsumerState<AskodoxSoonScreen> {
  static const _barPattern = '/soon';
  final _talk = <({bool me, String text})>[];
  final _media = <(String, List<int>)>[];
  final _box = TextEditingController();
  bool _waiting = false;
  bool _done = false;
  bool _saved = false;
  late final AskodoxPageFeedbackApi _api = ref.read(askodoxPageFeedbackApiProvider);
  String _savedLang = 'te';

  String get _lang => Localizations.maybeLocaleOf(context)?.languageCode ?? 'te';
  bool get _te => _lang == 'te';
  String get _pattern => askodoxSoonPattern(widget.to);
  AskodoxScreenHelp? get _help => askodoxScreenHelpFor(_pattern);

  String _title(bool te) => _help?.title(te) ?? (askodoxWords(te, 'ఈ పేజీ', 'This page'));

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.take(_barPattern, _onWords);
    _api; // read while the page is alive: the talk is saved on the way out too
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _savedLang = _lang;
      unawaited(_open());
    });
  }

  /// What the page will do, for the AI (all of its help lines, never cut to two).
  String get _what {
    final all = (_help?.steps(false) ?? const <String>[]).join(' ');
    return all.length > 1100 ? all.substring(0, 1100) : all;
  }

  /// Tester advice 29 / 30 / 32 (2026-12-13): "first tell me what you do and how, then I will tell". The talk opens
  /// with what the page will do + one example (the server's AI line), then the first question. No answer in 10 s =
  /// [askodoxSoonFirstLine] from the page help in the person's language.
  Future<void> _open() async {
    setState(() => _waiting = true);
    var first = '';
    try {
      final r = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/me/page-wish/turn', body: {
        'page': _pattern,
        'title': _title(false),
        'what': _what,
        'lang': _lang,
        'talk': const <Object>[],
        'said': '',
      }).timeout(const Duration(seconds: 10));
      if (r is ApiSuccess<Map<String, Object?>>) first = '${r.data['reply'] ?? ''}'.trim();
    } catch (_) {}
    if (!mounted) return;
    final te = _te;
    if (first.isEmpty) first = askodoxSoonFirstLine(_title(te), _help?.steps(te) ?? const <String>[], te: te);
    setState(() {
      _talk.add((me: false, text: first));
      _waiting = false;
    });
    unawaited(ref.read(askodoxAnswerSpeakerProvider)(first, _lang).catchError((Object _) {}));
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.release(_barPattern, _onWords);
    unawaited(_save());
    _box.dispose();
    super.dispose();
  }

  void _onWords(String words) => unawaited(_say(words));

  Future<void> _say(String words) async {
    final said = words.trim();
    if (said.isEmpty || _waiting || _done) return;
    setState(() {
      _talk.add((me: true, text: said));
      _waiting = true;
    });
    _box.clear();
    final api = ref.read(askodoxSignedApiProvider);
    var reply = '';
    var done = false;
    try {
      final r = await api.post<Map<String, Object?>>('/api/me/page-wish/turn', body: {
        'page': _pattern,
        'title': _title(false),
        'what': _what,
        'lang': _lang,
        'talk': [
          for (final t in _talk.take(_talk.length - 1)) {'who': t.me ? 'me' : 'askodox', 'text': t.text}
        ],
        'said': said,
      }).timeout(const Duration(seconds: 25));
      if (r is ApiSuccess<Map<String, Object?>>) {
        reply = '${r.data['reply'] ?? ''}'.trim();
        done = r.data['done'] == true;
      }
    } catch (_) {}
    if (!mounted) return;
    if (reply.isEmpty) {
      reply = askodoxWords(_te, 'బాగుంది, రాసుకున్నాను. ఇంకా ఏమైనా చెప్పండి.', 'Noted. Tell me anything more.');
    }
    setState(() {
      _talk.add((me: false, text: reply));
      _waiting = false;
      _done = done;
    });
    unawaited(ref.read(askodoxAnswerSpeakerProvider)(reply, _lang).catchError((Object _) {}));
    if (done) unawaited(_save());
  }

  /// The whole talk + photos go to page feedback ONCE (when it ends, or when the person leaves after saying something).
  Future<void> _save() async {
    if (_saved || !_talk.any((t) => t.me) && _media.isEmpty) return;
    _saved = true;
    final api = _api;
    final text = [for (final t in _talk) '${t.me ? 'వారు' : 'ASKODOX'}: ${t.text}'].join('\n');
    try {
      final id = await api.send(_pattern, text: text.length > 1900 ? text.substring(text.length - 1900) : text,
          lang: _savedLang, kind: 'page_wish');
      if (id == null) return;
      for (final (name, bytes) in _media) {
        await api.media(id, bytes, name);
      }
    } catch (_) {}
  }

  Future<void> _pick(bool video) async {
    if (_media.length >= 3) return;
    try {
      final picker = ImagePicker();
      final file = video
          ? await picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 30))
          : await picker.pickImage(source: ImageSource.gallery, maxWidth: 1080, maxHeight: 2400, imageQuality: 70);
      if (file == null) return;
      final bytes = video ? await askodoxReadWithin(file.path, file.length, file.readAsBytes, 8 << 20, askodoxSayTooBig) : await askodoxReadPicked(file);
      if (!mounted || bytes == null) return;
      setState(() => _media.add((file.name.isEmpty ? (video ? 'wish.mp4' : 'wish.jpg') : file.name, bytes)));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final steps = _help?.steps(te) ?? const <String>[];
    return Scaffold(
      key: const Key('askodoxSoon'),
      appBar: AskodoxAppBar(title: Text(_title(te))),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: [
            Container(
              key: const Key('askodoxSoonCard'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: AskodoxLook.cardA,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AskodoxLook.line)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.construction_rounded, size: 40, color: AskodoxLook.accentInk),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(askodoxWords(te, 'తయారవుతోంది — త్వరలో వస్తుంది', 'Being built — coming soon'),
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                ]),
                if (steps.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(askodoxWords(te, 'ఈ పేజీ చేసేది:', 'What this page will do:'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  for (final s in steps.take(3)) Text('• $s', style: const TextStyle(fontSize: 13.5)),
                ],
                const SizedBox(height: 8),
                Text(
                    askodoxWords(te, 'పేమెంట్ వాయిస్ ఇప్పుడే వాడొచ్చు. ఈ పేజీ మీకు ఎలా కావాలో కింద చెప్పండి — మాటతో, టైప్‌తో, ఫొటో / వీడియోతో.', 'Payment voice already works. Tell us below how you want this page — by voice, typing, photo or video.'),
                    style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
                // A page the interview opened for this person and they said "later" to: open it again in one tap.
                if (askodoxEarlyAccessRowFor(widget.to) case final row?) ...[
                  const SizedBox(height: 10),
                  FilledButton(
                    key: const Key('askodoxSoonOpenAgain'),
                    onPressed: () async {
                      await askodoxAnswerEarlyAccessPage(ref.read(askodoxSignedApiProvider), row['id'], 'yes');
                      if (context.mounted) context.replace(widget.to);
                    },
                    child: Text(askodoxWords(te, 'మీకోసం రెడీ చేశాం — తెరువు', 'Made ready for you — open it')),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: 12),
            for (final t in _talk)
              Align(
                alignment: t.me ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  constraints: const BoxConstraints(maxWidth: 520),
                  decoration: BoxDecoration(
                      color: t.me ? AskodoxLook.tealTint : AskodoxLook.cardA,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AskodoxLook.line)),
                  child: Text(t.text, style: const TextStyle(fontSize: 15)),
                ),
              ),
            if (_waiting) const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                  key: const Key('askodoxSoonPhoto'),
                  onPressed: () => _pick(false),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(askodoxWords(te, 'ఫొటో', 'Photo'))),
              OutlinedButton.icon(
                  key: const Key('askodoxSoonVideo'),
                  onPressed: () => _pick(true),
                  icon: const Icon(Icons.videocam_outlined),
                  label: Text(askodoxWords(te, 'వీడియో', 'Video'))),
              if (_media.isNotEmpty) Chip(label: Text(te ? '${_media.length} జత చేశారు' : askodoxFill('{0} added', [_media.length]))),
            ]),
          ]),
        ),
        if (!askodoxEyeBarOn && !_done)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              // The Claude-style chat bar (owner 2026-12-12); this chat is about this page, so no Talk.
              child: AskodoxPageChatBar(
                keyPrefix: 'askodoxSoonBar',
                fieldKey: const Key('askodoxSoonBox'),
                sendKey: const Key('askodoxSoonSend'),
                controller: _box,
                lang: te ? 'te' : 'en',
                hint: askodoxWords(te, 'మీకు ఎలా కావాలో చెప్పండి...', 'Tell us how you want it...'),
                talk: false,
                multiline: true,
                clearOnSend: false,
                onSend: (w) => unawaited(_say(w)),
              ),
            ),
          ),
      ]),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../home/presentation/question_mic.dart';
import '../../shared/widgets/askodox_page_chat_bar.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/talk_lines.dart';
import '../../core/i18n/app_words.dart';

/// The public address of a link (askodox.com proxies /c/* to the backend).
String askodoxAskLinkUrl(String token) => 'https://askodox.com/c/$token';

/// The text sent on WhatsApp / SMS with the link: the question first, then the link (no other words to tap).
String askodoxAskLinkShareText({required String ask, required String token, required bool te}) => te
    ? '$ask\nఇక్కడ జవాబు ఇవ్వండి (మాట్లాడొచ్చు / రాయొచ్చు, యాప్ అక్కర్లేదు): ${askodoxAskLinkUrl(token)}'
    : askodoxFill('{0}\nAnswer here (speak or type, no app needed): {1}', [ask, askodoxAskLinkUrl(token)]);

/// Ready replies the sender can tick, in the app language (they can type their own too).
List<String> askodoxAskLinkReadyReplies(bool te) =>
    te ? const ['అవును', 'టైం మార్చాలి', 'వద్దు'] : const ['Yes', 'Change the time', 'No'];

/// AI ask links (owner 2026-12-01): a person NOT on ASKODOX gets a link instead of a call; ASKODOX answers them
/// from the facts written here, anything else comes back to this page (and a push) for the sender to answer.
class AskodoxAskLinksScreen extends ConsumerStatefulWidget {
  const AskodoxAskLinksScreen({super.key, this.open = '', this.ask = ''});

  /// A link to open at once (from the push).
  final String open;

  /// A question to start a new link with (from the chat).
  final String ask;

  @override
  ConsumerState<AskodoxAskLinksScreen> createState() => _AskodoxAskLinksScreenState();
}

class _AskodoxAskLinksScreenState extends ConsumerState<AskodoxAskLinksScreen> {
  List<Map<String, Object?>> _links = const [];
  bool _loading = true;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String te, String en) => _te ? te : askodoxInWords(en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _load();
      if (!mounted) return;
      if (widget.ask.isNotEmpty) unawaited(_newLink(ask: widget.ask));
      final open = _links.where((l) => l['token'] == widget.open).firstOrNull;
      if (open != null) unawaited(_thread(open));
    });
  }

  void _say(String te, String en) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(_t(te, en))));
  }

  List<Map<String, Object?>> _maps(Object? list) =>
      (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];

  Future<void> _load() async {
    try {
      final result = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/ask-links');
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (result is ApiSuccess<Map<String, Object?>>) _links = _maps(result.data['links']);
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Map<String, Object?>?> _post(String path, Map<String, Object?> body) async {
    try {
      final result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(path, body: body);
      if (result is ApiSuccess<Map<String, Object?>>) {
        return (result.data['link'] as Map?)?.cast<String, Object?>();
      }
      if (result is ApiError<Map<String, Object?>>) {
        final message = result.failure.localizedMessage(_te ? 'te' : 'en');
        _say(message, message);
        return null;
      }
    } catch (_) {}
    _say(askodoxTalk('ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి.'), 'Check the internet and try again.');
    return null;
  }

  Future<void> _share(Map<String, Object?> link) async {
    final text = askodoxAskLinkShareText(ask: '${link['ask']}', token: '${link['token']}', te: _te);
    final wa = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');
    if (!await launchUrl(wa, mode: LaunchMode.externalApplication)) {
      await Clipboard.setData(ClipboardData(text: text));
      _say('లింక్ కాపీ అయింది.', 'Link copied.');
    }
  }

  Future<void> _newLink({String ask = ''}) async {
    final who = TextEditingController();
    final from = TextEditingController();
    final question = TextEditingController(text: ask);
    final facts = TextEditingController();
    final picks = askodoxAskLinkReadyReplies(_te).toSet();
    final made = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(sheet).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_t('AI లింక్ పంపండి', 'Send an AI link'), style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                  _t('ASKODOX లేని వాళ్ళకీ పనిచేస్తుంది. వాళ్ళు లింక్ తెరిచి మాట్లాడొచ్చు / రాయొచ్చు; మీరు రాసిన వివరాలతోనే AI జవాబిస్తుంది.',
                      'Works for people without ASKODOX: they open the link and speak or type; the AI answers only from what you write here.'),
                  style: TextStyle(color: AskodoxLook.muted)),
              const SizedBox(height: 12),
              TextField(
                  key: const Key('askodoxAskLinkFrom'),
                  controller: from,
                  decoration: InputDecoration(labelText: _t('మీ పేరు / షాప్ పేరు', 'Your name / shop name'))),
              const SizedBox(height: 8),
              TextField(
                  key: const Key('askodoxAskLinkTo'),
                  controller: who,
                  decoration: InputDecoration(labelText: _t('ఎవరికి (పేరు)', 'To (name)'))),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                      key: const Key('askodoxAskLinkAsk'),
                      controller: question,
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(
                          labelText: _t('ఏం అడగాలి?', 'What to ask?'),
                          hintText: _t('ఉదా: రేపు ఉదయం 10 కి సర్వీసింగ్. వస్తారా?', 'e.g. Servicing tomorrow 10 am. Will you come?'))),
                ),
                AskodoxQuestionMic(
                    key: const Key('askodoxAskLinkMic'),
                    lang: _te ? 'te' : 'en',
                    always: true,
                    followCentre: false,
                    onText: (text) => setSheet(() => question.text = text)),
              ]),
              const SizedBox(height: 8),
              TextField(
                  key: const Key('askodoxAskLinkFacts'),
                  controller: facts,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                      labelText: _t('AI చెప్పగల వివరాలు', 'Facts the AI may tell'),
                      hintText: _t('ఉదా: ధర ₹450. సాయంత్రం 4 కి కూడా ఖాళీ ఉంది.', 'e.g. Price ₹450. 4 pm is also free.'))),
              const SizedBox(height: 8),
              Text(_t('ఒక్క టచ్ జవాబులు', 'One-tap replies'), style: const TextStyle(fontWeight: FontWeight.w700)),
              Wrap(spacing: 8, children: [
                for (final reply in askodoxAskLinkReadyReplies(_te))
                  FilterChip(
                    label: Text(reply),
                    selected: picks.contains(reply),
                    onSelected: (on) => setSheet(() => on ? picks.add(reply) : picks.remove(reply)),
                  ),
              ]),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('askodoxAskLinkSend'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: () async {
                  if (from.text.trim().isEmpty || question.text.trim().length < 3) return;
                  final link = await _post('/api/me/ask-links', {
                    'owner_label': from.text.trim(),
                    'to_name': who.text.trim(),
                    'ask': question.text.trim(),
                    'facts': facts.text.trim(),
                    'choices': picks.toList(),
                    'lang': _te ? 'te' : 'en',
                  });
                  if (link != null && sheet.mounted) Navigator.of(sheet).pop(link);
                },
                child: Text(_t('లింక్ చేసి WhatsApp లో పంపు', 'Make link and send on WhatsApp')),
              ),
            ]),
          ),
        ),
      ),
    );
    if (made == null || !mounted) return;
    await _share(made);
    await _load();
  }

  Future<void> _thread(Map<String, Object?> start) async {
    var link = start;
    final box = TextEditingController();
    final seen = await _post('/api/me/ask-links/${start['token']}/seen', const {});
    if (seen != null) link = seen;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          final turns = _maps(link['turns']);
          return Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(sheet).viewInsets.bottom + 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${link['to_name'] ?? ''}'.isEmpty ? '${link['ask']}' : '${link['to_name']} · ${link['ask']}',
                  style: Theme.of(sheet).textTheme.titleMedium),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.45),
                child: ListView(shrinkWrap: true, children: [
                  if (turns.isEmpty)
                    Text(_t('ఇంకా జవాబు రాలేదు.', 'No reply yet.'), style: TextStyle(color: AskodoxLook.muted)),
                  for (final turn in turns)
                    Align(
                      alignment: turn['who'] == 'person' ? Alignment.centerLeft : Alignment.centerRight,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: turn['who'] == 'person' ? AskodoxLook.raised : AskodoxLook.sheet,
                          border: Border.all(color: AskodoxLook.line),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                            '${switch (turn['who']) { 'person' => link['to_name'] ?? '', 'ai' => 'AI', _ => _t('మీరు', 'You') }}: ${turn['text']}'),
                      ),
                    ),
                ]),
              ),
              if (link['open'] == true) ...[
                // The Claude-style chat bar (owner 2026-12-12); the answer goes to a person, so no Talk.
                AskodoxPageChatBar(
                  keyPrefix: 'askodoxAskLinkBar',
                  fieldKey: const Key('askodoxAskLinkReply'),
                  sendKey: const Key('askodoxAskLinkReplySend'),
                  controller: box,
                  lang: _te ? 'te' : 'en',
                  hint: _t('మీ జవాబు (వాళ్ళ పేజీలో కనిపిస్తుంది)', 'Your answer (shows on their page)'),
                  talk: false,
                  clearOnSend: false,
                  onSend: (words) async {
                    final next = await _post('/api/me/ask-links/${link['token']}/say', {'text': words.trim()});
                    if (next != null) setSheet(() => link = next);
                    box.clear();
                  },
                ),
                Row(children: [
                  TextButton.icon(
                      onPressed: () => unawaited(_share(link)),
                      icon: const Icon(Icons.share_rounded),
                      label: Text(_t('మళ్ళీ పంపు', 'Send again'))),
                  const Spacer(),
                  TextButton(
                      key: const Key('askodoxAskLinkClose'),
                      onPressed: () async {
                        final next = await _post('/api/me/ask-links/${link['token']}/close', const {});
                        if (next != null) setSheet(() => link = next);
                      },
                      child: Text(_t('లింక్ మూసేయి', 'Close link'))),
                ]),
              ],
            ]),
          );
        },
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(_t('AI లింక్స్', 'AI links'))),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('askodoxAskLinkNew'),
        onPressed: () => unawaited(_newLink()),
        icon: const Icon(Icons.add_link_rounded),
        label: Text(_t('కొత్త లింక్', 'New link')),
      ),
      body: _loading
          ? const AskodoxPageLoading()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                Text(
                    _t('కాల్ బదులు లింక్: ఎవరికైనా పంపండి. వాళ్ళ ప్రశ్నలకు మీరు రాసిన వివరాలతో AI జవాబిస్తుంది; తెలియనివి మీకు వస్తాయి.',
                        'A link instead of a call: send it to anyone. The AI answers from your facts; anything else comes to you.'),
                    style: TextStyle(color: AskodoxLook.muted)),
                const SizedBox(height: 12),
                if (_links.isEmpty)
                  Text(_t('ఇంకా లింక్స్ లేవు.', 'No links yet.'), key: const Key('askodoxAskLinksEmpty')),
                for (final link in _links)
                  Card(
                    key: Key('askodoxAskLink-${link['token']}'),
                    child: ListTile(
                      onTap: () => unawaited(_thread(link)),
                      leading: Icon(link['new'] == true ? Icons.mark_chat_unread_rounded : Icons.link_rounded,
                          color: AskodoxLook.accentText),
                      title: Text('${link['to_name'] ?? ''}'.isEmpty ? '${link['ask']}' : '${link['to_name']}'),
                      subtitle: Text(
                          _maps(link['turns']).isEmpty
                              ? '${link['ask']}'
                              : '${_maps(link['turns']).last['text']}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      trailing: link['open'] == true ? null : Text(_t('ముగిసింది', 'Closed')),
                    ),
                  ),
              ]),
            ),
    );
  }
}

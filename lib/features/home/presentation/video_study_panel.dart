import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/backend_providers.dart';
import '../data/askodox_video_service.dart';
import '../../../shared/widgets/askodox_page_chat_bar.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/i18n/app_words.dart';

String _pick(String lang, String en, String te, String hi) => switch (lang) { 'te' => te, 'hi' => hi, _ => en };

/// ASKODOX Video Study for ONE video (a YouTube result or the customer's own
/// upload): eligibility (hard length cap) -> study on request -> fact sheet
/// with the basis of every value -> grounded Q&A with timestamps -> external
/// market comparison (always labelled external) -> the existing request /
/// order flow, carrying what the video offers.
class AskodoxVideoStudyPanel extends ConsumerStatefulWidget {
  const AskodoxVideoStudyPanel({
    super.key,
    required this.videoRef,
    this.durationSeconds,
    this.lang = 'en',
    this.onFollow,
    this.onJump,
    this.initial,
  });

  /// `yt_<id>` / `up_<sha>`; null = this video cannot be studied.
  final String? videoRef;
  final int? durationSeconds;
  final String lang;

  /// A next step in the SAME conversation (enquiry, similar nearby, offer).
  final void Function(String ask)? onFollow;

  /// Jump the player to a timestamp (seconds).
  final void Function(int seconds)? onJump;

  /// A study the caller already has (an upload studied with its attachment).
  final AskodoxVideoStudy? initial;

  @override
  ConsumerState<AskodoxVideoStudyPanel> createState() => _AskodoxVideoStudyPanelState();
}

class _AskodoxVideoStudyPanelState extends ConsumerState<AskodoxVideoStudyPanel> {
  AskodoxVideoStudy? _study;
  bool _busy = false;
  bool _asking = false;
  final _answers = <(String, AskodoxVideoAnswer)>[];
  final _uploaderNote = <int, String>{};
  final _uploaderBusy = <int>{};
  Map<String, Object?>? _market;
  bool _marketBusy = false;
  final _question = TextEditingController();

  String get lang => widget.lang;
  bool get _tooLong => (widget.durationSeconds ?? 0) > askodoxVideoStudyMaxSeconds;

  @override
  void initState() {
    super.initState();
    _study = widget.initial;
    if (_study == null && widget.videoRef != null && !_tooLong) _loadStatus();
  }

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    final status = await ref.read(askodoxVideoServiceProvider).studyStatus(widget.videoRef!, language: lang);
    if (mounted && status != null) setState(() => _study = status);
  }

  Future<void> _runStudy() async {
    setState(() => _busy = true);
    final study = await ref.read(askodoxVideoServiceProvider).study(widget.videoRef!, language: lang);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _study = study ??
          AskodoxVideoStudy(ref: widget.videoRef!, status: 'unavailable',
              message: _pick(lang, 'Video content analysis unavailable.', askodoxTalk('వీడియో కంటెంట్ విశ్లేషణ అందుబాటులో లేదు.'),
                  'इस वीडियो की जाँच अभी नहीं हो सकती।'));
    });
  }

  Future<void> _ask(String question) async {
    final q = question.trim();
    if (q.isEmpty || _asking) return;
    setState(() => _asking = true);
    _question.clear();
    final answer = await ref.read(askodoxVideoServiceProvider).ask(widget.videoRef!, q, language: lang);
    if (!mounted) return;
    setState(() {
      _asking = false;
      _answers.add((
        q,
        answer ??
            AskodoxVideoAnswer(found: false, answer: _pick(lang, 'Could not get an answer right now.',
                askodoxTalk('ఇప్పుడు సమాధానం రాలేదు.'), 'अभी जवाब नहीं मिला।'))
      ));
    });
  }

  /// The study did not answer: the question goes to the uploader in-app (never a phone number).
  Future<void> _askUploader(int index, String question) async {
    if (_uploaderBusy.contains(index)) return;
    final session = ref.read(authSessionProvider);
    if (session.user == null) {
      // A snackbar, not a note: the button stays so the viewer can ask again after signing in.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_pick(lang,
          askodoxSaid('Sign in to ask the uploader.'), 'వీడియో యజమానిని అడగడానికి సైన్ ఇన్ చేయండి.',
          'वीडियो मालिक से पूछने के लिए साइन इन करें।'))));
      return;
    }
    setState(() {
      _uploaderBusy.add(index);
    });
    final sent = await ref.read(askodoxVideoServiceProvider).askUploader(widget.videoRef!, question,
        authToken: session.tokenPlaceholder);
    if (!mounted) return;
    setState(() {
      _uploaderBusy.remove(index);
      _uploaderNote[index] = sent == null
          ? _pick(lang, 'Could not send now. Try again later.', askodoxTalk('ఇప్పుడు పంపలేకపోయాం. మళ్ళీ ప్రయత్నించండి.'),
              'अभी नहीं भेज सके। बाद में फिर कोशिश करें।')
          : sent.answered
              ? (sent.reply ?? '')
              : _pick(lang, askodoxSaid("Sent to the video's owner. You will get a notification when they reply."),
                  'వీడియో యజమానికి పంపాం. వాళ్ళు జవాబు ఇచ్చినప్పుడు నోటీసు వస్తుంది.',
                  'वीडियो मालिक को भेज दिया। जवाब आने पर सूचना मिलेगी।');
    });
  }

  Future<void> _loadMarket() async {
    setState(() => _marketBusy = true);
    final market = await ref.read(askodoxVideoServiceProvider).market(widget.videoRef!, language: lang);
    if (!mounted) return;
    setState(() {
      _marketBusy = false;
      _market = market ?? const {};
    });
  }

  String _basisLabel(String basis) => switch (basis) {
        'confirmed_from_video' => _pick(lang, askodoxSaid('Confirmed from video'), 'వీడియోలో కనిపించింది', 'वीडियो में दिखा'),
        'externally_verified' => _pick(lang, askodoxSaid('Externally verified'), 'బయట సరిచూశాం', 'बाहर से जाँचा गया'),
        'not_confirmed' => _pick(lang, askodoxSaid('Not confirmed'), 'సరిచూడలేదు', 'पक्का नहीं'),
        _ => _pick(lang, askodoxSaid('Seller claim'), 'అమ్మేవాళ్ళ మాట', 'बेचने वाले का दावा'),
      };

  Color _basisColor(String basis) =>
      basis == 'confirmed_from_video' ? AskodoxLook.adapt(const Color(0xFF298444)) : AskodoxLook.adapt(const Color(0xFFAE6113));

  Widget _timestamp(String key, String ts) => ActionChip(
        key: ValueKey(key),
        visualDensity: VisualDensity.compact,
        avatar: const Icon(Icons.play_arrow_rounded, size: 16),
        label: Text(ts),
        onPressed: widget.onJump == null
            ? null
            : () {
                final seconds = askodoxTimestampSeconds(ts);
                if (seconds != null) widget.onJump!(seconds);
              },
      );

  void _follow(String ask) => widget.onFollow?.call(ask);

  @override
  Widget build(BuildContext context) {
    if (widget.videoRef == null && widget.initial == null) return const SizedBox.shrink();
    if (_tooLong || (_study != null && _study!.reason == 'too_long')) {
      return _note(const Key('askodoxVideoStudyTooLong'), Icons.timer_outlined,
          _study?.message.isNotEmpty == true
              ? _study!.message
              : _pick(lang, askodoxSaid('For now, ASKODOX Video Study works for videos up to 3 minutes.'),
                  'ASKODOX వీడియో స్టడీ ఇప్పుడు 3 నిమిషాల వరకు ఉన్న వీడియోలకే పనిచేస్తుంది.',
                  'ASKODOX वीडियो स्टडी अभी 3 मिनट तक के वीडियो के लिए उपलब्ध है।'));
    }
    final study = _study;
    // Nothing until the backend says the video is studyable (an external
    // video, or a failed status call, never shows a Study button).
    if (study == null) return const SizedBox.shrink();
    if (!study.ready && study.status == 'none' && study.eligible) {
      return Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonalIcon(
          key: const Key('askodoxVideoStudyButton'),
          onPressed: _busy || widget.videoRef == null ? null : _runStudy,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.auto_awesome_motion_rounded),
          label: Text(_busy
              ? _pick(lang, askodoxSaid('ASKODOX is studying the video…'), 'ASKODOX వీడియో చూస్తోంది…',
                  'ASKODOX वीडियो देख रहा है…')
              : _pick(lang, askodoxSaid('Study this video with ASKODOX'), 'ASKODOX, ఈ వీడియో చూసి చెప్పు',
                  'इस वीडियो को ASKODOX से समझें')),
        ),
      );
    }
    if (!study.ready) {
      return _note(const Key('askodoxVideoStudyUnavailable'), Icons.visibility_off_outlined,
          study.message.isNotEmpty
              ? study.message
              : _pick(lang, 'Video content analysis unavailable.', askodoxTalk('వీడియో కంటెంట్ విశ్లేషణ అందుబాటులో లేదు.'),
                  'इस वीडियो की जाँच अभी नहीं हो सकती।'));
    }
    final context0 = study.contextLine();
    return Column(key: const Key('askodoxVideoStudy'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        key: const Key('askodoxVideoFactSheet'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AskodoxLook.adapt(const Color(0xFFEBD9BF)),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AskodoxLook.adapt(const Color(0xFFEBD9BF))),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_pick(lang, askodoxSaid('FROM THE VIDEO'), 'వీడియోలో ఉన్నది', 'वीडियो में'),
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: .6,
                  color: AskodoxLook.adapt(const Color(0xFF2B1A0B)))),
          if (study.summary.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(study.summary, style: const TextStyle(height: 1.35)),
          ],
          const SizedBox(height: 6),
          for (final f in study.facts)
            Padding(
              key: ValueKey('askodoxVideoFact-${f.key}'),
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 6, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text('${f.label}: ', style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(f.value),
                Text(_basisLabel(f.basis),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _basisColor(f.basis))),
                if (f.timestamp.isNotEmpty) _timestamp('askodoxVideoTs-${f.key}', f.timestamp),
              ]),
            ),
          if (study.missing.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '${_pick(lang, 'Not confirmed in the video', 'వీడియోలో స్పష్టంగా లేదు', 'वीडियो में साफ़ नहीं')}: '
              '${study.missing.join(', ')}',
              key: const Key('askodoxVideoMissing'),
              style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF57432F))),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 10),
      Text(_pick(lang, askodoxSaid('Ask ASKODOX about this video'), 'ఈ వీడియో గురించి ASKODOXని అడగండి',
              'इस वीडियो के बारे में ASKODOX से पूछें'),
          style: const TextStyle(fontWeight: FontWeight.w900)),
      const SizedBox(height: 4),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final (i, q) in study.suggestedQuestions.indexed)
          ActionChip(
            key: ValueKey('askodoxVideoQ-$i'),
            visualDensity: VisualDensity.compact,
            label: Text(q),
            onPressed: _asking ? null : () => _ask(q),
          ),
      ]),
      for (final (i, (q, a)) in _answers.indexed)
        Container(
          key: ValueKey('askodoxVideoAnswer-$i'),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: a.found ? AskodoxLook.sheet : AskodoxLook.adapt(const Color(0xFFF7ECDA)),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AskodoxLook.adapt(const Color(0xFFEBD9BF))),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(q, style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.adapt(const Color(0xFF2B1A0B)))),
            const SizedBox(height: 4),
            Text(a.answer, style: const TextStyle(height: 1.35)),
            if (a.timestamps.isNotEmpty)
              Wrap(spacing: 6, children: [
                for (final t in a.timestamps) _timestamp('askodoxVideoAnswerTs-$i-$t', t),
              ]),
            if (a.askUploader && (widget.videoRef ?? '').startsWith('nv_')) ...[
              const SizedBox(height: 6),
              if (_uploaderNote[i] != null)
                Text(_uploaderNote[i]!, key: ValueKey('askodoxAskUploaderNote-$i'),
                    style: const TextStyle(height: 1.35))
              else
                OutlinedButton.icon(
                  key: ValueKey('askodoxAskUploader-$i'),
                  onPressed: _uploaderBusy.contains(i) ? null : () => _askUploader(i, q),
                  icon: const Icon(Icons.chat_bubble_outline, size: 18),
                  label: Text(_pick(lang, askodoxSaid('Ask the uploader in ASKODOX'), 'ASKODOXలో వీడియో యజమానిని అడగండి',
                      'ASKODOX में वीडियो मालिक से पूछें')),
                ),
            ],
          ]),
        ),
      const SizedBox(height: 6),
      // Owner 2026-12-12: the same Claude-style bar as every chat box; the mic (and the centre Ask) records INTO this
      // video's Q&A.
      AskodoxPageChatBar(
        keyPrefix: 'askodoxVideoAsk',
        fieldKey: const Key('askodoxVideoAskField'),
        sendKey: const Key('askodoxVideoAskSend'),
        controller: _question,
        lang: lang,
        enabled: !_asking,
        talk: false,
        clearOnSend: false,
        followCentre: true,
        hint: _pick(lang, askodoxSaid('Ask about this video…'), 'ఈ వీడియో గురించి అడగండి…', 'इस वीडियो के बारे में पूछें…'),
        onSend: (words) => unawaited(_ask(words)),
      ),
      const SizedBox(height: 10),
      if (_market == null)
        OutlinedButton.icon(
          key: const Key('askodoxVideoMarket'),
          onPressed: _marketBusy ? null : _loadMarket,
          icon: _marketBusy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.query_stats_rounded, size: 18),
          label: Text(_pick(lang, askodoxSaid('Compare with market'), 'మార్కెట్ ధరతో పోల్చు', 'बाज़ार से तुलना करें')),
        )
      else
        _marketSection(_market!),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (id, label, ask) in [
          ('interested', _pick(lang, askodoxSaid("I'm interested -- enquire"), 'నచ్చింది, వివరాలు అడుగు', 'पसंद आया -- जानकारी माँगें'),
           _pick(lang, askodoxSaid("I'm interested in {0}. Send an enquiry to the seller.", [context0]),
               '$context0 పై నాకు ఆసక్తి ఉంది. అమ్మేవారిని అడగండి.', '$context0 में मेरी रुचि है। विक्रेता को पूछताछ भेजें।')),
          ('offer', _pick(lang, askodoxSaid('Make an offer'), 'ఆఫర్ ఇవ్వండి', 'ऑफ़र दें'),
           _pick(lang, askodoxSaid('I want to make an offer for {0}', [context0]), '$context0 కోసం నేను ఆఫర్ ఇవ్వాలనుకుంటున్నాను',
               'मुझे $context0 के लिए ऑफ़र देना है')),
          ('similar', _pick(lang, askodoxSaid('Find similar nearby'), 'దగ్గరలో ఇలాంటివి', 'पास में ऐसे ही'),
           _pick(lang, askodoxSaid('{0} near me', [study.subject.isEmpty ? context0 : study.subject]),
               'దగ్గరలో ${study.subject.isEmpty ? context0 : study.subject}', 'पास में ${study.subject.isEmpty ? context0 : study.subject}')),
          ('lower', _pick(lang, askodoxSaid('Find lower price'), 'తక్కువ ధరలో', 'कम कीमत में'),
           _pick(lang, askodoxSaid('{0} lower price', [study.subject.isEmpty ? context0 : study.subject]),
               'తక్కువ ధరలో ${study.subject.isEmpty ? context0 : study.subject}', 'कम कीमत में ${study.subject.isEmpty ? context0 : study.subject}')),
          ('deals', _pick(lang, askodoxSaid('Show deals'), 'డీల్స్', 'डील्स'),
           '${study.subject.isEmpty ? context0 : study.subject} offers'),
        ])
          ActionChip(
            key: ValueKey('askodoxVideoAction-$id'),
            label: Text(label),
            onPressed: widget.onFollow == null ? null : () => _follow(ask),
          ),
        ActionChip(
          key: const ValueKey('askodoxVideoAction-share'),
          avatar: const Icon(Icons.share_outlined, size: 16),
          label: Text(_pick(lang, askodoxSaid('Share'), 'షేర్', 'शेयर')),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: '$context0 · via ASKODOX'));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(_pick(lang, askodoxSaid('Copied -- paste it anywhere to share.'),
                      'కాపీ అయింది -- ఎక్కడైనా పేస్ట్ చేసి షేర్ చేయండి.', 'कॉपी हुआ -- कहीं भी पेस्ट करके शेयर करें।'))));
            }
          },
        ),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          _pick(lang, askodoxSaid('Contact details are shared only after the seller accepts your request.'),
              'అమ్మేవాళ్ళు మీ రిక్వెస్ట్ ఒప్పుకున్నాకే కాంటాక్ట్ వివరాలు కనిపిస్తాయి.',
              'बेचने वाला आपकी रिक्वेस्ट मान ले, तभी उसकी संपर्क जानकारी दिखती है।'),
          style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF57432F))),
        ),
      ),
    ]);
  }

  String _money(Object? value) {
    if (value is! num) return '';
    final v = value.toDouble();
    if (v >= 100000) return '₹${(v / 100000).toStringAsFixed(v % 100000 == 0 ? 0 : 1)} lakh';
    return '₹${v.toStringAsFixed(0)}';
  }

  Widget _marketSection(Map<String, Object?> data) {
    final market = data['market'] is Map ? Map<String, Object?>.from(data['market'] as Map) : const <String, Object?>{};
    final video = data['video_facts'] is Map ? Map<String, Object?>.from(data['video_facts'] as Map) : const <String, Object?>{};
    final asking = video['asking_price'] is Map ? Map<String, Object?>.from(video['asking_price'] as Map) : null;
    final prices = market['prices'] is Map ? Map<String, Object?>.from(market['prices'] as Map) : null;
    final negotiation =
        market['negotiation'] is Map ? Map<String, Object?>.from(market['negotiation'] as Map) : null;
    final rows = [for (final r in (market['rows'] as List? ?? const [])) if (r is Map) Map<String, Object?>.from(r)];
    final factors = [for (final f in (market['factors'] as List? ?? const [])) '$f'];
    return Container(
      key: const Key('askodoxVideoMarketSection'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AskodoxLook.adapt(const Color(0xFFF0ECE1)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AskodoxLook.adapt(const Color(0xFF906E19))),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (asking != null)
          Text(
            '${_pick(lang, 'In the video (seller claim)', 'వీడియోలో (అమ్మేవాళ్ళ మాట)', 'वीडियो में (बेचने वाले का दावा)')}: '
            '${asking['text']}',
            key: const Key('askodoxVideoMarketAsking'),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        const SizedBox(height: 6),
        Text('${market['label'] ?? ''}'.toUpperCase(),
            key: const Key('askodoxVideoMarketLabel'),
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11.5, letterSpacing: .5,
                color: AskodoxLook.adapt(const Color(0xFF906C23)))),
        if (prices != null)
          Text(
            '${_pick(lang, 'Comparable asking prices', 'ఇలాంటి వాటి ధరలు', 'ऐसी चीज़ों की कीमतें')} (${prices['count']}): '
            '${_money(prices['min'])} – ${_money(prices['max'])} · '
            '${_pick(lang, 'median', 'మధ్యస్థం', 'बीच की कीमत')} ${_money(prices['median'])} '
            '${_pick(lang, '(page prices, not verified)', '(పేజీ ధరలు, సరిచూడలేదు)', '(पेज पर लिखी कीमतें, जाँची नहीं गईं)')}',
            key: const Key('askodoxVideoMarketRange'),
          )
        else
          Text(_pick(lang, askodoxSaid('No comparable prices found right now.'), 'ఇలాంటి వాటి ధరలు ఇప్పుడు దొరకలేదు.',
              'ऐसी चीज़ों की कीमतें अभी नहीं मिलीं।')),
        if (negotiation != null)
          Text(
            '${_pick(lang, 'Possible negotiation range', 'ఎంతవరకు బేరం (అంచనా)', 'मोलभाव कहाँ तक हो सकता है (अंदाज़ा)')}: '
            '${_money(negotiation['low'])} – ${_money(negotiation['high'])} · ${negotiation['note'] ?? ''}',
            key: const Key('askodoxVideoMarketNegotiation'),
          ),
        for (final (i, r) in rows.take(5).indexed)
          Padding(
            key: ValueKey('askodoxVideoMarketRow-$i'),
            padding: const EdgeInsets.only(top: 4),
            child: Text('• ${r['title'] ?? ''}${r['price'] is num ? ' — ${_money(r['price'])}' : ''}',
                maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        if (factors.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                '${_pick(lang, 'Price depends on', 'ధర వీటిని బట్టి', 'कीमत इन बातों पर निर्भर है')}: ${factors.join(', ')}',
                style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF57432F)))),
          ),
      ]),
    );
  }

  Widget _note(Key key, IconData icon, String text) => Container(
        key: key,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFFFF6E8)), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(icon, size: 18, color: AskodoxLook.adapt(const Color(0xFF57432F))),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: AskodoxLook.adapt(const Color(0xFF453525))))),
        ]),
      );
}

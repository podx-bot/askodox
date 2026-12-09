import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../home/presentation/question_mic.dart';
import '../pos/data/pos_repository.dart';
import 'call_engine.dart';
import 'call_order_panel.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

/// ASKODOX calls page (owner 2026-12-01): call any ASKODOX user by number (internet call, no phone bill), recent
/// calls, and "when I can't pick up, ASKODOX AI answers" with the person's own note.
class AskodoxCallsScreen extends ConsumerStatefulWidget {
  const AskodoxCallsScreen({super.key, this.to = ''});

  final String to;

  @override
  ConsumerState<AskodoxCallsScreen> createState() => _AskodoxCallsScreenState();
}

class _AskodoxCallsScreenState extends ConsumerState<AskodoxCallsScreen> {
  final _number = TextEditingController();
  final _note = TextEditingController();
  final _label = TextEditingController();
  String _mode = 'me';
  List<Map<String, Object?>> _recent = const [];

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String te, String en) => _te ? te : en;

  @override
  void initState() {
    super.initState();
    _number.text = widget.to;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _number.dispose();
    _note.dispose();
    _label.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(askodoxSignedApiProvider);
    try {
      final recent = await api.get<Map<String, Object?>>('/api/calls/recent');
      final prefs = await api.get<Map<String, Object?>>('/api/me/call-settings');
      if (!mounted) return;
      setState(() {
        if (recent is ApiSuccess<Map<String, Object?>>) {
          _recent = [
            for (final c in (recent.data['calls'] as List? ?? const [])) if (c is Map) c.cast<String, Object?>()
          ];
        }
        if (prefs is ApiSuccess<Map<String, Object?>>) {
          final s = (prefs.data['settings'] as Map? ?? const {}).cast<String, Object?>();
          _mode = s['mode'] == 'answer' ? 'answer' : 'me';
          _note.text = '${s['ai_note'] ?? ''}';
          _label.text = '${s['label'] ?? ''}';
        }
      });
    } catch (_) {}
  }

  Future<void> _saveSettings() async {
    final result = await ref.read(askodoxSignedApiProvider).put<Map<String, Object?>>('/api/me/call-settings',
        body: {'mode': _mode, 'ai_answer': _mode == 'answer', 'ai_note': _note.text.trim(), 'label': _label.text.trim()});
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(result is ApiSuccess ? _t('సేవ్ అయింది', 'Saved') : _t('సేవ్ కాలేదు', 'Could not save'))));
  }

  void _call() {
    final digits = _number.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10) return;
    unawaited(context.push('/call/new?to=$digits'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(_t('ASKODOX కాల్స్', 'ASKODOX calls'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(_t('ASKODOX ఉన్న ఎవరికైనా internet ద్వారా కాల్ చేయండి. ఫోన్ బిల్ పడదు.',
              'Call anyone on ASKODOX over the internet. No phone bill.'),
              style: const TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                key: const Key('askodoxCallNumber'),
                controller: _number,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: _t('ఫోన్ నంబర్', 'Phone number')),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: const Key('askodoxCallStart'),
              onPressed: _call,
              icon: const Icon(Icons.call_rounded),
              label: Text(_t('కాల్', 'Call')),
            ),
          ]),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(_t('నా కాల్ మోడ్', 'My call mode'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                // Owner 2026-12-02: the person called picks ONE mode; the caller never chooses anything.
                for (final (id, te, en, teSub, enSub) in const [
                  ('me', 'నేనే ఎత్తుతా', 'I pick up', 'కాల్ రింగ్ అవుతుంది. ఎత్తకపోతే మిస్డ్ కాల్.',
                      'The call rings. Not picked up = a missed call.'),
                  ('answer', 'ASKODOX Answer', 'ASKODOX Answer',
                      'రింగ్ అవ్వదు. ASKODOX Answer వెంటనే ఎత్తి, కాల్ ఎక్కడ నుంచి వచ్చిందో (షాపు / ఐటమ్ / ఆర్డర్ / బిల్లు) ఆ వివరాలతో జవాబిస్తుంది.',
                      'Nothing rings. ASKODOX Answer picks up at once and answers from where the call came (shop / item / order / bill).'),
                ])
                  Card(
                    key: Key('askodoxCallMode-$id'),
                    color: _mode == id ? AskodoxLook.raised : null,
                    child: ListTile(
                      key: id == 'answer' ? const Key('askodoxCallAiAnswer') : null,
                      leading: Icon(_mode == id ? Icons.radio_button_checked : Icons.radio_button_off,
                          color: AskodoxLook.accentText),
                      title: Text(_t(te, en)),
                      subtitle: Text(_t(teSub, enSub)),
                      onTap: () => setState(() => _mode = id),
                    ),
                  ),
                TextField(
                    key: const Key('askodoxCallLabel'),
                    controller: _label,
                    decoration: InputDecoration(labelText: _t('కాల్‌లో కనిపించే పేరు', 'Name shown on calls'))),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('askodoxCallAiNote'),
                  controller: _note,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                      labelText: _t('ASKODOX Answer కి అదనంగా (ఐచ్ఛికం)', 'Extra for ASKODOX Answer (optional)'),
                      helperText: _t('షాపు, ఐటమ్స్, ఆర్డర్లు, బిల్లుల వివరాలు అది తనే తీసుకుంటుంది.',
                          'It already takes your shop, items, orders and bills by itself.'),
                      hintText: _t('ఉదా: సాయంత్రం 6 వరకు busy. Orders WhatsApp లో పంపండి. షాప్ 9-9.',
                          'e.g. Busy till 6 pm. Send orders on WhatsApp. Shop open 9-9.')),
                ),
                const SizedBox(height: 8),
                FilledButton(
                    key: const Key('askodoxCallSaveSettings'),
                    onPressed: () => unawaited(_saveSettings()),
                    child: Text(_t('సేవ్', 'Save'))),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          Text(_t('ఇటీవలి కాల్స్', 'Recent calls'), style: Theme.of(context).textTheme.titleMedium),
          if (_recent.isEmpty) Text(_t('ఇంకా కాల్స్ లేవు.', 'No calls yet.')),
          for (final call in _recent)
            ListTile(
              key: Key('askodoxCallRecent-${call['id']}'),
              leading: Icon(call['side'] == 'caller' ? Icons.call_made_rounded : Icons.call_received_rounded,
                  color: AskodoxLook.accentText),
              title: Text('${call['peer']}'),
              subtitle: Text([
                askodoxCallStateText('${call['state']}',
                    te: _te, caller: call['side'] == 'caller', reason: '${call['end_reason'] ?? ''}'),
                if ('${call['about_label'] ?? ''}'.isNotEmpty) '${call['about_label']}',
              ].join(' · ')),
              // The owner reads what ASKODOX Answer said (and answers what it could not) in that talk.
              trailing: call['side'] == 'callee' && '${call['ai_token'] ?? ''}'.isNotEmpty
                  ? const Icon(Icons.forum_outlined, color: AskodoxLook.accentText)
                  : null,
              onTap: call['side'] == 'callee' && '${call['ai_token'] ?? ''}'.isNotEmpty
                  ? () => unawaited(context.push('/ask-links?open=${call['ai_token']}'))
                  : null,
            ),
        ]),
      ),
    );
  }
}

/// One call on screen: ringing / talking / over, and ASKODOX AI answering for a busy person.
class AskodoxCallScreen extends ConsumerStatefulWidget {
  const AskodoxCallScreen(
      {super.key,
      this.callId = '',
      this.to = '',
      this.business = '',
      this.about = 'shop',
      this.ref = '',
      this.order = '',
      this.who = 'shop'});

  /// A call from an order (owner 2026-12-02): `who` shop / delivery (the server decides who is reached).
  final String order;
  final String who;

  /// A shop to call (owner 2026-12-02) and what on it: shop / item / order / delivery / payment / dues.
  final String business;
  final String about;
  final String ref;

  /// An existing call (incoming ring / push tap).
  final String callId;

  /// A number to call now.
  final String to;

  @override
  ConsumerState<AskodoxCallScreen> createState() => _AskodoxCallScreenState();
}

class _AskodoxCallScreenState extends ConsumerState<AskodoxCallScreen> {
  late final AskodoxCallEngine _engine;
  final List<Map<String, String>> _aiTurns = [];
  bool _aiBusy = false;
  Timer? _clock;
  // The talk comes from the server (owner 2026-12-02): the greeting, ASKODOX Answer's replies AND the owner's own
  // replies all show and are spoken here; before, the owner's replies never reached this screen.
  Timer? _talkPoll;
  int _spoken = 0;
  // Owner 2026-12-02: a call to a shop is also the order -- the screen follows the talk step by step.
  AskodoxCallOrderController? _order;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String te, String en) => _te ? te : en;

  @override
  void initState() {
    super.initState();
    _engine = AskodoxCallEngine(ref.read(askodoxSignedApiProvider))..addListener(_redraw);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _redraw());
    if (widget.order.isNotEmpty) {
      unawaited(_engine.callFromOrder(widget.order, who: widget.who));
    } else if (widget.business.isNotEmpty) {
      unawaited(_engine.callShop(widget.business, about: widget.about, ref: widget.ref));
    } else if (widget.to.isNotEmpty) {
      unawaited(_engine.callNumber(widget.to));
    } else if (widget.callId.isNotEmpty) {
      unawaited(_engine.open(widget.callId));
    }
  }

  void _redraw() {
    if (mounted) setState(() {});
    final shop = widget.business.isNotEmpty ? widget.business : _engine.business;
    final ordering = const ['shop', 'item', ''].contains(widget.business.isNotEmpty ? widget.about : _engine.aboutKind);
    if (_engine.state == 'ai' && _engine.caller && shop.isNotEmpty && ordering && _order == null) {
      _order = AskodoxCallOrderController(ref.read(askodoxPosRepositoryProvider), shop,
          te: _te,
          speak: (line) => unawaited(
              ref.read(askodoxGuideSpeakerProvider)(line, _te ? 'te' : 'en').catchError((_) {})));
      unawaited(_order!.load());
    }
    if (_engine.state == 'ai' && _engine.caller && _talkPoll == null) {
      unawaited(_loadTalk());
      _talkPoll = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(_loadTalk()));
    }
  }

  Future<void> _loadTalk() async {
    try {
      final result =
          await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/calls/${_engine.id}/ai-talk');
      if (!mounted || result is! ApiSuccess<Map<String, Object?>>) return;
      final data = result.data;
      final turns = <Map<String, String>>[
        if ('${data['ask'] ?? ''}'.isNotEmpty) {'who': 'ai', 'text': '${data['ask']}'},
        for (final t in (data['turns'] as List? ?? const []).whereType<Map>())
          {'who': t['who'] == 'person' ? 'me' : '${t['who']}', 'text': '${t['text'] ?? ''}'},
      ];
      setState(() => _aiTurns
        ..clear()
        ..addAll(turns));
      // Speak what is new and not the caller's own words, once.
      final fresh = [for (var i = _spoken; i < turns.length; i++) if (turns[i]['who'] != 'me') turns[i]['text']!];
      _spoken = turns.length;
      if (fresh.isNotEmpty) {
        unawaited(ref.read(askodoxGuideSpeakerProvider)(fresh.join(' '), _te ? 'te' : 'en').catchError((_) {}));
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _clock?.cancel();
    _talkPoll?.cancel();
    _order?.dispose();
    _engine.removeListener(_redraw);
    if (askodoxCallLiveStates.contains(_engine.state)) unawaited(_engine.end());
    _engine.dispose();
    super.dispose();
  }

  Future<void> _aiSay(String text) async {
    // Words about the order (an item, parcel / delivery, UPI / cash, "send") are handled on the phone; the rest
    // goes to ASKODOX Answer.
    if (_order?.hear(text) ?? false) return;
    setState(() {
      _aiBusy = true;
      _aiTurns.add({'who': 'me', 'text': text});
    });
    try {
      final result = await ref
          .read(askodoxSignedApiProvider)
          .post<Map<String, Object?>>('/api/calls/${_engine.id}/ai-say', body: {'text': text});
      if (!mounted) return;
      if (result is ApiSuccess<Map<String, Object?>>) await _loadTalk();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  String _elapsed() {
    final at = _engine.connectedAt;
    if (at == null) return '';
    final s = DateTime.now().difference(at).inSeconds;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _round(Key key, IconData icon, String label, VoidCallback onTap, {Color? color}) => Column(children: [
        IconButton.filled(
          key: key,
          tooltip: label,
          onPressed: onTap,
          style: IconButton.styleFrom(minimumSize: const Size(64, 64), backgroundColor: color),
          icon: Icon(icon, size: 28),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(fontSize: 12)),
      ]);

  Widget _notOnAskodox() => Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_t('ఈ నంబర్ ASKODOX లో లేదు.', 'This number is not on ASKODOX yet.'),
            style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(_t('కాల్ బదులు AI లింక్ పంపండి: వాళ్ళు browser లోనే జవాబిస్తారు.',
            'Send an AI link instead: they answer in any browser.'), textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton(
            key: const Key('askodoxCallSendLink'),
            onPressed: () => context.pushReplacement('/ask-links'),
            child: Text(_t('AI లింక్ పంపు', 'Send an AI link'))),
      ]);

  bool _reminderSaid = false;

  Future<void> _hearReminder(AskodoxCallEngine e) async {
    setState(() => _reminderSaid = true);
    if (e.state == 'ringing') unawaited(e.end(why: 'heard'));
    final words = _te ? e.reminder.split('Hello,').first.trim() : e.reminder;
    unawaited(ref.read(askodoxGuideSpeakerProvider)(words, _te ? 'te' : 'en').catchError((_) {}));
  }

  /// A shop's baaki reminder (owner 2026-12-02): ASKODOX Answer says the fixed words; pay or give a date.
  Widget _reminder(AskodoxCallEngine e) => Expanded(
        child: ListView(children: [
          Text('ASKODOX Answer', key: const Key('askodoxCallReminderTitle'),
              style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          if (_reminderSaid || e.state != 'ringing')
            Text(_te ? e.reminder.split('Hello,').first.trim() : e.reminder, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          if (!_reminderSaid && e.state == 'ringing')
            FilledButton.icon(
                key: const Key('askodoxCallReminderHear'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: () => unawaited(_hearReminder(e)),
                icon: const Icon(Icons.call_rounded),
                label: Text(_t('ఎత్తి వినండి', 'Pick up and listen')))
          else ...[
            FilledButton.icon(
                key: const Key('askodoxCallReminderPay'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: () => context.pushReplacement('/me/bills'),
                icon: const Icon(Icons.payments_outlined),
                label: Text(_t('కట్టు / తేదీ చెప్పు', 'Pay / tell a date'))),
            const SizedBox(height: 8),
            if (e.business.isNotEmpty)
              OutlinedButton.icon(
                  key: const Key('askodoxCallReminderShop'),
                  onPressed: () => context.pushReplacement(
                      '/call/new?business=${Uri.encodeQueryComponent(e.business)}&about=dues'),
                  icon: const Icon(Icons.support_agent_rounded),
                  label: Text(_t('షాపుతో మాట్లాడు', 'Talk to the shop'))),
          ],
        ]),
      );

  Widget _ai() => Expanded(
        child: Column(children: [
          Text(_t('ASKODOX Answer · ${_engine.peer}', 'ASKODOX Answer · ${_engine.peer}'),
              key: const Key('askodoxCallAnswerTitle'),
              style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          if (_engine.about.isNotEmpty) Text(_engine.about, textAlign: TextAlign.center),
          Text(_t('అడగండి. ఓనర్‌తో మాట్లాడాలంటే అలాగే చెప్పండి.', 'Ask anything. Say so if you want the owner.'),
              style: const TextStyle(color: AskodoxLook.muted), textAlign: TextAlign.center),
          Expanded(
            child: ListView(children: [
              if (_order case final order?) AskodoxCallOrderPanel(order: order, te: _te),
              for (final turn in _aiTurns)
                Align(
                  alignment: turn['who'] == 'me' ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: turn['who'] == 'me' ? AskodoxLook.raised : AskodoxLook.cardA,
                      border: Border.all(color: turn['who'] == 'owner' ? AskodoxLook.accentText : AskodoxLook.line),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(turn['who'] == 'owner'
                        ? '${_t('ఓనర్', 'Owner')}: ${turn['text']}'
                        : '${turn['text']}'),
                  ),
                ),
            ]),
          ),
          if (_aiBusy) const LinearProgressIndicator(),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(_t('మాట్లాడండి', 'Speak')),
            AskodoxQuestionMic(
              key: const Key('askodoxCallAiMic'),
              lang: _te ? 'te' : 'en',
              always: true,
              followCentre: false,
              onText: (text) => unawaited(_aiSay(text)),
            ),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final e = _engine;
    final ringingForMe = e.state == 'ringing' && !e.caller;
    final live = askodoxCallLiveStates.contains(e.state);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(_t('ASKODOX కాల్', 'ASKODOX call'))),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            const SizedBox(height: 16),
            CircleAvatar(
              radius: 44,
              backgroundColor: AskodoxLook.accentText,
              child: Text(e.peer.isEmpty ? '…' : e.peer.characters.first,
                  style: const TextStyle(fontSize: 34, color: AskodoxLook.sheet)),
            ),
            const SizedBox(height: 12),
            Text(e.peer.isEmpty ? widget.to : e.peer, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(e.state.isEmpty
                ? _t('కలుపుతోంది…', 'Connecting…')
                : '${askodoxCallStateText(e.state, te: _te, caller: e.caller, reason: e.reason)} ${_elapsed()}',
                key: const Key('askodoxCallState')),
            const SizedBox(height: 24),
            if (e.error == 'not_on_askodox') _notOnAskodox(),
            if (e.reminder.isNotEmpty && !e.caller) _reminder(e)
            else if (e.state == 'ai' && e.caller) _ai() else const Spacer(),
            if (e.reminder.isNotEmpty && !e.caller)
              const SizedBox.shrink()
            else if (ringingForMe)
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _round(const Key('askodoxCallDecline'), Icons.call_end_rounded, _t('వద్దు', 'Decline'),
                    () => unawaited(e.end(why: 'declined')), color: AskodoxLook.paperInk),
                _round(const Key('askodoxCallLetAi'), Icons.smart_toy_rounded, _t('ASKODOX Answer', 'ASKODOX Answer'),
                    () => unawaited(e.end(why: 'ai'))),
                _round(const Key('askodoxCallAnswer'), Icons.call_rounded, _t('ఎత్తు', 'Answer'),
                    () => unawaited(e.answer()), color: AskodoxLook.good),
              ])
            else if (live)
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _round(const Key('askodoxCallMute'), e.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                    _t('మ్యూట్', 'Mute'), e.toggleMute),
                _round(const Key('askodoxCallHangup'), Icons.call_end_rounded, _t('ముగించు', 'End'),
                    () => unawaited(e.end()), color: AskodoxLook.paperInk),
                _round(const Key('askodoxCallSpeaker'), e.speaker ? Icons.volume_up_rounded : Icons.hearing_rounded,
                    _t('స్పీకర్', 'Speaker'), () => unawaited(e.toggleSpeaker())),
              ])
            else if (e.state != 'ai' || !e.caller)
              FilledButton(onPressed: () => context.pop(), child: Text(_t('వెనక్కి', 'Back'))),
            const SizedBox(height: 16),
          ]),
        ),
      ),
    );
  }
}

/// A ringing ASKODOX call while the app is open (polled every 5 s while signed in; the push covers a closed app).
class AskodoxIncomingCallStrip extends ConsumerStatefulWidget {
  const AskodoxIncomingCallStrip({super.key, required this.te});

  final bool te;

  @override
  ConsumerState<AskodoxIncomingCallStrip> createState() => _IncomingCallStripState();
}

class _IncomingCallStripState extends ConsumerState<AskodoxIncomingCallStrip> {
  Timer? _poll;
  Map<String, Object?>? _ring;
  final Set<String> _opened = {};

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_check()));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final api = ref.read(askodoxSignedApiProvider);
      // Signed out = nobody can call this phone; asking would only get 401 every 5 s.
      if (!api.signedIn) return;
      final result = await api.get<Map<String, Object?>>('/api/calls/incoming');
      if (!mounted || result is! ApiSuccess<Map<String, Object?>>) return;
      final calls = [
        for (final c in (result.data['calls'] as List? ?? const [])) if (c is Map) c.cast<String, Object?>()
      ];
      final next = calls.where((c) => !_opened.contains('${c['id']}')).firstOrNull;
      if ('${next?['id']}' != '${_ring?['id']}') setState(() => _ring = next);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final ring = _ring;
    if (ring == null) return const SizedBox.shrink();
    return Material(
      key: const Key('askodoxIncomingCall'),
      color: AskodoxLook.accentText,
      child: ListTile(
        leading: const Icon(Icons.ring_volume_rounded, color: AskodoxLook.sheet),
        title: Text('${ring['peer']}', style: const TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w700)),
        subtitle: Text(widget.te ? 'ASKODOX కాల్ వస్తోంది' : 'ASKODOX call',
            style: const TextStyle(color: AskodoxLook.sheet)),
        trailing: FilledButton(
          onPressed: () {
            _opened.add('${ring['id']}');
            setState(() => _ring = null);
            unawaited(context.push('/call/${ring['id']}'));
          },
          child: Text(widget.te ? 'చూడు' : 'Open'),
        ),
      ),
    );
  }
}

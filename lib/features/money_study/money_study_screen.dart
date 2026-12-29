import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/net/outbound_clicks.dart';
import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../home/application/conversation_archive.dart' show AskodoxChatRequest, askodoxChatRequestProvider;
import '../guide/eye_bar.dart' show AskodoxEyeBarWords;
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/shared/widgets/askodox_page_chat_bar.dart';
import '../../core/i18n/talk_lines.dart';
import '../../shared/widgets/guess_chips.dart';
import '../../core/i18n/app_words.dart';

/// ₹ with Indian grouping for whole rupees: 1234567 -> "₹12,34,567".
String askodoxStudyRupees(Object? value) {
  final n = (value is num ? value : num.tryParse('$value') ?? 0).round();
  final neg = n < 0;
  final s = n.abs().toString();
  if (s.length <= 3) return '${neg ? '-' : ''}₹$s';
  final tail = s.substring(s.length - 3);
  var head = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (head.length > 2) {
    parts.insert(0, head.substring(head.length - 2));
    head = head.substring(0, head.length - 2);
  }
  if (head.isNotEmpty) parts.insert(0, head);
  return '${neg ? '-' : ''}₹${parts.join(',')},$tail';
}

/// Money study library (owner 2026-12-07): insurance, loans, cards, score, frauds, savings -- and for agents (policy,
/// loan, real estate, mutual fund). Topics to READ with pictures; any question typed / spoken here goes to the chat,
/// which answers it fully (the library is a helper there, never a lock).
class AskodoxMoneyStudyScreen extends ConsumerStatefulWidget {
  const AskodoxMoneyStudyScreen({super.key, this.side = 'me', this.topic = '', this.say = ''});

  /// `me` (customers) or `agent` (agents' side).
  final String side;

  /// A topic id to open at once.
  final String topic;

  /// Words from the chat: the matching topic opens.
  final String say;

  @override
  ConsumerState<AskodoxMoneyStudyScreen> createState() => _AskodoxMoneyStudyScreenState();
}

class _AskodoxMoneyStudyScreenState extends ConsumerState<AskodoxMoneyStudyScreen> {
  final _ask = TextEditingController();
  List<Map<String, Object?>> _groups = const [];
  String _group = '';
  Map<String, Object?>? _card;
  bool _busy = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String te, String en) => _te ? te : askodoxInWords(en);
  String get _lang => _te ? 'te' : 'en';

  /// The screen's own language for the cards (any language: the server translates once and keeps it).
  String get _cardLang => Localizations.localeOf(context).languageCode;

  /// The eye bar's words on this page go to the chat too (one bar + mic for every page; no mic of our own).
  String get _pattern => widget.side == 'agent' ? '/learn/agents' : '/learn/money';

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.take(_pattern, _askChat);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadGroups());
      if (widget.topic.isNotEmpty) {
        unawaited(_open(widget.topic));
      } else if (widget.say.trim().isNotEmpty) {
        unawaited(_find(widget.say));
      }
    });
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.release(_pattern, _askChat);
    _ask.dispose();
    super.dispose();
  }

  List<Map<String, Object?>> _maps(Object? list) =>
      (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];

  void _offline() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t(askodoxTalk('ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి.'), 'Check the internet and try again.'))));
  }

  Future<void> _loadGroups() async {
    try {
      final result = await ref.read(apiClientProvider).get<Map<String, Object?>>('/api/money-study/topics',
          options: ApiRequestOptions(query: {'language': _cardLang, 'side': widget.side}));
      if (!mounted || result is! ApiSuccess<Map<String, Object?>>) return;
      final groups = _maps(result.data['groups']);
      setState(() {
        _groups = groups;
        if (_group.isEmpty && groups.isNotEmpty) _group = '${groups.first['id']}';
      });
    } catch (_) {
      _offline();
    }
  }

  Future<void> _open(String topic) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref.read(apiClientProvider).get<Map<String, Object?>>('/api/money-study/topic/$topic',
          options: ApiRequestOptions(query: {'language': _cardLang}));
      if (!mounted) return;
      if (result is ApiSuccess<Map<String, Object?>>) {
        setState(() {
          _card = result.data;
          _group = '${result.data['group'] ?? _group}';
        });
      } else {
        _offline();
      }
    } catch (_) {
      _offline();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find(String words) async {
    try {
      final result = await ref.read(apiClientProvider).post<Map<String, Object?>>('/api/money-study/find',
          body: {'text': words, 'language': _lang, 'side': widget.side});
      if (!mounted || result is! ApiSuccess<Map<String, Object?>>) return;
      if (result.data['matched'] == true) {
        setState(() {
          _card = result.data;
          _group = '${result.data['group'] ?? _group}';
        });
      }
    } catch (_) {
      // The topic list still shows.
    }
  }

  /// Any question goes to the chat: the AI answers it fully (owner: never a fixed-question bot).
  void _askChat(String words) {
    final said = words.trim();
    if (said.isEmpty) return;
    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(said);
    context.go('/');
  }

  void _speakTopic(Map<String, Object?> card) {
    final parts = <String>['${card['title']}'];
    for (final s in _maps(card['sections'])) {
      parts.add('${s['title']}.');
      parts.addAll(_maps(s['points']).map((p) => '${p['text']}'));
    }
    unawaited(ref.read(askodoxGuideSpeakerProvider)(parts.join(' '), _lang).catchError((_) {}));
  }

  Widget _askBox() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_t('ఏదైనా అడగండి (కింద మైక్ కూడా), AI పూర్తిగా చెబుతుంది', 'Ask anything (or the mic below), the AI answers in full'),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            // The Claude-style chat bar (owner 2026-12-12): the question goes to Home's chat; Talk = Home's voice talk.
            AskodoxPageChatBar(
              keyPrefix: 'askodoxMoneyStudyBar',
              fieldKey: const ValueKey('askodoxMoneyStudyAsk'),
              sendKey: const ValueKey('askodoxMoneyStudySend'),
              controller: _ask,
              lang: _lang,
              hint: widget.side == 'agent'
                  ? _t('ఉదా: హోమ్ లోన్ ఫైల్‌కి ఏ డాక్యుమెంట్లు కావాలి?', 'e.g. documents for a home loan file?')
                  : _t('ఉదా: టర్మ్ ఇన్సూరెన్స్ ఎంత కవర్ తీసుకోవాలి?', 'e.g. how much term cover do I need?'),
              multiline: true,
              maxLines: 3,
              clearOnSend: false,
              onSend: _askChat,
            ),
            AskodoxGuessChips(box: _ask, te: _lang == 'te', guesses: widget.side == 'agent'
                ? const [
                    ('హోమ్ లోన్ ఫైల్‌కి ఏ డాక్యుమెంట్లు కావాలి?', 'Which papers does a home loan file need?'),
                    ('పాలసీ అమ్మితే కమిషన్ ఎంత?', 'What commission does a policy give?'),
                  ]
                : const [
                    ('టర్మ్ ఇన్సూరెన్స్ ఎంత కవర్ తీసుకోవాలి?', 'How much term cover do I need?'),
                    ('సిబిల్ స్కోర్ ఎలా పెంచాలి?', 'How do I raise my CIBIL score?'),
                  ]),
          ],
        ),
      ),
    );
  }

  Widget _topicList() {
    final group = _groups.firstWhere((g) => '${g['id']}' == _group, orElse: () => const {});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final g in _groups)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    key: ValueKey('askodoxMoneyStudyGroup-${g['id']}'),
                    label: Text(askodoxWordsFor('${g['title']}')),
                    selected: '${g['id']}' == _group,
                    onSelected: (_) => setState(() => _group = '${g['id']}'),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _maps(group['topics']))
              ActionChip(
                key: ValueKey('askodoxMoneyStudyTopic-${t['id']}'),
                label: Text('${t['title']}'),
                onPressed: () => _open('${t['id']}'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _cardView(Map<String, Object?> card) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('${card['title']}', style: Theme.of(context).textTheme.titleLarge)),
            TextButton.icon(
              key: const ValueKey('askodoxMoneyStudyListen'),
              onPressed: () => _speakTopic(card),
              icon: const Icon(Icons.volume_up_outlined, size: 18),
              label: Text(_t('వినండి', 'Listen')),
            ),
          ],
        ),
        for (final pic in _maps(card['pictures'])) AskodoxStudyPicture(pic: pic, te: _te),
        for (final s in _maps(card['sections']))
          Card(
            child: ExpansionTile(
              key: ValueKey('askodoxMoneyStudySection-${s['id']}'),
              initiallyExpanded: true,
              title: Text('${s['title']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                for (final p in _maps(s['points']))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('• ${p['text']}', style: const TextStyle(fontSize: 15, height: 1.35)),
                        if ('${p['src'] ?? ''}'.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 12, top: 2),
                            child: Text('${p['src']}', style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (card['loan_compare'] == true) ...[const SizedBox(height: 8), const AskodoxLoanCompare()],
        if (askodoxInsurerTopics.contains('${card['topic']}')) ...[
          const SizedBox(height: 8),
          const AskodoxInsurerNumbers(),
        ],
        if (card['translated'] == false)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_t('ఈ భాషలో ఇంకా సిద్ధం కాలేదు, ఇప్పటికి ఇంగ్లీష్‌లో.', 'Shown in English for now.'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
          ),
        if (_maps(card['related']).isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(_t('ఇవి కూడా చదవండి', 'Read next'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in _maps(card['related']))
                ActionChip(
                  key: ValueKey('askodoxMoneyStudyRelated-${r['id']}'),
                  label: Text('${r['title']}'),
                  onPressed: () => _open('${r['id']}'),
                ),
            ],
          ),
        ],
        if (_maps(card['help']).isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final h in _maps(card['help']))
                ActionChip(
                  key: ValueKey('askodoxMoneyStudyCall-${h['id']}'),
                  avatar: const Icon(Icons.call_outlined, size: 18),
                  label: Text('${h['number']} · ${h['label']}'),
                  onPressed: () => unawaited(launchUrl(Uri.parse('tel:${h['number']}'))),
                ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        Text('${card['note'] ?? ''}', style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    final agent = widget.side == 'agent';
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(agent ? _t('ఏజెంట్ల చదువు', 'Agents study') : _t('డబ్బు చదువు', 'Money study'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _askBox(),
          const SizedBox(height: 12),
          _topicList(),
          if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          if (card != null) ...[const SizedBox(height: 14), _cardView(card)],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ pictures

/// One picture of a topic: the server worked out every number; this only draws it.
class AskodoxStudyPicture extends StatelessWidget {
  const AskodoxStudyPicture({super.key, required this.pic, required this.te});

  final Map<String, Object?> pic;
  final bool te;

  String _t(String a, String b) => te ? a : b;

  num _n(String key) => pic[key] is num ? pic[key]! as num : num.tryParse('${pic[key]}') ?? 0;

  Widget _bar(BuildContext context, String label, num value, num max, Color color) {
    final share = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0).toDouble();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: share,
              minHeight: 14,
              color: color,
              backgroundColor: AskodoxLook.line,
            ),
          ),
        ],
      ),
    );
  }

  Widget _ratio(BuildContext context) {
    final den = _n('den').toInt().clamp(1, 100);
    final num_ = _n('num').toInt().clamp(0, den);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 3,
          runSpacing: 3,
          children: [
            for (var i = 0; i < den; i++)
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: i < num_ ? AskodoxLook.good : AskodoxLook.camRec,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Icon(i < num_ ? Icons.check_rounded : Icons.close_rounded, size: 13, color: AskodoxLook.sheet),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text('${pic['pct']}%', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
      ],
    );
  }

  Widget _split(BuildContext context) {
    final total = _n('total'), part = _n('part');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _bar(context, '${_t('మొత్తం', 'Total')}: ${askodoxStudyRupees(total)}', total, total, AskodoxLook.accentText),
        _bar(context, '${_t('వచ్చేది', 'Paid / given')}: ${askodoxStudyRupees(part)}', part, total, AskodoxLook.good),
        Text('${pic['pct']}%', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
      ],
    );
  }

  Widget _emi(BuildContext context) {
    final rows = (pic['rows'] as List?)?.whereType<Map>().toList() ?? const [];
    final most = rows.fold<num>(1, (m, r) => math.max(m, (r['interest'] as num?) ?? 0));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in rows)
          _bar(
              context,
              '${r['rate']}% → EMI ${askodoxStudyRupees(r['emi'])} · ${_t('వడ్డీ', 'interest')} ${askodoxStudyRupees(r['interest'])}',
              (r['interest'] as num?) ?? 0,
              most,
              AskodoxLook.warnStrong),
      ],
    );
  }

  Widget _flat(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Flat ${pic['rate']}% → EMI ${askodoxStudyRupees(pic['emi'])}', style: const TextStyle(fontSize: 15)),
        const SizedBox(height: 4),
        Text(_t('నిజమైన (రెడ్యూసింగ్) రేటు సుమారు ${pic['real_rate']}%', 'Real (reducing) rate about ${pic['real_rate']}%'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AskodoxLook.camRec)),
      ],
    );
  }

  Widget _minDue(BuildContext context) {
    final months = _n('months').toInt();
    final years = (months / 12).toStringAsFixed(1);
    final balance = _n('balance'), interest = _n('interest');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_t('సుమారు $months నెలలు (~$years ఏళ్లు)', 'About $months months (~$years years)'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AskodoxLook.camRec)),
        const SizedBox(height: 8),
        _bar(context, '${_t('బాకీ', 'Due')}: ${askodoxStudyRupees(balance)}', balance, math.max(balance, interest),
            AskodoxLook.accentText),
        _bar(context, '${_t('అదనంగా కట్టే వడ్డీ', 'Extra interest paid')}: ${askodoxStudyRupees(interest)}', interest,
            math.max(balance, interest), AskodoxLook.camRec),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = '${pic['kind']}';
    final Widget body = switch (kind) {
      'ratio' => _ratio(context),
      'split' || 'ltv' => _split(context),
      'emi' => _emi(context),
      'flat' => _flat(context),
      'min_due' => _minDue(context),
      _ => const SizedBox.shrink(),
    };
    return Card(
      key: ValueKey('askodoxStudyPicture-$kind'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${pic['caption']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            body,
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ loan compare

/// Two to four loan offers, filled with a starting guess (owner rule: never an empty box); the server works out EMI,
/// interest, fee and the total cost, and marks the cheapest.
class AskodoxLoanCompare extends ConsumerStatefulWidget {
  const AskodoxLoanCompare({super.key});

  @override
  ConsumerState<AskodoxLoanCompare> createState() => _AskodoxLoanCompareState();
}

class _Offer {
  _Offer(String amount, String rate, String months, String fee)
      : amount = TextEditingController(text: amount),
        rate = TextEditingController(text: rate),
        months = TextEditingController(text: months),
        fee = TextEditingController(text: fee);
  final TextEditingController amount, rate, months, fee;
  bool flat = false;

  void dispose() {
    amount.dispose();
    rate.dispose();
    months.dispose();
    fee.dispose();
  }
}

class _AskodoxLoanCompareState extends ConsumerState<AskodoxLoanCompare> {
  final _offers = <_Offer>[_Offer('100000', '12', '12', '1000'), _Offer('100000', '14', '12', '0')];
  Map<String, Object?>? _result;
  bool _busy = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String te, String en) => _te ? te : askodoxInWords(en);

  @override
  void dispose() {
    for (final o in _offers) {
      o.dispose();
    }
    super.dispose();
  }

  Future<void> _compare() async {
    setState(() => _busy = true);
    try {
      final body = {
        'language': _te ? 'te' : 'en',
        'offers': [
          for (var i = 0; i < _offers.length; i++)
            {
              'label': _t('ఆఫర్ ${i + 1}', 'Offer ${i + 1}'),
              'amount': _offers[i].amount.text.trim(),
              'rate': _offers[i].rate.text.trim(),
              'months': _offers[i].months.text.trim(),
              'fee': _offers[i].fee.text.trim(),
              'rate_type': _offers[i].flat ? 'flat' : 'reducing',
            },
        ],
      };
      final result = await ref.read(apiClientProvider).post<Map<String, Object?>>('/api/money-study/compare-loans', body: body);
      if (!mounted) return;
      if (result is ApiSuccess<Map<String, Object?>>) setState(() => _result = result.data);
    } catch (_) {
      // Nothing to show; the button can be tapped again.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _box(String label, TextEditingController c, String key) => Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 6),
          child: TextField(
            key: ValueKey(key),
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label, isDense: true),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final rows = (_result?['rows'] as List?)?.whereType<Map>().toList() ?? const [];
    return Card(
      key: const ValueKey('askodoxLoanCompare'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_t('లోన్ ఆఫర్లు పోల్చండి', 'Compare loan offers'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (var i = 0; i < _offers.length; i++) ...[
              Text(_t('ఆఫర్ ${i + 1}', 'Offer ${i + 1}'), style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Row(children: [
                _box(_t('మొత్తం ₹', 'Amount ₹'), _offers[i].amount, 'askodoxLoanAmount-$i'),
                _box(_t('వడ్డీ %', 'Rate %'), _offers[i].rate, 'askodoxLoanRate-$i'),
              ]),
              const SizedBox(height: 6),
              Row(children: [
                _box(_t('నెలలు', 'Months'), _offers[i].months, 'askodoxLoanMonths-$i'),
                _box(_t('ఫీజు ₹', 'Fee ₹'), _offers[i].fee, 'askodoxLoanFee-$i'),
              ]),
              SwitchListTile(
                key: ValueKey('askodoxLoanFlat-$i'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(_t('ఫ్లాట్ రేటు అని చెప్పారు', 'They said a flat rate')),
                value: _offers[i].flat,
                onChanged: (v) => setState(() => _offers[i].flat = v),
              ),
              const SizedBox(height: 4),
            ],
            Row(
              children: [
                if (_offers.length < 4)
                  TextButton.icon(
                    key: const ValueKey('askodoxLoanAddOffer'),
                    onPressed: () => setState(() => _offers.add(_Offer(_offers.last.amount.text, '', _offers.last.months.text, '0'))),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(_t('ఇంకో ఆఫర్', 'Another offer')),
                  ),
                const Spacer(),
                FilledButton(
                  key: const ValueKey('askodoxLoanCompareGo'),
                  onPressed: _busy ? null : _compare,
                  child: Text(_t('పోల్చండి', 'Compare')),
                ),
              ],
            ),
            for (final r in rows)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: r['cheapest'] == true ? AskodoxLook.good : AskodoxLook.line, width: 2),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${r['label']}${r['cheapest'] == true ? _t('  ✓ తక్కువ ఖర్చు', '  ✓ costs least') : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('EMI ${askodoxStudyRupees(r['emi'])} · ${_t('వడ్డీ', 'interest')} ${askodoxStudyRupees(r['interest'])}'
                        ' · ${_t('ఫీజు', 'fee')} ${askodoxStudyRupees(r['fee'])}'),
                    Text('${_t('మొత్తం ఖర్చు', 'Total cost')} ${askodoxStudyRupees(r['total_cost'])} · '
                        '${_t('నిజమైన రేటు సుమారు', 'real rate about')} ${r['real_rate']}%'),
                  ],
                ),
              ),
            if ('${_result?['line'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('${_result?['line']}', style: const TextStyle(fontSize: 14)),
            ],
          ],
        ),
      ),
    );
  }
}


// ------------------------------------------------------------------------------------------------ company numbers

/// Topics where a person checks an insurance company's own numbers.
const askodoxInsurerTopics = {'ins_company_check', 'term_insurance', 'health_insurance', 'agent_insurance'};

/// Names to tap (any company can be typed too). A name here is no opinion: the numbers come with their year + source.
const askodoxInsurerSuggestions = [
  'LIC', 'HDFC Life', 'ICICI Prudential Life', 'SBI Life', 'Axis Max Life', 'Tata AIA Life', 'Bajaj Allianz Life',
  'Star Health', 'Niva Bupa', 'Care Health', 'ICICI Lombard', 'New India Assurance',
];

/// A company's own published numbers (claim ratios, solvency, complaints), looked up live on the server; every figure
/// shows its year and the page it came from. Up to three companies side by side.
class AskodoxInsurerNumbers extends ConsumerStatefulWidget {
  const AskodoxInsurerNumbers({super.key});

  @override
  ConsumerState<AskodoxInsurerNumbers> createState() => _AskodoxInsurerNumbersState();
}

class _AskodoxInsurerNumbersState extends ConsumerState<AskodoxInsurerNumbers> {
  final _name = TextEditingController();
  final List<Map<String, Object?>> _found = [];
  String _busy = '';

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String te, String en) => _te ? te : askodoxInWords(en);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _look(String name) async {
    final said = name.trim();
    if (said.isEmpty || _busy.isNotEmpty) return;
    setState(() => _busy = said);
    try {
      final result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/money-study/insurer',
          body: {'name': said, 'language': _te ? 'te' : 'en'});
      if (!mounted) return;
      if (result is ApiSuccess<Map<String, Object?>>) {
        setState(() {
          _found.removeWhere((f) => '${f['asked']}'.toLowerCase() == said.toLowerCase());
          _found.insert(0, {...result.data, 'asked': said});
          if (_found.length > 3) _found.removeLast();
        });
      }
    } catch (_) {
      // Nothing to show; the chip can be tapped again.
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  String _value(Map figure) {
    final v = figure['value'];
    final text = v is num ? (v == v.roundToDouble() ? v.toInt().toString() : v.toString()) : '$v';
    return figure['key'] == 'solvency' ? '$text×' : (figure['key'] == 'complaints_per_10k' ? text : '$text%');
  }

  Widget _company(Map<String, Object?> data) {
    final figures = (data['figures'] as List?)?.whereType<Map>().toList() ?? const [];
    final pictures = (data['pictures'] as List?)?.whereType<Map>().toList() ?? const [];
    return Container(
      key: ValueKey('askodoxInsurer-${data['asked']}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AskodoxLook.line),
        color: AskodoxLook.sheet,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${data['insurer'] ?? data['asked']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          if (figures.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${data['message'] ?? ''}', style: TextStyle(color: AskodoxLook.muted)),
            ),
          for (final p in pictures) AskodoxStudyPicture(pic: p.cast<String, Object?>(), te: _te),
          for (final f in figures)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text('${f['label']}', style: const TextStyle(fontSize: 14))),
                      Text(_value(f), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  InkWell(
                    onTap: '${f['source_url'] ?? ''}'.startsWith('https://')
                        ? () => unawaited(askodoxOpenOutside(context, Uri.parse('${f['source_url']}'), source: AskodoxOutSource.money))
                        : null,
                    child: Text(
                      '${'${f['year'] ?? ''}'.isEmpty ? _t('సంవత్సరం లేదు', 'year not given') : f['year']} · ${f['source_title'] ?? ''}',
                      style: TextStyle(fontSize: 12, color: AskodoxLook.accentText),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Text('${data['note'] ?? ''}', style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey('askodoxInsurerNumbers'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_t('కంపెనీ నంబర్లు చూడండి', "See a company's numbers"), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(_t('ఒకటి నొక్కండి లేదా పేరు రాయండి. 3 కంపెనీలు పక్కపక్కన చూడొచ్చు.',
                    'Tap one or type a name. Up to 3 companies side by side.'),
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final n in askodoxInsurerSuggestions)
                  ActionChip(
                    key: ValueKey('askodoxInsurerPick-$n'),
                    label: Text(n),
                    onPressed: _busy.isEmpty ? () => _look(n) : null,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('askodoxInsurerName'),
                    controller: _name,
                    decoration: InputDecoration(hintText: _t('కంపెనీ పేరు', 'Company name'), isDense: true),
                    onSubmitted: _look,
                  ),
                ),
                IconButton(
                  key: const ValueKey('askodoxInsurerLook'),
                  tooltip: _t('చూడండి', 'Look up'),
                  icon: const Icon(Icons.search_rounded),
                  onPressed: () => _look(_name.text),
                ),
              ],
            ),
            if (_busy.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_t('$_busy నంబర్లు వెతుకుతున్నాం...', 'Looking up $_busy...'),
                    style: TextStyle(color: AskodoxLook.muted)),
              ),
            for (final f in _found) _company(f),
          ],
        ),
      ),
    );
  }
}

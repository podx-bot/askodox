import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/outbound_clicks.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../steps/presentation/marketplace_widgets.dart' show askodoxAskYesNoStop;

/// `/me/advisor-desk` (owner 2026-12-24): the ONE invited seller of insurance / credit cards. Leads first (call, then
/// say how it ended), then his name and licence line as customers see them, then his papers (only he sees them).
class AskodoxAdvisorDeskScreen extends ConsumerStatefulWidget {
  const AskodoxAdvisorDeskScreen({super.key});

  @override
  ConsumerState<AskodoxAdvisorDeskScreen> createState() => _AskodoxAdvisorDeskScreenState();
}

/// The rows of a lead, in the server's fixed order.
String askodoxLeadFactName(String key, {required bool te}) => switch (key) {
      'need' => askodoxWords(te, 'కావాల్సింది', 'Wants'),
      'people' => askodoxWords(te, 'ఎవరికి', 'For whom'),
      'budget' => askodoxWords(te, 'బడ్జెట్', 'Budget'),
      'when' => askodoxWords(te, 'ఎప్పుడు ఫోన్ చేయాలి', 'When to call'),
      _ => askodoxWords(te, 'ఇంకా', 'Also'),
    };

/// "need", "people" ... of one lead as rows.
class AskodoxLeadFacts extends StatelessWidget {
  const AskodoxLeadFacts({super.key, required this.facts, required this.te});
  final Object? facts;
  final bool te;

  @override
  Widget build(BuildContext context) {
    final map = facts is Map ? facts! as Map : const <Object?, Object?>{};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final key in const ['need', 'people', 'budget', 'more', 'when'])
        if ('${map[key] ?? ''}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 2, child: Text(askodoxLeadFactName(key, te: te), style: TextStyle(color: AskodoxLook.muted, fontSize: 15))),
              const SizedBox(width: 12),
              Expanded(flex: 3, child: Text('${map[key]}', style: TextStyle(color: AskodoxLook.text, fontSize: 15))),
            ]),
          ),
    ]);
  }
}

class _AskodoxAdvisorDeskScreenState extends ConsumerState<AskodoxAdvisorDeskScreen> {
  static const _path = '/api/me/advisor-desk';
  final _name = TextEditingController();
  final _line = TextEditingController();
  final _offers = TextEditingController();
  final _topics = <String>{};
  Map<String, Object?>? _data;
  bool _busy = true;
  bool _filled = false;
  String _note = '';

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_ask((api) => api.get<Map<String, Object?>>(_path))));
  }

  @override
  void dispose() {
    _name.dispose();
    _line.dispose();
    _offers.dispose();
    super.dispose();
  }

  List<Map<String, Object?>> _maps(Object? list) =>
      (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];

  /// Every answer of the server is the whole desk again.
  Future<bool> _ask(Future<ApiResult<Map<String, Object?>>> Function(ApiClient api) call, {String done = ''}) async {
    if (!mounted) return false;
    final te = _te;
    setState(() {
      _busy = true;
      _note = '';
    });
    ApiResult<Map<String, Object?>>? result;
    try {
      result = await call(ref.read(askodoxSignedApiProvider));
    } catch (_) {
      result = null;
    }
    if (!mounted) return false;
    final data = result is ApiSuccess<Map<String, Object?>> ? result.data : null;
    final status = result is ApiError<Map<String, Object?>> ? result.failure.statusCode : null;
    setState(() {
      _busy = false;
      if (data == null) {
        _note = switch (status) {
          403 => askodoxWords(te, 'ఈ డెస్క్ ఆహ్వానం ఉన్న సెల్లర్‌కి మాత్రమే.', 'This desk is only for the invited seller.'),
          404 => askodoxWords(te, 'ఆ లీడ్ ముగిసింది.', 'That lead is closed.'),
          400 => askodoxWords(te, 'సరిచూడండి: పేరు, మీరు చేసేది ఎంచుకోవాలి. లైసెన్స్ లైన్‌లో మీ సర్టిఫికెట్ మాటే రాయండి (ఉదా: PBPartners POSP). కాగితం PDF లేదా ఫోటో, 6 MB లోపు.',
              'Please check: a name and what you do are needed. In the licence line write what your certificate says (for example PBPartners POSP). A paper is a PDF or a photo, up to 6 MB.'),
          _ => askodoxWords(te, 'కుదరలేదు. మళ్ళీ ప్రయత్నించండి.', 'That did not work. Try again.'),
        };
        return;
      }
      _data = data;
      _note = done;
      final desk = data['desk'];
      if (!_filled) {
        _filled = true;
        if (desk is Map) {
          _name.text = '${desk['name'] ?? ''}';
          _line.text = '${desk['line'] ?? ''}';
          _offers.text = '${desk['offers'] ?? ''}';
          _topics.addAll((desk['topics'] as List? ?? const []).map((t) => '$t'));
        } else {
          _topics.addAll(_maps(data['topics']).map((t) => '${t['id']}'));
        }
      }
    });
    return data != null;
  }

  Future<void> _save({bool open = true}) => _ask(
      (api) => api.put<Map<String, Object?>>(_path, body: {
            'name': _name.text.trim(),
            'line': _line.text.trim(),
            'topics': _topics.toList(),
            'offers': _offers.text.trim(),
            'open': open,
          }),
      done: open ? askodoxWords(_te, 'సేవ్ అయింది.', 'Saved.') : askodoxWords(_te, 'డెస్క్ ఆఫ్ అయింది. కొత్త లీడ్లు రావు.', 'The desk is off. No new leads come.'));

  Future<void> _addPaper(String source) async {
    final te = _te;
    final picked = await ref.read(askodoxMediaPickerProvider).pick(source);
    for (final file in picked) {
      if (!mounted) return;
      final ok = await _ask(
          (api) => api.post<Map<String, Object?>>('$_path/papers',
              body: {'name': file.name, 'mime': file.mimeType, 'data': base64Encode(file.bytes)},
              options: const ApiRequestOptions(timeout: Duration(seconds: 90))),
          done: askodoxWords(te, 'కాగితం లాక్ చేసి దాచాం. మీకు తప్ప ఎవరికీ కనపడదు.', 'The paper is kept locked. Nobody but you sees it.'));
      if (!ok) return;
    }
  }

  /// Not reached = the lead stays for another call. Anything else wipes the number, so it asks first.
  Future<void> _end(String id, String outcome) async {
    final te = _te;
    if (outcome != 'no_answer') {
      final answer = await askodoxAskYesNoStop(context,
          keyPrefix: 'askodoxLeadWipe',
          text: askodoxWords(te, 'ఈ లీడ్ ముగించనా? కస్టమర్ నంబర్, వివరాలు చెరిగిపోతాయి, మళ్ళీ రావు.',
              'End this lead? The customer\'s number and details are wiped for good.'),
          yesLabel: askodoxWords(te, 'ముగించు', 'End it'),
          noLabel: askodoxWords(te, 'వద్దు', 'No'),
          noEdit: true);
      if (answer != 'yes' || !mounted) return;
    }
    await _ask((api) => api.post<Map<String, Object?>>('$_path/leads/$id', body: {'outcome': outcome}),
        done: outcome == 'no_answer'
            ? askodoxWords(te, 'సరే, లీడ్ ఇక్కడే ఉంటుంది. తర్వాత మళ్ళీ చేయండి.', 'Fine, the lead stays here. Call again later.')
            : askodoxWords(te, 'అయింది. ఆ కస్టమర్ నంబర్ చెరిపేశాం.', 'Done. That customer\'s number is wiped.'));
  }

  /// His own paper, opened from the lock and handed to the phone's share sheet (to send it when somebody asks for it).
  Future<void> _openPaper(String id) async {
    final te = _te;
    setState(() => _busy = true);
    var ok = false;
    try {
      final got = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('$_path/papers/$id');
      if (got is ApiSuccess<Map<String, Object?>>) {
        final mime = '${got.data['mime']}';
        // The cache folder: on Android `systemTemp` is another one, and the phone shares nothing from there.
        final file = File('${(await getTemporaryDirectory()).path}/askodox-paper.${mime == 'application/pdf' ? 'pdf' : mime == 'image/png' ? 'png' : 'jpg'}');
        await file.writeAsBytes(base64Decode('${got.data['data']}'), flush: true);
        ok = await const MethodChannel('com.askodox.app/device').invokeMethod<bool>(
                'shareFile', <String, Object?>{'path': file.path, 'mime': mime, 'title': '${got.data['name']}'}) ??
            false;
      }
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = ok ? '' : askodoxWords(te, 'కాగితం తెరవలేదు. మళ్ళీ ప్రయత్నించండి.', 'The paper did not open. Try again.');
    });
  }

  Widget _card(List<Widget> children, {Key? key}) => Container(
        key: key,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _title(String words) => Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Text(words, style: TextStyle(color: AskodoxLook.text, fontSize: 18, fontWeight: FontWeight.w700)));

  String _topicName(String id) => switch (id) {
        'credit_card' => askodoxWords(_te, 'క్రెడిట్ కార్డ్', 'Credit card'),
        _ => askodoxWords(_te, 'ఇన్సూరెన్స్', 'Insurance'),
      };

  Widget _lead(Map<String, Object?> lead) {
    final te = _te;
    final phone = '${lead['phone'] ?? ''}', id = '${lead['id']}';
    Widget end(String outcome, String words) => OutlinedButton(
        key: Key('askodoxLeadEnd-$outcome-$id'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: _busy
            ? null
            : () => unawaited(_end(id, outcome)),
        child: Text(words));
    return _card(key: Key('askodoxLead-$id'), [
      Text(_topicName('${lead['topic']}'), style: TextStyle(color: AskodoxLook.text, fontSize: 16, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      AskodoxLeadFacts(facts: lead['facts'], te: te),
      if (lead['tries'] is num && (lead['tries']! as num) > 0)
        Text('${askodoxWords(te, 'ఎత్తలేదు', 'No answer')}: ${lead['tries']}', style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
      const SizedBox(height: 10),
      FilledButton(
          key: Key('askodoxLeadCall-$id'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: phone.isEmpty ? null : () => unawaited(askodoxOpenOutside(context, Uri.parse('tel:$phone'), source: 'advisor_desk')),
          child: Text('${askodoxWords(te, 'ఫోన్ చేయి', 'Call')}  $phone')),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        end('closed', askodoxWords(te, 'క్లోజ్ అయింది', 'Closed')),
        end('not_interested', askodoxWords(te, 'వద్దన్నారు', 'Not interested')),
        end('no_answer', askodoxWords(te, 'ఎత్తలేదు', 'No answer')),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = _data;
    final leads = _maps(data?['leads']);
    final fresh = leads.where((l) => l['status'] == 'new').toList();
    final closed = leads.where((l) => l['status'] == 'closed').length;
    final desk = data?['desk'];
    final open = desk is Map && desk['open'] == true;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నా సెల్లర్ డెస్క్', 'My seller desk'))),
      body: SafeArea(
        child: data == null
            ? Center(
                child: _busy
                    ? const CircularProgressIndicator()
                    : Padding(padding: const EdgeInsets.all(24), child: Text(_note, key: const Key('askodoxDeskNote'), textAlign: TextAlign.center)))
            : ListView(padding: const EdgeInsets.all(16), children: [
                if (_note.isNotEmpty)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_note, key: const Key('askodoxDeskNote'), style: TextStyle(color: AskodoxLook.accentText, fontSize: 15))),
                if (data['joined'] == true) ...[
                  _title(askodoxWords(te, 'కొత్త లీడ్లు', 'New leads')),
                  if (fresh.isEmpty)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                            askodoxWords(te, 'ఇంకా లేవు. కస్టమర్ అవును అనగానే ఇక్కడికి వస్తాయి.', 'None yet. They come here as soon as a customer says yes.'),
                            style: TextStyle(color: AskodoxLook.muted, fontSize: 15))),
                  for (final lead in fresh) _lead(lead),
                  if (closed > 0)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text('${askodoxWords(te, 'క్లోజ్ అయినవి (90 రోజుల్లో)', 'Closed (in the last 90 days)')}: $closed',
                            style: TextStyle(color: AskodoxLook.good, fontSize: 15))),
                ],
                _title(askodoxWords(te, 'కస్టమర్‌కి ఇలా కనపడతారు', 'How customers see you')),
                _card([
                  TextField(
                      key: const Key('askodoxDeskName'),
                      controller: _name,
                      decoration: InputDecoration(labelText: askodoxWords(te, 'మీ పేరు', 'Your name'))),
                  const SizedBox(height: 10),
                  TextField(
                      key: const Key('askodoxDeskLine'),
                      controller: _line,
                      decoration: InputDecoration(
                          labelText: askodoxWords(te, 'సర్టిఫికెట్ లైన్', 'Certificate line'),
                          hintText: askodoxWords(te, 'ఉదా: PBPartners POSP, మీ కోడ్', 'For example: PBPartners POSP, your code'))),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, children: [
                    for (final t in _maps(data['topics']))
                      FilterChip(
                          key: Key('askodoxDeskTopic-${t['id']}'),
                          showCheckmark: false,
                          label: Text(_topicName('${t['id']}')),
                          selected: _topics.contains('${t['id']}'),
                          onSelected: (on) => setState(() => on ? _topics.add('${t['id']}') : _topics.remove('${t['id']}'))),
                  ]),
                  const SizedBox(height: 10),
                  TextField(
                      key: const Key('askodoxDeskOffers'),
                      controller: _offers,
                      minLines: 3,
                      maxLines: 8,
                      decoration: InputDecoration(
                          labelText: askodoxWords(te, 'మీరు ఇచ్చేవి, మీ మాటల్లో', 'What you offer, in your words'),
                          hintText: askodoxWords(te, 'AI కస్టమర్‌కి వీటి గురించే చెప్తుంది. రేట్లు ఇక్కడ రాస్తేనే చెప్తుంది.',
                              'The AI tells customers about these. It says a rate only when you write it here.'))),
                  const SizedBox(height: 12),
                  FilledButton(
                      key: const Key('askodoxDeskSave'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: _busy || _topics.isEmpty ? null : () => unawaited(_save()),
                      child: Text(data['joined'] == true
                          ? (open ? askodoxWords(te, 'సేవ్ చేయి', 'Save') : askodoxWords(te, 'మళ్ళీ ఆన్ చేయి', 'Turn on again'))
                          : askodoxWords(te, 'అవును, సెల్లర్‌గా చేరతాను', 'Yes, I join as a seller'))),
                  if (open)
                    TextButton(
                        key: const Key('askodoxDeskOff'),
                        onPressed: _busy ? null : () => unawaited(_save(open: false)),
                        child: Text(askodoxWords(te, 'కొన్ని రోజులు లీడ్లు వద్దు', 'No leads for some days'))),
                ]),
                _title(askodoxWords(te, 'నా కాగితాలు', 'My papers')),
                _card([
                  Text(askodoxWords(te, 'సర్టిఫికెట్లు ఇక్కడ పెట్టండి. లాక్ చేసి దాచుతాం, కస్టమర్లకు కనపడవు.', 'Put your certificates here. They are kept locked and customers never see them.'),
                      style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
                  for (final p in _maps(data['papers']))
                    Row(key: Key('askodoxPaper-${p['id']}'), children: [
                      Expanded(child: Text('${p['name']}', style: TextStyle(color: AskodoxLook.text, fontSize: 15))),
                      TextButton(
                          onPressed: _busy ? null : () => unawaited(_openPaper('${p['id']}')),
                          child: Text(askodoxWords(te, 'పంపు', 'Send'))),
                      TextButton(
                          onPressed: _busy ? null : () => unawaited(_ask((api) => api.delete<Map<String, Object?>>('$_path/papers/${p['id']}'))),
                          child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
                    ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                        child: OutlinedButton(
                            key: const Key('askodoxDeskAddPaper'),
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                            onPressed: _busy ? null : () => unawaited(_addPaper('files')),
                            child: Text(askodoxWords(te, 'PDF ఎంచుకో', 'Pick a PDF'), textAlign: TextAlign.center))),
                    const SizedBox(width: 8),
                    Expanded(
                        child: OutlinedButton(
                            key: const Key('askodoxDeskScanPaper'),
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                            onPressed: _busy ? null : () => unawaited(_addPaper('scan')),
                            child: Text(askodoxWords(te, 'ఫోటో తీయి', 'Take a photo'), textAlign: TextAlign.center))),
                  ]),
                ]),
              ]),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_common.dart';
import 'step_kit.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../shared/widgets/guess_chips.dart';

/// Canvas "Order" (owner 2026-11-29): a spoken order ("4 chicken biryani, 2 extra packets, 1 kilo mutton") -> ONE card
/// with each part and the person it goes to -> "OK, send" gives each part as a TASK to that person (their phone rings,
/// `pos_attendance.add_task`). The person for a part = whoever usually gets that job (the task chips learn it from the
/// tasks given before); a part nobody usually does stays with the counter (no task). Tap a row to change the person.
/// Nothing is sent before the button. Stock is not checked here.

const _fillers = {'order', 'ఆర్డర్', 'త్వరగా', 'quick', 'fast', 'please', 'జల్దీ', 'jaldi', 'ऑर्डर', 'जल्दी'};

/// The order's parts, as spoken: split at commas / "and" / "మరియు" / "aur"; filler-only parts dropped.
List<String> askodoxOrderSplitLines(String said) {
  final parts = said.split(RegExp(r'[,،;\n]+|\s+(?:and|మరియు|aur|और)\s+', caseSensitive: false));
  final out = <String>[];
  for (final raw in parts) {
    final words = raw.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    while (words.isNotEmpty && _fillers.contains(words.last.toLowerCase().replaceAll(RegExp(r'[.!?]'), ''))) {
      words.removeLast();
    }
    final line = words.join(' ').trim();
    if (line.replaceAll(RegExp(r'[\d\s.,×x*-]'), '').length >= 2) out.add(line);
  }
  return out.take(12).toList();
}

/// A job's words without numbers / signs (so "biryani × 4" and "2 biryani" are the same job).
String askodoxOrderJobKey(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[\d×x*.,:;!?()-]+'), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.length > 1)
    .join(' ');

/// The person who usually gets this part (from the task chips: `ref` = last 4 digits), or '' = the counter.
String askodoxOrderSplitPerson(String line, List<Map<String, Object?>> chips) {
  final key = askodoxOrderJobKey(line);
  if (key.isEmpty) return '';
  for (final c in chips) {
    final chip = askodoxOrderJobKey('${c['title'] ?? c['chip'] ?? ''}');
    final ref = '${c['ref'] ?? ''}';
    if (chip.isEmpty || ref.isEmpty) continue;
    if (key.contains(chip) || chip.contains(key)) return ref;
  }
  return '';
}

class AskodoxOrderSplitScreen extends ConsumerStatefulWidget {
  const AskodoxOrderSplitScreen({super.key, required this.businessId, this.said = ''});
  final String businessId;
  final String said;

  @override
  ConsumerState<AskodoxOrderSplitScreen> createState() => _OrderSplitState();
}

class _OrderSplitState extends ConsumerState<AskodoxOrderSplitScreen> {
  final _words = TextEditingController();
  List<AskodoxJson> _people = const [];
  List<AskodoxJson> _chips = const [];
  List<String> _lines = const [];
  final _who = <int, String>{};
  final _sent = <int>{};
  bool _loading = true;
  bool _busy = false;
  bool _done = false;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _words.text = widget.said;
    unawaited(_load());
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final today = await _repo.attendanceToday(widget.businessId);
      List<AskodoxJson> chips = const [];
      try {
        chips = await _repo.taskChips(widget.businessId);
      } catch (_) {
        // No chips yet: every part starts with the counter.
      }
      if (!mounted) return;
      setState(() {
        _people = askodoxPosList(today['people']);
        _chips = chips;
        _loading = false;
      });
      _read(widget.said);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  void _read(String said) {
    final lines = askodoxOrderSplitLines(said);
    final known = {for (final p in _people) '${p['ref']}'};
    setState(() {
      _lines = lines;
      _who.clear();
      _sent.clear();
      _done = false;
      for (final (i, l) in lines.indexed) {
        final ref0 = askodoxOrderSplitPerson(l, _chips);
        if (known.contains(ref0)) _who[i] = ref0;
      }
    });
  }

  String _name(String ref0) {
    for (final p in _people) {
      if ('${p['ref']}' == ref0) return '${p['name']}'.trim().isEmpty ? '••$ref0' : '${p['name']}';
    }
    return '••$ref0';
  }

  Future<void> _pick(int i) async {
    final te = _te;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          Text(_lines[i], style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
          const SizedBox(height: 8),
          ListTile(
            key: const Key('askodoxOrderSplitWho-counter'),
            leading: const Icon(Icons.point_of_sale_rounded),
            title: Text(askodoxWords(te, 'కౌంటర్ (ఎవరికీ పంపను)', 'Counter (send to nobody)')),
            onTap: () => Navigator.pop(sheet, ''),
          ),
          for (final p in _people)
            ListTile(
              key: ValueKey('askodoxOrderSplitWho-${p['ref']}'),
              leading: const Icon(Icons.person_rounded),
              title: Text(_name('${p['ref']}')),
              subtitle: Text('${p['role'] ?? ''}'),
              onTap: () => Navigator.pop(sheet, '${p['ref']}'),
            ),
        ]),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      if (chosen.isEmpty) {
        _who.remove(i);
      } else {
        _who[i] = chosen;
      }
    });
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      for (final (i, line) in _lines.indexed) {
        final ref0 = _who[i];
        if (ref0 == null || _sent.contains(i)) continue;
        await _repo.taskAdd(widget.businessId, line, ref0);
        if (mounted) setState(() => _sent.add(i));
      }
      if (mounted) setState(() => _done = true);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(int i, bool te) {
    final ref0 = _who[i];
    final sent = _sent.contains(i);
    final to = ref0 == null ? (askodoxWords(te, 'కౌంటర్', 'Counter')) : _name(ref0);
    return InkWell(
      key: ValueKey('askodoxOrderSplitRow-$i'),
      onTap: _busy || sent ? null : () => unawaited(_pick(i)),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: AskodoxLook.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_lines[i], style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
              const SizedBox(height: 2),
              Text(
                  sent
                      ? (te ? '$to కి పంపాను' : askodoxFill('Sent to {0}', [to]))
                      : ref0 == null
                          ? (askodoxWords(te, 'కౌంటర్‌లోనే (నొక్కి మార్చండి)', 'Stays at the counter (tap to change)'))
                          : (te ? '$to కి (నొక్కి మార్చండి)' : askodoxFill('To {0} (tap to change)', [to])),
                  style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
            ]),
          ),
          if (sent)
            Icon(Icons.check_circle_rounded, color: AskodoxLook.good)
          else
            Icon(Icons.swap_horiz_rounded, color: AskodoxLook.accentText),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final toSend = [for (final i in _who.keys) if (!_sent.contains(i)) i].length;
    return AskodoxStepScaffold(
      key: const Key('askodoxOrderSplit'),
      title: askodoxWords(te, 'ఆర్డర్ పంచు', 'Split an order'),
      question: askodoxWords(te, 'ఏ పని ఎవరికి?', 'Which part goes to whom?'),
      more: [
        AskodoxStepMore('askodoxOrderSplitTasks', askodoxWords(te, 'పనులు', 'Tasks'), Icons.checklist_rounded,
            () => context.push('/biz/${widget.businessId}/staff/tasks')),
      ],
      body: _loading
          ? const AskodoxPageLoading()
          : _error != null && _people.isEmpty
              ? AskodoxPosError(error: _error!, onRetry: _load)
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                  TextField(
                    key: const Key('askodoxOrderSplitWords'),
                    controller: _words,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.done,
                    onSubmitted: _read,
                    decoration: InputDecoration(
                      hintText: askodoxWords(te, 'ఆర్డర్ చెప్పండి / టైప్ చేయండి', 'Say or type the order'),
                      suffixIcon: IconButton(tooltip: askodoxIconTip(Icons.auto_fix_high_rounded), 
                          key: const Key('askodoxOrderSplitRead'),
                          icon: const Icon(Icons.auto_fix_high_rounded),
                          onPressed: () => _read(_words.text)),
                    ),
                  ),
                  AskodoxGuessChips(box: _words, te: te, guesses: const [
                    ('2 బిర్యానీ, 1 కోక్, డెలివరీ', '2 biryani, 1 coke, delivery'),
                    ('1 కేజీ చికెన్ కట్ చేసి పార్సిల్', '1 kg chicken, cut and packed'),
                  ]),
                  const SizedBox(height: 12),
                  if (_lines.isNotEmpty)
                    Container(
                      key: const Key('askodoxOrderSplitCard'),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                      decoration: BoxDecoration(
                          color: AskodoxLook.sheet,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AskodoxLook.line, width: 1.5)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text(askodoxWords(te, 'ఆర్డర్', 'Order'),
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
                        const SizedBox(height: 6),
                        for (var i = 0; i < _lines.length; i++) _row(i, te),
                      ]),
                    ),
                  if (_done) ...[
                    const SizedBox(height: 12),
                    Text(
                        _sent.isEmpty
                            ? (askodoxWords(te, 'ఎవరికీ పంపలేదు — అంతా కౌంటర్‌లోనే.', 'Nothing sent — all stays at the counter.'))
                            : (askodoxWords(te, 'పని పంపాను. వాళ్ళ ఫోన్ మోగుతుంది.', 'Sent. Their phones ring.')),
                        key: const Key('askodoxOrderSplitDone'),
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                  ],
                  const SizedBox(height: 8),
                  Text(
                      askodoxWords(te, 'ఎవరికి ఏ పని ఇస్తారో ASKODOX గుర్తుంచుకుని, తర్వాత అదే వ్యక్తిని ముందే చూపిస్తుంది.', 'ASKODOX remembers who gets which job and suggests the same person next time.'),
                      style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
                ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxOrderSplitSend'),
        label: _done ? (askodoxWords(te, 'అయిపోయింది', 'Done')) : (te ? 'ఓకే, పంపు ($toSend)' : askodoxFill('OK, send ({0})', [toSend])),
        icon: _done ? Icons.check_rounded : Icons.send_rounded,
        busy: _busy,
        onPressed: _done ? () => context.pop() : (toSend == 0 ? null : () => unawaited(_send())),
      ),
    );
  }
}

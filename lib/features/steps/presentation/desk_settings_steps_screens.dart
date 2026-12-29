import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/async/shown_at_once.dart';
import '../../fair_deal/fair_deal.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/my_payment_alerts_screen.dart' show askodoxStaffRoleLabel;
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_desk_manage_screens.dart' show askodoxDeskSteps;
import 'step_kit.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-11-24 (3-step design, batch 15): the order desk settings `/desk/:id/settings`. Top = ONE question (who hears
/// each step of an order), middle = ONE list (four steps, tap = pick the people), bottom = ONE big button (the staff page).
/// Table asks (water / gravy / the bill ...) and the welcome words are two more small screens reached from the menu ⋮; the
/// old page was removed 2026-12-11.
class AskodoxDeskSettingsStepsScreen extends ConsumerStatefulWidget {
  const AskodoxDeskSettingsStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxDeskSettingsStepsScreen> createState() => _DeskSettingsState();
}

class _DeskSettingsState extends ConsumerState<AskodoxDeskSettingsStepsScreen> {
  AskodoxJson? _data;
  Object? _error;
  List<AskodoxJson> _quick = const [];
  AskodoxJson? _welcome;
  List<String>? _payFirst; // kinds this shop wants paid first; null = not read yet
  String _view = 'main'; // main / table / welcome / pay
  final _custom = TextEditingController();
  final _hello = TextEditingController();
  final _again = TextEditingController();
  final _thanks = TextEditingController();
  bool _busy = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadWelcome());
    unawaited(_loadPay());
  }

  Future<void> _loadPay() async {
    try {
      final r = await _repo.orderRules(widget.businessId);
      if (mounted) setState(() => _payFirst = [for (final k in (r['pay_first'] as List? ?? const [])) '$k']);
    } catch (_) {}
  }

  /// Owner 2026-12-22: the SELLER decides when the money is paid; the customer sees it before ordering and says yes or no.
  Future<void> _setPay(String kind, bool first) async {
    final now = {...?_payFirst};
    first ? now.add(kind) : now.remove(kind);
    try {
      final r = await _repo.savePayFirst(widget.businessId, now.toList());
      if (mounted) setState(() => _payFirst = [for (final k in (r['pay_first'] as List? ?? const [])) '$k']);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      askodoxPosSnack(context, e.message(_te));
      if (e.code == 'no_upi') unawaited(context.push('/me/payment-methods'));
    }
  }

  @override
  void dispose() {
    _custom.dispose();
    _hello.dispose();
    _again.dispose();
    _thanks.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.deskSettings(widget.businessId);
      final q = await _repo.deskRequestSettings(widget.businessId);
      if (mounted) {
        setState(() {
          _data = d;
          _quick = askodoxPosList(q['requests']);
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  Future<void> _loadWelcome() async {
    try {
      final w = await _repo.welcomeSettings(widget.businessId);
      if (!mounted) return;
      setState(() {
        _welcome = w;
        _hello.text = '${w['hello'] ?? ''}';
        _again.text = '${w['again'] ?? ''}';
        _thanks.text = '${w['thanks'] ?? ''}';
      });
    } catch (_) {}
  }

  Future<void> _guard(Future<Object?> Function() action) async {
    try {
      await action();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  /// A person's tick is seen at once; the saves go one after the other, each on the answer of the one before it (two quick
  /// ticks lost the first one).
  late final _now = AskodoxShownAtOnce<bool>(() {
    if (mounted) setState(() {});
  });

  Future<void> _toggle(String step, String id, bool on) => _now.tap('$step $id', on, () async {
        final now = <String>{for (final x in (askodoxPosMap(_data?['routing'])[step] as List? ?? const [])) '$x'};
        on ? now.add(id) : now.remove(id);
        _data = await _repo.deskSettingsSave(widget.businessId, routing: {step: now.toList()});
      }, refused: (e) {
        if (mounted) askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(_te));
      });

  /// Who is ticked for [step] now: what the server said, with the ticks still on their way.
  Set<String> _chosen(String step) {
    final saved = ((askodoxPosMap(_data?['routing'])[step] as List?) ?? const []).map((e) => '$e').toSet();
    return {
      for (final p in askodoxPosList(_data?['people']))
        if (_now.of('$step ${p['id']}') ?? saved.contains('${p['id']}')) '${p['id']}',
    };
  }

  Future<void> _saveQuick({List<String>? off, List<AskodoxJson>? custom}) => _guard(() async {
        final q = await _repo.deskRequestSettingsSave(widget.businessId, off: off, custom: custom);
        if (mounted) setState(() => _quick = askodoxPosList(q['requests']));
        return null;
      });

  List<String> get _offKeys => [for (final r in _quick) if (r['custom'] != true && r['enabled'] != true) '${r['key']}'];
  List<AskodoxJson> get _customRows => [for (final r in _quick) if (r['custom'] == true) {'key': r['key'], 'en': r['en'], 'te': r['te']}];

  Future<void> _addQuick() async {
    final text = _custom.text.trim();
    if (text.isEmpty) return;
    _custom.clear();
    await _saveQuick(custom: [..._customRows, {'en': text, 'te': text}]);
  }

  Future<void> _saveWelcome({bool? enabled}) async {
    setState(() => _busy = true);
    await _guard(() async {
      final w = await _repo.saveWelcome(widget.businessId, {
        if (enabled != null) 'enabled': enabled,
        'hello': _hello.text.trim(),
        'again': _again.text.trim(),
        'thanks': _thanks.text.trim(),
      });
      if (mounted) {
        setState(() => _welcome = w);
        askodoxPosSnack(context, askodoxWords(_te, 'సేవ్ అయింది ✓', 'Saved ✓'));
      }
      return null;
    });
    if (mounted) setState(() => _busy = false);
  }

  List<String> _chosenNames(String step, List<AskodoxJson> people) {
    final chosen = _chosen(step);
    return [
      for (final p in people)
        if (chosen.contains('${p['id']}')) p['you'] == true ? (askodoxWords(_te, 'మీరు', 'You')) : '${p['label']}',
    ];
  }

  Future<void> _pickPeople((String, String, String) step, List<AskodoxJson> people) async {
    final te = _te;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final chosen = _chosen(step.$1);
        return SafeArea(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text(te ? step.$3 : askodoxInWords(step.$2), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 20)),
            Text(askodoxWords(te, 'ఎవరినీ ఎంచుకోకపోతే ఆ పాత్ర ఉన్నవాళ్లకి వెళ్తుంది.', 'If you choose nobody, the people of that role are told.'),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 6),
            for (final p in people)
              CheckboxListTile(
                key: Key('askodoxDeskStepsRoute-${step.$1}-${p['id']}'),
                contentPadding: EdgeInsets.zero,
                value: chosen.contains('${p['id']}'),
                title: Text(p['you'] == true ? (askodoxWords(te, 'మీరు', 'You')) : '${p['label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(askodoxStaffRoleLabel('${p['role']}', te)),
                onChanged: (v) async {
                  final saved = _toggle(step.$1, '${p['id']}', v ?? false);
                  setSheet(() {});
                  await saved;
                  if (ctx.mounted) setSheet(() {});
                },
              ),
          ]),
        );
      }),
    );
  }

  List<AskodoxStepMore> _more() {
    final te = _te;
    return [
      if (_view != 'main')
        AskodoxStepMore('askodoxDeskStepsMoreAlerts', askodoxWords(te, 'ఏ స్టెప్ ఎవరికి', 'Who hears each step'), Icons.notifications_active_rounded,
            () => setState(() => _view = 'main')),
      if (_view != 'table')
        AskodoxStepMore('askodoxDeskStepsMoreTable', askodoxWords(te, 'టేబుల్ దగ్గర అడిగేవి', 'What a table can ask for'), Icons.room_service_outlined,
            () => setState(() => _view = 'table')),
      if (_view != 'welcome')
        AskodoxStepMore('askodoxDeskStepsMoreWelcome', askodoxWords(te, 'స్వాగతం / ధన్యవాదాలు మాటలు', 'Welcome / thank-you words'), Icons.waving_hand_outlined,
            () => setState(() => _view = 'welcome')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'ఆర్డర్ అలర్ట్స్', 'Order alerts');
    if (_error != null) {
      return AskodoxStepScaffold(
        title: title,
        body: AskodoxPosError(error: _error!, onRetry: _load),
      );
    }
    if (_data == null) {
      return AskodoxStepScaffold(title: title, body: const AskodoxPageLoading());
    }
    if (_view == 'pay') return _pay(title);
    if (_view == 'table') return _table(title);
    if (_view == 'welcome') return _welcomeView(title);
    final people = askodoxPosList(_data?['people']);
    return AskodoxStepScaffold(
      key: const Key('askodoxDeskSettingsSteps'),
      title: title,
      question: askodoxWords(te, 'ఏ స్టెప్ ఎవరికి వినిపించాలి?', 'Who hears each step?'),
      hint: askodoxWords(te, 'ఎవరినీ ఎంచుకోకపోతే ఆ పాత్ర ఉన్నవాళ్లకి (మీకు కూడా) వెళ్తుంది.', 'If you choose nobody, the people of that role (and you) are told.'),
      more: _more(),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        AskodoxFairRuleCard(businessId: widget.businessId, te: te),
        if (_payFirst != null)
          AskodoxStepPersonRow(
            key: const Key('askodoxDeskStepsPay'),
            name: askodoxWords(te, 'డబ్బు ఎప్పుడు?', 'When is the money paid?'),
            sub: _payFirst!.isEmpty
                ? askodoxWords(te, 'అందినప్పుడే', 'On arrival')
                : [
                    if (_payFirst!.contains('delivery')) askodoxWords(te, 'డెలివరీ: ముందే', 'Delivery: first'),
                    if (_payFirst!.contains('takeaway')) askodoxWords(te, 'పార్సిల్: ముందే', 'Takeaway: pay first'),
                  ].join(', '),
            amount: '₹',
            onTap: () => setState(() => _view = 'pay'),
          ),
        for (final step in askodoxDeskSteps)
          Builder(builder: (context) {
            final names = _chosenNames(step.$1, people);
            return AskodoxStepPersonRow(
              key: Key('askodoxDeskStepsPick-${step.$1}'),
              name: te ? step.$3 : askodoxInWords(step.$2),
              sub: names.isEmpty ? (askodoxWords(te, 'పాత్ర ప్రకారం', 'By role')) : names.join(', '),
              amount: names.isEmpty ? (askodoxWords(te, 'పాత్ర', 'Role')) : '${names.length}',
              amountColor: names.isEmpty ? askodoxStepMuted : askodoxStepGreen,
              onTap: () => _pickPeople(step, people),
            );
          }),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxDeskStepsStaff'),
        label: askodoxWords(te, 'సిబ్బంది', 'Staff'),
        icon: Icons.people_alt_outlined,
        onPressed: () async {
          await context.push('/pos/${widget.businessId}/staff');
          if (mounted) await _load();
        },
      ),
    );
  }

  Widget _pay(String title) {
    final te = _te;
    final now = _payFirst ?? const <String>[];
    Widget kind(String id, String name) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ChoiceChip(
                key: Key('askodoxDeskStepsPayArrival-$id'),
                label: Text(askodoxWords(te, 'అందినప్పుడే డబ్బు', 'Pay when it arrives')),
                selected: !now.contains(id),
                onSelected: (_) => _setPay(id, false),
              ),
              ChoiceChip(
                key: Key('askodoxDeskStepsPayFirst-$id'),
                label: Text(askodoxWords(te, 'ముందే కట్టాలి', 'Payment first')),
                selected: now.contains(id),
                onSelected: (_) => _setPay(id, true),
              ),
            ]),
          ]),
        );
    return AskodoxStepScaffold(
      key: const Key('askodoxDeskStepsPayView'),
      title: title,
      question: askodoxWords(te, 'కస్టమర్ డబ్బు ఎప్పుడు కట్టాలి?', 'When does the customer pay?'),
      hint: askodoxWords(te, 'ముందే అంటే: మీరు ఆర్డర్ ఒప్పుకున్నాక కస్టమర్ మీ UPI కి కడతారు, తర్వాత మీరు మొదలుపెడతారు. కస్టమర్‌కి ఇది ఆర్డర్ ముందే కనిపిస్తుంది.',
          '"First" means: after you accept, the customer pays to your UPI, then you start. The customer sees this before ordering.'),
      onBack: () => setState(() => _view = 'main'),
      more: _more(),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        kind('delivery', askodoxWords(te, 'డెలివరీ', 'Delivery')),
        kind('takeaway', askodoxWords(te, 'పార్సిల్', 'Takeaway')),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxDeskStepsPayDone'),
        label: askodoxWords(te, 'సరే', 'Done'),
        icon: Icons.check_rounded,
        onPressed: () => setState(() => _view = 'main'),
      ),
    );
  }

  Widget _table(String title) {
    final te = _te;
    return AskodoxStepScaffold(
      key: const Key('askodoxDeskStepsTable'),
      title: title,
      question: askodoxWords(te, 'టేబుల్ దగ్గర ఏవి అడగవచ్చు?', 'What can a table ask for?'),
      hint: askodoxWords(te, 'ఆర్డర్ ఒప్పుకున్నాక కస్టమర్ నీళ్లు, గ్రేవీ, బిల్ లాంటివి అడుగుతారు. వెయిటర్‌కి టేబుల్ పేరుతో వెళ్తుంది.', 'After you accept the order the customer can ask for water, gravy, the bill... The waiter gets it with the table name.'),
      onBack: () => setState(() => _view = 'main'),
      more: _more(),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        for (final r in _quick)
          if (r['custom'] != true)
            SwitchListTile(
              key: Key('askodoxDeskStepsReq-${r['key']}'),
              contentPadding: EdgeInsets.zero,
              value: r['enabled'] == true,
              title: Text(te ? '${r['te']}' : '${r['en']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              onChanged: (v) {
                final off = _offKeys.toSet();
                v ? off.remove('${r['key']}') : off.add('${r['key']}');
                _saveQuick(off: off.toList());
              },
            )
          else
            ListTile(
              key: Key('askodoxDeskStepsReq-${r['key']}'),
              contentPadding: EdgeInsets.zero,
              title: Text('${r['en']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              trailing: IconButton(
                  tooltip: askodoxWords(te, 'తీసేయి', 'Remove'),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _saveQuick(custom: [for (final c in _customRows) if (c['key'] != r['key']) c])),
            ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('askodoxDeskStepsReqAdd'),
          controller: _custom,
          onSubmitted: (_) => _addQuick(),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: askodoxWords(te, 'మీ సొంతది చేర్చండి (ఉదా: అప్పడం)', 'Add your own (e.g. Papad)'),
            suffixIcon: IconButton(tooltip: askodoxIconTip(Icons.add), key: const Key('askodoxDeskStepsReqAddBtn'), icon: const Icon(Icons.add), onPressed: _addQuick),
          ),
        ),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxDeskStepsTableDone'),
        label: askodoxWords(te, 'సరే', 'Done'),
        icon: Icons.check_rounded,
        onPressed: () => setState(() => _view = 'main'),
      ),
    );
  }

  Widget _welcomeView(String title) {
    final te = _te;
    final w = _welcome;
    final defaults = askodoxPosMap(w?['defaults']);
    final on = w?['enabled'] == true;
    Widget box(String key, TextEditingController c, String label) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextField(
            key: Key('askodoxDeskStepsWelcome-$key'),
            controller: c,
            enabled: on,
            maxLength: 160,
            decoration: InputDecoration(
                isDense: true,
                border: const OutlineInputBorder(),
                labelText: label,
                hintText: '${defaults[key] ?? ''}',
                hintMaxLines: 2,
                counterText: ''),
          ),
        );
    return AskodoxStepScaffold(
      key: const Key('askodoxDeskStepsWelcome'),
      title: title,
      question: askodoxWords(te, 'కస్టమర్‌కి ఏం చెప్పాలి?', 'What do you say to the customer?'),
      hint: askodoxWords(te, '{name} = కస్టమర్ పేరు, {shop} = షాప్ పేరు. ఖాళీ = బూడిద రంగు మాట.', '{name} = the customer, {shop} = your shop. Empty = the grey text.'),
      onBack: () => setState(() => _view = 'main'),
      more: _more(),
      body: w == null
          ? const AskodoxPageLoading()
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
              SwitchListTile(
                key: const Key('askodoxDeskStepsWelcomeOn'),
                contentPadding: EdgeInsets.zero,
                value: on,
                title: Text(askodoxWords(te, '🙏 స్వాగతం / ధన్యవాదాలు', '🙏 Welcome / thank you'), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(askodoxWords(te, 'QR స్కాన్ చేయగానే స్వాగతం, ఆర్డర్ అయ్యాక ధన్యవాదాలు.', 'A welcome on the QR scan, a thank you after the order.')),
                onChanged: (v) => _saveWelcome(enabled: v),
              ),
              box('hello', _hello, askodoxWords(te, 'మొదటిసారి వచ్చినవారికి', 'First visit')),
              box('again', _again, askodoxWords(te, 'మళ్ళీ వచ్చినవారికి', 'Returning customer')),
              box('thanks', _thanks, askodoxWords(te, 'చివర్లో ధన్యవాదాలు', 'Thank you at the end')),
            ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxDeskStepsWelcomeSave'),
        label: askodoxWords(te, 'సేవ్', 'Save'),
        icon: Icons.check_rounded,
        busy: _busy,
        onPressed: on ? () => _saveWelcome() : null,
      ),
    );
  }
}

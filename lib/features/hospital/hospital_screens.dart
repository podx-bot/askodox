import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import 'hospital_logic.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/guess_chips.dart';

/// Hospital Kit (owner 2026-12-01, design canvas 7GstVrCKoiX5eHPG39xk3L): OP -> doctor -> prescription -> pharmacy ->
/// follow-up, for every clinic / hospital / dental / physio / vet (kit way 9). Every page works on a phone and opens
/// in two panes on a tablet (>= 900 px wide: entrance kiosk, doctor tab, pharmacy tab, reception).
const _wide = 900.0;
final askodoxOpQueueProvider = FutureProvider.autoDispose.family<AskodoxJson, String>(
    (ref, shop) => ref.watch(askodoxPosRepositoryProvider).opQueue(shop));
final askodoxOpDoctorsProvider = FutureProvider.autoDispose.family<AskodoxJson, String>(
    (ref, shop) => ref.watch(askodoxPosRepositoryProvider).opDoctors(shop));
final askodoxOpPharmacyProvider = FutureProvider.autoDispose.family<AskodoxJson, String>(
    (ref, shop) => ref.watch(askodoxPosRepositoryProvider).opPharmacy(shop));
final askodoxHealthHistoryProvider =
    FutureProvider.autoDispose<AskodoxJson>((ref) => ref.watch(askodoxPosRepositoryProvider).myHealthHistory());

bool _te(BuildContext context) => Localizations.localeOf(context).languageCode == 'te';

void _say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

String _problem(Object error, bool te) =>
    error is AskodoxPosException ? error.message(te) : (askodoxWords(te, 'ఇంటర్నెట్ చూసి మళ్ళీ నొక్కండి', 'Check the internet and tap again'));

Widget _failed(Object error, bool te, VoidCallback again) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_problem(error, te), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: again, child: Text(askodoxWords(te, 'మళ్ళీ', 'Try again'))),
        ]),
      ),
    );

Widget _tag(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
      child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
    );

Color _danger(BuildContext context) => Theme.of(context).colorScheme.error;

Widget _emergencyNote(BuildContext context, bool te) => Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: _danger(context).withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
      child: Text(
          askodoxWords(te, 'తీవ్రమైన నొప్పి, ఊపిరి ఆడకపోవడం, స్పృహ తప్పడం, రక్తం వాంతి ఉంటే క్యూ వద్దు. వెంటనే ఎమర్జెన్సీకి వెళ్ళండి / 108 కి కాల్ చేయండి.', 'Severe pain, cannot breathe, fainting, blood in vomit -- skip the queue, go to Emergency / call 108.'),
          style: TextStyle(color: _danger(context), fontWeight: FontWeight.w600)),
    );

// ------------------------------------------------------------------------------------------------ patient OP
/// The patient's own OP (their phone, `/hospital/:id`) or the entrance kiosk tab (`desk` = staff signed in on the
/// shop's tab, `/biz/:id/op/kiosk`): say what happened -> this hospital's doctor -> token.
class AskodoxHospitalOpScreen extends ConsumerStatefulWidget {
  const AskodoxHospitalOpScreen({super.key, required this.businessId, this.desk = false});
  final String businessId;
  final bool desk;

  @override
  ConsumerState<AskodoxHospitalOpScreen> createState() => _HospitalOpState();
}

class _HospitalOpState extends ConsumerState<AskodoxHospitalOpScreen> {
  final _what = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  AskodoxJson? _answer;
  AskodoxJson? _token;
  bool _busy = false;

  Future<void> _ask() async {
    final te = _te(context);
    if (_what.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final answer = await ref.read(askodoxPosRepositoryProvider).opSuggest(widget.businessId, _what.text, te: te);
      if (mounted) setState(() => _answer = answer);
    } catch (e) {
      if (mounted) _say(context, _problem(e, te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _book(AskodoxJson doctor) async {
    final te = _te(context);
    if (_name.text.trim().isEmpty) {
      _say(context, askodoxWords(te, 'పేరు రాయండి', 'Type the name'));
      return;
    }
    setState(() => _busy = true);
    final repo = ref.read(askodoxPosRepositoryProvider);
    final body = {'doctor_id': '${doctor['id']}', 'name': _name.text.trim(), 'complaint': _what.text.trim(),
      if (widget.desk) 'phone': _phone.text.trim()};
    try {
      final token = widget.desk ? await repo.opDeskToken(widget.businessId, body) : await repo.opMyToken(widget.businessId, body);
      if (mounted) setState(() => _token = token);
    } catch (e) {
      if (mounted) _say(context, _problem(e, te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _again() => setState(() {
        _token = null;
        _answer = null;
        _what.clear();
        _name.clear();
        _phone.clear();
      });

  @override
  Widget build(BuildContext context) {
    final te = _te(context);
    final answer = _answer;
    final token = _token;
    final big = widget.desk ? 20.0 : 16.0;
    final ask = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(askodoxWords(te, 'ఏమైంది? మీ మాటల్లో చెప్పండి', 'What happened? Say it in your words'),
          style: TextStyle(fontSize: big + 2, fontWeight: FontWeight.w800)),
      const SizedBox(height: 10),
      TextField(
        key: const Key('askodoxOpWhat'),
        controller: _what,
        minLines: 2,
        maxLines: 4,
        style: TextStyle(fontSize: big),
        decoration: InputDecoration(hintText: askodoxWords(te, 'ఉదా: 3 రోజులుగా కడుపు నొప్పి, కొంచెం జ్వరం', 'e.g. stomach pain for 3 days')),
      ),
      AskodoxGuessChips(box: _what, te: te, guesses: const [
        ('జ్వరం', 'Fever'),
        ('కడుపు నొప్పి', 'Stomach pain'),
        ('దగ్గు, జలుబు', 'Cough and cold'),
        ('ఒంటి నొప్పులు', 'Body pain'),
      ]),
      const SizedBox(height: 10),
      SizedBox(
        height: 56,
        child: FilledButton(
            key: const Key('askodoxOpAsk'),
            onPressed: _busy ? null : _ask,
            child: Text(askodoxWords(te, 'సరైన డాక్టర్‌ని చూపించు', 'Show the right doctor'), style: TextStyle(fontSize: big))),
      ),
      const SizedBox(height: 12),
      _emergencyNote(context, te),
    ]);
    Widget result;
    if (token != null) {
      result = Card(
        key: const Key('askodoxOpToken'),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxHkTokenLine(token['number'], token['ahead'], token['wait_minutes'], te),
                style: TextStyle(fontSize: big + 4, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
            const SizedBox(height: 6),
            Text('${token['doctor']}${'${token['room'] ?? ''}'.isEmpty ? '' : ' · ${askodoxWords(te, 'రూమ్', 'Room')} ${token['room']}'}',
                style: TextStyle(fontSize: big)),
            if (token['emergency'] == true) ...[const SizedBox(height: 10), _emergencyNote(context, te)],
            const SizedBox(height: 14),
            OutlinedButton(onPressed: _again, child: Text(askodoxWords(te, 'ఇంకో టోకెన్', 'Another token'))),
          ]),
        ),
      );
    } else if (answer != null) {
      final doctors = askodoxPosList(answer['doctors']);
      result = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (answer['emergency'] == true)
          Container(
            key: const Key('askodoxOpEmergency'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: _danger(context), borderRadius: BorderRadius.circular(14)),
            child: Text('${answer['message']}',
                style: TextStyle(color: AskodoxLook.sheet, fontSize: big, fontWeight: FontWeight.w800)),
          ),
        const SizedBox(height: 8),
        TextField(
            key: const Key('askodoxOpName'),
            controller: _name,
            style: TextStyle(fontSize: big),
            decoration: InputDecoration(labelText: askodoxWords(te, 'పేషెంట్ పేరు', 'Patient name'))),
        if (widget.desk)
          TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              style: TextStyle(fontSize: big),
              decoration: InputDecoration(labelText: askodoxWords(te, 'ఫోన్ (కావాలంటే — మందుల రిమైండర్ కోసం)', 'Phone (optional, for reminders)'))),
        const SizedBox(height: 10),
        if (doctors.isEmpty) Text(askodoxWords(te, 'ఇంకా డాక్టర్లను చేర్చలేదు', 'No doctors added yet')),
        for (final d in doctors)
          Card(
            child: ListTile(
              key: Key('askodoxOpDoctor-${d['id']}'),
              title: Text('${d['name']} · ${d['department_label']}', style: TextStyle(fontSize: big, fontWeight: FontWeight.w700)),
              subtitle: Text(d['today'] == true
                  ? (te ? 'ఈ రోజు ఉన్నారు · ${d['waiting']} మంది వెయిటింగ్ · సుమారు ${d['wait_minutes']} నిమి'
                      : askodoxFill('In today · {0} waiting · ~{1} min', [d['waiting'], d['wait_minutes']]))
                  : (askodoxWords(te, 'ఈ రోజు లేరు', 'Not in today'))),
              trailing: OutlinedButton(onPressed: _busy ? null : () => _book(d), child: Text(askodoxWords(te, 'టోకెన్', 'Token'))),
            ),
          ),
        const SizedBox(height: 6),
        Text('${answer['note']}', style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
      ]);
    } else {
      result = const SizedBox.shrink();
    }
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(widget.desk ? (askodoxWords(te, 'OP — ఎంట్రన్స్', 'OP -- entrance')) : (askodoxWords(te, 'OP టోకెన్', 'OP token')))),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= _wide
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: 420, child: SingleChildScrollView(child: ask)),
                    const SizedBox(width: 24),
                    Expanded(child: SingleChildScrollView(child: result)),
                  ]),
                )
              : ListView(padding: const EdgeInsets.all(16), children: [ask, const SizedBox(height: 16), result]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ reception / OP desk
class AskodoxOpDeskScreen extends ConsumerWidget {
  const AskodoxOpDeskScreen({super.key, required this.businessId});
  final String businessId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    final queue = ref.watch(askodoxOpQueueProvider(businessId));
    final doctors = ref.watch(askodoxOpDoctorsProvider(businessId));
    void reload() {
      ref.invalidate(askodoxOpQueueProvider(businessId));
      ref.invalidate(askodoxOpDoctorsProvider(businessId));
    }

    final repo = ref.read(askodoxPosRepositoryProvider);
    Future<void> status(String token, String value) async {
      try {
        await repo.opTokenStatus(businessId, token, value);
      } catch (e) {
        if (context.mounted) _say(context, _problem(e, te));
      }
      reload();
    }

    final doctorPane = doctors.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _failed(e, te, reload),
      data: (data) {
        final list = askodoxPosList(data['doctors']);
        return ListView(padding: const EdgeInsets.all(12), children: [
          Text(askodoxWords(te, 'డాక్టర్లు', 'Doctors'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          for (final d in list)
            Card(
              child: ListTile(
                title: Text('${d['name']}'),
                subtitle: Text('${d['department_label']} · ${d['start']}-${d['until']}'
                    '${'${d['room'] ?? ''}'.isEmpty ? '' : ' · ${d['room']}'}'),
                trailing: Text(te ? '${d['waiting']} వెయిటింగ్' : askodoxFill('{0} waiting', [d['waiting']])),
              ),
            ),
          OutlinedButton.icon(
            key: const Key('askodoxOpAddDoctor'),
            icon: const Icon(Icons.person_add_alt_1),
            label: Text(askodoxWords(te, 'డాక్టర్‌ని చేర్చు', 'Add a doctor')),
            onPressed: () async {
              final added = await showModalBottomSheet<bool>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => _DoctorSheet(businessId: businessId, departments: askodoxPosList(data['departments'])));
              if (added == true) reload();
            },
          ),
        ]);
      },
    );
    final queuePane = queue.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _failed(e, te, reload),
      data: (data) {
        final tokens = askodoxPosList(data['tokens']);
        return RefreshIndicator(
          onRefresh: () async => reload(),
          child: ListView(key: const Key('askodoxOpQueue'), padding: const EdgeInsets.all(12), children: [
            Text(te ? 'ఈ రోజు క్యూ · ${data['waiting']} వెయిటింగ్' : askodoxFill("Today's queue · {0} waiting", [data['waiting']]),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            if (tokens.isEmpty)
              Padding(padding: const EdgeInsets.all(16), child: Text(askodoxWords(te, 'ఇంకా టోకెన్లు లేవు', 'No tokens yet'))),
            for (final t in tokens)
              Card(
                child: ListTile(
                  key: Key('askodoxOpTokenRow-${t['id']}'),
                  leading: CircleAvatar(
                      backgroundColor: t['emergency'] == 1 ? _danger(context) : AskodoxLook.accentText,
                      foregroundColor: AskodoxLook.sheet,
                      child: Text('${t['number']}')),
                  title: Text('${t['name']}'),
                  subtitle: Text('${t['complaint']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  onTap: () => context.push('/biz/$businessId/op/token/${t['id']}'),
                  trailing: switch ('${t['status']}') {
                    'waiting' => FilledButton(onPressed: () => status('${t['id']}', 'in'), child: Text(askodoxWords(te, 'లోపలికి', 'Call in'))),
                    'in' => OutlinedButton(onPressed: () => status('${t['id']}', 'done'), child: Text(askodoxWords(te, 'అయింది', 'Done'))),
                    _ => _tag(askodoxWords(te, 'అయింది', 'Done'), AskodoxLook.good),
                  },
                ),
              ),
          ]),
        );
      },
    );
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'OP & డాక్టర్లు', 'OP & doctors')), actions: [
        IconButton(
            tooltip: askodoxWords(te, 'ఎంట్రన్స్ టాబ్', 'Entrance tab'),
            icon: const Icon(Icons.tablet_mac),
            onPressed: () => context.push('/biz/$businessId/op/kiosk')),
        IconButton(
            tooltip: askodoxWords(te, 'మెడికల్ షాప్', 'Pharmacy'),
            icon: const Icon(Icons.medication_outlined),
            onPressed: () => context.push('/biz/$businessId/pharmacy')),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('askodoxOpNewToken'),
        backgroundColor: AskodoxLook.accent,
        foregroundColor: AskodoxLook.onAccent,
        onPressed: () async {
          await context.push('/biz/$businessId/op/kiosk');
          reload();
        },
        icon: const Icon(Icons.confirmation_number_outlined),
        label: Text(askodoxWords(te, 'కొత్త టోకెన్', 'New token')),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= _wide
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 360, child: doctorPane),
                  const VerticalDivider(width: 1),
                  Expanded(child: queuePane),
                ])
              : DefaultTabController(
                  length: 2,
                  child: Column(children: [
                    TabBar(tabs: [Tab(text: askodoxWords(te, 'క్యూ', 'Queue')), Tab(text: askodoxWords(te, 'డాక్టర్లు', 'Doctors'))]),
                    Expanded(child: TabBarView(children: [queuePane, doctorPane])),
                  ]),
                ),
        ),
      ),
    );
  }
}

class _DoctorSheet extends ConsumerStatefulWidget {
  const _DoctorSheet({required this.businessId, required this.departments});
  final String businessId;
  final List<AskodoxJson> departments;

  @override
  ConsumerState<_DoctorSheet> createState() => _DoctorSheetState();
}

class _DoctorSheetState extends ConsumerState<_DoctorSheet> {
  final _name = TextEditingController();
  final _room = TextEditingController();
  final _start = TextEditingController(text: '09:00');
  final _until = TextEditingController(text: '17:00');
  String _dept = 'general_medicine';
  String _error = '';

  @override
  Widget build(BuildContext context) {
    final te = _te(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
          Text(askodoxWords(te, 'డాక్టర్‌ని చేర్చు', 'Add a doctor'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          TextField(
              key: const Key('askodoxOpDoctorName'),
              controller: _name,
              decoration: InputDecoration(labelText: askodoxWords(te, 'డాక్టర్ పేరు', 'Doctor name'))),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(isExpanded: true, 
            initialValue: _dept,
            decoration: InputDecoration(labelText: askodoxWords(te, 'విభాగం', 'Department')),
            items: [
              for (final d in widget.departments)
                DropdownMenuItem(value: '${d['key']}', child: Text('${d['label']}')),
            ],
            onChanged: (v) => setState(() => _dept = v ?? _dept),
          ),
          TextField(controller: _room, decoration: InputDecoration(labelText: askodoxWords(te, 'రూమ్', 'Room'))),
          Row(children: [
            Expanded(child: TextField(controller: _start, decoration: InputDecoration(labelText: askodoxWords(te, 'మొదలు', 'From')))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _until, decoration: InputDecoration(labelText: askodoxWords(te, 'వరకు', 'Until')))),
          ]),
          if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error, style: TextStyle(color: _danger(context)))),
          const SizedBox(height: 16),
          SizedBox(
            height: 56,
            child: FilledButton(
              key: const Key('askodoxOpDoctorSave'),
              onPressed: () async {
                try {
                  await ref.read(askodoxPosRepositoryProvider).opSaveDoctor(widget.businessId, {
                    'name': _name.text.trim(),
                    'department': _dept,
                    'room': _room.text.trim(),
                    'start': _start.text.trim(),
                    'until': _until.text.trim(),
                  });
                  if (context.mounted) Navigator.pop(context, true);
                } catch (e) {
                  if (mounted) setState(() => _error = _problem(e, te));
                }
              },
              child: Text(askodoxWords(te, 'సేవ్', 'Save')),
            ),
          ),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ doctor
class AskodoxDoctorTokenScreen extends ConsumerStatefulWidget {
  const AskodoxDoctorTokenScreen({super.key, required this.businessId, required this.tokenId});
  final String businessId;
  final String tokenId;

  @override
  ConsumerState<AskodoxDoctorTokenScreen> createState() => _DoctorTokenState();
}

class _RxRow {
  final medicine = TextEditingController();
  final dose = TextEditingController();
  final times = TextEditingController(text: '09:00,21:00');
  final days = TextEditingController(text: '5');
  String food = 'after';
  bool whenNeeded = false;

  Map<String, Object?> body() => askodoxHkLine(
      medicine: medicine.text,
      dose: dose.text,
      times: times.text,
      food: food,
      days: int.tryParse(days.text.trim()) ?? 1,
      whenNeeded: whenNeeded);
}

class _DoctorTokenState extends ConsumerState<AskodoxDoctorTokenScreen> {
  AskodoxJson? _patient;
  Object? _error;
  final _rows = <_RxRow>[_RxRow()];
  final _tests = TextEditingController();
  final _allergies = TextEditingController();
  String _followUp = '';
  AskodoxJson? _saved;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await ref.read(askodoxPosRepositoryProvider).opPatient(widget.businessId, widget.tokenId);
      if (mounted) {
        setState(() {
          _patient = p;
          _allergies.text = '${p['allergies'] ?? ''}';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save({bool confirmAllergy = false}) async {
    final te = _te(context);
    final lines = [for (final r in _rows) r.body()].where(askodoxHkLineReady).toList();
    if (lines.isEmpty) {
      _say(context, askodoxWords(te, 'మందు పేరు + టైమ్ రాయండి', 'Write a medicine and its times'));
      return;
    }
    setState(() => _busy = true);
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      if (_allergies.text.trim() != '${_patient?['allergies'] ?? ''}' && _patient?['known'] == true) {
        await repo.opAllergies(widget.businessId, widget.tokenId, _allergies.text.trim());
      }
      final saved = await repo.opPrescribe(widget.businessId, widget.tokenId,
          {'lines': lines, 'tests': _tests.text.trim(), 'follow_up': _followUp, 'confirm_allergy': confirmAllergy}, te: te);
      if (mounted) setState(() => _saved = saved);
    } on AskodoxPosException catch (e) {
      if (e.code == 'allergy' && mounted) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(askodoxWords(te, 'అలర్జీ హెచ్చరిక', 'Allergy warning')),
            content: Text(askodoxWords(te, 'ఈ పేషెంట్‌కి ఈ మందు పడదని అలర్జీ రాసి ఉంది. అయినా రాయాలా?', 'A recorded allergy matches this medicine. Prescribe anyway?')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(askodoxWords(te, 'మార్చుతా', 'I will change it'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(askodoxWords(te, 'అవును, రాయి', 'Yes, prescribe'))),
            ],
          ),
        );
        if (ok == true && mounted) {
          setState(() => _busy = false);
          return _save(confirmAllergy: true);
        }
      } else if (mounted) {
        _say(context, e.message(te));
      }
    } catch (e) {
      if (mounted) _say(context, _problem(e, te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te(context);
    final p = _patient;
    if (_error != null) return Scaffold(appBar: AskodoxAppBar(), body: _failed(_error!, te, _load));
    if (p == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final token = askodoxPosMap(p['token']);
    final saved = _saved;
    final history = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(askodoxWords(te, '30 సెకన్లలో హిస్టరీ', 'History in 30 seconds'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text('${askodoxWords(te, 'ఇప్పుడు', 'Now')}: ${token['complaint']}'),
      for (final v in askodoxPosList(p['visits'])) Text('${v['day']} · ${v['complaint']}'),
      for (final rx in askodoxPosList(p['prescriptions']))
        Text('${rx['day']} · ${[for (final l in askodoxPosList(rx['lines'])) l['medicine']].join(', ')}'),
      const SizedBox(height: 10),
      TextField(
          key: const Key('askodoxOpAllergies'),
          controller: _allergies,
          enabled: p['known'] == true,
          decoration: InputDecoration(
              labelText: askodoxWords(te, 'అలర్జీలు (కామాతో)', 'Allergies (put a comma between them)'),
              helperText: p['known'] == true ? null : (askodoxWords(te, 'ఫోన్ లేని టోకెన్', 'Token without a phone')))),
    ]);
    final rx = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(askodoxWords(te, 'ప్రిస్క్రిప్షన్', 'Prescription'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      for (var i = 0; i < _rows.length; i++) _rowEditor(_rows[i], i, te),
      TextButton.icon(
          onPressed: () => setState(() => _rows.add(_RxRow())),
          icon: const Icon(Icons.add),
          label: Text(askodoxWords(te, 'ఇంకో మందు', 'Another medicine'))),
      TextField(controller: _tests, decoration: InputDecoration(labelText: askodoxWords(te, 'టెస్ట్‌లు', 'Tests'))),
      TextButton.icon(
        icon: const Icon(Icons.event),
        label: Text(_followUp.isEmpty ? (askodoxWords(te, 'ఫాలో-అప్ తేదీ', 'Follow-up date')) : _followUp),
        onPressed: () async {
          final now = DateTime.now();
          final day = await showDatePicker(
              context: context, firstDate: now, lastDate: now.add(const Duration(days: 365)), initialDate: now.add(const Duration(days: 7)));
          if (day != null) {
            setState(() => _followUp =
                '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}');
          }
        },
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 56,
        child: FilledButton(
          key: const Key('askodoxOpPrescribe'),
          onPressed: _busy || saved != null ? null : () => _save(),
          child: Text(askodoxWords(te, 'సంతకం చేసి షాప్ + పేషెంట్‌కి పంపు', 'Sign and send to the pharmacy and patient')),
        ),
      ),
      Text(
          askodoxWords(te, 'మందు, డోస్, టైమ్ డాక్టర్ మాత్రమే నిర్ణయిస్తారు — ASKODOX రాసుకుని గుర్తు చేస్తుంది.', 'Only the doctor decides medicine, dose and time -- ASKODOX records and reminds.'),
          style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
      if (saved != null) ...[
        const SizedBox(height: 12),
        Card(
          key: const Key('askodoxOpRxSaved'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(askodoxWords(te, 'పంపాం ✓ · పేషెంట్ ఫోన్‌కి షెడ్యూల్', 'Sent ✓ · schedule on the patient\'s phone'),
                  style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.good)),
              for (final l in askodoxPosList(saved['lines']))
                Row(children: [
                  Expanded(child: Text('${l['medicine']}')),
                  _tag(askodoxHkStockLabel(l['stock'], te),
                      askodoxPosMap(l['stock'])['state'] == 'in_stock' ? AskodoxLook.good : AskodoxLook.accentText),
                ]),
            ]),
          ),
        ),
      ],
    ]);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text('#${token['number']} · ${token['name']}'), actions: [
        // Owner 2026-12-01: show the patient on their own body where it hurts (a drawing, never an X-ray).
        TextButton.icon(
          key: const Key('askodoxOpBodyView'),
          icon: const Icon(Icons.accessibility_new),
          label: const Text('Body View'),
          onPressed: () => launchUrl(Uri.parse(askodoxBodyViewUrl(te)), mode: LaunchMode.externalApplication),
        ),
      ]),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= _wide
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 340, child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: history)),
                  const VerticalDivider(width: 1),
                  Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: rx)),
                ])
              : ListView(padding: const EdgeInsets.all(16), children: [history, const Divider(height: 32), rx]),
        ),
      ),
    );
  }

  Widget _rowEditor(_RxRow r, int i, bool te) => Card(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(children: [
            Row(children: [
              Expanded(
                  flex: 3,
                  child: TextField(
                      key: Key('askodoxOpMedicine-$i'),
                      controller: r.medicine,
                      decoration: InputDecoration(labelText: askodoxWords(te, 'మందు', 'Medicine')))),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: TextField(controller: r.dose, decoration: InputDecoration(labelText: askodoxWords(te, 'డోస్', 'Dose')))),
            ]),
            Row(children: [
              Expanded(
                  flex: 3,
                  child: TextField(
                      controller: r.times,
                      enabled: !r.whenNeeded,
                      decoration: InputDecoration(labelText: askodoxWords(te, 'టైమ్ (09:00,21:00)', 'Times (09:00,21:00)')))),
              const SizedBox(width: 8),
              Expanded(
                  flex: 2,
                  child: TextField(
                      controller: r.days,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: askodoxWords(te, 'రోజులు', 'Days')))),
            ]),
            Wrap(spacing: 6, children: [
              for (final f in const ['before', 'after', 'any'])
                ChoiceChip(
                  label: Text(switch (f) {
                    'before' => askodoxWords(te, 'భోజనం ముందు', 'Before food'),
                    'after' => askodoxWords(te, 'భోజనం తర్వాత', 'After food'),
                    _ => askodoxWords(te, 'ఎప్పుడైనా', 'Any time'),
                  }),
                  selected: r.food == f,
                  onSelected: (_) => setState(() => r.food = f),
                ),
              FilterChip(
                label: Text(askodoxWords(te, 'అవసరమైతేనే', 'Only when needed')),
                selected: r.whenNeeded,
                onSelected: (v) => setState(() => r.whenNeeded = v),
              ),
            ]),
          ]),
        ),
      );
}

// ------------------------------------------------------------------------------------------------ pharmacy
class AskodoxPharmacyScreen extends ConsumerWidget {
  const AskodoxPharmacyScreen({super.key, required this.businessId});
  final String businessId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    final state = ref.watch(askodoxOpPharmacyProvider(businessId));
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'మెడికల్ షాప్ — ఈ రోజు ప్రిస్క్రిప్షన్లు', "Pharmacy -- today's prescriptions"))),
      body: SafeArea(
        child: state.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => _failed(e, te, () => ref.invalidate(askodoxOpPharmacyProvider(businessId))),
          data: (data) {
            final list = askodoxPosList(data['prescriptions']);
            return RefreshIndicator(
              onRefresh: () async => ref.invalidate(askodoxOpPharmacyProvider(businessId)),
              child: LayoutBuilder(
                builder: (context, box) => GridView.count(
                  key: const Key('askodoxPharmacyList'),
                  padding: const EdgeInsets.all(12),
                  crossAxisCount: box.maxWidth >= _wide ? 2 : 1,
                  childAspectRatio: box.maxWidth >= _wide ? 1.6 : 1.4,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  children: [
                    if (list.isEmpty) Center(child: Text(askodoxWords(te, 'ఈ రోజు ఇంకా ప్రిస్క్రిప్షన్లు లేవు', 'No prescriptions yet today'))),
                    for (final rx in list)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('#${rx['token']} · ${rx['name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 6),
                            for (final l in askodoxPosList(rx['lines']))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(children: [
                                  Expanded(
                                    child: Text('${l['medicine']} ${l['dose'] ?? ''} · '
                                        '${l['when_needed'] == true ? (askodoxWords(te, 'అవసరమైతేనే', 'when needed')) : l['times']}'),
                                  ),
                                  _tag(askodoxHkStockLabel(l['stock'], te),
                                      askodoxPosMap(l['stock'])['state'] == 'in_stock' ? AskodoxLook.good : AskodoxLook.accentText),
                                ]),
                              ),
                            const Spacer(),
                            Text(
                                askodoxWords(te, 'స్టాక్ లేకపోతే: వేరే కంపెనీ మందు డాక్టర్ OK చెప్పాకే', 'Out of stock: a substitute only after the doctor says OK'),
                                style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ patient history
class AskodoxHealthHistoryScreen extends ConsumerWidget {
  const AskodoxHealthHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = _te(context);
    final state = ref.watch(askodoxHealthHistoryProvider);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నా ట్రీట్మెంట్ హిస్టరీ', 'My treatment history'))),
      body: SafeArea(
        child: state.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => _failed(e, te, () => ref.invalidate(askodoxHealthHistoryProvider)),
          data: (data) {
            final visits = askodoxPosList(data['visits']);
            if (visits.isEmpty) {
              return Center(child: Text(askodoxWords(te, 'ఇంకా హాస్పిటల్ విజిట్‌లు లేవు', 'No hospital visits yet')));
            }
            return ListView(key: const Key('askodoxHealthHistory'), padding: const EdgeInsets.all(16), children: [
              for (final v in visits)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${v['day']} · ${v['hospital']}', style: TextStyle(color: AskodoxLook.muted)),
                      Text('${v['doctor'] ?? ''} · #${v['number']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      Text('${v['complaint']}'),
                      for (final l in askodoxPosList(askodoxPosMap(v['prescription'])['lines']))
                        Text('• ${l['medicine']} ${l['dose'] ?? ''}'),
                      if ('${askodoxPosMap(v['prescription'])['plan_id'] ?? ''}'.isNotEmpty)
                        TextButton(
                            onPressed: () => context.push('/me/follow-ups'),
                            child: Text(askodoxWords(te, 'మందుల షెడ్యూల్ చూడు', 'See the medicine schedule'))),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/pos_repository.dart';
import 'pos_common.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

/// Workers under an authority (owner plan 2026-11-24, design 73xSUHd4dbqVsLgRfCuX9X, steps 3-6).
/// `/pos/:id/team` = the authority (old page, stage 2 of tester advice 25). The worker's `/me/work` and the customer's
/// `/hire` are 3-step pages (lib/features/steps/).

List<AskodoxJson> _l(Object? v) => askodoxPosList(v);
String _s(Object? v) => v == null ? '' : '$v';

Future<void> _guard(BuildContext context, Future<void> Function() run) async {
  try {
    await run();
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
  }
}

Widget _section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 18, 0, 6),
      child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
    );

String _docName(String k, bool te) => switch (k) {
      'licence' => te ? 'లైసెన్స్' : 'Licence',
      'rc' => 'RC',
      'police_verification' => te ? 'పోలీస్ వెరిఫికేషన్' : 'Police verification',
      'passbook' => te ? 'పాస్‌బుక్' : 'Passbook',
      'nursing_certificate' => te ? 'నర్సింగ్ సర్టిఫికేట్' : 'Nursing certificate',
      _ => k,
    };

// ============================================================================ the authority
class AskodoxAuthorityTeamScreen extends ConsumerStatefulWidget {
  const AskodoxAuthorityTeamScreen({super.key, required this.businessId});

  final String businessId;

  @override
  ConsumerState<AskodoxAuthorityTeamScreen> createState() => _TeamState();
}

class _TeamState extends ConsumerState<AskodoxAuthorityTeamScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  AskodoxJson? _data;
  List<AskodoxJson> _cards = const [];
  List<AskodoxJson> _orders = const [];
  Object? _error;
  final _gst = TextEditingController();
  final _udyam = TextEditingController();
  final _address = TextEditingController();
  bool _agency = false;
  String _money = 'cash';
  final Map<String, TextEditingController> _prices = {};

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _id => widget.businessId;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _tabs.dispose();
    for (final c in [_gst, _udyam, _address, ..._prices.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await _repo.workforce(_id);
      var cards = const <AskodoxJson>[];
      var orders = const <AskodoxJson>[];
      if (data['can_browse'] == true) {
        cards = _l((await _repo.workerCards(_id))['cards']);
        orders = _l((await _repo.workforceOrders(_id))['orders']);
      }
      if (!mounted) return;
      final a = askodoxPosMap(data['authority']);
      setState(() {
        _data = data;
        _cards = cards;
        _orders = orders;
        _error = null;
        if (a.isNotEmpty) {
          _gst.text = _s(a['gstin']);
          _udyam.text = _s(a['udyam']);
          _address.text = _s(a['address']);
          _agency = a['agency'] == 1 || a['agency'] == true;
          _money = _s(a['assigned_money']).isEmpty ? 'cash' : _s(a['assigned_money']);
        }
        for (final t in _l(data['work_types'])) {
          final c = _prices.putIfAbsent(_s(t['key']), TextEditingController.new);
          if (c.text.isEmpty && t['price_paise'] != null) c.text = '${(t['price_paise'] as num) ~/ 100}';
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final data = _data;
    return Scaffold(
      key: const Key('askodoxAuthorityTeam'),
      appBar: AskodoxAppBar(
        title: Text(te ? 'పని వాళ్ళు & టీమ్' : 'Workers & team'),
        bottom: TabBar(controller: _tabs, isScrollable: true, tabs: [
          Tab(text: te ? 'టీమ్' : 'Team'),
          Tab(text: te ? 'కొత్తవాళ్ళు' : 'Find'),
          Tab(text: te ? 'ఆర్డర్లు' : 'Orders'),
          Tab(text: te ? 'రిజిస్ట్రేషన్' : 'Registration'),
        ]),
      ),
      body: data == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : AskodoxPosError(error: _error!, onRetry: _load))
          : TabBarView(controller: _tabs, children: [_team(data, te), _find(data, te), _ordersTab(te), _registration(data, te)]),
    );
  }

  Widget _team(AskodoxJson data, bool te) {
    final team = _l(data['team']);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(_s(data['adding_note']), style: const TextStyle(fontSize: 12, color: Color(0xFFCF4017))),
      if (team.isEmpty) Padding(padding: const EdgeInsets.only(top: 24), child: Text(te ? 'ఇంకా ఎవరూ లేరు' : 'Nobody yet')),
      for (final w in team)
        Card(
          child: ExpansionTile(
            key: ValueKey('askodoxTeamWorker-${w['user']}'),
            title: Text('${w['name']} · ${w['status'] == 'joined' ? (te ? 'చేరారు' : 'joined') : (te ? 'అడిగాం' : 'invited')}'),
            subtitle: Text([
              _l(w['work_types']).map((t) => te && _s(t['te']).isNotEmpty ? _s(t['te']) : _s(t['en'])).join(', '),
              '${w['jobs'] ?? 0} ${te ? 'పనులు' : 'jobs'}',
              if (w['rating'] != null) '${w['rating']} ⭐',
            ].join(' · ')),
            children: [
              if (_s(w['phone']).isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.call_rounded),
                  title: Text(_s(w['phone'])),
                  onTap: () => launchUrl(Uri(scheme: 'tel', path: _s(w['phone'])), mode: LaunchMode.externalApplication),
                ),
              for (final c in _l(w['suggested_checks']))
                CheckboxListTile(
                  value: askodoxPosMap(w['checks'])[_s(c['key'])] == true,
                  title: Text(te ? _s(c['te']) : _s(c['en'])),
                  onChanged: (v) => _guard(context, () async {
                    final checks = {
                      for (final e in askodoxPosMap(w['checks']).entries) e.key: e.value == true,
                      _s(c['key']): v == true,
                    };
                    await _repo.setWorkerChecks(_id, _s(w['user']), checks);
                    await _load();
                  }),
                ),
              if (w['status'] == 'joined')
                OverflowBar(alignment: MainAxisAlignment.end, children: [
                  TextButton.icon(
                    key: ValueKey('askodoxTeamDocs-${w['user']}'),
                    icon: const Icon(Icons.lock_open_rounded),
                    label: Text(te ? 'Documents (కోడ్)' : 'Documents (code)'),
                    onPressed: () => _openDocs(_s(w['user']), te),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.place_rounded),
                    label: Text(te ? 'నెలవారీ పోస్టింగ్' : 'Monthly posting'),
                    onPressed: () => _post(_s(w['user']), te),
                  ),
                  TextButton(
                    onPressed: () => _guard(context, () async {
                      await _repo.removeWorker(_id, _s(w['user']));
                      await _load();
                    }),
                    child: Text(te ? 'తీసేయి' : 'Remove'),
                  ),
                ]),
            ],
          ),
        ),
    ]);
  }

  Future<void> _openDocs(String worker, bool te) async {
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(te ? 'Worker చెప్పిన 6 అంకెల కోడ్' : "The worker's 6-digit code"),
        content: TextField(controller: code, keyboardType: TextInputType.number, maxLength: 6, autofocus: true),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(te ? 'చూడు' : 'View'))],
      ),
    );
    if (ok != true || !mounted) return;
    await _guard(context, () async {
      final opened = await _repo.openWorkerDocs(_id, worker, code.text.trim());
      final images = <(String, List<int>)>[];
      for (final d in _l(opened['docs'])) {
        final img = await _repo.workerDoc(_id, worker, _s(d['id']));
        images.add((_docName(_s(d['kind']), te), base64Decode(_s(img['image_base64']))));
      }
      if (!mounted) return;
      // View only: shown here, no save / share button; the code works once and the view ends in 10 minutes.
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AskodoxAppBar(title: Text(te ? 'చూడటానికి మాత్రమే' : 'View only')),
          body: ListView(children: [
            for (final (name, bytes) in images) ...[
              Padding(padding: const EdgeInsets.all(12), child: Text(name, style: const TextStyle(fontWeight: FontWeight.w900))),
              Image.memory(Uint8List.fromList(bytes)),
            ],
          ]),
        ),
      ));
    });
    code.dispose();
  }

  Future<void> _post(String worker, bool te) async {
    final site = TextEditingController();
    var night = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, set) => AlertDialog(
          title: Text(te ? 'నెలవారీ పోస్టింగ్' : 'Monthly posting'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: site, decoration: InputDecoration(labelText: te ? 'సైట్ / కంపెనీ' : 'Site / company')),
            SwitchListTile(
                value: night, onChanged: (v) => set(() => night = v), title: Text(te ? 'రాత్రి shift' : 'Night shift')),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(te ? 'పెట్టు' : 'Post'))],
        ),
      ),
    );
    if (ok == true && site.text.trim().isNotEmpty && mounted) {
      await _guard(context, () async {
        await _repo.addPosting(_id, {'worker': worker, 'site': site.text.trim(), 'shift': night ? 'night' : 'day'});
        if (mounted) askodoxPosSnack(context, te ? 'పోస్టింగ్ పెట్టాం ✓' : 'Posted ✓');
      });
    }
    site.dispose();
  }

  Widget _find(AskodoxJson data, bool te) {
    if (data['can_browse'] != true) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text(te
            ? 'GST లేదా Udyam నంబర్ ఉన్న businesses మాత్రమే కొత్త పని వాళ్ళను చూడగలవు. మీ సిబ్బందిని Staff పేజీలో ఫోన్ నంబర్ తో చేర్చుకోవచ్చు.'
            : 'Only businesses with a GST or Udyam number can find new workers. Add your own staff by phone on the Staff page.'),
        const SizedBox(height: 12),
        Text(_s(data['udyam_help']), style: const TextStyle(color: Color(0xFF29843E))),
      ]);
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (_cards.isEmpty) Text(te ? 'మీ ఏరియాలో ఇంకా కార్డులు లేవు' : 'No cards in your area yet'),
      for (final c in _cards)
        Card(
          child: ListTile(
            key: ValueKey('askodoxWorkerCard-${c['user']}'),
            title: Text('${c['name']}${c['badge'] == true ? ' · స్వతంత్రుడు' : ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text([
              _l(c['work_types']).map((t) => te && _s(t['te']).isNotEmpty ? _s(t['te']) : _s(t['en'])).join(', '),
              _s(c['town']),
              '${c['jobs'] ?? 0} ${te ? 'పనులు' : 'jobs'}',
              if (c['rating'] != null) '${c['rating']} ⭐',
              if (c['km_away'] != null) '${c['km_away']} km',
            ].where((x) => x.isNotEmpty).join(' · ')),
            trailing: FilledButton(
              key: ValueKey('askodoxWorkerInvite-${c['user']}'),
              onPressed: () => _guard(context, () async {
                await _repo.inviteWorker(_id, _s(c['user']), '');
                await _load();
                if (mounted) askodoxPosSnack(context, te ? 'అడిగాం – వాళ్ళు ఒప్పుకుంటేనే చేరతారు' : 'Asked – they join only if they accept');
              }),
              child: Text(te ? 'చేర్చుకోమని అడుగు' : 'Invite'),
            ),
          ),
        ),
    ]);
  }

  Widget _ordersTab(bool te) {
    final team = _l(_data?['team']).where((w) => w['status'] == 'joined').toList();
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (_orders.isEmpty) Text(te ? 'ఇంకా ఆర్డర్లు లేవు' : 'No orders yet'),
      for (final o in _orders)
        Card(
          child: ListTile(
            key: ValueKey('askodoxAuthorityOrder-${o['id']}'),
            title: Text('${o['label']} ${te ? o['work_te'] : o['work_en']} · ${o['place'] ?? ''}'),
            subtitle: Text([
              _s(o['status']),
              if (_s(o['worker_name']).isNotEmpty) _s(o['worker_name']),
              if (o['taken_by'] == 'worker') te ? 'తనే ఒప్పుకున్నారు – క్యాష్' : 'took it – cash',
              for (final c in _l(o['complaints'])) '⚠ ${c['text']}',
            ].join(' · ')),
            trailing: o['status'] == 'open' && team.isNotEmpty
                ? PopupMenuButton<String>(
                    key: ValueKey('askodoxAuthorityAssign-${o['id']}'),
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    onSelected: (worker) => _assign(_s(o['id']), worker, te),
                    itemBuilder: (_) => [for (final w in team) PopupMenuItem(value: _s(w['user']), child: Text(_s(w['name'])))],
                  )
                : (o['status'] == 'done' && ((o['share_paise'] as num?) ?? 0) == 0
                    ? TextButton(onPressed: () => _share(_s(o['id']), te), child: Text(te ? 'ఇచ్చాను ₹' : 'Paid ₹'))
                    : null),
          ),
        ),
    ]);
  }

  Future<void> _assign(String orderId, String worker, bool te) async {
    try {
      await _repo.assignWorkOrder(_id, orderId, worker);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (e.code != 'home_entry') {
        askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
        return;
      }
      final go = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          content: Text(te
              ? 'ఈ పని ఇంటి లోపల. ఈ వ్యక్తికి పోలీస్ వెరిఫికేషన్ టిక్ లేదు. అయినా పంపాలా?'
              : 'This work is inside a home and police verification is not ticked. Send anyway?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(te ? 'వద్దు' : 'No')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(te ? 'పంపు' : 'Send')),
          ],
        ),
      );
      if (go == true && mounted) await _guard(context, () => _repo.assignWorkOrder(_id, orderId, worker, money: 'confirm_home'));
    }
    await _load();
  }

  Future<void> _share(String orderId, bool te) async {
    final amount = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(te ? 'వాళ్ళకి ఎంత ఇచ్చారు? (రికార్డ్ మాత్రమే)' : 'How much did you give? (record only)'),
        content: TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(prefixText: '₹ ')),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(te ? 'సేవ్' : 'Save'))],
      ),
    );
    if (ok == true && mounted) {
      await _guard(context, () => _repo.recordWorkShare(_id, orderId, ((int.tryParse(amount.text.trim()) ?? 0) * 100)));
      await _load();
    }
    amount.dispose();
  }

  Widget _registration(AskodoxJson data, bool te) {
    final types = _l(data['work_types']);
    return ListView(padding: const EdgeInsets.all(16), children: [
      TextField(
          key: const Key('askodoxAuthorityGst'),
          controller: _gst,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: te ? 'GST నంబర్' : 'GST number', border: const OutlineInputBorder())),
      const SizedBox(height: 8),
      TextField(
          key: const Key('askodoxAuthorityUdyam'),
          controller: _udyam,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: te ? 'లేదా Udyam నంబర్' : 'or Udyam number', border: const OutlineInputBorder())),
      const SizedBox(height: 8),
      TextField(
          controller: _address,
          decoration: InputDecoration(
              labelText: te ? 'సర్టిఫికేట్ లోని అడ్రస్' : 'Address on the certificate', border: const OutlineInputBorder())),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _agency,
        onChanged: (v) => setState(() => _agency = v),
        title: Text(te ? 'మ్యాన్‌పవర్ / HR (అన్ని రకాల పనులు)' : 'Manpower / HR (every kind of work)'),
      ),
      Text(te ? 'మీరు ఇచ్చిన ఆర్డర్ల డబ్బు ఎలా?' : 'Money for orders YOU assign', style: const TextStyle(fontWeight: FontWeight.w800)),
      Wrap(spacing: 8, children: [
        for (final m in const ['cash', 'upi', 'both'])
          ChoiceChip(
            selected: _money == m,
            label: Text(switch (m) {
              'cash' => te ? 'క్యాష్' : 'Cash',
              'upi' => te ? 'నా UPI' : 'My UPI',
              _ => te ? 'రెండూ' : 'Both',
            }),
            onSelected: (_) => setState(() => _money = m),
          ),
      ]),
      Text(te ? 'Worker తనే ఒప్పుకున్న ఆర్డర్ = ఎప్పుడూ క్యాష్, worker దగ్గర.' : 'An order the worker takes himself = always cash, with him.',
          style: const TextStyle(fontSize: 12, color: Color(0xFF594430))),
      _section(te ? 'మీ ధరలు (కస్టమర్ కి కనిపిస్తాయి)' : 'Your prices (customers see them)'),
      for (final t in types)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            controller: _prices.putIfAbsent(_s(t['key']), TextEditingController.new),
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
                labelText: te && _s(t['te']).isNotEmpty ? _s(t['te']) : _s(t['en']),
                prefixText: '₹ ',
                border: const OutlineInputBorder()),
          ),
        ),
      const SizedBox(height: 8),
      SizedBox(
        height: 54,
        child: FilledButton(
          key: const Key('askodoxAuthoritySave'),
          onPressed: () => _guard(context, () async {
            await _repo.setWorkforce(_id, {
              'gstin': _gst.text.trim(),
              'udyam': _udyam.text.trim(),
              'address': _address.text.trim(),
              'agency': _agency,
              'assigned_money': _money,
              'prices': {
                for (final e in _prices.entries)
                  if (int.tryParse(e.value.text.trim()) != null) e.key: int.parse(e.value.text.trim()) * 100,
              },
            });
            await _load();
            if (mounted) askodoxPosSnack(context, te ? 'సేవ్ అయింది ✓' : 'Saved ✓');
          }),
          child: Text(te ? 'సేవ్' : 'Save'),
        ),
      ),
      const SizedBox(height: 12),
      Text(_s(data['udyam_help']), style: const TextStyle(color: Color(0xFF29843E))),
    ]);
  }
}


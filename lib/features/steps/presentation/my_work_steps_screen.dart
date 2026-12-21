import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../location/application/location_controller.dart' show deviceLocationGatewayProvider;
import '../../location/domain/geo_models.dart' show LocationPermissionStatus;
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/delivery_jobs_screens.dart' show askodoxRupee;
import '../../pos/presentation/pos_common.dart';
import 'live_face_screen.dart';
import 'step_kit.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart' show askodoxCameraClaim, askodoxCameraDone;
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';

/// Owner 2026-11-25 (3-step design, batch 25): a worker's own page `/me/work`.
/// No card yet = 3 steps (what work -> name, town, 18+ -> ✓ card up). With a card: top = ONE number (things waiting for
/// me), middle = ONE list (work offered, my jobs, site postings, invites, businesses I am in), bottom = ONE big button
/// (open the first waiting thing). Card + badge (with "change card": work, town, distance, day / night / Sundays, Udyam,
/// UPI) and documents live in ⋮. The old page was removed 2026-12-11 (tester advice 25, stage 2): its card form is the
/// change-card sheet here. The worker's number never leaves until they join.
class AskodoxMyWorkStepsScreen extends ConsumerStatefulWidget {
  const AskodoxMyWorkStepsScreen({super.key});

  @override
  ConsumerState<AskodoxMyWorkStepsScreen> createState() => _MyWorkStepsState();
}

const _docKinds = ['licence', 'rc', 'police_verification', 'passbook', 'nursing_certificate'];

String _docName(String k, bool te) => switch (k) {
      'licence' => askodoxWords(te, 'లైసెన్స్', 'Licence'),
      'rc' => 'RC',
      'police_verification' => askodoxWords(te, 'పోలీస్ వెరిఫికేషన్', 'Police verification'),
      'passbook' => askodoxWords(te, 'పాస్‌బుక్', 'Passbook'),
      'nursing_certificate' => askodoxWords(te, 'నర్సింగ్ సర్టిఫికేట్', 'Nursing certificate'),
      _ => k,
    };

class _MyWorkStepsState extends ConsumerState<AskodoxMyWorkStepsScreen> {
  AskodoxJson? _me;
  AskodoxJson _orders = const {};
  Object? _error;
  int _setupStep = 1;
  bool _saving = false;
  bool _adult = false;
  final Set<String> _types = {};
  final _name = TextEditingController();
  final _town = TextEditingController();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    _town.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final me = await _repo.myWork();
      AskodoxJson orders = const {};
      if (me['worker'] != null) orders = await _repo.workOrders();
      if (!mounted) return;
      setState(() {
        _me = me;
        _orders = orders;
        _error = null;
      });
    } catch (e) {
      if (mounted && _me == null) setState(() => _error = e);
    }
  }

  Future<void> _do(Future<Object?> Function() call, {String? done}) async {
    try {
      await call();
      if (done != null && mounted) askodoxPosSnack(context, done);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  String _work(AskodoxJson t) => _te && '${t['te'] ?? ''}'.isNotEmpty ? '${t['te']}' : '${t['en'] ?? t['key'] ?? ''}';

  Future<void> _saveCard() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _repo.saveMyWork({
        'name': _name.text.trim(),
        'work_types': _types.toList(),
        'town': _town.text.trim(),
        'km': 10,
        'free_when': const ['day'],
        'adult': _adult,
        'udyam': '',
        'upi': '',
      });
      if (mounted) askodoxPosSnack(context, askodoxWords(_te, '✓ మీ కార్డ్ పెట్టాం', '✓ Your card is up'));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addDoc(String kind) => _do(() async {
        if (!await askodoxCameraClaim(context)) return null; // camera eyes may hold the camera (phase 3 F)
        final file = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1200, imageQuality: 70);
        askodoxCameraDone();
        if (file == null) return null;
        final bytes = await file.readAsBytes();
        return _repo.addWorkDoc(kind, base64Encode(bytes), 'image/jpeg');
      });

  Future<void> _siteIn(String postingId) async {
    final te = _te;
    final face = await askodoxLiveFaceCheck(context, te: te);
    if (face == null || !mounted) return;
    double? lat, lon;
    try {
      final gate = ref.read(deviceLocationGatewayProvider);
      if (await gate.ensurePermission() == LocationPermissionStatus.granted) {
        final p = await gate.getCurrentPosition();
        lat = p?.latitude;
        lon = p?.longitude;
      }
    } catch (_) {}
    await _do(() => _repo.siteAttendance(postingId, lat, lon), done: askodoxWords(te, 'హాజరు వేశాం ✓', 'Attendance marked ✓'));
  }

  /// One sheet with a title, a line and big buttons; returns the chosen value.
  Future<String?> _ask(String title, String line, List<(String, String, bool)> buttons, String keyBase) =>
      showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              if (line.isNotEmpty) Text(line, style: TextStyle(color: askodoxStepMuted)),
              const SizedBox(height: 12),
              for (final (value, label, main) in buttons) ...[
                main
                    ? FilledButton(
                        key: ValueKey('$keyBase-$value'),
                        style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                        onPressed: () => Navigator.pop(ctx, value),
                        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)))
                    : OutlinedButton(
                        key: ValueKey('$keyBase-$value'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                        onPressed: () => Navigator.pop(ctx, value),
                        child: Text(label)),
                const SizedBox(height: 8),
              ],
            ]),
          ),
        ),
      );

  Future<void> _offer(AskodoxJson o) async {
    final te = _te;
    final id = '${o['id']}';
    final v = await _ask(
      '${o['label'] ?? ''} ${te ? o['work_te'] ?? '' : o['work_en'] ?? ''}'.trim(),
      ['${o['authority'] ?? ''}', '${o['place'] ?? ''}', '${o['at_text'] ?? ''}'].where((x) => x.isNotEmpty).join(' · '),
      [('take', askodoxWords(te, 'వెళ్తా', 'Take'), true), ('no', askodoxWords(te, 'కుదరదు', 'No'), false)],
      'askodoxMyWorkStepsOffer-$id',
    );
    if (v == null || !mounted) return;
    await _do(() => _repo.answerWorkOrder(id, v == 'take'));
  }

  Future<void> _job(AskodoxJson o) async {
    final te = _te;
    final id = '${o['id']}';
    final share = askodoxPosInt(o['share_paise']);
    final done = '${o['status']}' == 'done';
    if (done && (share <= 0 || o['share_ack'] == true)) return;
    final v = await _ask(
      '${o['label'] ?? ''} ${te ? o['work_te'] ?? '' : o['work_en'] ?? ''}'.trim(),
      [
        '${o['place'] ?? ''}',
        if (o['money_mode'] == 'cash') askodoxWords(te, 'క్యాష్ – మీరే తీసుకోండి', 'Cash – you collect'),
        if (o['money_mode'] == 'upi') askodoxWords(te, 'డబ్బు business UPI కి', 'Money to the business UPI'),
        if (share > 0) '${askodoxWords(te, 'మీకు', 'You got')} ${askodoxRupee(share)}',
      ].where((x) => x.isNotEmpty).join(' · '),
      done ? [('got', askodoxWords(te, 'డబ్బు అందింది', 'Money received'), true)] : [('done', askodoxWords(te, 'పని అయింది', 'Job done'), true)],
      'askodoxMyWorkStepsJobDo-$id',
    );
    if (v == null || !mounted) return;
    await _do(() => v == 'got' ? _repo.workShareReceived(id) : _repo.workOrderDone(id));
  }

  Future<void> _link(AskodoxJson l) async {
    final te = _te;
    final id = '${l['business_id']}';
    if ('${l['status']}' == 'invited') {
      final asks = '${l['asks'] ?? ''}';
      final v = await _ask(
        '${l['name'] ?? ''}',
        '${askodoxWords(te, 'మిమ్మల్ని చేర్చుకోవాలనుకుంటోంది', 'Wants you to join')}${asks.isEmpty ? '' : ' · ${te ? 'అడుగుతున్నవి' : 'asks'}: $asks'}',
        [('join', askodoxWords(te, 'చేరుతా', 'Join'), true), ('no', askodoxWords(te, 'వద్దు', 'No'), false)],
        'askodoxMyWorkStepsInvite-$id',
      );
      if (v == null || !mounted) return;
      await _do(() => _repo.answerWorkInvite(id, v == 'join'));
      return;
    }
    final v = await _ask(
      '${l['name'] ?? ''}',
      askodoxWords(te, 'మీరు ఇక్కడ చేరారు', 'You joined here'),
      [('code', askodoxWords(te, 'Documents చూపించే కోడ్', 'Code to show documents'), true), ('leave', askodoxWords(te, 'వదిలేయి', 'Leave'), false)],
      'askodoxMyWorkStepsLink-$id',
    );
    if (v == null || !mounted) return;
    if (v == 'leave') {
      final sure = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(te ? '${l['name']} వదిలేయాలా?' : 'Leave ${l['name']}?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'No'))),
            FilledButton(
                key: const Key('askodoxMyWorkStepsLeaveYes'),
                onPressed: () => Navigator.pop(d, true),
                child: Text(askodoxWords(te, 'వదిలేయి', 'Leave'))),
          ],
        ),
      );
      if (sure == true && mounted) await _do(() => _repo.leaveWork(id));
      return;
    }
    try {
      final r = await _repo.workDocCode(id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(askodoxWords(te, 'Documents చూపించే కోడ్', 'Code to show documents')),
          content: Text('${r['code']}\n${te ? '${r['minutes']} నిమిషాలు, ఒక్కసారే' : '${r['minutes']} minutes, one time'}',
              key: const Key('askodoxMyWorkStepsDocCode'),
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 4)),
          actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(askodoxWords(te, 'సరే', 'OK')))],
        ),
      );
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.detail.isEmpty ? e.kind : e.detail);
    }
  }

  Future<void> _cardSheet(AskodoxJson me) async {
    final te = _te;
    final w = askodoxPosMap(me['worker']);
    final badge = askodoxPosMap(me['badge']);
    final need = askodoxPosMap(badge['need']);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          key: const Key('askodoxMyWorkStepsCardSheet'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${w['name'] ?? ''}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            Text([
              askodoxPosList(w['work_types']).map(_work).join(', '),
              '${w['jobs'] ?? 0} ${te ? 'పనులు' : 'jobs'}',
              if (w['rating'] != null) '${w['rating']} ⭐',
            ].join(' · ')),
            const SizedBox(height: 14),
            Text(badge['has'] == true ? (askodoxWords(te, '✓ స్వతంత్రుడు', '✓ Independent')) : (askodoxWords(te, 'స్వతంత్రుడు అవ్వాలంటే', 'To become independent')),
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            for (final e in askodoxPosMap(badge['steps']).entries)
              Text('${e.value == true ? '✓' : '○'} ${switch (e.key) {
                'days' => te ? '${need['days']} రోజులు ఒక business కింద' : '${need['days']} days under a business',
                'jobs' => te ? '${need['jobs']} పనులు' : '${need['jobs']} jobs',
                'rating' => te ? 'రేటింగ్ ${need['rating']}+' : 'Rating ${need['rating']}+',
                'complaints' => askodoxWords(te, 'ఫిర్యాదులు లేవు', 'No open complaints'),
                _ => askodoxWords(te, 'మీ Udyam నంబర్', 'Your Udyam number'),
              }}'),
            if ('${me['reject_note'] ?? ''}'.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${me['reject_note']}', style: const TextStyle(fontSize: 12, color: Color(0xFFCF4017))),
              ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('askodoxMyWorkStepsEdit'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: () {
                Navigator.pop(ctx);
                unawaited(_editCard(me));
              },
              icon: const Icon(Icons.edit_rounded),
              label: Text(askodoxWords(te, 'కార్డ్ మార్చు (దూరం, సమయం, UPI)', 'Change card (distance, time, UPI)')),
            ),
          ]),
        ),
      ),
    );
  }

  /// Change the card: the same fields the card was made with, filled from the saved card; Save = the person's yes.
  Future<void> _editCard(AskodoxJson me) async {
    final body = await showModalBottomSheet<AskodoxJson>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _CardEditSheet(me: me, te: _te, work: _work),
    );
    if (body == null || !mounted) return;
    await _do(() => _repo.saveMyWork(body), done: askodoxWords(_te, '✓ కార్డ్ మార్చాం', '✓ Card changed'));
  }

  Future<void> _docsSheet(AskodoxJson me) async {
    final te = _te;
    final have = {for (final d in askodoxPosList(me['docs'])) '${d['kind']}'};
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'నా documents', 'My documents'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text(askodoxWords(te, 'మీరు ఇచ్చే కోడ్ తోనే చూస్తారు. ఫోటో తీయడానికి నొక్కండి.', 'Seen only with your code. Tap to take a photo.'),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 8),
            for (final k in _docKinds)
              ListTile(
                key: ValueKey('askodoxMyWorkStepsDoc-$k'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(have.contains(k) ? Icons.check_circle_rounded : Icons.photo_camera_rounded,
                    color: have.contains(k) ? askodoxStepGreen : askodoxStepMuted),
                title: Text(_docName(k, te), style: const TextStyle(fontWeight: FontWeight.w800)),
                onTap: () => Navigator.pop(ctx, k),
              ),
          ]),
        ),
      ),
    );
    if (kind != null && mounted) await _addDoc(kind);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'నేను పని చేస్తా', 'I want work');
    if (_error != null) return AskodoxStepScaffold(title: title, body: AskodoxPosError(error: _error!, onRetry: _load));
    final me = _me;
    if (me == null) return AskodoxStepScaffold(title: title, body: const Center(child: CircularProgressIndicator()));
    if (me['worker'] == null) return _setup(me, title);
    return _overview(me, title);
  }

  // ------------------------------------------------------------------ no card yet: 3 steps
  Widget _setup(AskodoxJson me, String title) {
    final te = _te;
    if (_setupStep == 1) {
      return AskodoxStepScaffold(
        key: const Key('askodoxMyWorkSteps'),
        title: title,
        step: 1,
        question: askodoxWords(te, 'ఏ పని చేస్తారు?', 'What work do you do?'),
        hint: askodoxWords(te, 'ఒకటి లేదా ఎక్కువ ఎంచుకోండి', 'Pick one or more'),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          for (final t in askodoxPosList(me['work_types']))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AskodoxStepChoice(
                key: ValueKey('askodoxMyWorkStepsType-${t['key']}'),
                icon: _types.contains('${t['key']}') ? Icons.check_circle_rounded : Icons.work_outline_rounded,
                color: askodoxStepGreen,
                title: _work(t),
                sub: '',
                selected: _types.contains('${t['key']}'),
                onTap: () => setState(() => _types.contains('${t['key']}') ? _types.remove('${t['key']}') : _types.add('${t['key']}')),
              ),
            ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxMyWorkStepsNext'),
          label: askodoxWords(te, 'తర్వాత', 'Next'),
          icon: Icons.arrow_forward_rounded,
          onPressed: _types.isEmpty ? null : () => setState(() => _setupStep = 2),
        ),
      );
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxMyWorkSteps'),
      title: title,
      step: 2,
      question: askodoxWords(te, 'మీ పేరు, ఊరు?', 'Your name and town?'),
      hint: askodoxWords(te, 'Businesses కి కార్డ్ మాత్రమే, ఫోన్ నంబర్ కాదు', 'Businesses see your card, never your number'),
      onBack: () => setState(() => _setupStep = 1),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        TextField(
            key: const Key('askodoxMyWorkStepsName'),
            controller: _name,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontSize: 20),
            decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'), border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            key: const Key('askodoxMyWorkStepsTown'),
            controller: _town,
            style: const TextStyle(fontSize: 20),
            decoration: InputDecoration(labelText: askodoxWords(te, 'ఊరు / ఏరియా', 'Town / area'), border: const OutlineInputBorder())),
        CheckboxListTile(
          key: const Key('askodoxMyWorkStepsAdult'),
          contentPadding: EdgeInsets.zero,
          value: _adult,
          onChanged: (v) => setState(() => _adult = v == true),
          title: Text(askodoxWords(te, 'నాకు 18 ఏళ్ళు నిండాయి', 'I am 18 or older'), style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(askodoxWords(te, 'పిల్లలతో పని చేయించడం చట్ట విరుద్ధం', 'Child labour is illegal')),
        ),
        Text(
            askodoxWords(te, 'దూరం 10 km, పగలు. ఇవి తర్వాత ⋮ లో మార్చొచ్చు.', 'Distance 10 km, day time. Change these later from ⋮.'),
            style: TextStyle(color: askodoxStepMuted)),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxMyWorkStepsSave'),
        label: askodoxWords(te, 'నా కార్డ్ పెట్టు', 'Put up my card'),
        icon: Icons.badge_outlined,
        busy: _saving,
        onPressed: _adult && _name.text.trim().isNotEmpty && _types.isNotEmpty ? _saveCard : null,
      ),
    );
  }

  // ------------------------------------------------------------------ with a card: number + list + one button
  Widget _overview(AskodoxJson me, String title) {
    final te = _te;
    final offers = askodoxPosList(_orders['offers']);
    final mine = askodoxPosList(_orders['mine']);
    final open = [
      for (final o in mine)
        if ('${o['status']}' != 'done' || (askodoxPosInt(o['share_paise']) > 0 && o['share_ack'] != true)) o
    ];
    final closed = [for (final o in mine) if (!open.contains(o)) o];
    final postings = askodoxPosList(me['postings']);
    final links = askodoxPosList(me['links']);
    final invites = [for (final l in links) if ('${l['status']}' == 'invited') l];
    final joined = [for (final l in links) if ('${l['status']}' != 'invited') l];
    final waiting = offers.length + open.length + invites.length;
    final more = [
      AskodoxStepMore('askodoxMyWorkStepsCard', askodoxWords(te, 'నా కార్డ్ & badge', 'My card & badge'), Icons.badge_outlined, () => _cardSheet(me)),
      AskodoxStepMore('askodoxMyWorkStepsDocs', askodoxWords(te, 'నా documents', 'My documents'), Icons.folder_shared_outlined, () => _docsSheet(me)),
    ];
    Widget head(String text) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          child: Text(text, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
        );
    String work(AskodoxJson o) => '${o['label'] ?? ''} ${te ? o['work_te'] ?? '' : o['work_en'] ?? ''}'.trim();
    VoidCallback? first;
    String firstLabel = '';
    if (offers.isNotEmpty) {
      first = () => _offer(offers.first);
      firstLabel = askodoxWords(te, 'పనికి జవాబు చెప్పు', 'Answer the work');
    } else if (open.isNotEmpty) {
      first = () => _job(open.first);
      firstLabel = askodoxWords(te, 'నా పని తెరువు', 'Open my job');
    } else if (invites.isNotEmpty) {
      first = () => _link(invites.first);
      firstLabel = askodoxWords(te, 'ఆహ్వానానికి జవాబు', 'Answer the invite');
    } else if (postings.isNotEmpty) {
      first = () => _siteIn('${postings.first['id']}');
      firstLabel = askodoxWords(te, 'హాజరు వేయి', 'Check in');
    }
    return AskodoxStepScaffold(
      key: const Key('askodoxMyWorkSteps'),
      title: title,
      more: more,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepBigNumber(
            '$waiting',
            key: const Key('askodoxMyWorkStepsWaiting'),
            label: askodoxWords(te, 'మీ జవాబు కోసం ఎదురుచూస్తున్నవి', 'Waiting for your answer'),
            color: waiting > 0 ? askodoxStepWarn : askodoxStepGreen,
          ),
          if (waiting == 0 && postings.isEmpty && joined.isEmpty && closed.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                  child: Text(
                      askodoxWords(te, 'ఇంకా ఎవరూ అడగలేదు. మీ కార్డ్ దగ్గరి businesses కి వెళ్ళింది.', 'No invites yet. Your card reached nearby businesses.'),
                      textAlign: TextAlign.center)),
            ),
          if (offers.isNotEmpty) head(askodoxWords(te, 'పని అడుగుతున్నారు', 'Work offered')),
          for (final o in offers)
            AskodoxStepPersonRow(
              key: ValueKey('askodoxMyWorkStepsOfferRow-${o['id']}'),
              name: work(o),
              sub: ['${o['authority'] ?? ''}', '${o['place'] ?? ''}', '${o['at_text'] ?? ''}'].where((x) => x.isNotEmpty).join(' · '),
              amount: '?',
              amountColor: askodoxStepWarn,
              onTap: () => _offer(o),
            ),
          if (open.isNotEmpty || closed.isNotEmpty) head(askodoxWords(te, 'నా పనులు', 'My jobs')),
          for (final o in [...open, ...closed])
            AskodoxStepPersonRow(
              key: ValueKey('askodoxMyWorkStepsJob-${o['id']}'),
              name: work(o),
              sub: '${o['place'] ?? ''}',
              amount: '${o['status']}' == 'done'
                  ? (open.contains(o) ? askodoxRupee(o['share_paise']) : '✓')
                  : (askodoxWords(te, 'చేయాలి', 'To do')),
              amountColor: open.contains(o) ? askodoxStepWarn : askodoxStepDone,
              onTap: () => _job(o),
            ),
          if (postings.isNotEmpty) head(askodoxWords(te, 'నా సైట్ డ్యూటీ', 'My site duty')),
          for (final p in postings)
            AskodoxStepPersonRow(
              key: ValueKey('askodoxMyWorkStepsPosting-${p['id']}'),
              name: '${p['site'] ?? ''}',
              sub: '${p['agency'] ?? ''} · ${p['shift'] == 'night' ? (te ? 'రాత్రి' : 'night') : (te ? 'పగలు' : 'day')}',
              amount: askodoxWords(te, 'హాజరు', 'In'),
              amountColor: askodoxStepGreen,
              onTap: () => _siteIn('${p['id']}'),
            ),
          if (invites.isNotEmpty || joined.isNotEmpty) head('Businesses'),
          for (final l in [...invites, ...joined])
            AskodoxStepPersonRow(
              key: ValueKey('askodoxMyWorkStepsLinkRow-${l['business_id']}'),
              name: '${l['name'] ?? ''}',
              sub: '${l['status']}' == 'invited' ? (askodoxWords(te, 'మిమ్మల్ని అడుగుతోంది', 'Wants you')) : (askodoxWords(te, 'చేరారు', 'Joined')),
              amount: '${l['status']}' == 'invited' ? '?' : '✓',
              amountColor: '${l['status']}' == 'invited' ? askodoxStepWarn : askodoxStepDone,
              onTap: () => _link(l),
            ),
        ]),
      ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxMyWorkStepsOpen'),
        label: first == null ? (askodoxWords(te, 'నా కార్డ్ చూడు', 'See my card')) : firstLabel,
        icon: first == null ? Icons.badge_outlined : Icons.touch_app_rounded,
        outline: first == null,
        onPressed: first ?? () => _cardSheet(me),
      ),
    );
  }
}

/// The card form (moved from the removed old page): work types, name, town, how far (1-50 km), when free (day / night /
/// Sundays), Udyam and UPI (for the independent badge), 18+. It owns its boxes; it returns the body to save, or null.
class _CardEditSheet extends StatefulWidget {
  const _CardEditSheet({required this.me, required this.te, required this.work});
  final AskodoxJson me;
  final bool te;
  final String Function(AskodoxJson) work;

  @override
  State<_CardEditSheet> createState() => _CardEditSheetState();
}

class _CardEditSheetState extends State<_CardEditSheet> {
  late final AskodoxJson _w = askodoxPosMap(widget.me['worker']);
  late final _name = TextEditingController(text: '${_w['name'] ?? ''}');
  late final _town = TextEditingController(text: '${_w['town'] ?? ''}');
  late final _udyam = TextEditingController(text: '${_w['udyam'] ?? ''}');
  late final _upi = TextEditingController(text: '${_w['upi'] ?? ''}');
  late final Set<String> _types = {for (final t in askodoxPosList(_w['work_types'])) '${t['key']}'};
  late final Set<String> _when = {for (final x in (_w['free_when'] as List?) ?? const ['day']) '$x'};
  late double _km = ((_w['km'] as num?) ?? 10).toDouble().clamp(1, 50).toDouble();
  bool _adult = true;

  @override
  void dispose() {
    for (final c in [_name, _town, _udyam, _upi]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final ok = _adult && _types.isNotEmpty && _name.text.trim().isNotEmpty;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          key: const Key('askodoxMyWorkStepsEditSheet'),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'నా కార్డ్ మార్చు', 'Change my card'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            TextField(
                key: const Key('askodoxWorkName'),
                controller: _name,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name'), border: const OutlineInputBorder())),
            const SizedBox(height: 10),
            Text(askodoxWords(te, 'ఏ పని చేస్తారు?', 'What work?'), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in askodoxPosList(widget.me['work_types']))
                FilterChip(
                  key: ValueKey('askodoxWorkType-${t['key']}'),
                  selected: _types.contains('${t['key']}'),
                  label: Text(widget.work(t)),
                  onSelected: (on) => setState(() => on ? _types.add('${t['key']}') : _types.remove('${t['key']}')),
                ),
            ]),
            const SizedBox(height: 10),
            TextField(
                key: const Key('askodoxWorkTown'),
                controller: _town,
                decoration: InputDecoration(labelText: askodoxWords(te, 'ఊరు / ఏరియా', 'Town / area'), border: const OutlineInputBorder())),
            const SizedBox(height: 6),
            Text(te ? 'ఎంత దూరం వెళ్తారు: ${_km.round()} km' : 'How far you go: ${_km.round()} km',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            Slider(
                key: const Key('askodoxWorkKm'),
                value: _km,
                min: 1,
                max: 50,
                divisions: 49,
                label: '${_km.round()} km',
                onChanged: (v) => setState(() => _km = v)),
            Wrap(spacing: 8, children: [
              for (final w in const ['day', 'night', 'sundays'])
                FilterChip(
                  key: ValueKey('askodoxWorkWhen-$w'),
                  selected: _when.contains(w),
                  label: Text(switch (w) {
                    'day' => askodoxWords(te, 'పగలు', 'Day'),
                    'night' => askodoxWords(te, 'రాత్రి', 'Night'),
                    _ => askodoxWords(te, 'ఆదివారాలు', 'Sundays'),
                  }),
                  onSelected: (on) => setState(() => on ? _when.add(w) : _when.remove(w)),
                ),
            ]),
            const SizedBox(height: 10),
            TextField(
                key: const Key('askodoxWorkUdyam'),
                controller: _udyam,
                decoration: InputDecoration(
                    labelText: askodoxWords(te, 'Udyam నంబర్ (ఉంటే)', 'Udyam number (if you have one)'), border: const OutlineInputBorder())),
            const SizedBox(height: 8),
            TextField(
                key: const Key('askodoxWorkUpi'),
                controller: _upi,
                decoration: InputDecoration(
                    labelText: askodoxWords(te, 'మీ UPI ID (స్వతంత్రుడు అయ్యాక)', 'Your UPI ID (once independent)'), border: const OutlineInputBorder())),
            CheckboxListTile(
              key: const Key('askodoxWorkAdult'),
              contentPadding: EdgeInsets.zero,
              value: _adult,
              onChanged: (v) => setState(() => _adult = v == true),
              title: Text(askodoxWords(te, 'నాకు 18 ఏళ్ళు నిండాయి', 'I am 18 or older')),
              subtitle: Text(askodoxWords(te, 'పిల్లలతో పని చేయించడం చట్ట విరుద్ధం', 'Child labour is illegal')),
            ),
            Text(
                askodoxWords(te, 'మీ కార్డ్ (పేరు, పని, ఊరు, రేటింగ్) మాత్రమే businesses కి వెళ్తుంది. ఫోన్ నంబర్ మీరు చేరిన తర్వాతే.', 'Only your card (name, work, town, rating) goes to businesses. Your number only after you join.'),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 10),
            FilledButton(
              key: const Key('askodoxWorkSave'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: ok
                  ? () => Navigator.pop<AskodoxJson>(context, {
                        'name': _name.text.trim(),
                        'work_types': _types.toList(),
                        'town': _town.text.trim(),
                        'km': _km.round(),
                        'free_when': _when.isEmpty ? const ['day'] : _when.toList(),
                        'adult': _adult,
                        'udyam': _udyam.text.trim(),
                        'upi': _upi.text.trim(),
                      })
                  : null,
              child: Text(askodoxWords(te, 'కార్డ్ సేవ్ చేయి', 'Save the card')),
            ),
          ]),
        ),
      ),
    );
  }
}

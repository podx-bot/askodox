import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/widgets/open_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../data/pos_payment_alerts.dart' show askodoxBankMailOn, askodoxPaymentAlertsBridgeProvider;
import '../data/pos_repository.dart';
import 'my_payment_alerts_screen.dart' show askodoxStaffRoleLabel;
import 'pay_alert_phones_card.dart' show askodoxPhoneSoundReason;
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-12-14 ("ON means ON, OFF means OFF; this person off, that person on; cashier or attendant must not
/// matter"): ONE list for the shop's payment sound, shown on the Staff page and in Payment alerts → who hears.
/// - వింటారు (hears): the OWNER's switch per person. The role never decides once a switch was used.
/// - the phone line: does that phone really speak (✅ / ⚠ / ⏳ not signed in / 🔕 they stopped it themselves).
/// - చెప్తుంది (tells): where the shop money reaching THAT person's phone goes -- their own choice; the owner may ask
///   once a day. On a staff phone the list shows only the owner and themselves, with their own choices.
class AskodoxPaymentSoundPeople extends ConsumerStatefulWidget {
  const AskodoxPaymentSoundPeople({super.key, required this.businessId, this.showAdd = true, this.onChanged});

  final String businessId;

  /// The "add a person" button (the Staff page has its own big one at the bottom).
  final bool showAdd;
  final VoidCallback? onChanged;

  @override
  ConsumerState<AskodoxPaymentSoundPeople> createState() => _SoundPeopleState();
}

class _SoundPeopleState extends ConsumerState<AskodoxPaymentSoundPeople> {
  AskodoxJson? _data;
  Object? _error;
  bool _busy = false;

  String get _id => widget.businessId;
  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final out = await _repo.paymentSound(_id);
      if (mounted) {
        setState(() {
          _data = out;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  Future<bool> _run(Future<Object?> Function() action) async {
    setState(() => _busy = true);
    try {
      final out = await action();
      if (out is Map && out['people'] is List && mounted) {
        setState(() => _data = askodoxPosMap(out));
      } else {
        await _load();
      }
      widget.onChanged?.call();
      return true;
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _nameOf(AskodoxJson p) {
    final te = _te;
    final name = '${p['name'] ?? ''}'.trim();
    if (p['is_owner'] == true) {
      final who = p['me'] == true ? (askodoxWords(te, 'మీరు', 'You')) : (name.isEmpty ? (askodoxWords(te, 'యజమాని', 'Owner')) : name);
      return p['me'] == true && name.isNotEmpty ? '$name (${te ? 'మీరు' : askodoxWordsFor('you')})' : who;
    }
    return name.isEmpty ? '••${p['key']}' : name;
  }

  /// The owner's switch: saves at once, the SnackBar names the person + the new state, Undo = put it back.
  Future<void> _switch(AskodoxJson p, bool on) async {
    final te = _te;
    final key = '${p['key']}';
    final ok = await _run(() => _repo.setPaymentSoundHears(_id, key, on));
    if (!ok || !mounted) return;
    final name = _nameOf(p);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(on
          ? (te ? '🔊 $name ఫోన్‌లో పేమెంట్ సౌండ్ ఆన్' : askodoxFill("🔊 Payment sound ON on {0}'s phone", [name]))
          : (te ? '🔇 $name ఫోన్‌లో పేమెంట్ సౌండ్ ఆఫ్' : askodoxFill("🔇 Payment sound OFF on {0}'s phone", [name]))),
      action: SnackBarAction(
          label: askodoxWords(te, 'వెనక్కి', 'Undo'), onPressed: () => unawaited(_run(() => _repo.setPaymentSoundHears(_id, key, !on)))),
    ));
  }

  Future<void> _master(bool on) => _run(() => _repo.updatePaymentAlertSettings(_id, {'enabled': on}));

  Future<void> _ask(AskodoxJson p) async {
    final ok = await _run(() => _repo.askPaymentSoundTells(_id, '${p['key']}'));
    if (ok && mounted) {
      askodoxPosSnack(context, _te ? '✓ ${_nameOf(p)} కి అడిగాం. వాళ్ల ఫోన్‌లో అవును నొక్కితే అందరికీ వినిపిస్తుంది.' : askodoxFill('✓ Asked {0}. When they say yes, everyone hears.', [_nameOf(p)]));
    }
  }

  /// On a staff phone: where the shop money reaching MY phone goes. yes = everyone, no = owner only, stop = nobody.
  Future<void> _myTells(String mode) async {
    final people = askodoxPosList(_data?['people']);
    final ownerRef = '${people.firstWhere((p) => p['is_owner'] == true, orElse: () => const {})['ref'] ?? ''}';
    await _run(() => switch (mode) {
          'owner' => _repo.setAlertShare(_id, 'some', listeners: [if (ownerRef.isNotEmpty) ownerRef]),
          _ => _repo.setAlertShare(_id, mode),
        });
  }

  Future<void> _myMute(bool hear) => _run(() => _repo.setAlertListening(_id, '*', muted: !hear, pauseMinutes: hear ? 0 : null));

  /// Owner: rename / remove a person right here (the same people list; no second page).
  Future<void> _more(AskodoxJson p, String action) async {
    final te = _te;
    final key = '${p['key']}';
    if (action == 'rename') {
      final c = TextEditingController(text: '${p['name'] ?? ''}');
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(askodoxWords(te, 'పేరు మార్చు', 'Change the name')),
          content: TextField(
              key: const Key('askodoxSoundRenameBox'),
              controller: c,
              maxLength: 40,
              decoration: InputDecoration(counterText: '', labelText: askodoxWords(te, 'పేరు (సౌండ్‌లో ఈ పేరు చెబుతుంది)', 'Name (spoken with payments)'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
            FilledButton(key: const Key('askodoxPayAlertStaffEditSave'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
          ],
        ),
      );
      final name = c.text.trim();
      c.dispose();
      if (ok == true) await _run(() => _repo.editMember(_id, key, label: name));
    } else if (action == 'remove') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(te ? '${_nameOf(p)} ని తీసేయాలా?' : askodoxFill('Remove {0}?', [_nameOf(p)])),
          content: Text(askodoxWords(te, 'ఈ షాప్ వాళ్లకి కనపడదు, పేమెంట్ సౌండ్ కూడా రాదు. తర్వాత సిబ్బంది పేజీలో తిరిగి తేవచ్చు.', 'They lose this shop and its payment sound. You can bring them back on the Staff page.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
            FilledButton(style: askodoxDangerStyle(), key: const Key('askodoxPayAlertStaffRemoveYes'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
          ],
        ),
      );
      if (ok == true) await _run(() => _repo.removeMember(_id, key));
    }
  }

  (String, Color) _phoneLine(AskodoxJson p, bool shopOn) {
    final te = _te;
    // Never ✅ on a row that cannot hear: the switch or the shop's master switch says OFF first.
    if (!shopOn) return (askodoxWords(te, '🔇 షాపు సౌండ్ ఆఫ్‌లో ఉంది (పైన ఆన్ చేయాలి)', '🔇 The shop\'s sound is OFF (switch it on above)'), AskodoxLook.muted);
    if (p['hears'] != true) return (askodoxWords(te, '🔇 ఆఫ్ — ఇతర ఫోన్ల డబ్బు ఈ ఫోన్ చెప్పదు', '🔇 OFF — this phone does not say the shop\'s payments'), AskodoxLook.muted);
    if (p['is_owner'] == true && '${askodoxPosMap(p['phone'])['state'] ?? ''}'.isEmpty) return ('', AskodoxLook.muted);
    if (p['signed_in'] != true) {
      return (askodoxWords(te, '⏳ ఇంకా ASKODOX లో సైన్ ఇన్ కాలేదు — ఈ నంబర్‌తో సైన్ ఇన్ చేయమనండి', '⏳ Not signed in yet — ask them to sign in with this number'), AskodoxLook.warnStrong);
    }
    if (p['muted_self'] == true) return (askodoxWords(te, '🔕 వాళ్ల ఫోన్‌లో వాళ్లే ఆపారు', '🔕 They stopped it on their own phone'), AskodoxLook.muted);
    final phone = askodoxPosMap(p['phone']);
    return switch ('${phone['state'] ?? 'none'}') {
      'working' => (askodoxWords(te, '✅ ఫోన్‌లో సౌండ్ పనిచేస్తోంది', '✅ Sound works on the phone'), AskodoxLook.good),
      'permission_off' => ('⚠ ${askodoxWords(te, 'ఆ ఫోన్‌లో', 'On that phone')}: ${askodoxPhoneSoundReason('${phone['reason']}', te)}', AskodoxLook.warnStrong),
      'not_answering' => ('⚠ ${askodoxWords(te, 'సౌండ్ రాలేదు', 'Sound did not come')}: ${askodoxPhoneSoundReason('${phone['reason']}', te)}', AskodoxLook.warnStrong),
      'off' => (askodoxWords(te, '🔕 ఆ ఫోన్‌లో సౌండ్ ఆఫ్', '🔕 Sound off on that phone'), AskodoxLook.muted),
      'none' => (askodoxWords(te, '⏳ ఆ ఫోన్‌లో ASKODOX ఒకసారి తెరవాలి — అప్పుడే సౌండ్ మొదలవుతుంది', '⏳ ASKODOX must be opened once on that phone — then the sound starts'), AskodoxLook.warnStrong),
      _ => (askodoxWords(te, '⏳ ఇంకా తెలియదు — ఒక టెస్ట్ సౌండ్ పంపండి', '⏳ Not known yet — send a test sound'), AskodoxLook.muted),
    };
  }

  String _tellsWord(String tells, bool te) => switch (tells) {
        'all' => te ? 'అందరికీ' : 'everyone',
        'owner' => askodoxWords(te, 'యజమానికి మాత్రమే', 'only the owner'),
        'none' => te ? 'ఎవరికీ కాదు' : 'nobody',
        _ => askodoxWords(te, 'కొందరికి', 'some people'),
      };

  Widget _personRow(AskodoxJson p, AskodoxJson data, int index) {
    final te = _te;
    final key = '${p['key']}';
    final owner = data['can_edit'] == true;
    final shopOn = data['enabled'] == true && data['feature_on'] != false;
    final (phoneText, phoneColor) = _phoneLine(p, shopOn);
    final isOwnerRow = p['is_owner'] == true;
    final hears = p['hears'] == true;
    final tells = '${p['tells'] ?? ''}';
    final role = isOwnerRow ? 'owner' : '${p['role'] ?? ''}';
    final last4 = '${p['last4'] ?? ''}';
    return Container(
      // Demo world 2026-12-20: two rows without a key both became 'askodoxSoundPerson-null' (duplicate keys).
      key: Key(p['key'] == null ? 'askodoxSoundPerson-row$index' : 'askodoxSoundPerson-$key'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 10),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: hears && shopOn ? AskodoxLook.good : AskodoxLook.line, width: hears && shopOn ? 1.4 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(hears ? Icons.volume_up_rounded : Icons.volume_off_rounded, color: hears ? AskodoxLook.good : AskodoxLook.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_nameOf(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
              Text([askodoxStaffRoleLabel(role, te), if (last4.isNotEmpty) '••$last4'].join(' · '),
                  style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
            ]),
          ),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Switch(
              key: Key('askodoxSoundHears-$key'),
              value: hears,
              onChanged: owner && !_busy ? (v) => unawaited(_switch(p, v)) : null,
            ),
            Text(hears ? (askodoxWords(te, 'వింటారు', 'Hears')) : (askodoxWords(te, 'వినరు', 'Off')),
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: hears ? AskodoxLook.good : AskodoxLook.muted)),
          ]),
        ]),
        // Owner 2026-12-18: change the name / remove were behind a ⋮ -- now in view.
        if (owner && !isOwnerRow)
          AskodoxOpenActions(key: Key('askodoxSoundMore-$key'), padding: const EdgeInsets.only(top: 4), [
            AskodoxOpenAction(askodoxWords(te, 'పేరు మార్చు', 'Change the name'), () => unawaited(_more(p, 'rename')),
                key: Key('askodoxSoundRename-$key')),
            AskodoxOpenAction(askodoxWords(te, 'తీసేయి', 'Remove'), () => unawaited(_more(p, 'remove')),
                key: Key('askodoxSoundRemove-$key'), danger: true),
          ]),
        const SizedBox(height: 4),
        if (phoneText.isNotEmpty)
          Text(phoneText, key: Key('askodoxSoundPhone-$key'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: phoneColor)),
        if (!isOwnerRow && hears && p['gets_owner_money'] == false)
          Text(askodoxWords(te, '• మీ ఫోన్‌కి వచ్చే డబ్బు వీళ్లకు వినిపించదు (మీరు ఎంచుకున్నది)', '• They do not hear the money that comes to your phone (your choice)'),
              style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
        // Owner 2026-11-15: only money roles are a payment SOURCE; the others only hear (no "tells" line for them).
        if (!isOwnerRow && p['signed_in'] == true && p['can_tell'] == true) ...[
          const SizedBox(height: 2),
          Row(children: [
            Expanded(
              child: Text(
                  te ? '📤 వీళ్ల ఫోన్‌కి వచ్చే షాపు డబ్బు: ${_tellsWord(tells, te)}' : askodoxFill('📤 Shop money reaching their phone: {0}', [_tellsWord(tells, te)]),
                  key: Key('askodoxSoundTells-$key'),
                  style: TextStyle(fontSize: 13, color: AskodoxLook.text)),
            ),
            if (owner && tells != 'all')
              switch ('${p['ask'] ?? ''}') {
                'can' => TextButton(
                    key: Key('askodoxSoundAsk-$key'),
                    onPressed: _busy ? null : () => unawaited(_ask(p)),
                    child: Text(askodoxWords(te, 'అందరికీ చెప్పమని అడుగు', 'Ask them to share'))),
                'asked' => Text(askodoxWords(te, 'అడిగారు ✓', 'Asked ✓'), style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
                _ => const SizedBox.shrink(),
              },
          ]),
        ],
        if (isOwnerRow && p['me'] == true && tells.isNotEmpty)
          Text(te ? 'మీ ఫోన్‌కి వచ్చే డబ్బు: ${_tellsWord(tells, te)} (ఆన్ ఉన్నవాళ్లకు)' : askodoxFill('Money reaching your phone: {0} (people with sound on)', [_tellsWord(tells, te)]),
              style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
      ]),
    );
  }

  /// A staff phone: my own two choices (hear on this phone, where my phone's shop money goes).
  Widget _mine(AskodoxJson me) {
    final te = _te;
    final tells = '${me['tells'] ?? 'owner'}';
    final asked = '${me['ask'] ?? ''}' == 'asked';
    Widget choice(String mode, String title, String sub, Color color) {
      final on = tells == mode;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Material(
          color: on ? AskodoxLook.raised : AskodoxLook.sheet,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14), side: BorderSide(color: on ? color : AskodoxLook.line, width: on ? 2 : 1)),
          child: InkWell(
            key: Key('askodoxSoundTells${mode[0].toUpperCase()}${mode.substring(1)}'),
            borderRadius: BorderRadius.circular(14),
            onTap: _busy ? null : () => unawaited(_myTells(mode)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: color)),
                    Text(sub, style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
                  ]),
                ),
                if (on) Text('✓', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: color)),
              ]),
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('askodoxSoundTellsCard'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: asked ? AskodoxLook.warnBg : AskodoxLook.cardB,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (asked)
          Text(askodoxWords(te, 'యజమాని అడుగుతున్నారు:', 'The owner is asking:'),
              key: const Key('askodoxSoundAsked'), style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
        Text(
            askodoxBankMailOn
                ? (askodoxWords(te, 'మీ ఫోన్‌కి వచ్చే షాపు డబ్బు (SMS / యాప్ / మెయిల్) ఎవరికి వినిపించాలి?', 'Who should hear the shop money that reaches your phone (SMS / app / mail)?'))
                : (askodoxWords(te, 'మీ ఫోన్‌కి వచ్చే షాపు డబ్బు (SMS / యాప్) ఎవరికి వినిపించాలి?', 'Who should hear the shop money that reaches your phone (SMS / app)?')),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        Text(askodoxWords(te, 'మీ సొంత ఖాతాల డబ్బు ఎప్పుడూ మీ దగ్గరే ఉంటుంది — షాప్‌కి ఆన్ చేసిన ఖాతాలదే వెళ్తుంది.', 'Money in your own accounts always stays with you; only payments to accounts switched on for the shop go to the shop.'),
            style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
        choice('all', askodoxWords(te, 'అందరికీ', 'Everyone'), askodoxWords(te, 'షాపులో సౌండ్ ఆన్ ఉన్న అందరి ఫోన్లలో', 'On every shop phone with the sound switched on'), AskodoxLook.good),
        choice('owner', askodoxWords(te, 'యజమానికి మాత్రమే', 'Only the owner'), askodoxWords(te, 'యజమాని ఫోన్‌లో మాత్రమే', 'Only on the owner\'s phone'), AskodoxLook.accentText),
        choice('none', askodoxWords(te, 'ఎవరికీ వద్దు', 'Nobody'), askodoxWords(te, 'మీ ఫోన్ మాత్రమే చెబుతుంది (షాపు హిస్టరీలో ఉంటుంది)', 'Only your phone speaks (it still shows in the shop history)'), AskodoxLook.warnStrong),
        const SizedBox(height: 6),
        // its own (clear) Material so the tile's ink is drawn inside the coloured card
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
          key: const Key('askodoxSoundMyMute'),
          contentPadding: EdgeInsets.zero,
          value: me['muted_self'] != true,
          onChanged: _busy ? null : (v) => unawaited(_myMute(v)),
          title: Text(askodoxWords(te, 'ఈ ఫోన్‌లో షాపు పేమెంట్లు వినిపించాలి', 'This phone speaks the shop\'s payments'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(me['hears'] == true
              ? (askodoxWords(te, 'యజమాని మీకు ఆన్ చేశారు', 'The owner turned this on for you'))
              : (askodoxWords(te, 'యజమాని మీకు ఇంకా ఆన్ చేయలేదు', 'The owner has not turned this on for you yet'))),
          ),
        ),
      ]),
    );
  }

  /// A staff phone that only HEARS (attendant, waiter ...): their own mute, nothing else to choose.
  Widget _myHearOnly(AskodoxJson me) {
    final te = _te;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SwitchListTile(
        key: const Key('askodoxSoundMyMute'),
        value: me['muted_self'] != true,
        onChanged: _busy ? null : (v) => unawaited(_myMute(v)),
        title: Text(askodoxWords(te, 'ఈ ఫోన్‌లో షాపు పేమెంట్లు వినిపించాలి', 'This phone speaks the shop\'s payments'),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(me['hears'] == true
            ? (askodoxWords(te, 'యజమాని మీకు ఆన్ చేశారు', 'The owner turned this on for you'))
            : (askodoxWords(te, 'యజమాని మీకు ఆఫ్ చేశారు', 'The owner turned this off for you'))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = _data;
    if (data == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: _error != null
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_error is AskodoxPosException ? (_error as AskodoxPosException).message(te) : (askodoxWords(te, 'లోడ్ కాలేదు.', 'Could not load.'))),
                TextButton(onPressed: _load, child: Text(askodoxWords(te, 'మళ్ళీ ప్రయత్నించు', 'Try again'))),
              ])
            : const AskodoxPageLoading(),
      );
    }
    final people = askodoxPosList(data['people']);
    final owner = data['can_edit'] == true;
    final enabled = data['enabled'] == true && data['feature_on'] != false;
    final me = people.where((p) => p['me'] == true && p['is_owner'] != true).firstOrNull;
    final ownerName = _nameOf(people.firstWhere((p) => p['is_owner'] == true, orElse: () => const {}));
    final on = people.where((p) => p['hears'] == true).length;
    return Column(key: const Key('askodoxSoundPeople'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const AskodoxPhoneSoundSwitch(),
      Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        decoration: BoxDecoration(
            color: enabled ? AskodoxLook.tealTint : AskodoxLook.warnBg, borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(askodoxWords(te, 'షాపుకు పేమెంట్ సౌండ్', 'Shop payment sound'), style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900)),
              Text(
                  enabled
                      ? (te ? 'ఆన్ · $on మంది వింటారు' : askodoxFill('ON · {0} people hear', [on]))
                      : owner
                          ? (askodoxWords(te, 'ఆఫ్ · ఆన్ చేస్తే ఆన్ ఉన్నవాళ్ల ఫోన్లు చెబుతాయి', 'OFF · switch on and the phones below speak'))
                          : (te ? 'ఆఫ్ · $ownerName (యజమాని) ఆన్ చేయాలి' : askodoxFill('OFF · {0} (owner) must switch it on', [ownerName])),
                  key: const Key('askodoxSoundMasterLine'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: enabled ? AskodoxLook.good : AskodoxLook.warnText)),
            ]),
          ),
          Switch(key: const Key('askodoxSoundMaster'), value: enabled, onChanged: owner && !_busy ? (v) => unawaited(_master(v)) : null),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
            askodoxWords(te, 'ఒక్కొక్కరికి ఒక్క స్విచ్: ఆన్ = డబ్బు వస్తే వాళ్ల ఫోన్ చెబుతుంది, ఆఫ్ = చెప్పదు. క్యాషియరా, అటెండెంటా అన్నది లెక్క లేదు.', 'One switch per person: ON = their phone says the shop\'s payments, OFF = it does not. Their job does not matter.'),
            style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
      ),
      for (final (i, p) in people.indexed) _personRow(p, data, i),
      if (me != null && !owner && me['can_tell'] == true) _mine(me),
      if (me != null && !owner && me['can_tell'] != true) _myHearOnly(me),
      if (owner && widget.showAdd)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: OutlinedButton.icon(
            key: const Key('askodoxSoundAdd'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => context.push('/pos/$_id/staff?add=1'),
            icon: const Icon(Icons.person_add_alt_1),
            label: Text(askodoxWords(te, 'వ్యక్తిని చేర్చు', 'Add a person')),
          ),
        ),
    ]);
  }
}

/// Owner 2026-12-14 ("తనకి కావాలనుకుంటే వింటాడు; ఆఫ్ చేస్తే సౌండ్ వినపడదు"): ONE switch for every payment sound on
/// THIS phone -- My phone, the shop, other phones' payments, reminders, ASKODOX lines. OFF = silent; the history and
/// the notifications go on. Hidden on an app version whose phone side has no such switch.
class AskodoxPhoneSoundSwitch extends ConsumerStatefulWidget {
  const AskodoxPhoneSoundSwitch({super.key});

  @override
  ConsumerState<AskodoxPhoneSoundSwitch> createState() => _PhoneSoundSwitchState();
}

class _PhoneSoundSwitchState extends ConsumerState<AskodoxPhoneSoundSwitch> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(askodoxPaymentAlertsBridgeProvider).soundOn().then((v) {
      if (mounted) setState(() => _on = v);
    }));
  }

  // Demo world (Dec 20): the snack bar's Undo outlives this page, so a tap on it after the page closed used the
  // dead context. Read everything up front; Undo on a closed page still flips the sound, through the bridge.
  Future<void> _set(bool on) async {
    if (!mounted) return;
    final te = askodoxPosTe(context);
    final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
    final messenger = ScaffoldMessenger.of(context);
    final got = await bridge.setSoundOn(on);
    if (got == null) return;
    if (mounted) setState(() => _on = got);
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(got
          ? (askodoxWords(te, '🔊 ఈ ఫోన్‌లో పేమెంట్ సౌండ్ ఆన్', '🔊 Payment sound ON on this phone'))
          : (askodoxWords(te, '🔇 ఈ ఫోన్‌లో పేమెంట్ సౌండ్ ఆఫ్ — హిస్టరీ, నోటిఫికేషన్లు వస్తూనే ఉంటాయి', '🔇 Payment sound OFF on this phone — history and notifications still work'))),
      action: SnackBarAction(
          label: askodoxWords(te, 'వెనక్కి', 'Undo'),
          onPressed: () => unawaited(mounted ? _set(!got) : bridge.setSoundOn(!got))),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final on = _on;
    if (on == null) return const SizedBox.shrink();
    final te = askodoxPosTe(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: on ? AskodoxLook.tealTint : AskodoxLook.warnBg,
        borderRadius: BorderRadius.circular(16),
        child: SwitchListTile(
          key: const Key('askodoxPhoneSoundAll'),
          value: on,
          onChanged: (v) => unawaited(_set(v)),
          secondary: Icon(on ? Icons.volume_up_rounded : Icons.volume_off_rounded, color: on ? AskodoxLook.good : AskodoxLook.warnText),
          title: Text(askodoxWords(te, 'ఈ ఫోన్‌లో పేమెంట్ సౌండ్', 'Payment sound on this phone'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          subtitle: Text(on
              ? (askodoxWords(te, 'ఆన్ — డబ్బు వస్తే ఈ ఫోన్ చెబుతుంది', 'ON — this phone says when money comes'))
              : (askodoxWords(te, 'ఆఫ్ — ఏ సౌండ్ రాదు (హిస్టరీ, నోటిఫికేషన్లు వస్తాయి)', 'OFF — no sound at all (history and notifications go on)'))),
        ),
      ),
    );
  }
}


import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/flags/askodox_remote_flags.dart';
import '../../../core/providers/app_settings_provider.dart';
import '../../../core/providers/backend_providers.dart';
import '../../location/application/location_controller.dart';
import '../../../core/share/askodox_image_share.dart';
import '../data/pos_payment_alerts.dart';
import '../data/pos_repository.dart';
import '../domain/payment_alert_setup.dart';
import '../domain/voice_language.dart';
import 'offline_voice_card.dart';
import 'payment_sound_people.dart';
import '../../../shared/widgets/navigator_section.dart' show AskodoxNavSection;
import 'payment_source_icon.dart';
import 'pos_common.dart';
import 'pos_payment_alerts_setup.dart';
import 'pay_alert_disclaimer.dart';
import 'pay_alert_phones_card.dart';
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/widgets/more_note.dart';
import '../../../shared/widgets/net_picture.dart';
import '../../../core/net/while_in_front.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../shared/widgets/card_away.dart';

/// Short time "10:21 AM" (local) from an ISO timestamp.
String askodoxPayAlertTime(Object? iso) {
  final at = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (at == null) return '';
  final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final now = DateTime.now();
  final day = at.year == now.year && at.month == now.month && at.day == now.day ? '' : '${at.day}/${at.month} ';
  return '$day$h:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
}

/// "7:01:05 AM" (local, with seconds) from an ISO timestamp.
String askodoxPayAlertClock(Object? iso) {
  final at = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (at == null) return '';
  final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
  String two(int v) => v.toString().padLeft(2, '0');
  return '$h:${two(at.minute)}:${two(at.second)} ${at.hour < 12 ? 'AM' : 'PM'}';
}

/// Where the time went: paid / detected -> reached ASKODOX -> this phone got it -> spoke (each with seconds).
String askodoxPayAlertTimeline(AskodoxJson e, bool te) {
  final provider = e['status'] == 'provider_verified';
  String? at(String state) {
    for (final a in askodoxPosList(e['acks'])) {
      if (a['mine'] == true && a['state'] == state) return '${a['at']}';
    }
    return null;
  }

  final mine = askodoxPosList(e['acks']).where((a) => a['mine'] == true).toList();
  final spoke = at('announced');
  final got = at('delivered');
  final parts = <String>[
    if (askodoxPayAlertClock(e['detected_at']).isNotEmpty)
      '${provider ? (askodoxWords(te, 'చెల్లింపు', 'Paid')) : (askodoxWords(te, 'గుర్తించింది', 'Detected'))} ${askodoxPayAlertClock(e['detected_at'])}',
    if (askodoxPayAlertClock(e['received_at']).isNotEmpty) '${askodoxWords(te, 'సర్వర్', 'Server')} ${askodoxPayAlertClock(e['received_at'])}',
    if (askodoxPayAlertClock(got).isNotEmpty) '${askodoxWords(te, 'ఫోన్‌కి', 'Reached the phone')} ${askodoxPayAlertClock(got)}',
    if (askodoxPayAlertClock(spoke).isNotEmpty)
      '${askodoxWords(te, 'వాయిస్', 'Voice')} ${askodoxPayAlertClock(spoke)}'
    else if (mine.isNotEmpty && got == null && askodoxPayAlertClock(mine.first['at']).isNotEmpty)
      '${askodoxWords(te, 'వాయిస్', 'Voice')} ${askodoxPayAlertClock(mine.first['at'])}',
  ];
  return parts.length < 2 ? '' : parts.join(' → ');
}

/// What this device did with an event: its own ack, else the native "spoken" state.
String askodoxMySpokenState(AskodoxJson e) {
  for (final a in askodoxPosList(e['acks'])) {
    if (a['mine'] == true) return '${a['state']}';
  }
  return '${e['spoken'] ?? ''}';
}

Color _statusColor(AskodoxJson e) => e['test'] == true
    ? AskodoxLook.adapt(const Color(0xFF5A4530))
    : switch ('${e['status']}') {
        'provider_verified' => AskodoxLook.adapt(const Color(0xFF29843E)),
        'ambiguous' => AskodoxLook.adapt(const Color(0xFFC15315)),
        'failed' => AskodoxLook.adapt(const Color(0xFFCF2C17)),
        _ => AskodoxLook.adapt(const Color(0xFF0F5E63)),
      };

/// The live strip at the top of the shop dashboard: the latest payment alert at a glance (or how to turn it on).
class AskodoxPosPaymentAlertStrip extends ConsumerStatefulWidget {
  const AskodoxPosPaymentAlertStrip({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxPosPaymentAlertStrip> createState() => _AskodoxPosPaymentAlertStripState();
}

class _AskodoxPosPaymentAlertStripState extends ConsumerState<AskodoxPosPaymentAlertStrip> {
  AskodoxJson? _settings;
  AskodoxJson? _last;
  bool _hidden = false;
  bool _listener = false;
  bool _playOnly = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      final s = await repo.paymentAlertSettings(widget.businessId);
      final ev = s['enabled'] == true ? askodoxPosList((await repo.paymentEvents(widget.businessId, limit: 1))['events']) : const <AskodoxJson>[];
      final st = await ref.read(askodoxPaymentAlertsBridgeProvider).status();
      if (!mounted) return;
      setState(() {
        _settings = s;
        _last = ev.isEmpty ? null : ev.first;
        _listener = st['listenerAllowed'] == true;
        _playOnly = st['listenerDeclared'] == false;
      });
    } on AskodoxPosException {
      if (mounted) setState(() => _hidden = true); // role not allowed / feature off: no strip
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final s = _settings;
    if (_hidden || s == null || s['feature_on'] == false || !ref.watch(askodoxFlagProvider('pos.payment_alerts'))) {
      return const SizedBox.shrink();
    }
    final last = _last;
    final on = s['enabled'] == true;
    Future<void> open() async {
      await context.push('/pos/${widget.businessId}/payment-alerts');
      if (mounted) await _load();
    }

    if (!on) {
      return Card(
        key: const Key('askodoxPayAlertStripOff'),
        child: ListTile(
          leading: const Icon(Icons.volume_up_outlined),
          title: Text(askodoxWords(te, 'UPI పేమెంట్ వాయిస్ అలర్ట్స్', 'UPI payment voice alerts')),
          subtitle: Text(askodoxWords(te, 'మీ పేమెంట్ యాప్ నోటిఫికేషన్ వస్తే ఫోన్ తెలుగులో చెబుతుంది.', 'Your phone speaks when your payment app shows a payment.')),
          trailing: Text(askodoxWords(te, 'ఆన్ చేయండి', 'Turn on'), style: const TextStyle(fontWeight: FontWeight.w700)),
          onTap: open,
        ),
      );
    }
    final spoken = last == null ? '' : askodoxMySpokenState(last);
    final (spokenEn, spokenTe) = askodoxSpokenLabel(spoken);
    final (stEn, stTe) = last == null ? ('', '') : askodoxPaymentStatusLabel(last);
    return Card(
      key: const Key('askodoxPayAlertStrip'),
      color: AskodoxLook.adapt(const Color(0xFFEBD9BF)),
      child: ListTile(
        leading: Icon(_listener ? Icons.volume_up : Icons.volume_off_outlined, color: _listener ? AskodoxLook.adapt(const Color(0xFF0F5E63)) : AskodoxLook.adapt(const Color(0xFFCF2C17))),
        title: Text(last == null
            ? (askodoxWords(te, 'ఇంకా పేమెంట్ అలర్ట్ రాలేదు', 'No payment alert yet'))
            : '${askodoxRupees(last['amount_paise'])} · ${askodoxPayAlertTime(last['detected_at'])} · ${last['source_label']}'),
        subtitle: Text(last == null && !_listener && !_playOnly
            ? (askodoxWords(te, 'ఈ ఫోన్‌లో నోటిఫికేషన్ యాక్సెస్ ఆఫ్‌లో ఉంది — తాకండి', 'Notification access is off on this phone — tap to fix'))
            : last == null && !_listener
                ? (askodoxWords(te, 'Razorpay / సిబ్బంది అలర్ట్స్ ఈ ఫోన్ చెబుతుంది', 'This phone speaks Razorpay and staff alerts'))
            : last == null
                ? (askodoxWords(te, 'వింటోంది. పేమెంట్ వస్తే చెబుతుంది.', 'Listening. It will speak when a payment notification comes.'))
                : '${te ? stTe : askodoxInWords(stEn)}${spoken.isEmpty ? '' : ' · ${te ? spokenTe : askodoxInWords(spokenEn)}'}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: open,
      ),
    );
  }
}

/// Payment Alerts for one shop (redesign 2026-11-13, owner: "headings, and each tap opens its own
/// page"). [view] 'main' is a short menu (setup prompt + grouped rows); every row opens ONE page:
/// 'status' (on/off + tests), 'who' (who hears, roles, devices), 'staff', 'voice' (voice + quiet
/// time + apps), 'bank' (ASKODOX payment profile), 'history' (all alerts). Route
/// `/me/payment-alerts/:id/:view`. Only the menu page polls and speaks other phones' alerts.
class AskodoxPosPaymentAlertsScreen extends ConsumerStatefulWidget {
  const AskodoxPosPaymentAlertsScreen(
      {super.key, required this.businessId, this.pollEvery = const Duration(seconds: 8), this.view = 'main'});
  final String businessId;
  final Duration pollEvery;

  /// 'main' (menu) or one of 'status' | 'who' | 'staff' | 'voice' | 'bank' | 'history'.
  final String view;

  @override
  ConsumerState<AskodoxPosPaymentAlertsScreen> createState() => _AskodoxPosPaymentAlertsScreenState();
}

class _AskodoxPosPaymentAlertsScreenState extends ConsumerState<AskodoxPosPaymentAlertsScreen>
    with WidgetsBindingObserver {
  AskodoxJson _settings = const {};
  AskodoxJson _status = const {};
  List<AskodoxJson> _events = const [];
  List<AskodoxJson> _local = const [];
  List<AskodoxJson> _devices = const [];
  AskodoxJson _summary = const {};
  String? _deviceId;
  String _filter = '';
  String _query = '';
  String? _error;
  bool _loading = true;
  bool _busy = false;
  bool _phoneOnly = false;
  bool _switchedOff = false; // the owner switched this person's payment sound OFF (server 403 payment_alerts)
  AskodoxWhileInFront? _timer;
  final _announced = <String>{};
  // One-question-at-a-time setup (domain/payment_alert_setup.dart).
  List<AskodoxJson> _apps = const [];
  List<AskodoxJson> _unknowns = const [];
  Set<String> _confirmed = {};
  final _putOff = <String>{};
  bool _askHeard = false;
  bool _notHeard = false;
  final _search = TextEditingController();

  String get _id => widget.businessId;

  /// The menu page listens / polls; the pages opened from it only show and change things.
  bool get _primary => widget.view == 'main';
  late final AskodoxPosRepository _repo = ref.read(askodoxPosRepositoryProvider);
  late final AskodoxPaymentAlertsBridge _bridge = ref.read(askodoxPaymentAlertsBridgeProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_primary) _bridge.onEvent((_) => _refresh());
    askodoxPaymentVoiceSaid.addListener(_refresh);
    _start();
  }

  /// Back from Android settings: check again what the person just switched on.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_loadSetup());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.stop();
    askodoxPaymentVoiceSaid.removeListener(_refresh);
    if (_primary) _bridge.onEvent(null);
    _search.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    await _refresh(first: true);
    await _loadSetup();
    if (!mounted || widget.pollEvery == Duration.zero || !_primary) return;
    _timer = AskodoxWhileInFront(widget.pollEvery, _poll, page: this)..start();
  }

  Iterable<String> get _appPackages {
    final apps = askodoxPosMap(_settings['apps']);
    return apps.isEmpty ? askodoxDefaultPaymentApps.keys : apps.keys;
  }

  Future<void> _loadSetup() async {
    final prefs = await SharedPreferences.getInstance();
    final status = await _bridge.status();
    final apps = await _bridge.paymentApps(_appPackages);
    final unknowns = await _bridge.unknowns();
    if (!mounted) return;
    setState(() {
      _unknowns = unknowns;
      if (status.isNotEmpty && status['error'] == null) _status = {..._status, ...status};
      _apps = apps;
      _confirmed = (prefs.getStringList(askodoxPayAlertSetupConfirmedKey) ?? const <String>[]).toSet();
    });
  }

  Future<void> _confirm(String id) async {
    final prefs = await SharedPreferences.getInstance();
    _confirmed = {..._confirmed, id};
    await prefs.setStringList(askodoxPayAlertSetupConfirmedKey, _confirmed.toList()..sort());
  }

  List<AskodoxPayAlertSetupStep> get _setupSteps => askodoxPayAlertSetupSteps(
      status: _status, settings: _settings, apps: _apps, confirmed: _confirmed, phoneOnly: _phoneOnly);

  Future<void> _setupOk(AskodoxPayAlertSetupStep step) async {
    final samsung = '${_status['maker'] ?? ''}'.contains('samsung');
    switch (step.kind) {
      case 'shop_on':
        await _switchShop(true);
      case 'access':
        await _turnOnAccess();
      case 'battery':
        await (samsung ? _bridge.openAppDetails() : _bridge.openBatterySettings());
      case 'app_notifications':
        // Android cannot tell another app's notification switch: opening its page and coming back counts.
        await _confirm(step.id);
        await _bridge.openAppNotificationSettings(step.package);
      case 'app_battery':
        await _bridge.openAppDetails(step.package);
      case 'sound':
        await _speakerTest();
        if (mounted) setState(() => _askHeard = true);
    }
    if (step.kind != 'sound') await _loadSetup();
  }

  Future<void> _setupHeard(bool heard) async {
    if (heard) await _confirm('sound');
    if (mounted) {
      setState(() {
        _askHeard = false;
        _notHeard = !heard;
      });
    }
  }

  Widget _setupCard(bool te) {
    final steps = _setupSteps;
    return AskodoxPayAlertSetupCard(
      steps: steps,
      next: askodoxPayAlertNextStep(steps, _putOff),
      te: te,
      maker: '${_status['maker'] ?? ''}',
      askHeard: _askHeard,
      notHeard: _notHeard,
      busy: _busy,
      onOk: _setupOk,
      onLater: (step) => setState(() => _putOff.add(step.id)),
      onHeard: _setupHeard,
    );
  }

  /// Payment-app messages the phone could not read as money in / money out: the person answers once and the
  /// phone remembers that wording (only on this phone).
  Widget _unknownCard(bool te) {
    if (_unknowns.isEmpty) return const SizedBox.shrink();
    final labels = askodoxPosMap(_settings['apps']);
    Future<void> answer(AskodoxJson u, bool received) async {
      await _bridge.learnUnknown('${u['id']}', received: received);
      _unknowns = await _bridge.unknowns();
      if (!mounted) return;
      setState(() {});
      askodoxPosSnack(
          context,
          received
              ? (askodoxWords(te, 'సరే. ఇలాంటి మెసేజ్ వస్తే ఇకపై ఫోన్ మాట్లాడుతుంది.', 'OK. The phone will speak for messages like this from now on.'))
              : (askodoxWords(te, 'సరే. ఇలాంటి మెసేజ్‌కి ఇకపై సౌండ్ రాదు.', 'OK. Messages like this will stay silent from now on.')));
    }

    return Card(
      key: const Key('askodoxPayAlertUnknown'),
      color: AskodoxLook.adapt(const Color(0xFFF5F0DD)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'ఈ మెసేజ్‌లు అర్థం కాలేదు', 'Messages the phone did not understand'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          for (final u in _unknowns.reversed.take(5))
            Padding(
              key: ValueKey('askodoxPayAlertUnknown-${u['id']}'),
              padding: const EdgeInsets.only(top: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${askodoxRupees(askodoxPosInt(u['amount_paise']))} · ${labels[u['package']] ?? u['package']}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('"${u['template']}"', style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
                Text(askodoxWords(te, 'ఇది మీకు వచ్చిన డబ్బా?', 'Is this money you received?')),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(
                    child: FilledButton(
                        key: ValueKey('askodoxPayAlertUnknownYes-${u['id']}'),
                        onPressed: () => answer(u, true),
                        child: Text(askodoxWords(te, 'అవును, వచ్చింది', 'Yes, received'))),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                        key: ValueKey('askodoxPayAlertUnknownNo-${u['id']}'),
                        onPressed: () => answer(u, false),
                        child: Text(askodoxWords(te, 'కాదు, నేను పంపాను', 'No, I sent it'))),
                  ),
                ]),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _razorpaySignup(bool te) {
    final url = '${_settings['razorpay_signup_url'] ?? ''}';
    if (url.isEmpty || _settings['can_edit'] != true || _settings['verified_provider'] == true || _phoneOnly) {
      return const SizedBox.shrink();
    }
    void open() => unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));
    return AskodoxCardAway(
      id: 'razorpay-signup',
      te: te,
      // The only door to joining: one plain line stays above "Connect".
      gone: Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
            key: const Key('askodoxPayAlertRazorpayJoin'),
            onPressed: open,
            child: Text(askodoxWords(te, 'ASKODOX పేమెంట్ ప్రొఫైల్‌లో చేరండి', 'Join the ASKODOX payment profile'))),
      ),
      builder: (context, away) => Card(
      key: const Key('askodoxPayAlertRazorpaySignup'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [ListTile(
        leading: const Icon(Icons.verified_outlined),
        title: Text(askodoxWords(te, 'Razorpay ద్వారా అలర్ట్ కావాలా? ASKODOX పేమెంట్ ప్రొఫైల్‌లో చేరండి', 'Want alerts from Razorpay? Join the ASKODOX payment profile')),
        subtitle: Text(askodoxWords(te, 'ప్రొఫైల్ QR కి వచ్చిన డబ్బు Razorpay "అందింది" అని చెప్పాకే మాట్లాడుతుంది, డబ్బు నేరుగా మీ బ్యాంక్‌కి. చేరాక కింద "కనెక్ట్ చేయి".', 'Money paid to the profile QR is spoken once Razorpay reports it received; money goes straight to your bank. After joining, use "Connect" below.')),
        trailing: const Icon(Icons.open_in_new),
        onTap: open,
      ), away]),
    ));
  }

  Future<void> _registerDevice() async {
    try {
      final key = await askodoxPaymentAlertInstallKey();
      final out = await _repo.registerAlertDevice(_id, {
        'device_key': key,
        'label': 'Phone ${key.substring(key.length - 4)}',
        'listener_on': _status['listenerAllowed'] == true,
        'speaks_remote': true,
      });
      _deviceId = '${out['device_id']}';
      _devices = askodoxPosList(out['devices']);
    } on AskodoxPosException {
      // shown through the settings call's error
    }
  }

  /// Hands the shop's choices + this phone's identity to the native listener.
  Future<void> _configureNative() async {
    final session = ref.read(authSessionProvider);
    String base = '';
    try {
      base = ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '';
    } catch (_) {}
    final off = await askodoxPhoneAppsOff();
    _status = await _bridge.configure({
      'enabled': _settings['enabled'] == true && _settings['feature_on'] != false,
      'language': _settings['language'] ?? 'te',
      // Owner 2026-11-23: one ASKODOX voice for every language; a male / second voice saved by an older build is
      // never sent on (the server speaks the one voice anyway; the phone's own voice fallback stays female).
      'voice': 'female',
      // Thank-you with the payer's name (spoken on this phone only) + the shop name; the ASKODOX voice is
      // fetched once per part and kept on the phone (device voice when offline).
      'say_name': _settings['say_name'] ?? true,
      'shop_name': _settings['shop_name'] ?? '',
      'cloud_voice': true,
      'rate_pct': _settings['rate_pct'] ?? 100,
      'volume_pct': _settings['volume_pct'] ?? 100,
      'loud': _settings['loud'] ?? true, // chime + max media volume + voice boost while speaking
      'chime': _settings['chime'] ?? true,
      'quiet_start': _settings['quiet_start'] ?? '',
      'quiet_end': _settings['quiet_end'] ?? '',
      // Owner 2026-12-14: an app switched OFF on this phone (My phone payments → Apps) is never read for the shop either.
      // Owner 2026-12-20: mail apps are never read while bank mails are switched off (askodoxBankMailOn).
      'apps': {
        for (final e in askodoxPosMap(_settings['apps']).entries)
          if (!off.contains(e.key) && !askodoxMailAppHidden(e.key, '${e.value}')) e.key: e.value
      },
      if (_settings['phrases'] is Map) 'phrases': _settings['phrases'],
      'business_id': _id,
      'speaks_remote': _devices.where((d) => d['id'] == _deviceId).firstOrNull?['speaks_remote'] != false,
      'device_id': _deviceId ?? '',
      'base_url': base,
      'token': _phoneOnly || session.user == null ? '' : session.tokenPlaceholder,
    });
  }

  Future<void> _refresh({bool first = false}) async {
    if (_phoneOnly && !first) return _enterPhoneOnly();
    try {
      _status = await _bridge.status();
      _settings = await _repo.paymentAlertSettings(_id);
      try {
        // Owner 2026-11-18: a phone that only hears the shop's payments needs no notification access (Home strip).
        if (_settings['reports_payments'] is bool) {
          await (await SharedPreferences.getInstance()).setBool(askodoxPayAlertHearOnlyKey, _settings['reports_payments'] == false);
        }
      } catch (_) {}
      if (first || _deviceId == null) await _registerDevice();
      await _configureNative();
      await askodoxSyncPaymentAlerts(_repo, _bridge, _id, _deviceId);
      final data = await _repo.paymentEvents(_id, status: _filter, q: _query);
      _local = (await _bridge.localEvents()).where((e) => e['direction'] == null).toList(); // "My phone" rows stay in My phone
      _unknowns = await _bridge.unknowns();
      if (!mounted) return;
      setState(() {
        _events = askodoxPosList(data['events']);
        _summary = askodoxPosMap(data['last_24h']);
        _error = null;
        _loading = false;
      });
      if (first) _announced.addAll(_events.map((e) => '${e['id']}'));
    } on AskodoxPosException catch (e) {
      // Server not reachable / not updated yet: the phone still listens and speaks on its own.
      if (_settings.isEmpty && (e.kind == 'not_found' || e.kind == 'network' || e.kind == 'failed')) {
        await _enterPhoneOnly();
        return;
      }
      // Owner 2026-12-14 ("OFF means OFF"): the owner switched this person's payment sound off -- this phone stops
      // reading the shop's apps and the page shows the people list (their own choices stay reachable).
      if (e.kind == 'permission' && e.code == 'payment_alerts') {
        try {
          // only when this phone listens for THIS shop (never touch another shop's setup on the phone)
          final now = await _bridge.status();
          if ('${now['shopBusinessId'] ?? ''}' == _id) {
            await _bridge.configure({'enabled': false, 'business_id': _id, 'apps': const <String, String>{}});
          }
        } catch (_) {}
        if (mounted) {
          setState(() {
            _switchedOff = true;
            _loading = false;
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _error = e.message(askodoxPosTe(context));
          _loading = false;
        });
      }
    }
  }

  String get _phoneOnlyKey => askodoxPayAlertPhoneOnlyKey(_id);

  /// The shop's switch, turned by the person's own hand.
  Future<void> _switchShop(bool on) async {
    await askodoxShopVoiceSwitched(on);
    await (_phoneOnly ? _enterPhoneOnly(enable: on) : _save({'enabled': on}));
  }

  Future<void> _enterPhoneOnly({bool? enable}) async {
    final prefs = await SharedPreferences.getInstance();
    if (enable != null) await prefs.setBool(_phoneOnlyKey, enable);
    _phoneOnly = true;
    _settings = {
      'enabled': prefs.getBool(_phoneOnlyKey) ?? false,
      'feature_on': true,
      'can_edit': false,
      'language': 'te',
      'voice': 'female',
      'say_name': true,
      'rate_pct': 100,
      'volume_pct': 100,
      'quiet_start': '',
      'quiet_end': '',
      'apps': askodoxDefaultPaymentApps,
    };
    await _configureNative();
    _local = await _bridge.localEvents();
    if (!mounted) return;
    setState(() {
      _events = [
        for (final e in _local.reversed)
          {
            ...e,
            'id': e['local_id'],
            'reported_by_me': true,
            'delivery_pending': 0,
          },
      ];
      _summary = const {};
      _error = null;
      _loading = false;
    });
  }

  /// Staff / second phones: speak alerts another device of this shop detected (only while this screen is open).
  Future<void> _poll() async {
    if (_busy || _phoneOnly) return;
    try {
      final data = await _repo.paymentEvents(_id, status: _filter, q: _query);
      final events = askodoxPosList(data['events']);
      final me = _devices.where((d) => d['id'] == _deviceId).firstOrNull;
      final speaks = me == null || me['speaks_remote'] != false;
      for (final e in events.reversed) {
        final id = '${e['id']}';
        if (_announced.contains(id)) continue;
        _announced.add(id);
        if (e['reported_by_me'] == true || _deviceId == null) continue;
        final lang = '${_settings['language'] ?? 'te'}';
        final text = '${askodoxPosMap(e['announcement'])[lang] ?? ''}';
        var state = 'seen';
        // Owner 2026-11-18: no amount = written only, never "amount not clear" aloud.
        if (speaks && text.isNotEmpty && (e['amount_paise'] != null || e['test'] == true) &&
            !askodoxPaymentTooLateToSay(e['detected_at'], DateTime.now())) {
          final out = await _bridge.speakRemote(id, text, lang);
          if (out == 'duplicate') continue; // already spoken (and acknowledged) from the push while closed
          if (out == 'unavailable' || out == 'not_set_up') await _bridge.speakText(text, lang);
          state = switch (out) { 'quiet_hours' => 'quiet_hours', 'muted' => 'muted', _ => 'announced' };
        }
        try {
          await _repo.ackPaymentEvent(_id, id, _deviceId!, state);
        } on AskodoxPosException {
          // not acknowledged: the owner keeps seeing "delivery pending" for this device
        }
      }
      if (mounted) {
        setState(() {
          _events = events;
          _summary = askodoxPosMap(data['last_24h']);
        });
      }
    } on AskodoxPosException {
      // offline: next tick
    }
  }

  /// Owner 2026-11-23: a shop that never saved its voice settings starts in the owner's own app language, else the
  /// region's language from the location (te / hi / en on a shop counter).
  String _suggestedLanguage() {
    String? place;
    String? chosen;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      if (container.exists(locationControllerProvider)) place = container.read(locationControllerProvider).displayLocation;
      chosen = container.read(appSettingsProvider).locale?.languageCode;
    } catch (_) {}
    return askodoxSuggestedVoiceLanguage(
        chosen: chosen,
        place: place,
        device: WidgetsBinding.instance.platformDispatcher.locale.languageCode,
        allowed: askodoxShopVoiceLanguages);
  }

  Future<void> _save(AskodoxJson change) async {
    // never saved before (no updated_at): the first save also sets the starting language
    final send = _settings['updated_at'] == null && !change.containsKey('language')
        ? {...change, 'language': _suggestedLanguage()}
        : change;
    setState(() => _busy = true);
    try {
      _settings = await _repo.updatePaymentAlertSettings(_id, send);
      await _configureNative();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _turnOnAccess() async {
    final te = askodoxPosTe(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('askodoxPayAlertConsent'),
        title: Text(askodoxWords(te, 'నోటిఫికేషన్ యాక్సెస్', 'Notification access')),
        content: Text(askodoxWords(te, 'ASKODOX పేమెంట్ యాప్‌ల (PhonePe Business, Google Pay, Paytm, BHIM…) నోటిఫికేషన్‌లలో '
                'మొత్తం, యాప్ పేరు, రిఫరెన్స్ చివరి 4 అంకెలు మాత్రమే చదువుతుంది. ఇతర యాప్‌లు, మెసేజ్‌లు, OTP లు చదవదు, '
                'నోటిఫికేషన్ టెక్స్ట్ సేవ్ చేయదు. ఖాతాలో పడిందో బ్యాంక్ యాప్‌లో చూసుకోండి. తర్వాతి స్క్రీన్‌లో ASKODOX ను ఆన్ చేయండి.', 'ASKODOX reads only the amount, app name and last 4 characters of the reference from notifications of the '
                'payment apps (PhonePe Business, Google Pay, Paytm, BHIM…). It never reads other apps, messages '
                'or OTPs and never stores the notification text. Check your bank app for the money in your account. '
                'On the next screen, switch ASKODOX on.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Not now'))),
          FilledButton(
              key: const Key('askodoxPayAlertConsentYes'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(askodoxWords(te, 'అంగీకరించి తెరువు', 'I agree, open settings'))),
        ],
      ),
    );
    if (ok != true) return;
    await _bridge.openListenerSettings();
  }

  Future<void> _speakerTest() async {
    final te = askodoxPosTe(context);
    final route = await _bridge.speakTest(50000);
    if (!mounted) return;
    if (route['unavailable'] == true) {
      askodoxPosSnack(context, askodoxWords(te, 'ఈ పరికరంలో వాయిస్ లేదు.', 'Voice is not available on this device.'));
      return;
    }
    setState(() => _status = {..._status, 'audio': route});
    askodoxPosSnack(context, askodoxWords(te, 'టెస్ట్ వాయిస్ ప్లే అవుతోంది — వినిపించిందా?', 'Playing a test announcement — did you hear it?'));
  }

  Future<void> _staffTest() async {
    final te = askodoxPosTe(context);
    try {
      await _repo.reportPaymentEvent(_id, {
        'client_event_id': 'test-${DateTime.now().millisecondsSinceEpoch}',
        'amount_paise': 100,
        'test': true,
        if (_deviceId != null) 'device_id': _deviceId,
      });
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'టెస్ట్ అలర్ట్ సిబ్బంది ఫోన్‌లకు పంపాం.', 'Test alert sent to staff phones.'));
      await _refresh();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _detectionTest() async {
    final te = askodoxPosTe(context);
    final out = await _bridge.simulate('PhonePe Business', 'Received ₹1.00 from Test Customer. UPI Ref No. 999900001111');
    if (!mounted) return;
    askodoxPosSnack(
        context,
        out['unavailable'] == true
            ? (askodoxWords(te, 'ఫోన్‌లో మాత్రమే పనిచేస్తుంది.', 'Works on the phone only.'))
            : (te ? 'గుర్తింపు టెస్ట్: ${out['result']}' : askodoxFill('Detection test: {0}', [out['result']])));
    await _refresh();
  }

  Future<void> _export() async {
    final csv = askodoxPaymentAlertsCsv(_events);
    try {
      await const MethodChannel('com.askodox.app/device')
          .invokeMethod<bool>('shareText', {'text': csv, 'subject': 'ASKODOX payment alerts', 'title': 'Share'});
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) askodoxPosSnack(context, askodoxPosTe(context) ? 'కాపీ చేశాం.' : 'Copied.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final view = widget.view;
    final history = view == 'history';
    final owner = _settings['can_edit'] == true;
    final title = switch (view) {
      'history' => askodoxWords(te, 'పేమెంట్ హిస్టరీ', 'Payment history'),
      'status' => askodoxWords(te, 'స్థితి & టెస్ట్', 'Status & tests'),
      'who' => askodoxWords(te, 'ఎవరు వింటారు', 'Who hears it'),
      'staff' => askodoxWords(te, 'సిబ్బంది', 'Staff'),
      'voice' => askodoxWords(te, 'వాయిస్ & నిశ్శబ్ద సమయం', 'Voice & quiet time'),
      'bank' => askodoxWords(te, 'Razorpay అలర్ట్స్', 'Razorpay alerts'),
      _ => askodoxWords(te, 'పేమెంట్ అలర్ట్స్', 'Payment alerts'),
    };
    return Scaffold(
      appBar: AskodoxAppBar(
        title: Text(title),
        actions: [
          if (history)
            IconButton(tooltip: askodoxIconTip(Icons.ios_share), key: const Key('askodoxPayAlertExport'), onPressed: _events.isEmpty ? null : _export, icon: const Icon(Icons.ios_share)),
        ],
      ),
      body: _loading
          ? const AskodoxPageLoading()
          : _switchedOff
              ? ListView(key: const Key('askodoxPayAlertSwitchedOff'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                  Text(askodoxWords(te, 'యజమాని మీ ఫోన్‌కి పేమెంట్ సౌండ్ ఆఫ్ చేశారు.', 'The owner switched payment sound off for your phone.'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  AskodoxPaymentSoundPeople(businessId: _id),
                ])
          : _error != null && _settings.isEmpty
              ? AskodoxPosError(error: _error!, onRetry: () => _refresh(first: true))
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(key: const Key('askodoxPayAlerts'), padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                    if (_settings['feature_on'] == false)
                      Card(
                        color: AskodoxLook.adapt(const Color(0xFFFDF3E6)),
                        child: ListTile(
                          leading: const Icon(Icons.block),
                          title: Text(askodoxWords(te, 'ASKODOX ఈ ఫీచర్‌ను ప్రస్తుతం ఆపింది.', 'ASKODOX has switched this feature off for now.')),
                        ),
                      ),
                    if (_phoneOnly)
                      Card(
                        key: const Key('askodoxPayAlertPhoneOnly'),
                        color: AskodoxLook.adapt(const Color(0xFFF1E9E0)),
                        child: ListTile(
                          leading: const Icon(Icons.phone_android),
                          title: Text(askodoxWords(te, 'ఫోన్-మాత్రమే మోడ్', 'Phone-only mode')),
                          subtitle: Text(askodoxWords(te, 'సర్వర్ ఇప్పుడు అందట్లేదు. వాయిస్ ఈ ఫోన్‌లో పనిచేస్తుంది. హిస్టరీ ఈ ఫోన్‌లోనే ఉంటుంది, సిబ్బంది ఫోన్లకు వెళ్ళదు.', 'Server not reachable / not updated yet. Voice works on this phone; history stays on this phone; staff phones are not alerted.')),
                        ),
                      ),
                    ...switch (view) {
                      'history' => [_historyCard(te)],
                      'status' => [_statusCard(te)],
                      // Owner 2026-11-17: "who hears it" and "staff" are ONE place
                      // Owner 2026-12-14: ONE people list with one ON / OFF per person (the role list, the
                      // second add form and the share chips are gone from here); this phone's devices stay below.
                      'who' || 'staff' => [
                          if (!_phoneOnly) AskodoxPaymentSoundPeople(businessId: _id, onChanged: _refresh),
                          _devicesCard(te),
                        ],
                      'voice' => [if (owner) _settingsCard(te) else _onlyOwner(te)],
                      'bank' => [
                          _razorpaySignup(te),
                          if (owner && !_phoneOnly) AskodoxPosProviderCard(businessId: _id) else _onlyOwner(te),
                        ],
                      _ => [
                          if (!_phoneOnly && (owner || _settings['my_role'] == 'manager'))
                            AskodoxPayAlertPhonesCard(businessId: _id, warningOnly: true),
                          _setupCard(te),
                          _unknownCard(te),
                          ..._menu(te, owner),
                        ],
                    },
                    if (view == 'main' || history) const SizedBox(height: 8),
                    if (view == 'main' || history)
                    AskodoxPayAlertDisclaimer(te: te),
                  ]),
                ),
    );
  }

  /// The menu: headings, and each row opens its own page.
  List<Widget> _menu(bool te, bool owner) {
    final people = askodoxPosList(_settings['people']).where((p) => p['me'] != true).length;
    final quietStart = '${_settings['quiet_start'] ?? ''}';
    final lang = switch ('${_settings['language'] ?? 'te'}') { 'hi' => 'हिन्दी', 'en' => 'English', _ => 'తెలుగు' };
    final on = _settings['enabled'] == true;
    // Owner 2026-11-17: four small boxes (2 x 2), not long rows; the payment history lives in "My money".
    var n = 0;
    Widget box(String view, IconData icon, String title, String subtitle, {String? badge}) {
      final (bg, fg) = AskodoxNavSection.palette[n++ % AskodoxNavSection.palette.length];
      return Material(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: ValueKey('askodoxPayAlertOpen-$view'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push('/me/payment-alerts/$_id/$view'),
          child: Container(
            constraints: const BoxConstraints(minHeight: 112),
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(11)),
                  child: Icon(icon, color: fg, size: 21),
                ),
                const Spacer(),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(9)),
                    child: Text(badge, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: fg)),
                  ),
              ]),
              const SizedBox(height: 8),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
              Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF4F3D2B)))),
            ]),
          ),
        ),
      );
    }

    final boxes = [
      box('status', Icons.toggle_on_outlined, askodoxWords(te, 'స్థితి & టెస్ట్', 'Status & tests'),
          askodoxWords(te, 'స్పీకర్ / గుర్తింపు టెస్ట్', 'Speaker / detection test'),
          badge: on ? (askodoxWords(te, 'ఆన్', 'On')) : (askodoxWords(te, 'ఆఫ్', 'Off'))),
      box('who', Icons.hearing_outlined, owner && !_phoneOnly ? (askodoxWords(te, 'ఎవరు వింటారు / సిబ్బంది', 'Who hears it / staff')) : (askodoxWords(te, 'ఎవరు వింటారు', 'Who hears it')),
          owner && !_phoneOnly
              ? (te ? '$people మంది · నంబర్‌తో చేర్చు' : askodoxFill('{0} people · add by number', [people]))
              : (te ? '$people మంది · పరికరాలు' : askodoxFill('{0} people · devices', [people]))),
      if (owner)
        box('voice', Icons.record_voice_over_outlined, askodoxWords(te, 'వాయిస్ & నిశ్శబ్ద సమయం', 'Voice & quiet time'),
            '$lang · ${quietStart.isEmpty ? (askodoxWords(te, 'ఎప్పుడూ చెప్తుంది', 'always speaks')) : '$quietStart – ${_settings['quiet_end']}'}'),
      if (owner)
        box('bank', Icons.verified_outlined, askodoxWords(te, 'Razorpay అలర్ట్స్', 'Razorpay alerts'),
            askodoxWords(te, 'కావాలంటే · పేమెంట్ ప్రొఫైల్', 'Optional · payment profile')),
    ];
    return [
      const SizedBox(height: 8),
      LayoutBuilder(builder: (context, c) {
        final w = (c.maxWidth - 10) / 2;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final (i, b) in boxes.indexed)
            SizedBox(width: boxes.length.isOdd && i == boxes.length - 1 ? c.maxWidth : w, child: b),
        ]);
      }),
      const SizedBox(height: 12),
      Material(
        color: AskodoxLook.adapt(const Color(0xFFEBD9BF)),
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          key: const ValueKey('askodoxPayAlertOpen-history'),
          leading: Icon(Icons.account_balance_wallet_outlined, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
          title: Text(askodoxWords(te, 'వచ్చిన డబ్బు, హిస్టరీ అంతా "నా డబ్బు" లోనే', 'Money and history are all in "My money"'),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          subtitle: Text(te
              ? 'గత 24 గం: ${_summary['count'] ?? 0} · ${askodoxRupees(_summary['notified_total_paise'] ?? 0)} (నోటిఫికేషన్‌లో అందినవి)'
              : askodoxFill('Last 24 h: {0} · {1} (received in notifications)', [_summary['count'] ?? 0, askodoxRupees(_summary['notified_total_paise'] ?? 0)])),
          trailing: Text(askodoxWords(te, 'తెరువు ›', 'Open ›'), style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.adapt(const Color(0xFF0F5E63)))),
          onTap: () => context.push('/money'),
        ),
      ),
    ];
  }

  Widget _onlyOwner(bool te) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(askodoxWords(te, 'దీన్ని షాప్ యజమాని మాత్రమే మార్చగలరు.', 'Only the shop owner can change this.')),
        ),
      );

  Widget _statusCard(bool te) {
    final listener = _status['listenerAllowed'] == true;
    final unavailable = _status['unavailable'] == true;
    final on = _settings['enabled'] == true;
    final audio = askodoxPosMap(_status['audio']);
    final output = '${audio['output'] ?? ''}';
    final outputText = switch (output) {
      'bluetooth' => te ? 'బ్లూటూత్ స్పీకర్: ${audio['bluetoothName']}' : askodoxFill('Bluetooth speaker: {0}', [audio['bluetoothName']]),
      'wired' => askodoxWords(te, 'వైర్డ్ హెడ్‌సెట్', 'Wired headset'),
      'phone' => askodoxWords(te, 'ఫోన్ స్పీకర్', 'Phone speaker'),
      _ => askodoxWords(te, 'తెలియదు', 'Unknown'),
    };
    final vol = askodoxPosInt(audio['mediaVolumePct']);
    Widget row(Key key, bool ok, String text, {Widget? action}) => ListTile(
          key: key,
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(ok ? Icons.check_circle : Icons.error_outline, color: ok ? AskodoxLook.adapt(const Color(0xFF29843E)) : AskodoxLook.adapt(const Color(0xFFCF2C17))),
          title: Text(text),
          trailing: action,
        );
    return Card(
      key: const Key('askodoxPayAlertStatus'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'స్థితి', 'Status'), style: const TextStyle(fontWeight: FontWeight.w800)),
          row(const Key('askodoxPayAlertShopOn'), on, on ? (askodoxWords(te, 'ఈ షాపుకు అలర్ట్స్ ఆన్', 'Alerts on for this shop')) : (askodoxWords(te, 'ఈ షాపుకు అలర్ట్స్ ఆఫ్', 'Alerts off for this shop')),
              action: _settings['can_edit'] == true || _phoneOnly
                  ? Switch(
                      key: const Key('askodoxPayAlertEnable'),
                      value: on,
                      onChanged: _busy ? null : (v) => unawaited(_switchShop(v)))
                  : null),
          if (!unavailable && _status['listenerDeclared'] == false)
            row(const Key('askodoxPayAlertNeedsPlayBuild'), false,
                askodoxWords(te, 'ఈ APK నోటిఫికేషన్‌లు చదవలేదు: Google Play Protect డౌన్‌లోడ్ చేసిన APK లకు ఈ అనుమతి ఇవ్వనివ్వదు. Play Store బిల్డ్‌లో మాత్రమే పనిచేస్తుంది. స్పీకర్ టెస్ట్, సిబ్బంది అలర్ట్స్ ఇక్కడ కూడా పనిచేస్తాయి.', 'This APK cannot read notifications: Google Play Protect does not allow it for downloaded APKs. It works in the Play Store build only. Speaker test and staff alerts still work here.')),
          if (!unavailable && _status['listenerDeclared'] != false)
            row(const Key('askodoxPayAlertListener'), listener,
                listener ? (askodoxWords(te, 'ఈ ఫోన్‌లో నోటిఫికేషన్ యాక్సెస్ ఆన్', 'Notification access on (this phone)')) : (askodoxWords(te, 'ఈ ఫోన్‌లో నోటిఫికేషన్ యాక్సెస్ ఆఫ్', 'Notification access off (this phone)')),
                action: listener
                    ? null
                    : TextButton(key: const Key('askodoxPayAlertGrant'), onPressed: _turnOnAccess, child: Text(askodoxWords(te, 'ఆన్ చేయండి', 'Turn on')))),
          if (!unavailable)
            row(const Key('askodoxPayAlertAudio'), vol > 0, '$outputText · ${askodoxWords(te, 'మీడియా వాల్యూమ్', 'media volume')} $vol%',
                action: IconButton(tooltip: askodoxIconTip(Icons.volume_up_outlined), onPressed: () async {
                  final r = await _bridge.showVolume();
                  if (mounted) setState(() => _status = {..._status, 'audio': r});
                }, icon: const Icon(Icons.volume_up_outlined))),
          if (_status['ttsLanguageOk'] == false)
            Text(askodoxWords(te, 'ఫోన్‌లో తెలుగు వాయిస్ లేదు — ఇంగ్లీష్‌లో చెబుతాం. Settings > Text-to-speech లో తెలుగు డౌన్‌లోడ్ చేయండి.', 'This phone has no Telugu voice — English is used. Download Telugu in Settings > Text-to-speech.'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
          if (unavailable)
            Text(askodoxWords(te, 'వినడం Android ఫోన్‌లో మాత్రమే.', 'Listening works on the Android phone only.'), style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            FilledButton.tonalIcon(key: const Key('askodoxPayAlertSpeakerTest'), onPressed: _speakerTest, icon: const Icon(Icons.campaign_outlined), label: Text(askodoxWords(te, 'స్పీకర్ టెస్ట్', 'Speaker test'))),
            OutlinedButton.icon(key: const Key('askodoxPayAlertDetectTest'), onPressed: _detectionTest, icon: const Icon(Icons.science_outlined), label: Text(askodoxWords(te, 'గుర్తింపు టెస్ట్', 'Detection test'))),
            if (!_phoneOnly)
              OutlinedButton.icon(key: const Key('askodoxPayAlertStaffTest'), onPressed: _staffTest, icon: const Icon(Icons.groups_outlined), label: Text(askodoxWords(te, 'సిబ్బందికి టెస్ట్', 'Test to staff'))),
            TextButton.icon(onPressed: _bridge.openBluetoothSettings, icon: const Icon(Icons.bluetooth), label: Text(askodoxWords(te, 'బ్లూటూత్', 'Bluetooth'))),
            TextButton.icon(onPressed: _bridge.openBatterySettings, icon: const Icon(Icons.battery_saver_outlined), label: Text(askodoxWords(te, 'బ్యాటరీ అనుమతి', 'Battery: allow'))),
          ]),
          const SizedBox(height: 4),
          AskodoxMoreNote(te: te, title: askodoxWords(te, 'వాయిస్ రాకపోతే', 'If you hear no voice'), lines: [
            askodoxWords(te, 'పేమెంట్ వచ్చినప్పుడు ఈ ఫోన్ మాట్లాడుతుంది. బ్లూటూత్ స్పీకర్ కనెక్ట్ అయి ఉంటే అక్కడ వస్తుంది. '
                'ఫోన్ బ్యాక్‌గ్రౌండ్ యాప్‌లను ఆపితే "బ్యాటరీ అనుమతి" ఇవ్వండి.', 'When a payment comes, this phone speaks. If a Bluetooth speaker is connected, it plays there. '
                'If the phone stops background apps, tap "Battery: allow".'),
          ]),
        ]),
      ),
    );
  }

  Widget _historyCard(bool te) {
    const filters = [
      ('', 'All', 'అన్నీ'),
      ('notification_unverified', 'Notification', 'నోటిఫికేషన్'),
      ('ambiguous', 'Ambiguous', 'స్పష్టంగా లేనివి'),
      ('duplicate', 'Duplicates', 'డూప్లికేట్'),
      ('provider_verified', 'Razorpay', 'Razorpay'),
    ];
    final pendingLocal = _local.where((e) => e['server_id'] == null && e['upload_error'] == null && e['test'] != true).length;
    return Card(
      key: const Key('askodoxPayAlertHistory'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'పేమెంట్ అలర్ట్స్', 'Payment alerts'), style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(
            te
                ? 'గత 24 గం: ${_summary['count'] ?? 0} నోటిఫికేషన్లు · ${askodoxRupees(_summary['notified_total_paise'] ?? 0)} (అందినవి)'
                : askodoxFill('Last 24 h: {0} notifications · {1} (received)', [_summary['count'] ?? 0, askodoxRupees(_summary['notified_total_paise'] ?? 0)]),
            key: const Key('askodoxPayAlertSummary'),
            style: const TextStyle(fontSize: 12.5),
          ),
          if (pendingLocal > 0)
            Text(te ? '$pendingLocal ఈ ఫోన్ నుండి ఇంకా పంపాలి (ఇంటర్నెట్ వచ్చాక)' : askodoxFill('{0} from this phone waiting to send (when online)', [pendingLocal]),
                key: const Key('askodoxPayAlertPendingLocal'), style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
          const SizedBox(height: 6),
          TextField(
            key: const Key('askodoxPayAlertSearch'),
            controller: _search,
            decoration: InputDecoration(
                isDense: true,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.search),
                hintText: askodoxWords(te, 'మొత్తం / యాప్ / రిఫరెన్స్ (ఉదా: 500)', 'Amount / app / reference (e.g. 500)')),
            onSubmitted: (v) {
              _query = v.trim();
              _refresh();
            },
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, children: [
            for (final (value, en, tel) in filters)
              ChoiceChip(
                key: ValueKey('askodoxPayAlertFilter-${value.isEmpty ? 'all' : value}'),
                label: Text(te ? tel : askodoxInWords(en)),
                selected: _filter == value,
                onSelected: (_) {
                  _filter = value;
                  _refresh();
                },
              ),
          ]),
          if (_events.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(askodoxWords(te, 'ఇంకా అలర్ట్స్ లేవు.', 'No alerts yet.'), key: const Key('askodoxPayAlertEmpty')),
            ),
          // Owner 2026-11-15: a payment this phone SPOKE must always have a row, even when the server did not
          // take it (yet): shown first with the reason, never silently missing.
          if (!_phoneOnly && _filter.isEmpty && _query.isEmpty)
            for (final l in _local.reversed.where((l) => l['server_id'] == null && l['test'] != true))
              _phoneOnlyTile(l, te),
          for (final e in _events) _eventTile(e, te),
        ]),
      ),
    );
  }

  Widget _phoneOnlyTile(AskodoxJson l, bool te) {
    final err = '${l['upload_error'] ?? ''}';
    final note = '${l['upload_note'] ?? ''}';
    final (spEn, spTe) = askodoxSpokenLabel('${l['spoken'] ?? ''}');
    final why = err.isNotEmpty
        ? (te ? 'సర్వర్ తీసుకోలేదు ($err)' : askodoxFill('The server did not take it ({0})', [err]))
        : (te ? 'ఇంకా సర్వర్‌కి పంపలేదు — మళ్ళీ ప్రయత్నిస్తోంది${note.isEmpty ? '' : ' ($note)'}' : askodoxFill('Not sent to the server yet — retrying{0}', [note.isEmpty ? '' : ' ($note)']));
    return ListTile(
      key: ValueKey('askodoxPayAlertLocal-${l['local_id']}'),
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(backgroundColor: AskodoxLook.adapt(const Color(0x1FC15315)), child: Icon(Icons.phone_android, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
      title: Text('${askodoxRupees(l['amount_paise'])} · ${l['source_label'] ?? l['source_app'] ?? ''}',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(why, style: TextStyle(color: AskodoxLook.adapt(const Color(0xFFC15315)), fontSize: 12.5, fontWeight: FontWeight.w600)),
        if (askodoxBankConfirmedLabel(l) case final b?) Text(te ? b.$2 : askodoxInWords(b.$1), style: const TextStyle(fontSize: 12)),
        Text('${askodoxPayAlertTime(l['detected_at'])} · ${askodoxWords(te, 'వాయిస్', 'Voice')}: ${te ? spTe : askodoxInWords(spEn)} · ${askodoxWords(te, 'ఈ ఫోన్ మాత్రమే', 'this phone only')}',
            style: const TextStyle(fontSize: 12)),
      ]),
    );
  }

  Widget _eventTile(AskodoxJson e, bool te) {
    final (stEn, stTe) = askodoxPaymentStatusLabel(e);
    final mine = askodoxMySpokenState(e);
    final local = _local.where((l) => l['server_id'] == e['id']).firstOrNull;
    final spoken = mine.isNotEmpty ? mine : '${local?['spoken'] ?? ''}';
    final (spEn, spTe) = askodoxSpokenLabel(spoken);
    final pending = askodoxPosInt(e['delivery_pending']);
    final ref = '${e['reference_tail'] ?? ''}';
    final acks = askodoxPosList(e['acks']).where((a) => a['mine'] != true).toList();
    return ListTile(
      key: ValueKey('askodoxPayAlertEvent-${e['id']}'),
      contentPadding: EdgeInsets.zero,
      leading: AskodoxPaymentSourceIcon(
        event: {...e, if (local != null) 'bank_sms_from': local['bank_sms_from'], if (local != null) 'kind': local['kind']},
        fallback: CircleAvatar(
          backgroundColor: _statusColor(e).withValues(alpha: 0.12),
          child: Icon(e['status'] == 'ambiguous' ? Icons.help_outline : Icons.currency_rupee, color: _statusColor(e)),
        ),
      ),
      title: Text('${askodoxRupees(e['amount_paise'])} · ${e['source_label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(te ? stTe : askodoxInWords(stEn), style: TextStyle(color: _statusColor(e), fontSize: 12.5, fontWeight: FontWeight.w600)),
        if (askodoxBankConfirmedLabel(local) case final b?)
          Text(te ? b.$2 : askodoxInWords(b.$1),
              key: ValueKey('askodoxPayAlertBankSms-${e['id']}'),
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: local?['bank_confirmed'] == true ? AskodoxLook.adapt(const Color(0xFF2B8251)) : AskodoxLook.adapt(const Color(0xFF5A4530)))),
        Text([
          askodoxPayAlertTime(e['detected_at']),
          if (ref.isNotEmpty) 'Ref ••$ref',
          if ('${e['receiving_device'] ?? ''}'.isNotEmpty) '${e['receiving_device']}',
          '${askodoxWords(te, 'వాయిస్', 'Voice')}: ${te ? spTe : askodoxInWords(spEn)}',
          if (askodoxPosInt(e['duplicates']) > 0)
            te ? 'అదే మొత్తం మళ్ళీ ×${e['duplicates']} (2 నిమిషాల్లో — ఒక్కటిగా లెక్క)' : askodoxFill('same amount again ×{0} (within 2 min — counted once)', [e['duplicates']]),
        ].join(' · '), style: const TextStyle(fontSize: 12)),
        if (askodoxPayAlertTimeline(e, te).isNotEmpty)
          Text(askodoxPayAlertTimeline(e, te),
              key: ValueKey('askodoxPayAlertTimeline-${e['id']}'),
              style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFF473626)))),
        if (acks.isNotEmpty || pending > 0)
          Text([
            for (final a in acks) '${a['device']}: ${te ? askodoxSpokenLabel('${a['state']}').$2 : askodoxSpokenLabel('${a['state']}').$1}',
            if (pending > 0) te ? '$pending పరికరాలకు ఇంకా అందలేదు' : askodoxFill('still to reach {0} device(s)', [pending]),
          ].join(' · '), style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFF5A4530)))),
      ]),
    );
  }

  Widget _settingsCard(bool te) {
    final lang = '${_settings['language'] ?? 'te'}';
    final apps = {
      for (final e in askodoxPosMap(_settings['apps']).entries)
        if (!askodoxMailAppHidden(e.key, '${e.value}')) e.key: e.value
    };
    return Card(
      key: const Key('askodoxPayAlertSettings'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'వాయిస్ సెట్టింగ్స్ (యజమాని)', 'Voice settings (owner)'), style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            key: const Key('askodoxPayAlertLanguage'),
            isExpanded: true,
            initialValue: askodoxPayAlertLanguages.any((l) => l.$1 == lang) ? lang : 'te',
            decoration: InputDecoration(labelText: askodoxWords(te, 'భాష', 'Language')),
            items: [
              for (final (v, label) in askodoxPayAlertLanguages)
                DropdownMenuItem(value: v, child: Text(label, key: ValueKey('askodoxPayAlertLang-$v'))),
            ],
            onChanged: _busy ? null : (v) => v == null || v == lang ? null : _save({'language': v}),
          ),
          AskodoxOfflineVoiceCard(language: lang),
          const SizedBox(height: 10),
          // Owner 2026-11-23: ONE ASKODOX voice for every language (no male / female / second-voice choice any more).
          ListTile(
            key: const Key('askodoxPayAlertVoice'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.record_voice_over_outlined),
            title: Text(askodoxWords(te, 'వాయిస్: ASKODOX వాయిస్', 'Voice: the ASKODOX voice')),
            subtitle: Text(askodoxWords(te, 'అన్ని భాషలకీ ఒకటే వాయిస్. "స్పీకర్ టెస్ట్" నొక్కి వినండి. నెట్ లేకపోతే ఫోన్ వాయిస్.', 'One voice for every language. Tap "Speaker test" to hear it. Without internet the phone voice speaks.')),
          ),
          SwitchListTile(
            key: const Key('askodoxPayAlertSayName'),
            contentPadding: EdgeInsets.zero,
            value: _settings['say_name'] != false,
            onChanged: _busy ? null : (v) => _save({'say_name': v}),
            title: Text(askodoxWords(te, 'కస్టమర్ పేరుతో థ్యాంక్ యూ', 'Thank the customer by name')),
            subtitle: Text(askodoxWords(te, '"థ్యాంక్ యూ <పేరు> గారు, 30 రూపాయలు మా షాప్‌కి అందాయి, మళ్ళీ విచ్చేయండి." పేరు ఈ ఫోన్‌లో చెప్పడానికి మాత్రమే — ఎక్కడా సేవ్ కాదు.', '"Thank you <name>, 30 rupees received at our shop, please visit again." The name is only spoken on this phone, never saved.')),
          ),
          Text('${askodoxWords(te, 'వేగం', 'Speed')} ${_settings['rate_pct']}%'),
          Slider(
              key: const Key('askodoxPayAlertRate'),
              min: 50,
              max: 200,
              divisions: 15,
              value: askodoxPosInt(_settings['rate_pct']).clamp(50, 200).toDouble(),
              onChanged: (v) => setState(() => _settings = {..._settings, 'rate_pct': v.round()}),
              onChangeEnd: (v) => _save({'rate_pct': v.round()})),
          Text('${askodoxWords(te, 'వాల్యూమ్', 'Sound level')} ${_settings['volume_pct']}%'),
          Slider(
              key: const Key('askodoxPayAlertVolume'),
              min: 10,
              max: 100,
              divisions: 9,
              value: askodoxPosInt(_settings['volume_pct']).clamp(10, 100).toDouble(),
              onChanged: (v) => setState(() => _settings = {..._settings, 'volume_pct': v.round()}),
              onChangeEnd: (v) => _save({'volume_pct': v.round()})),
          ListTile(
            key: const Key('askodoxPayAlertQuiet'),
            contentPadding: EdgeInsets.zero,
            title: Text(askodoxWords(te, 'నిశ్శబ్ద సమయం', 'Quiet hours')),
            subtitle: Text('${_settings['quiet_start']}'.isEmpty
                ? (askodoxWords(te, 'లేదు — ఎప్పుడూ చెబుతుంది', 'None — always speaks'))
                : '${_settings['quiet_start']} – ${_settings['quiet_end']} (${askodoxWords(te, 'రికార్డ్ అవుతుంది, చెప్పదు', 'recorded, not spoken')})'),
          ),
          Wrap(spacing: 6, children: [
            TextButton(
                key: const Key('askodoxPayAlertQuietSet'),
                onPressed: _busy ? null : () => _save({'quiet_start': '22:00', 'quiet_end': '07:00'}),
                child: const Text('22:00 – 07:00')),
            TextButton(
                onPressed: _busy ? null : () => _save({'quiet_start': '', 'quiet_end': ''}),
                child: Text(askodoxWords(te, 'తీసివేయి', 'Clear'))),
          ]),
          ExpansionTile(
            key: const Key('askodoxPayAlertApps'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text(te ? 'చదివే పేమెంట్ యాప్‌లు (${apps.length})' : askodoxFill('Payment apps it reads ({0})', [apps.length]),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            children: [
              for (final e in apps.entries) Text('• ${e.value}', style: const TextStyle(fontSize: 12.5)),
              Text(askodoxWords(te, 'జాబితా ASKODOX సపోర్ట్ మార్చగలదు.', 'ASKODOX support can adjust this list.'), style: const TextStyle(fontSize: 11.5)),
            ],
          ),
        ]),
      ),
    );
  }

  Widget _devicesCard(bool te) {
    final canRevokeOthers = _settings['can_edit'] == true;
    return Card(
      key: const Key('askodoxPayAlertDevices'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'పరికరాలు', 'Devices'), style: const TextStyle(fontWeight: FontWeight.w800)),
          AskodoxMoreNote(te: te, title: askodoxWords(te, 'సిబ్బంది ఫోన్‌లలో ఎలా వస్తుంది', 'How staff phones speak'), lines: [
            askodoxWords(te, 'సిబ్బంది ఫోన్‌లు: ఈ స్క్రీన్ తెరిచి ఉంటే వేరే ఫోన్‌లో వచ్చిన అలర్ట్ కూడా చెబుతుంది. ఇంటర్నెట్ / ఫోన్ ఆలస్యం వల్ల కొంచెం లేట్ అవ్వచ్చు.', 'Staff phones: with this screen open, alerts from another phone are spoken too. Internet / phone delays can make it late.'),
          ]),
          for (final d in _devices)
            ListTile(
              key: ValueKey('askodoxPayAlertDevice-${d['id']}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(d['revoked'] == true ? Icons.phonelink_erase : Icons.smartphone),
              // Owner 2026-11-15: "(this phone)" only for THIS device; the same person's other rows are earlier
              // installs (each fresh install registers a new device) and can be removed.
              title: Text('${d['label']}${d['id'] == _deviceId ? (askodoxWords(te, ' (ఈ ఫోన్)', ' (this phone)')) : d['mine'] == true ? (askodoxWords(te, ' (మీ పాత ఇన్‌స్టాల్)', ' (your earlier install)')) : ''} · ${d['role']}'),
              subtitle: Text([
                if (d['revoked'] == true) te ? 'తీసివేశారు' : 'removed',
                if (d['listener_on'] == true) te ? 'వింటోంది' : 'listening',
                askodoxPayAlertTime(d['last_seen_at']),
              ].join(' · ')),
              trailing: d['revoked'] == true || !(canRevokeOthers || d['mine'] == true)
                  ? null
                  : TextButton(
                      onPressed: () async {
                        try {
                          final list = await _repo.revokeAlertDevice(_id, '${d['id']}');
                          if (mounted) setState(() => _devices = list);
                        } on AskodoxPosException catch (err) {
                          if (mounted) askodoxPosSnack(context, err.message(te));
                        }
                      },
                      child: Text(askodoxWords(te, 'తీసివేయి', 'Remove'))),
            ),
        ]),
      ),
    );
  }
}

/// Owner: connect the shop's OWN Razorpay account so payments to its Razorpay QR are announced as
/// bank / provider confirmed ("మీకు ... రూపాయలు అందాయి"). Keys go to the server encrypted and never come back.
class AskodoxPosProviderCard extends ConsumerStatefulWidget {
  const AskodoxPosProviderCard({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxPosProviderCard> createState() => _AskodoxPosProviderCardState();
}

class _AskodoxPosProviderCardState extends ConsumerState<AskodoxPosProviderCard> {
  AskodoxJson _p = const {};
  bool _busy = false;
  String? _error;
  final _keyId = TextEditingController();
  final _keySecret = TextEditingController();
  final _hook = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_keyId, _keySecret, _hook]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<AskodoxJson> Function(AskodoxPosRepository repo) call) async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final out = await call(repo);
      if (mounted) setState(() => _p = out);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _run((repo) => repo.paymentProvider(widget.businessId));

  /// Download = save the shop QR picture into the gallery (Pictures/ASKODOX); Share opens the
  /// share sheet (WhatsApp, print, Drive ...). Phones that cannot save get the share sheet.
  Future<void> _saveQr(String url, bool te, {required bool share}) async {
    setState(() => _busy = true);
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) throw StateError('qr ${res.statusCode}');
      final mime = (res.headers['content-type'] ?? '').contains('jpeg') ? 'image/jpeg' : 'image/png';
      var saved = false;
      if (!share) saved = await askodoxSaveImageToGallery(res.bodyBytes, name: 'askodox-shop-qr', mime: mime);
      if (!mounted) return;
      if (saved) {
        askodoxPosSnack(context, askodoxWords(te, 'QR గ్యాలరీలో సేవ్ అయింది (Pictures › ASKODOX).', 'QR saved to the gallery (Pictures › ASKODOX).'));
      } else {
        final opened = await askodoxShareImage(res.bodyBytes, name: 'askodox-shop-qr');
        if (!opened && mounted) askodoxPosSnack(context, askodoxWords(te, 'ఈ ఫోన్‌లో సేవ్ చేయలేకపోయాం.', 'Could not save on this phone.'));
      }
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'QR తెచ్చుకోలేకపోయాం — ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి.', 'Could not fetch the QR — check the internet and try again.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final connected = _p['connected'] == true;
    final qr = '${_p['qr_image_url'] ?? ''}';
    final hookUrl = '${_p['webhook_url'] ?? ''}';
    return Card(
      key: const Key('askodoxPayAlertProvider'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'ASKODOX పేమెంట్ ప్రొఫైల్ (Razorpay)', 'ASKODOX payment profile (Razorpay)'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          AskodoxMoreNote(te: te, title: askodoxWords(te, 'ఇది ఎలా పనిచేస్తుంది', 'How this works'), lines: [
            askodoxWords(te, 'మీ ప్రొఫైల్ QR కి కస్టమర్ కడితే, Razorpay "అందింది" అని చెప్పాకే "మీకు ... రూపాయలు అందాయి" అని చెబుతుంది. డబ్బు నేరుగా మీ ఖాతాకే; ASKODOX డబ్బు పట్టుకోదు.', 'When a customer pays your profile QR, phones say "you received ..." once Razorpay reports it. Money goes straight to your account; ASKODOX never holds it.'),
          ]),
          const SizedBox(height: 6),
          if (connected) ...[
            Text(
                '${askodoxWords(te, 'కనెక్ట్ అయింది', 'Connected')} · ${_p['mode'] == 'live' ? 'LIVE' : (askodoxWords(te, 'టెస్ట్ మోడ్', 'TEST mode'))} · key ••${_p['key_id_tail']}',
                key: const Key('askodoxPayAlertProviderOn'),
                style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.adapt(const Color(0xFF29843E)))),
            if (_p['mode'] != 'live')
              Text(askodoxWords(te, 'టెస్ట్ మోడ్: అసలు డబ్బు కాదు, లెక్కలో చేరదు.', 'Test mode: not real money, never counted.'),
                  style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
            const SizedBox(height: 6),
            Text(askodoxWords(te, 'Razorpay Dashboard → Webhooks లో ఈ URL పెట్టండి (events: qr_code.credited, payment.captured):', 'In Razorpay Dashboard → Webhooks add this URL (events: qr_code.credited, payment.captured):'),
                style: const TextStyle(fontSize: 12)),
            SelectableText(hookUrl, key: const Key('askodoxPayAlertWebhookUrl'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            TextButton.icon(
                onPressed: () => Clipboard.setData(ClipboardData(text: hookUrl)),
                icon: const Icon(Icons.copy, size: 16),
                label: Text(askodoxWords(te, 'URL కాపీ', 'Copy URL'))),
            if (qr.isNotEmpty)
              Center(child: AskodoxNetPicture(qr, key: const Key('askodoxPayAlertQr'), height: 220, fit: BoxFit.contain, fallback: SelectableText(qr))),
            if (qr.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('askodoxPayAlertQrSave'),
                      onPressed: _busy ? null : () => _saveQr(qr, te, share: false),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(askodoxWords(te, 'డౌన్‌లోడ్', 'Download')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('askodoxPayAlertQrShare'),
                      onPressed: _busy ? null : () => _saveQr(qr, te, share: true),
                      icon: const Icon(Icons.share_outlined, size: 18),
                      label: Text(askodoxWords(te, 'షేర్ / ప్రింట్', 'Share / print')),
                    ),
                  ),
                ]),
              ),
            Wrap(spacing: 8, children: [
              FilledButton.tonal(
                  key: const Key('askodoxPayAlertMakeQr'),
                  onPressed: _busy ? null : () => _run((repo) => repo.createProviderQr(widget.businessId)),
                  child: Text(qr.isEmpty ? (askodoxWords(te, 'షాపు QR తయారు చేయి', 'Create shop QR')) : (askodoxWords(te, 'కొత్త QR', 'New QR')))),
              TextButton(
                  onPressed: _busy ? null : () => _run((repo) => repo.disconnectPaymentProvider(widget.businessId)),
                  child: Text(askodoxWords(te, 'డిస్‌కనెక్ట్', 'Disconnect'))),
            ]),
          ] else ...[
            if (_p['secrets_ready'] == false)
              Text(askodoxWords(te, 'సర్వర్‌లో రహస్య కీ ఇంకా సెట్ కాలేదు — ASKODOX సపోర్ట్ చేయాలి.', 'The server secret key is not set yet — ASKODOX support must do this.'),
                  style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFFCF2C17)))),
            AskodoxPosField(controller: _keyId, label: 'Razorpay Key ID (rzp_test_…)', maxLength: 60),
            AskodoxPosField(controller: _keySecret, label: 'Razorpay Key Secret', maxLength: 120),
            AskodoxPosField(controller: _hook, label: askodoxWords(te, 'Webhook secret (మీరు Razorpay లో పెట్టేది)', 'Webhook secret (you set it in Razorpay)'), maxLength: 120),
            FilledButton(
                key: const Key('askodoxPayAlertConnect'),
                onPressed: _busy
                    ? null
                    : () => _run((repo) => repo.connectPaymentProvider(widget.businessId, {
                          'key_id': _keyId.text.trim(),
                          'key_secret': _keySecret.text.trim(),
                          'webhook_secret': _hook.text.trim(),
                        })),
                child: Text(askodoxWords(te, 'కనెక్ట్ చేయి', 'Connect'))),
            Text(
                askodoxWords(te, 'LIVE కీలు (rzp_live_) ASKODOX అనుమతి తర్వాతే. ఇప్పుడు టెస్ట్ కీలు వాడండి.', 'LIVE keys (rzp_live_) only after ASKODOX approval. Use test keys for now.'),
                style: const TextStyle(fontSize: 11.5)),
          ],
          if (_error != null)
            Text(_error!, key: const Key('askodoxPayAlertProviderError'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
      ),
    );
  }
}


/// Languages of the payment thank-you (the phone's built-in wording exists for these).
/// Every language an ElevenLabs voice speaks (server `pos_payment_alerts.LANGUAGES`), in its own script.
const askodoxPayAlertLanguages = [
  ('te', 'తెలుగు'), ('hi', 'हिन्दी'), ('en', 'English'), ('ta', 'தமிழ்'), ('kn', 'ಕನ್ನಡ'), ('ml', 'മലയാളം'),
  ('bn', 'বাংলা'), ('mr', 'मराठी'), ('gu', 'ગુજરાતી'), ('pa', 'ਪੰਜਾਬੀ'), ('or', 'ଓଡ଼ିଆ'), ('ur', 'اردو'),
];


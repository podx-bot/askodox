import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/widgets/open_actions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_models.dart';
import '../../../core/providers/app_settings_provider.dart';
import '../../../core/providers/backend_providers.dart';
import '../../location/application/location_controller.dart';
import '../data/pos_hardware.dart' show AskodoxScanException;
import '../data/pos_payment_alerts.dart';
import '../data/pos_repository.dart';
import '../domain/money_accounts.dart';
import '../domain/money_ledger.dart' show askodoxBillAnswer, askodoxBillNotKey, askodoxBillPaidKey, askodoxBillStopKey;
import '../domain/voice_language.dart';
import 'bank_mail_card.dart';
import 'offline_voice_card.dart';
import 'pos_collect_screens.dart' show askodoxQrReaderProvider;
import 'pos_common.dart';
import 'pay_alert_disclaimer.dart';
import 'payment_source_icon.dart';
import 'payment_sound_people.dart' show AskodoxPhoneSoundSwitch;
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/ui/ui_switches.dart' show askodoxOneSetupOn;
import '../../../shared/widgets/header_menu.dart' show askodoxLanguageChoices;
import '../../../shared/widgets/more_note.dart';
import '../../money_home/payment_voice_sheet.dart' show AskodoxPaymentVoiceSheet;
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../wrong_payment/wrong_payment_screen.dart' show askodoxWrongPayAskLabel, askodoxWrongPayOffered, askodoxWrongPayRoute;

/// "My phone" payments (owner 2026-11-15): any signed-in person -- no shop, no registered UPI id -- gets the payment
/// notifications and bank SMS of the apps THEY choose read out on their own phone and kept in their own history.
/// Everything is on this phone only; every list (apps, accounts, history) can be edited and deleted.
///
/// Built for every phone, bank and app (owner rule: one example = all cases): the payment / bank / SMS apps found on
/// THIS phone are offered by themselves, and one checklist opens each Android page the phone needs (notification
/// access, battery, the maker's Autostart page, each app's own notifications, the SMS app) -- nothing to hunt for.
/// A phone that also listens for a shop chooses per app where it goes (shop or my phone); both work together.
class AskodoxMyPhonePaymentsScreen extends ConsumerStatefulWidget {
  const AskodoxMyPhonePaymentsScreen({super.key, this.open = '', this.shop = ''});

  /// Opens one part at once (history | apps | accounts | voice) -- the Money screen's folder pages link straight in.
  final String open;

  /// Owner 2026-11-23: opened from the Seller side ("My QR / accounts" of shop [shop]) -- the account switches are
  /// for that shop; empty = the Buyer side ("My own").
  final String shop;

  @override
  ConsumerState<AskodoxMyPhonePaymentsScreen> createState() => _AskodoxMyPhonePaymentsScreenState();
}

class _AskodoxMyPhonePaymentsScreenState extends ConsumerState<AskodoxMyPhonePaymentsScreen> with WidgetsBindingObserver {
  AskodoxMyPhoneAlerts? _mine;
  AskodoxJson _status = const {};
  List<AskodoxJson> _events = const [];
  String _filter = 'all'; // all | in | out
  String? _account; // null = all accounts
  List<AskodoxJson> _installed = const [];
  bool _forwarding = false;
  Map<String, AskodoxJson> _appState = const {}; // package -> installed / batteryUnrestricted / lastSeenAt
  Set<String> _confirmed = {}; // steps the phone cannot check, confirmed by the person
  static const _confirmedKey = 'askodox.mine.payalert.setup.v1';
  late final AskodoxPaymentAlertsBridge _bridge = ref.read(askodoxPaymentAlertsBridgeProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bridge.onEvent((_) => unawaited(_reload()));
    askodoxPaymentVoiceSaid.addListener(_languageSaid);
    unawaited(_start());
  }

  /// Changed by talking while this page is open: what it holds is old, and its next save would bring the old language back.
  Future<void> _languageSaid() async {
    final now = await AskodoxMyPhoneAlerts.load();
    if (mounted && _mine != null) setState(() => _mine!.language = now.language);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    askodoxPaymentVoiceSaid.removeListener(_languageSaid);
    _bridge.onEvent(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_reload());
  }

  /// Owner 2026-11-23: the voice starts in the person's own app language, else the region's language from their
  /// location, else the phone's language. Read before any wait (the location is only read when the app already has it).
  String _suggestedLanguage() {
    String? place;
    String? chosen;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      if (container.exists(locationControllerProvider)) place = container.read(locationControllerProvider).displayLocation;
      chosen = container.read(appSettingsProvider).locale?.languageCode;
    } catch (_) {}
    return askodoxSuggestedVoiceLanguage(
        chosen: chosen, place: place, device: WidgetsBinding.instance.platformDispatcher.locale.languageCode);
  }

  Future<void> _start() async {
    final suggested = _suggestedLanguage();
    final mine = await AskodoxMyPhoneAlerts.load();
    _mine = mine;
    final prefs = await SharedPreferences.getInstance();
    _confirmed = (prefs.getStringList(_confirmedKey) ?? const []).toSet();
    _installed = await _bridge.installedApps();
    if (!mine.setupDone) {
      // First visit: the money apps really on THIS phone are chosen for the person (they can remove any).
      final found = _found(mine, includeChosen: true);
      if (_installed.isNotEmpty) {
        final installedIds = {for (final a in _installed) '${a['package']}'};
        mine.apps = {
          for (final e in mine.apps.entries)
            if (installedIds.contains(e.key)) e.key: e.value,
          for (final a in found) '${a['package']}': '${a['label']}',
        };
        if (mine.apps.isEmpty) mine.apps = AskodoxMyPhoneAlerts.defaultApps();
      }
      if (!mine.languageSaid) mine.language = suggested;
      mine.setupDone = true;
      await mine.save();
    }
    await _configure();
    await _reload();
    unawaited(_importMethods());
    if (askodoxBankMailOn) unawaited(_loadForwarding());
  }

  /// Installed payment / bank / SMS apps (catalogue or by name), not yet in the list unless [includeChosen].
  List<AskodoxJson> _found(AskodoxMyPhoneAlerts m, {bool includeChosen = false}) => [
        for (final a in _installed)
          // Owner 2026-12-09 ("one ON and everything is on"): mail apps (Gmail ...) are added with the rest. Only a
          // registered bank's mail that names the person's own account is ever read (PaymentAlertParser.bankMail).
          // Owner 2026-12-20: no mail app while bank mails are switched off (askodoxBankMailOn).
          if ((askodoxLooksLikeMoneyApp('${a['package']}', '${a['label']}') ||
                  askodoxMoneyAppKind('${a['package']}', '${a['label']}') == 'email') &&
              !askodoxMailAppHidden('${a['package']}', '${a['label']}') &&
              (includeChosen || !m.apps.containsKey('${a['package']}')))
            {
              'package': '${a['package']}',
              'label': askodoxMoneyAppCatalog['${a['package']}']?.$1 ?? '${a['label']}',
            },
      ];

  Future<void> _configure() async {
    final mine = _mine;
    if (mine == null) return;
    var base = '';
    var token = '';
    try {
      base = ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '';
      final session = ref.read(authSessionProvider);
      token = session.user == null ? '' : (session.tokenPlaceholder ?? '');
    } catch (_) {}
    _status = await _bridge.configurePersonal(
        mine.nativeConfig(baseUrl: base, token: token, autoDues: await mine.autoBillDues(_bridge)));
  }

  Future<void> _reload() async {
    final status = await _bridge.status();
    final events = (await _bridge.localEvents())
        .where((e) => (e['direction'] != null && e['direction'] != 'due') || e['test'] == true)
        .toList();
    final apps = _mine?.apps.keys.toList() ?? const <String>[];
    final state = await _bridge.paymentApps(apps);
    if (!mounted) return;
    // The phone's SMS app joins the list by itself (owner 2026-12-09: no page to open for SMS).
    final sms = '${status['smsApp'] ?? ''}';
    final mine = _mine;
    if (sms.isNotEmpty && mine != null && !mine.apps.containsKey(sms)) {
      final label = askodoxMoneyAppCatalog[sms]?.$1 ??
          '${_installed.where((a) => a['package'] == sms).firstOrNull?['label'] ?? 'Messages'}';
      unawaited(_change((x) => x.apps = {...x.apps, sms: label}));
    }
    setState(() {
      _status = status;
      _events = events.reversed.toList();
      _appState = {for (final a in state) '${a['package']}': a};
    });
  }

  Future<void> _confirm1(String id) async {
    _confirmed = {..._confirmed, id};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_confirmedKey, _confirmed.toList());
    if (mounted) setState(() {});
  }

  Future<void> _change(void Function(AskodoxMyPhoneAlerts m) edit) async {
    final mine = _mine;
    if (mine == null) return;
    edit(mine);
    await mine.save();
    await _configure();
    if (mounted) setState(() {});
  }

  Future<bool> _confirm(String title, String body, bool te) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
            FilledButton(key: const Key('askodoxMineConfirmYes'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
          ],
        ),
      ) ==
      true;

  Future<String?> _ask(String title, String initial, bool te, {String? hint, bool digits = false}) async {
    final c = TextEditingController(text: initial);
    final out = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('askodoxMineAskField'),
          controller: c,
          autofocus: true,
          maxLength: digits ? 4 : 40,
          keyboardType: digits ? TextInputType.number : TextInputType.text,
          inputFormatters: digits ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(counterText: '', hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxMineAskSave'), onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    return out; // the dialog's exit animation still reads the controller: it is garbage collected, not disposed
  }

  Future<void> _toggle(bool on) async {
    await _change((m) => m
      ..enabled = on
      ..offByHand = !on);
    if (on && _status['listenerAllowed'] != true) await _bridge.openListenerSettings();
  }

  Future<void> _addApp(bool te) async {
    final installed = await _bridge.installedApps();
    final have = _mine?.apps.keys.toSet() ?? <String>{};
    final known = {for (final e in askodoxKnownMoneyApps.entries) e.key: '${e.value}'};
    final rows = <AskodoxJson>[
      for (final a in installed)
        if (!have.contains('${a['package']}') && !askodoxMailAppHidden('${a['package']}', '${a['label']}')) a,
      for (final e in known.entries)
        if (!have.contains(e.key) && !installed.any((a) => a['package'] == e.key) && !askodoxMailAppHidden(e.key, e.value))
          {'package': e.key, 'label': e.value},
    ];
    if (!mounted) return;
    final picked = await showModalBottomSheet<AskodoxJson>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _AppPicker(rows: rows, te: te),
    );
    if (picked == null) return;
    final pkg = '${picked['package']}'.trim();
    if (pkg.isEmpty) return;
    await _change((m) => m.apps = {...m.apps, pkg: '${picked['label']}'.trim().isEmpty ? pkg : '${picked['label']}'.trim()});
    await _reload();
  }

  String _time(Object? at) {
    final t = DateTime.tryParse('${at ?? ''}')?.toLocal();
    if (t == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.day}/${t.month} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final mine = _mine;
    return Scaffold(
      appBar: AskodoxAppBar(
          title: Text(askodoxOneSetupOn
              ? askodoxWords(te, 'పేమెంట్ వాయిస్', 'Payment voice')
              : askodoxWords(te, 'నా ఫోన్ పేమెంట్లు', 'My phone payments'))),
      body: mine == null
          ? const AskodoxPageLoading()
          : askodoxOneSetupOn
              ? _onePage(mine, te)
              : ListView(key: const Key('askodoxMyPhonePayments'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 28), children: [
              // Owner 2026-12-14: one switch for every payment sound on this phone, first thing on the page.
              const AskodoxPhoneSoundSwitch(),
              _quickCard(mine, te),
              // Owner 2026-12-20: bank mails hidden (askodoxBankMailOn); the card comes back with the switch.
              if (askodoxBankMailOn) _mailCard(mine, te),
              if (mine.enabled) _setupCard(mine, te),
              // Owner 2026-11-19: four tiles, one thing each -- a tap shows just that part (tap again to close).
              _tiles(te),
              if (_section == 'apps') ...[_foundCard(mine, te), _appsCard(mine, te)],
              if (_section == 'accounts') _accountsCard(mine, te),
              if (_section == 'voice') _stateCard(mine, te),
              if (_section == 'history' || _section.isEmpty) _historyCard(mine, te),
              // Everything else is tucked away: the page stays short once setup is done (owner 2026-11-16).
              if (_section.isEmpty)
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: const Key('askodoxMineMore'),
                  tilePadding: EdgeInsets.zero,
                  title: Text(askodoxWords(te, 'మరిన్ని సెట్టింగ్స్ (భాష, యాప్‌లు, ఖాతాలు)', 'More settings (language, apps, accounts)'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  children: [
                    _stateCard(mine, te),
                    _foundCard(mine, te),
                    _appsCard(mine, te),
                    _accountsCard(mine, te),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                askodoxWords(te, 'ఇవన్నీ ఈ ఫోన్‌లోనే ఉంటాయి. మీరు ఎంచుకున్న యాప్‌ల నోటిఫికేషన్ / బ్యాంక్ SMS నోటిఫికేషన్ మాత్రమే చదువుతుంది — SMS ఇన్‌బాక్స్ కాదు.', 'All of this stays on this phone. It reads only the notification of the apps / bank SMS you choose — never your SMS inbox.'),
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              AskodoxPayAlertDisclaimer(te: te),
            ]),
    );
  }

  /// ONE SETUP (owner 2026-12-22, docs/designs/simple-settings/): payment voice, apps, language and accounts were four
  /// doors to this page. Now one page: the switch, then one line per thing; a line opens under itself, one at a time.
  Widget _onePage(AskodoxMyPhoneAlerts m, bool te) {
    final ready = m.enabled && _status['listenerAllowed'] == true;
    final language = askodoxLanguageChoices.where((c) => c.$1 == m.language).firstOrNull?.$2 ?? '';
    Widget part(String id, IconData icon, String title, String now, List<Widget> Function() inside) {
      final on = _section == id;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: Key('askodoxMinePart-$id'),
          onTap: () => setState(() => _section = on ? '' : id),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Row(children: [
              Icon(icon, size: 24, color: AskodoxLook.accentText),
              const SizedBox(width: 14),
              Expanded(
                  child: Text(title, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AskodoxLook.text))),
              if (now.isNotEmpty) Text(now, style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
              Icon(on ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AskodoxLook.muted),
            ]),
          ),
        ),
        if (on) ...inside(),
        Divider(height: 1, color: AskodoxLook.line),
      ]);
    }

    return ListView(key: const Key('askodoxMyPhonePayments'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 28), children: [
      const AskodoxPhoneSoundSwitch(),
      if (!ready) _quickCard(m, te),
      if (askodoxBankMailOn) _mailCard(m, te),
      // Only while a step is left; "a payment was not said?" keeps the checks afterwards.
      if (m.enabled && _setupLeft(m)) _setupCard(m, te),
      if (ready)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('askodoxMineQuickTest'),
            onPressed: () async {
              await _bridge.speakTest(100, personal: true);
              await _confirm1('sound');
            },
            icon: const Icon(Icons.volume_up_outlined),
            label: Text(askodoxWords(te, 'ఒకసారి వినండి', 'Hear it once')),
          ),
        ),
      part('say', Icons.record_voice_over_outlined, askodoxWords(te, 'ఏం చెప్పాలి', 'What to say'), '',
          () => [AskodoxPaymentVoiceSheet(embedded: true, onSaved: () => unawaited(_readMine()))]),
      part('voice', Icons.language_rounded, askodoxWords(te, 'వాయిస్ భాష', 'Voice language'), language, () => [_languageCard(m, te)]),
      part('apps', Icons.apps_rounded, askodoxWords(te, 'ఏ యాప్స్ చదవాలి', 'Which apps to read'), '${m.readApps.length}',
          () => [
                if (m.enabled)
                  SwitchListTile(
                    key: const Key('askodoxMineEnabled'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(askodoxWords(te, 'నా ఫోన్ పేమెంట్లు చదువు', 'Read my phone payments')),
                    value: true,
                    onChanged: _toggle,
                  ),
                _foundCard(m, te),
                _appsCard(m, te),
              ]),
      part('accounts', Icons.account_balance_outlined, askodoxWords(te, 'బ్యాంక్ ఖాతాలు', 'Bank accounts'), '',
          () => [_accountsCard(m, te)]),
      part('history', Icons.history, askodoxWords(te, 'చెప్పిన పేమెంట్లు', 'Payments spoken aloud'), '', () => [_historyCard(m, te)]),
      if (m.enabled && !_setupLeft(m))
        part('check', Icons.help_outline_rounded, askodoxWords(te, 'పేమెంట్ చెప్పలేదా?', 'Was a payment not said aloud?'), '',
            () => [_whyCard(m, te), _setupCard(m, te)]),
      const SizedBox(height: 6),
      AskodoxMoreNote(key: const Key('askodoxPayAlertDisclaimer'), te: te, lines: [
        askodoxWords(te, 'ఇవన్నీ ఈ ఫోన్‌లోనే ఉంటాయి. మీరు ఎంచుకున్న యాప్‌ల నోటిఫికేషన్ / బ్యాంక్ SMS నోటిఫికేషన్ మాత్రమే చదువుతుంది — SMS ఇన్‌బాక్స్ కాదు.', 'All of this stays on this phone. It reads only the notification of the apps / bank SMS you choose — never your SMS inbox.'),
        for (final l in askodoxPayAlertDisclaimerLines(te)) '• $l',
      ]),
    ]);
  }

  /// "A payment was not said?" (owner 2026-12-27: the staff phone spoke, the other one did not). Only what is ALWAYS true:
  /// the rows cannot tell "said" from "the sound was off", and some messages leave no row at all.
  Widget _whyCard(AskodoxMyPhoneAlerts m, bool te) {
    final connected = (_status['connectedAt'] as num?)?.toInt() ?? 0;
    final dropped = (_status['disconnectedAt'] as num?)?.toInt() ?? 0;
    Widget fact(String text) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('• $text', style: TextStyle(fontSize: 15, height: 1.35, color: AskodoxLook.text)),
        );
    return Padding(
      key: const Key('askodoxMineWhy'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (dropped > connected) ...[
          // The battery limit is already off here (this part shows only then): off and on once makes Android start it again.
          fact(askodoxWords(te, 'ఫోన్ ASKODOX ని మధ్యలో ఆపేసింది. ASKODOX స్విచ్ ఒకసారి ఆఫ్ చేసి మళ్లీ ఆన్ చేయండి.', 'The phone stopped ASKODOX. Switch ASKODOX off and on once.')),
          TextButton(
              key: const Key('askodoxMineWhyAgain'),
              onPressed: () => unawaited(_bridge.openListenerSettings()),
              child: Text(askodoxWords(te, 'ఆ స్విచ్ ఉన్న పేజీ తెరువు', 'Open the page with that switch'))),
        ],
        fact(askodoxWords(te, 'డబ్బు వచ్చిన ఖాతా SMS లేదా UPI యాప్ ఏ ఫోన్‌లో ఉంటే ఆ ఫోనే చెబుతుంది.', 'The phone that gets the bank SMS or the UPI app message says it aloud.')),
        if (!m.announceDebits) ...[
          fact(askodoxWords(te, 'ఈ ఫోన్ నుంచి మీరు పంపిన డబ్బు చెప్పదు. అది ఇప్పుడు ఆఫ్‌లో ఉంది.', 'Money you SEND from this phone is not spoken. That is switched off now.')),
          TextButton(
              key: const Key('askodoxMineWhySent'),
              onPressed: () => setState(() => _section = 'say'),
              child: Text(askodoxWords(te, 'పంపినవి కూడా చెప్పాలా? ఇక్కడ మార్చండి', 'Speak the money you sent too? Change it here'))),
        ],
        fact(askodoxWords(te, 'షాప్ డబ్బు వేరే ఫోన్‌లో వినాలంటే, యజమాని ఆ నంబర్‌ని షాప్ సిబ్బందిలో చేర్చాలి.', 'To hear a shop\'s money on another phone, the owner adds that number to the shop\'s staff.')),
      ]),
    );
  }

  /// A step the person still has to do (the same ones [_setupCard] lists as left).
  bool _setupLeft(AskodoxMyPhoneAlerts m) =>
      (_status['listenerDeclared'] != false && _status['listenerAllowed'] != true) ||
      _status['batteryUnrestricted'] == false ||
      (_status['autostartPage'] == true && !_confirmed.contains('autostart'));

  /// The lines inside this page keep their own copy; read ours again so it never writes an old choice back.
  Future<void> _readMine() async {
    final mine = await AskodoxMyPhoneAlerts.load();
    if (mounted) setState(() => _mine = mine);
  }

  /// ONE card at the top: a single button turns everything on (the alerts, every money / SMS app found on this phone,
  /// and opens the system's notification-access list if ASKODOX is not allowed yet); once it is all on, one line.
  Widget _quickCard(AskodoxMyPhoneAlerts m, bool te) {
    final allowed = _status['listenerAllowed'] == true;
    final ready = m.enabled && allowed;
    return Card(
      key: const Key('askodoxMineQuick'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: ready
            ? Row(children: [
                Icon(Icons.check_circle, color: AskodoxLook.good),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(te ? 'పేమెంట్ అలర్ట్స్ ఆన్ ✓ (${m.readApps.length} యాప్‌లు)' : askodoxFill('Payment alerts are on ✓ ({0} apps)', [m.readApps.length]),
                        style: const TextStyle(fontWeight: FontWeight.w800))),
                TextButton(
                    key: const Key('askodoxMineQuickTest'),
                    onPressed: () async {
                      await _bridge.speakTest(100, personal: true);
                      await _confirm1('sound');
                    },
                    child: Text(askodoxWords(te, 'టెస్ట్', 'Test'))),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(askodoxWords(te, 'పేమెంట్ వస్తే సౌండ్‌లో చెప్పు', 'Speak aloud when money comes'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(askodoxWords(te, 'మీ ఫోన్‌లో ఉన్న పేమెంట్ / బ్యాంక్ / SMS యాప్‌లన్నీ చేర్చి, అలర్ట్స్ ఆన్ చేస్తుంది. తర్వాత ASKODOX ని ఆన్ చేయమని లిస్ట్ తెరుస్తుంది.', 'Adds every payment / bank / SMS app on this phone and switches the alerts on, then opens the list where you switch ASKODOX on.'),
                    style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
                if (_found(m).isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final a in _found(m).take(8))
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                            color: AskodoxLook.bg,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AskodoxLook.line, width: 1.5)),
                        child: Text('${a['label']}',
                            style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
                      ),
                  ]),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  key: const Key('askodoxMineQuickOn'),
                  onPressed: () async {
                    final found = _found(m);
                    await _change((x) {
                      x.enabled = true;
                      x.apps = {...x.apps, for (final a in found) '${a['package']}': '${a['label']}'};
                    });
                    await _reload();
                    if (_status['listenerAllowed'] != true) await _bridge.openListenerSettings();
                  },
                  icon: const Icon(Icons.bolt),
                  label: Text(askodoxWords(te, 'అన్నీ ఆన్ చేయి', 'Turn all on')),
                ),
              ]),
      ),
    );
  }

  Widget _stateCard(AskodoxMyPhoneAlerts m, bool te) {
    final allowed = _status['listenerAllowed'] == true;
    return Card(
      key: const Key('askodoxMineState'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(
            key: const Key('askodoxMineEnabled'),
            contentPadding: EdgeInsets.zero,
            title: Text(askodoxWords(te, 'నా ఫోన్‌కి వచ్చే పేమెంట్లు చెప్పు', 'Speak the payments that reach my phone'),
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(askodoxWords(te, 'ఎవరు ఎంత పంపారో / ఎవరికి ఎంత వెళ్ళిందో చెబుతుంది, హిస్టరీలో ఉంచుతుంది.', 'Says who sent money or where it went, and how much, and keeps it in your history.')),
            value: m.enabled,
            onChanged: _toggle,
          ),
          if (m.enabled && !allowed)
            ListTile(
              key: const Key('askodoxMineAccess'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.warning_amber_rounded, color: AskodoxLook.adapt(const Color(0xFFC15315))),
              title: Text(askodoxWords(te, 'నోటిఫికేషన్ యాక్సెస్ ఇవ్వండి', 'Allow notification access')),
              subtitle: Text(askodoxWords(te, 'ASKODOX ని ఆన్ చేయండి.', 'Switch ASKODOX on in the list.')),
              trailing: FilledButton(onPressed: _bridge.openListenerSettings, child: Text(askodoxWords(te, 'తెరవండి', 'Open'))),
            ),
          const Divider(),
          ..._languageRows(m, te),
          SwitchListTile(
            key: const Key('askodoxMineDebits'),
            contentPadding: EdgeInsets.zero,
            title: Text(askodoxWords(te, 'డెబిట్ (డబ్బు వెళ్ళినప్పుడు) కూడా చెప్పు', 'Also say debits (money going out)')),
            subtitle: Text(askodoxWords(te, 'ఆఫ్ అయినా డెబిట్లు హిస్టరీలో ఉంటాయి.', 'Off: debits are still kept in your history.')),
            value: m.announceDebits,
            onChanged: (v) => _change((x) => x.announceDebits = v),
          ),
          OutlinedButton.icon(
            key: const Key('askodoxMineTest'),
            onPressed: () async {
              await _bridge.speakTest(100, personal: true);
              await _confirm1('sound');
            },
            icon: const Icon(Icons.volume_up_outlined),
            label: Text(askodoxWords(te, 'సౌండ్ టెస్ట్', 'Sound test')),
          ),
        ]),
      ),
    );
  }

  /// Language + say the name; the same rows on both layouts.
  List<Widget> _languageRows(AskodoxMyPhoneAlerts m, bool te) => [
          Text(askodoxWords(te, 'భాష', 'Language'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            key: const Key('askodoxMineLanguage'),
            segments: const [
              ButtonSegment(value: 'te', label: Text('తెలుగు')),
              ButtonSegment(value: 'hi', label: Text('हिन्दी')),
              ButtonSegment(value: 'en', label: Text('English')),
            ],
            emptySelectionAllowed: true,
            selected: {if (const ['te', 'hi', 'en'].contains(m.language)) m.language},
            onSelectionChanged: (v) {
              if (v.isNotEmpty) _change((x) => x.language = v.first);
            },
          ),
          // Every other Indian language: one more row in the native table, nothing per language in the app.
          DropdownButton<String>(
            key: const Key('askodoxMineLanguageMore'),
            isExpanded: true,
            hint: Text(askodoxWords(te, 'ఇతర భాషలు', 'Other languages')),
            value: const ['te', 'hi', 'en'].contains(m.language) ? null : m.language,
            items: const [
              DropdownMenuItem(value: 'ta', child: Text('தமிழ்')),
              DropdownMenuItem(value: 'kn', child: Text('ಕನ್ನಡ')),
              DropdownMenuItem(value: 'ml', child: Text('മലയാളം')),
              DropdownMenuItem(value: 'mr', child: Text('मराठी')),
              DropdownMenuItem(value: 'bn', child: Text('বাংলা')),
              DropdownMenuItem(value: 'gu', child: Text('ગુજરાતી')),
              DropdownMenuItem(value: 'pa', child: Text('ਪੰਜਾਬੀ')),
              DropdownMenuItem(value: 'or', child: Text('ଓଡ଼ିଆ')),
              DropdownMenuItem(value: 'ur', child: Text('اردو')),
            ],
            onChanged: (v) {
              if (v != null) _change((x) => x.language = v);
            },
          ),
          AskodoxOfflineVoiceCard(language: m.language),
          SwitchListTile(
            key: const Key('askodoxMineSayName'),
            contentPadding: EdgeInsets.zero,
            title: Text(askodoxWords(te, 'పేరు చెప్పు', 'Say the name')),
            value: m.sayName,
            onChanged: (v) => _change((x) => x.sayName = v),
          ),
      ];

  Widget _languageCard(AskodoxMyPhoneAlerts m, bool te) => Padding(
        key: const Key('askodoxMineLanguagePart'),
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _languageRows(m, te).skip(2).toList()),
      );

  bool get _shopListening => _status['enabled'] == true;

  IconData _kindIcon(String kind) => switch (kind) {
        'sms' => Icons.sms_outlined,
        'email' => Icons.mail_outline_rounded,
        'bank' => Icons.account_balance_outlined,
        _ => Icons.qr_code_2_rounded,
      };

  String _kindLabel(String kind, bool te) => switch (kind) {
        'sms' => askodoxWords(te, 'బ్యాంక్ SMS', 'Bank SMS'),
        'email' => askodoxWords(te, 'బ్యాంక్ ఈమెయిల్', 'Bank e-mail'),
        'bank' => askodoxWords(te, 'బ్యాంక్ యాప్', 'Bank app'),
        _ => askodoxWords(te, 'UPI యాప్', 'UPI app'),
      };

  /// "Not on this phone" / "Messages reach ASKODOX ✓" / "No message seen yet" for one chosen app.
  /// Battery wording for this phone's maker (the page names differ on every brand).
  String _batteryHow(bool te, {String? app}) {
    final maker = '${_status['maker'] ?? ''}';
    final who = app ?? 'ASKODOX';
    if (maker.contains('samsung')) {
      return te
          ? '$who పేజీ → Battery → Unrestricted. "Manage app if unused" / "Pause app activity" ఆఫ్ చేయండి.'
          : askodoxFill('{0} page → Battery → Unrestricted. Switch off "Manage app if unused" / "Pause app activity".', [who]);
    }
    if (maker.contains('xiaomi') || maker.contains('redmi') || maker.contains('poco')) {
      return te
          ? '$who పేజీ → Battery saver → No restrictions. Autostart కూడా ఆన్ చేయండి.'
          : askodoxFill('{0} page → Battery saver → No restrictions. Also switch Autostart on.', [who]);
    }
    if (maker.contains('oppo') || maker.contains('realme') || maker.contains('oneplus')) {
      return te
          ? '$who పేజీ → Battery usage → "Allow background activity" + "Allow auto launch" ఆన్ చేయండి.'
          : askodoxFill('{0} page → Battery usage → switch on "Allow background activity" and "Allow auto launch".', [who]);
    }
    if (maker.contains('vivo') || maker.contains('iqoo')) {
      return te
          ? '$who పేజీ → Battery → "Allow high background power consumption" ఆన్ చేయండి.'
          : askodoxFill('{0} page → Battery → switch on "Allow high background power consumption".', [who]);
    }
    return te ? '$who పేజీ → Battery → Unrestricted / Don\'t optimise.' : askodoxFill("{0} page → Battery → Unrestricted / Don't optimise.", [who]);
  }

  bool _showDone = false;

  /// Which tile is open ('' = none: the history and the folded "More settings" show as before).
  late String _section = const {'history', 'apps', 'accounts', 'voice', 'say', 'check'}.contains(widget.open) ? widget.open : '';

  Widget _tiles(bool te) {
    Widget tile(String id, IconData icon, String en, String tel, String subEn, String subTe) {
      final on = _section == id;
      return Expanded(
        child: Material(
          color: on ? AskodoxLook.adapt(const Color(0xFFEBD9BF)) : AskodoxLook.sheet,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: on ? AskodoxLook.adapt(const Color(0xFF0F5E63)) : AskodoxLook.adapt(const Color(0xFFEBD9BF)))),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('askodoxMineTile-$id'),
            onTap: () => setState(() => _section = on ? '' : id),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 22, color: AskodoxLook.adapt(const Color(0xFF2B1A0B))),
                const SizedBox(height: 4),
                Text(te ? tel : askodoxInWords(en), style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(te ? subTe : askodoxInWords(subEn),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
              ]),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(children: [
        Row(children: [
          tile('history', Icons.history, 'History', 'హిస్టరీ', 'Payments received', 'వచ్చిన పేమెంట్లు'),
          const SizedBox(width: 10),
          tile('apps', Icons.apps, 'Apps', 'యాప్‌లు', 'Which apps are read', 'ఏ యాప్‌లు చదవాలి'),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          tile('accounts', Icons.account_balance_outlined, 'Accounts', 'ఖాతాలు', 'Bank accounts, names', 'బ్యాంక్ ఖాతాలు, పేర్లు'),
          const SizedBox(width: 10),
          tile('voice', Icons.record_voice_over_outlined, 'Language, voice', 'భాష, వాయిస్', 'What is spoken', 'ఏం చెప్పాలి'),
        ]),
      ]),
    );
  }

  /// One checklist for every phone: each row opens the exact Android page and turns ✓ by itself when the phone can
  /// check it (the rest are ticked by the person after doing them).
  Widget _setupCard(AskodoxMyPhoneAlerts m, bool te) {
    final rows = <Widget>[];
    final doneRows = <Widget>[];
    var open = 0;
    void row(String id, bool done, String title, String how, Future<void> Function() go, {bool selfConfirm = false}) {
      if (!done) open++;
      // Owner 2026-11-19: what is LEFT comes first; finished steps fold under one line (the list was 20+ rows long).
      (done ? doneRows : rows).add(ListTile(
        key: ValueKey('askodoxMineStep-$id'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            color: done ? AskodoxLook.adapt(const Color(0xFF2B8251)) : AskodoxLook.adapt(const Color(0xFFC15315))),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: done ? null : Text(how, style: const TextStyle(fontSize: 12)),
        trailing: done
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: [
                // Owner 2026-12-09: no "done" button to press -- a page the phone cannot check counts as done once
                // it was opened.
                FilledButton(
                  key: ValueKey('askodoxMineStepGo-$id'),
                  onPressed: () async {
                    await go();
                    if (selfConfirm) await _confirm1(id);
                  },
                  child: Text(askodoxWords(te, 'తెరవండి', 'Open')),
                ),
              ]),
      ));
    }

    if (_status['listenerDeclared'] != false) {
      row('access', _status['listenerAllowed'] == true, askodoxWords(te, '1. పేమెంట్ మెసేజ్ చదివే అనుమతి', '1. Permission to read payment messages'),
          _status['listenerPageDirect'] == true
              ? askodoxWords(te, 'తెరుచుకునే పేజీలో ఒకే స్విచ్ ఉంటుంది. అది ఆన్ చేసి "Allow" నొక్కండి.', 'The page that opens has one switch. Switch it on and tap "Allow".')
              : askodoxWords(te, 'లిస్ట్‌లో ASKODOX ఆన్ చేసి వెనక్కి రండి.', 'Switch ASKODOX on in the list, then come back.'), _bridge.openListenerSettings);
    }
    row('battery', _status['batteryUnrestricted'] != false, askodoxWords(te, '2. ఫోన్ ASKODOX ను మూసేయకూడదు', '2. The phone must not stop ASKODOX'),
        _batteryHow(te), _bridge.openBatterySettings);
    if (_status['autostartPage'] == true) {
      row('autostart', _confirmed.contains('autostart'), askodoxWords(te, '3. Autostart ఆన్', '3. Autostart on'),
          askodoxWords(te, 'తెరుచుకునే లిస్ట్‌లో ASKODOX తో పాటు మీ పేమెంట్ / బ్యాంక్ యాప్‌లు ఆన్ చేయండి.', 'Switch on ASKODOX and your payment / bank apps in the list.'),
          () async => _bridge.openAutostartSettings(), selfConfirm: true);
    }
    final sms = '${_status['smsApp'] ?? ''}';
    if (sms.isNotEmpty) {
      final inList = m.apps.containsKey(sms);
      // Owner 2026-12-09 ("once ASKODOX is ON it reads every notification, SMS too -- don't make me open each page"):
      // SMS notifications are on by themselves on a phone, so the SMS app being in the list IS done; a quiet SMS app
      // waits under "a payment was not said?". The SMS app is added to the list by itself (_reload).
      row('sms', inList, askodoxWords(te, 'బ్యాంక్ SMS చదవడం', 'Read bank SMS'),
          inList
              ? (askodoxWords(te, 'SMS యాప్ నోటిఫికేషన్లు ఆన్ చేయండి (QR పేమెంట్‌లకు చాలాసార్లు SMS మాత్రమే వస్తుంది). SMS ఇన్‌బాక్స్ చదవం.', 'Keep the SMS app notifications on (QR payments often give only an SMS). The inbox is never read.'))
              : (askodoxWords(te, 'మీ SMS యాప్ లిస్ట్‌లో లేదు — "జోడించు" నొక్కండి.', 'Your SMS app is not in the list — tap Add.')),
          () async {
            if (!inList) {
              final label = askodoxMoneyAppCatalog[sms]?.$1 ??
                  '${_installed.where((a) => a['package'] == sms).firstOrNull?['label'] ?? 'Messages'}';
              await _change((x) => x.apps = {...x.apps, sms: label});
              await _reload();
            } else {
              await _bridge.openSmsAppSettings();
            }
          },
          selfConfirm: inList);
    }
    // Owner 2026-12-09: notifications of the payment apps are ON by themselves on a phone; asking "turn on" for each
    // of 12 apps made the list endless. They wait under "a payment was not said?" and are never counted as left.
    final mainOpen = open;
    final mainRows = List<Widget>.of(rows);
    rows.clear();
    for (final e in m.apps.entries) {
      final st = _appState[e.key];
      if (st == null || st['installed'] != true || e.key == sms || askodoxMailAppHidden(e.key, e.value)) continue;
      final seen = st['lastSeenAt'] is num && (st['lastSeenAt'] as num) > 0;
      row('app_notifications:${e.key}', seen || _confirmed.contains('app_notifications:${e.key}'),
          te ? '${e.value} నోటిఫికేషన్లు ఆన్' : askodoxFill('{0} notifications on', [e.value]),
          te ? '${e.value} పేజీలో నోటిఫికేషన్లు అన్నీ ఆన్ చేయండి. అవి రాకపోతే ASKODOX కి పేమెంట్ తెలియదు.'
              : askodoxFill('Switch all {0} notifications on. Without them ASKODOX cannot hear the payment.', [e.value]),
          () => _bridge.openAppNotificationSettings(e.key),
          selfConfirm: true);
      row('app_battery:${e.key}', st['batteryUnrestricted'] == true, te ? '${e.value} ఆగకూడదు' : askodoxFill('{0} must not be stopped', [e.value]),
          _batteryHow(te, app: e.value), () => _bridge.openAppDetails(e.key));
    }
    final appRows = List<Widget>.of(rows);
    rows
      ..clear()
      ..addAll(mainRows);
    open = mainOpen;
    row('sound', _confirmed.contains('sound'), askodoxWords(te, 'సౌండ్ టెస్ట్', 'Sound test'),
        askodoxWords(te, 'ఒక టెస్ట్ పేమెంట్ వినిపిస్తుంది.', 'Plays a test payment.'), () => _bridge.speakTest(100, personal: true).then((_) => _confirm1('sound')));
    return Card(
      key: const Key('askodoxMineSetup'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
              open == 0
                  ? (askodoxWords(te, 'అన్నీ సిద్ధం ✓', 'All set ✓'))
                  : (te ? 'సెటప్ — ఇంకా $open మిగిలాయి' : askodoxFill('Setup — {0} left', [open])),
              key: const Key('askodoxMineSetupTitle'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          if (open > 0) ...rows,
          if (open > 0 && doneRows.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('askodoxMineSetupDoneToggle'),
                onPressed: () => setState(() => _showDone = !_showDone),
                child: Text(_showDone
                    ? (askodoxWords(te, 'పూర్తయినవి దాచు ▴', 'Hide finished ▴'))
                    : (te ? '${doneRows.length} పూర్తయ్యాయి ✓ · చూపించు ▾' : askodoxFill('{0} done ✓ · show ▾', [doneRows.length]))),
              ),
            ),
          if (open > 0 && _showDone) ...doneRows,
          if (appRows.isNotEmpty)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: const Key('askodoxMineSetupAppHelp'),
                tilePadding: EdgeInsets.zero,
                title: Text(askodoxWords(te, 'ఏదైనా పేమెంట్ చెప్పలేదా? ఆ యాప్ చూడండి ▾', 'Was a payment not said aloud? Check that app ▾'),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                children: appRows,
              ),
            ),
        ]),
      ),
    );
  }

  /// Bank mails (owner 2026-12-16: "just add it, no API, no forwarding"): ONE switch for every mail app on this phone.
  Widget _mailCard(AskodoxMyPhoneAlerts m, bool te) {
    final here = {for (final a in _installed) '${a['package']}'};
    final boxes = <String, String>{
      for (final a in _installed)
        if (askodoxMoneyAppKind('${a['package']}', '${a['label']}') == 'email')
          '${a['package']}': askodoxMoneyAppCatalog['${a['package']}']?.$1 ?? '${a['label']}',
      for (final e in m.apps.entries)
        if (askodoxMoneyAppKind(e.key, e.value) == 'email' && (here.isEmpty || here.contains(e.key))) e.key: e.value,
    };
    if (boxes.isEmpty) return const SizedBox.shrink(); // no mail app on this phone: nothing to switch
    final main = boxes.containsKey(askodoxGmailPackage) ? askodoxGmailPackage : boxes.keys.first;
    final name = boxes[main]!;
    final on = boxes.keys.any(m.readApps.containsKey);
    var seen = 0;
    for (final pkg in boxes.keys) {
      final at = _appState[pkg]?['lastSeenAt'];
      if (at is num && at > seen) seen = at.toInt();
    }
    final last = _events.where(askodoxRowFromMail).firstOrNull; // newest first
    final gmail = main == askodoxGmailPackage;
    final missed = askodoxMissedMail(
        _status['mailLast'], last == null ? null : DateTime.tryParse('${last['detected_at'] ?? ''}')?.toLocal());
    return AskodoxBankMailCard(
      state: askodoxBankMailState(
          on: on, access: _status['listenerAllowed'] == true, heard: last != null, lastSeenMs: seen, now: DateTime.now()),
      app: name,
      gmail: gmail,
      lang: Localizations.localeOf(context).languageCode,
      last: last,
      lastTime: last == null ? '' : _time(last['detected_at']),
      missed: missed,
      missedTime: missed == null
          ? ''
          : _time(DateTime.fromMillisecondsSinceEpoch((missed['at']! as num).toInt()).toIso8601String()),
      askQuiet: !_confirmed.contains('mail_notify_no'),
      onSwitch: (v) async {
        await _change((x) {
          if (v) x.apps = {...x.apps, for (final e in boxes.entries) if (!x.apps.containsKey(e.key)) e.key: e.value};
          x.appsOff = v ? ({...x.appsOff}..removeAll(boxes.keys)) : {...x.appsOff, ...boxes.keys.where(x.apps.containsKey)};
        });
        await _reload();
      },
      onNotifications: () => unawaited(_bridge.openAppNotificationSettings(main)),
      onNotNow: () => unawaited(_confirm1('mail_notify_no')),
      onHow: () => gmail
          ? context.push('/me/guide/gmail-app')
          : showDialog<void>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(name),
                content: Text(askodoxBankMailHint(main, te)),
                actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: Text(askodoxWords(te, 'సరే', 'OK')))],
              ),
            ),
      onAddAnother: gmail ? () => context.push('/me/guide/gmail-app?part=2') : null,
      onForwarding: _forwarding ? () => context.push('/me/payments/mail') : null,
    );
  }

  /// Someone who set up mail forwarding before 2026-12-16 keeps a way to see or stop it; nobody else is shown it.
  Future<void> _loadForwarding() async {
    try {
      if (ref.read(authSessionProvider).user == null) return;
      final out = await ref.read(askodoxSignedApiProvider).get<Map<String, Object?>>('/api/me/paymail');
      if (!mounted || out is! ApiSuccess<Map<String, Object?>>) return;
      final fwd = out.data['forwarding'];
      if (out.data['address'] != null && fwd is Map && fwd['state'] != 'none' && fwd['state'] != '') {
        setState(() => _forwarding = true);
      }
    } catch (_) {/* not signed in / no net: the card works without it */}
  }

  /// Payment / bank / SMS apps found on this phone that are not in the list yet: one tap adds one, or all.
  Widget _foundCard(AskodoxMyPhoneAlerts m, bool te) {
    final found = _found(m);
    if (found.isEmpty) return const SizedBox.shrink();
    return Card(
      key: const Key('askodoxMineFound'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'ఈ ఫోన్‌లో దొరికిన పేమెంట్ / బ్యాంక్ యాప్‌లు', 'Payment / bank apps found on this phone'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          for (final a in found)
            ListTile(
              key: ValueKey('askodoxMineFound-${a['package']}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(_kindIcon(askodoxMoneyAppKind('${a['package']}', '${a['label']}'))),
              title: Text('${a['label']}'),
              subtitle: Text(_kindLabel(askodoxMoneyAppKind('${a['package']}', '${a['label']}'), te)),
              trailing: TextButton(
                key: ValueKey('askodoxMineFoundAdd-${a['package']}'),
                onPressed: () async {
                  await _change((x) => x.apps = {...x.apps, '${a['package']}': '${a['label']}'});
                  await _reload();
                },
                child: Text(askodoxWords(te, 'జోడించు', 'Add')),
              ),
            ),
          if (found.length > 1)
            FilledButton.tonal(
              key: const Key('askodoxMineFoundAll'),
              onPressed: () async {
                await _change((x) => x.apps = {...x.apps, for (final a in found) '${a['package']}': '${a['label']}'});
                await _reload();
              },
              child: Text(askodoxWords(te, 'అన్నీ జోడించు', 'Add all')),
            ),
        ]),
      ),
    );
  }

  Widget _appsCard(AskodoxMyPhoneAlerts m, bool te) {
    final entries = m.apps.entries.toList()..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    return Card(
      key: const Key('askodoxMineApps'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxBankMailOn ? (askodoxWords(te, 'నా యాప్‌లు / SMS / మెయిల్', 'My apps / SMS / mail')) : (askodoxWords(te, 'నా యాప్‌లు / SMS', 'My apps / SMS')), style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(askodoxWords(te, 'స్విచ్ ఆన్ = ఆ యాప్ నోటిఫికేషన్ చదువుతుంది. ఆఫ్ = అస్సలు చదవదు (మీ సొంతానికీ, షాపుకీ).', 'Switch ON = that app\'s notifications are read. OFF = never read (for you or the shop).'),
              style: const TextStyle(fontSize: 12.5)),
          // Owner 2026-12-14 ("SMS ఎలా, మెయిల్ ఎలా, ఆన్ ఆఫ్ క్లియర్ గా"): three groups, each with one plain line, one
          // switch per app; the settings / rename / remove / shop-or-mine choices stay behind one ⋮.
          for (final g in const ['sms', 'upi', 'email'])
            // Owner 2026-12-20: the mail group is hidden while bank mails are switched off (askodoxBankMailOn).
            if ((g != 'email' || askodoxBankMailOn) && entries.any((e) => _group(askodoxMoneyAppKind(e.key, e.value)) == g)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                    switch (g) {
                      'sms' => askodoxWords(te, 'బ్యాంక్ SMS', 'Bank SMS'),
                      'email' => askodoxWords(te, 'మెయిల్', 'Mail'),
                      _ => askodoxWords(te, 'UPI / బ్యాంక్ యాప్‌లు', 'UPI / bank apps'),
                    },
                    key: Key('askodoxMineAppGroup-$g'),
                    style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
              ),
              Text(
                  switch (g) {
                    'sms' => askodoxWords(te, 'ఈ ఫోన్ SIM కి బ్యాంక్ పంపే SMS (మెసేజ్ యాప్ నోటిఫికేషన్ నుంచి చదువుతుంది).', 'Bank SMS reaching this phone\'s SIM (read from the messages app\'s notification).'),
                    'email' => askodoxWords(te, 'ఈ ఫోన్ మెయిల్ యాప్‌లో ఉన్న ప్రతి ఖాతాకు వచ్చే బ్యాంక్ మెయిల్స్ మాత్రమే. వేరే Gmail కావాలంటే: Gmail యాప్‌లో ఆ ఖాతా కలిపి, దాని నోటిఫికేషన్లు "All" పెట్టండి.', 'Only bank mails reaching any account in this phone\'s mail app. Another Gmail: add it in the Gmail app and set its notifications to "All".'),
                    _ => askodoxWords(te, 'PhonePe, GPay, Paytm, బ్యాంక్ యాప్‌ల నోటిఫికేషన్లు.', 'Notifications of PhonePe, GPay, Paytm and bank apps.'),
                  },
                  style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
              for (final e in entries)
                if (_group(askodoxMoneyAppKind(e.key, e.value)) == g) _appRow(m, e.key, e.value, te),
            ],
          const SizedBox(height: 6),
          OutlinedButton.icon(
            key: const Key('askodoxMineAppAdd'),
            onPressed: () => _addApp(te),
            icon: const Icon(Icons.add_rounded),
            label: Text(askodoxWords(te, 'యాప్ జోడించు', 'Add an app')),
          ),
        ]),
      ),
    );
  }

  /// Short state of one app for its thin row: ✓ when a message reached ASKODOX, else "not yet" / "not on this phone".
  (String, bool) _appState1(String pkg, bool te) {
    final st = _appState[pkg];
    if (st == null) return ('', false);
    if (st['installed'] != true) return (askodoxWords(te, 'ఈ ఫోన్‌లో లేదు', 'Not on this phone'), false);
    final seen = st['lastSeenAt'] is num && (st['lastSeenAt'] as num) > 0;
    return seen ? ('✓', true) : (askodoxWords(te, 'ఇంకా రాలేదు', 'Not yet'), false);
  }

  /// The three groups the owner asked for (owner 2026-12-14): bank SMS, mail, and every other app.
  static String _group(String kind) => kind == 'sms' || kind == 'email' ? kind : 'upi';

  /// ON / OFF for one app on this phone. Turning bank SMS OFF says first what stops with it (yes / no).
  Future<void> _setAppOn(AskodoxMyPhoneAlerts m, String pkg, String name, bool on, bool te) async {
    if (!on && askodoxMoneyAppKind(pkg, name) == 'sms') {
      final sure = await _confirm(
          askodoxWords(te, 'బ్యాంక్ SMS ఇక చదవొద్దా?', 'Stop reading bank SMS?'),
          te
              ? '$name ఆఫ్ చేస్తే ఇవి కూడా ఆగిపోతాయి: యాప్ పేమెంట్ల బ్యాంక్ నిర్ధారణ (❓ గా ఉంటాయి), అర్థం కాని బ్యాంక్ మెసేజ్ ప్రశ్నలు, SMS నుంచి వచ్చే బిల్లు గుర్తులు, రీఛార్జ్ SMS చెక్.'
              : askodoxFill('Turning {0} OFF also stops: the bank confirming app payments (they stay ❓), questions about bank messages the phone cannot read, bill reminders from SMS, the recharge SMS check.', [name]),
          te);
      if (!sure) return;
    }
    await _change((x) => x.appsOff = on ? ({...x.appsOff}..remove(pkg)) : {...x.appsOff, pkg});
  }

  /// One setup: the app whose buttons are open.
  String? _appOpen;

  Widget _appRow(AskodoxMyPhoneAlerts m, String pkg, String name, bool te) {
    final kind = askodoxMoneyAppKind(pkg, name);
    final appOn = !m.appsOff.contains(pkg);
    final (state, ok) = _appState1(pkg, te);
    final toShop = _shopListening && m.destinationOf(pkg) == 'shop';
    return InkWell(
      key: ValueKey('askodoxMineApp-$pkg'),
      onTap: () => askodoxOneSetupOn
          ? setState(() => _appOpen = _appOpen == pkg ? null : pkg)
          : _bridge.openAppNotificationSettings(pkg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 48,
        child: Row(children: [
          Icon(_kindIcon(kind), size: 20, color: AskodoxLook.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5)),
          ),
          if (toShop)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text(askodoxWords(te, 'షాప్', 'Shop'), style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted)),
            ),
          if (state.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(state,
                  style: TextStyle(
                      fontSize: ok ? 15 : 12, fontWeight: FontWeight.w700,
                      color: ok ? AskodoxLook.good : AskodoxLook.muted)),
            ),
          Switch(
            key: ValueKey('askodoxMineAppOn-$pkg'),
            value: appOn,
            onChanged: (v) => unawaited(_setAppOn(m, pkg, name, v, te)),
          ),
          if (kind == 'email')
            IconButton(
              key: ValueKey('askodoxMineMailHint-$pkg'),
              tooltip: askodoxWords(te, 'ఎలా ఆన్ చేయాలి', 'How to switch it on'),
              icon: const Icon(Icons.info_outline_rounded, size: 20),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text(name),
                  content: Text(askodoxBankMailHint(pkg, te)),
                  actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: Text(askodoxWords(te, 'సరే', 'OK')))],
                ),
              ),
            ),
        ]),
      ),
      // Owner 2026-12-18: rename / shop or my payment / remove were behind a ⋮ -- now in view under the app.
      // Owner 2026-12-22: five buttons under every app made the page endless; they open under the app that is tapped.
      if (!askodoxOneSetupOn || _appOpen == pkg)
      AskodoxOpenActions(key: ValueKey('askodoxMineAppMenu-$pkg'), padding: const EdgeInsets.fromLTRB(30, 0, 0, 6), [
        AskodoxOpenAction(askodoxWords(te, 'నోటిఫికేషన్ సెట్టింగ్', 'Notification settings'), () => _appAction('settings', pkg, name, te),
            key: ValueKey('askodoxMineAppSettings-$pkg')),
        AskodoxOpenAction(askodoxWords(te, 'పేరు మార్చు', 'Rename'), () => _appAction('rename', pkg, name, te),
            key: ValueKey('askodoxMineAppEdit-$pkg')),
        if (_shopListening)
          for (final d in const ['mine', 'shop'])
            AskodoxOpenAction(
                '${m.destinationOf(pkg) == d ? '✓ ' : ''}'
                '${d == 'shop' ? (askodoxWords(te, 'షాప్ పేమెంట్', 'Shop payment')) : (askodoxWords(te, 'నా ఫోన్ పేమెంట్', 'My phone payment'))}',
                () => _appAction('dest:$d', pkg, name, te),
                key: ValueKey('askodoxMineDest-$d-$pkg'),
                selected: m.destinationOf(pkg) == d),
        AskodoxOpenAction(askodoxWords(te, 'తొలగించు', 'Remove'), () => _appAction('remove', pkg, name, te),
            key: ValueKey('askodoxMineAppDelete-$pkg'), danger: true),
      ]),
      ]),
    );
  }

  Future<void> _appAction(String v, String pkg, String name, bool te) async {
    if (v == 'settings') {
      await _bridge.openAppNotificationSettings(pkg);
    } else if (v == 'rename') {
      final next = await _ask(askodoxWords(te, 'యాప్ పేరు', 'App name'), name, te);
      if (next != null && next.isNotEmpty) await _change((x) => x.apps = {...x.apps, pkg: next});
    } else if (v.startsWith('dest:')) {
      final d = v.substring(5);
      await _change((x) => x.destinations = {...x.destinations, pkg: d});
    } else if (v == 'remove') {
      if (await _confirm(askodoxWords(te, 'ఈ యాప్ తొలగించాలా?', 'Remove this app?'), name, te)) {
        await _change((x) => x
          ..apps = ({...x.apps}..remove(pkg))
          ..destinations = ({...x.destinations}..remove(pkg)));
      }
    }
  }

  // ------------------------------------------------------------------ my money accounts (owner 2026-11-17)

  /// "Ways to get paid" the person saved (bank / UPI) become accounts here too -- added once, never twice.
  Future<void> _importMethods() async {
    final mine = _mine;
    if (mine == null) return;
    try {
      if (ref.read(authSessionProvider).user == null) return;
      final methods = await ref.read(askodoxPosRepositoryProvider).myPaymentMethods();
      final fresh = askodoxPlacesFromMethods(methods, mine.places, mine.dismissedMethods);
      if (fresh.isNotEmpty) await _change((x) => x..places = [...x.places, ...fresh]..syncAccounts());
    } catch (_) {
      // offline / signed out: the person can still add accounts by hand
    }
  }

  Future<void> _savePlace(AskodoxMoneyPlace place) => _change((x) {
        x.places = [for (final p in x.places) if (p.key != place.key) p, place];
        x.syncAccounts();
      });

  Future<void> _deletePlace(AskodoxMoneyPlace place) => _change((x) {
        x.places = [for (final p in x.places) if (p.key != place.key) p];
        if (place.fromMethod.isNotEmpty) x.dismissedMethods = {...x.dismissedMethods, place.fromMethod};
        x.assigned = {for (final e in x.assigned.entries) if (e.value != place.key) e.key: e.value};
        if (_account == place.key) _account = null;
        x.syncAccounts();
      });

  /// Add (or edit) an account: bank (last digits), UPI ID, wallet or QR (photo of the QR).
  Future<void> _editPlace(AskodoxMyPhoneAlerts m, bool te, {AskodoxMoneyPlace? place, String type = 'bank', String tail = ''}) async {
    final out = await showModalBottomSheet<AskodoxMoneyPlace>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PlaceSheet(apps: {for (final e in m.apps.entries) if (!askodoxMailAppHidden(e.key, e.value)) e.key: e.value}, te: te, place: place, type: type, tail: tail, others: m.places),
    );
    if (out != null) await _savePlace(out);
  }

  /// The side this page switches: the shop (Seller "My QR / accounts") or "My own" (Buyer).
  String get _side => widget.shop.isEmpty ? 'mine' : 'shop';

  /// True when this phone reads the payments of the shop this page is for (an account can be ON only for that shop).
  bool get _phoneHasThisShop => widget.shop.isNotEmpty && '${_status['shopBusinessId'] ?? ''}' == widget.shop;

  bool get _phoneHasAShop => '${_status['shopBusinessId'] ?? ''}'.isNotEmpty;

  String _sideName(String side, bool te) => switch (side) {
        'mine' => askodoxWords(te, 'నా సొంతం', 'My own'),
        'shop' => askodoxWords(te, 'షాప్', 'the shop'),
        'off' => te ? 'ఆఫ్' : 'off',
        _ => askodoxWords(te, 'ఇంకా ఎంచుకోలేదు', 'not chosen yet'),
      };

  /// Owner 2026-11-23: one account is ON for one side at a time -- My own OR the shop -- or OFF.
  Future<void> _setSide(AskodoxMyPhoneAlerts m, AskodoxMoneyPlace p, String side, bool te) async {
    if (side != 'off' && p.side.isNotEmpty && p.side != 'off' && p.side != side) {
      final ok = await _confirm(
          te ? '${_sideName(p.side, te)} నుంచి తీసి ఇక్కడ ON చేయాలా?' : askodoxFill('Move it from {0} to here?', [_sideName(p.side, te)]),
          askodoxWords(te, 'ఒక ఖాతా ఒకేసారి ఒక వైపే ఉంటుంది — సొంత డబ్బు, షాప్ డబ్బు కలవవు.', 'One account can be on one side only -- your own money and shop money never mix.'),
          te);
      if (!ok) return;
    }
    await _savePlace(p.copyWith(side: side));
    if (side == 'shop' && p.type == 'bank' && p.tail.length >= 3 && mounted) {
      final now = DateTime.now();
      final earlier = _events.where((e) =>
          '${e['direction']}' == 'in' && e['moved_to_shop'] == null && '${e['account'] ?? ''}'.isNotEmpty &&
          (p.tail.endsWith('${e['account']}') || '${e['account']}'.endsWith(p.tail)));
      if (earlier.isEmpty) return;
      final move = await _confirm(
          askodoxWords(te, 'ఈ నెల ఇప్పటికే వచ్చినవి కూడా షాప్‌కి మార్చాలా?', 'Move this month\'s earlier payments to the shop too?'),
          askodoxWords(te, '"నా సొంతం" లో పడిన ఈ ఖాతా పేమెంట్లు షాప్ హిస్టరీకి వెళ్తాయి. మళ్ళీ వాయిస్ రాదు.', 'This account\'s payments in "My own" go to the shop history. Nothing is spoken again.'),
          te);
      if (!move) return;
      final n = await _bridge.moveAccountRows(p.tail, DateTime(now.year, now.month));
      await _reload();
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            content: Text(n > 0
                ? (te ? '$n పేమెంట్లు షాప్‌కి మార్చాం ✓' : askodoxFill('Moved {0} payments to the shop ✓', [n]))
                : (askodoxWords(te, 'ఏదీ మారలేదు — ఇంటర్నెట్ చూసి మళ్ళీ ప్రయత్నించండి', 'Nothing moved -- check the internet and try again')))));
      }
    }
  }

  /// "Whose is ••1234?" -- a bank account the history shows with no side yet becomes an account with that side.
  Future<void> _sideForTail(AskodoxMyPhoneAlerts m, String tail, String side) async {
    final existing = m.places.where((p) => p.type == 'bank' && (p.tail.endsWith(tail) || tail.endsWith(p.tail))).firstOrNull;
    await _savePlace(existing?.copyWith(side: side) ??
        AskodoxMoneyPlace(key: askodoxBankKey(tail), type: 'bank', name: 'A/c ••$tail', tail: tail, side: side));
  }

  Widget _accountsCard(AskodoxMyPhoneAlerts m, bool te) {
    final unchosen = askodoxTailsWithoutSide(_events, m.places).take(3).toList();
    return Card(
      key: const Key('askodoxMineAccounts'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'నా QR / ఖాతాలు', 'My QR / accounts'), style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(
              widget.shop.isEmpty
                  ? (askodoxWords(te, 'ఏ ఖాతా ON చేస్తే ఆ ఖాతా పేమెంట్లు మాత్రమే "నా సొంతం" లో వస్తాయి.', 'Only the accounts you switch ON come into "My own".'))
                  : (askodoxWords(te, 'ఏ ఖాతా ON చేస్తే ఆ ఖాతా పేమెంట్లు మాత్రమే ఈ షాప్‌కి వస్తాయి.', 'Only the accounts you switch ON come into this shop.')),
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          if (widget.shop.isNotEmpty && !_phoneHasThisShop)
            Container(
              key: const Key('askodoxAccountsShopOff'),
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFF1E9E0)), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Expanded(
                    child: Text(
                        askodoxWords(te, 'ఈ ఫోన్ ఇంకా ఈ షాప్ పేమెంట్లు చదవట్లేదు. ముందు షాప్ పేమెంట్ వాయిస్ ఆన్ చేయండి.', 'This phone does not read this shop\'s payments yet. Turn on the shop\'s payment voice first.'),
                        style: const TextStyle(fontSize: 12.5))),
                TextButton(
                  onPressed: () => context.push('/pos/${widget.shop}/payment-alerts'),
                  child: Text(askodoxWords(te, 'ఆన్ చేయి', 'Turn on')),
                ),
              ]),
            ),
          for (final tail in unchosen)
            Container(
              key: ValueKey('askodoxAccountWhose-$tail'),
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFEBD9BF)), borderRadius: BorderRadius.circular(12)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(te ? 'కొత్త ఖాతా ••$tail కనిపించింది — ఇది ఎవరిది?' : askodoxFill('New account ••{0} seen -- whose is it?', [tail]),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                Wrap(spacing: 8, children: [
                  OutlinedButton(
                      key: ValueKey('askodoxAccountWhose-$tail-mine'),
                      onPressed: () => _sideForTail(m, tail, 'mine'),
                      child: Text(askodoxWords(te, 'నా సొంతం', 'My own'))),
                  if (_phoneHasAShop)
                    OutlinedButton(
                        key: ValueKey('askodoxAccountWhose-$tail-shop'),
                        onPressed: () => _sideForTail(m, tail, 'shop'),
                        child: Text(askodoxWords(te, 'షాప్', 'Shop'))),
                  TextButton(
                      key: ValueKey('askodoxAccountWhose-$tail-off'),
                      onPressed: () => _sideForTail(m, tail, 'off'),
                      child: Text(askodoxWords(te, 'వద్దు', 'Not needed'))),
                ]),
              ]),
            ),
          AskodoxMoreNote(te: te, title: askodoxWords(te, 'ఖాతాలు ఎందుకు', 'Why add accounts'), lines: [
            askodoxWords(te, 'బ్యాంక్ ఖాతా, UPI ID, వాలెట్, QR — ఏదైనా జోడించండి. హిస్టరీ ఖాతాల వారీగా కనిపిస్తుంది. ఒక యాప్‌ని ఖాతాకి లింక్ చేస్తే (ఉదా. PhonePe = HDFC కరెంట్) ఆ యాప్ పేమెంట్లు ఆ ఖాతాలో పడతాయి.', 'Add any bank account, UPI ID, wallet or QR. The history is shown account by account. Link an app to an account (e.g. PhonePe = HDFC current) and its payments go there.'),
          ]),
          for (final p in m.places)
            ListTile(
              key: ValueKey('askodoxMineAccount-${p.key}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(switch (p.type) {
                'upi' => Icons.alternate_email_rounded,
                'wallet' => Icons.account_balance_wallet_outlined,
                'qr' => Icons.qr_code_2_rounded,
                _ => Icons.account_balance_outlined,
              }),
              title: Text(p.name),
              subtitle: Text([
                te ? askodoxMoneyPlaceTypeLabel(p.type).$2 : askodoxMoneyPlaceTypeLabel(p.type).$1,
                if (p.tail.isNotEmpty) '••${p.tail}',
                if (p.upi.isNotEmpty) p.upi,
                if (p.apps.isNotEmpty) '🔗 ${p.apps.map((a) => m.apps[a] ?? a).join(', ')}',
                if (p.side != _side) (te ? 'ఇప్పుడు: ${_sideName(p.side, te)}' : askodoxFill('now: {0}', [_sideName(p.side, te)])),
              ].join(' · ')),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Switch(
                  key: ValueKey('askodoxMineAccountOn-${p.key}'),
                  value: p.side == _side,
                  onChanged: widget.shop.isNotEmpty && !_phoneHasThisShop
                      ? null
                      : (on) => _setSide(m, p, on ? _side : 'off', te),
                ),
                IconButton(tooltip: askodoxIconTip(Icons.edit_outlined), 
                  key: ValueKey('askodoxMineAccountEdit-${p.key}'),
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _editPlace(m, te, place: p),
                ),
                IconButton(tooltip: askodoxIconTip(Icons.delete_outline_rounded), 
                  key: ValueKey('askodoxMineAccountDelete-${p.key}'),
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () async {
                    if (await _confirm(askodoxWords(te, 'ఈ ఖాతా తొలగించాలా?', 'Remove this account?'), p.name, te)) await _deletePlace(p);
                  },
                ),
              ]),
            ),
          const SizedBox(height: 6),
          TextButton.icon(
            key: const Key('askodoxMineQrLink'),
            onPressed: () => context.push('/me/payment-methods'),
            icon: const Icon(Icons.qr_code_2_rounded),
            label: Text(askodoxWords(te, 'నా QR — డబ్బు తీసుకునే మార్గాలు', 'My QR -- ways to get paid')),
          ),
          OutlinedButton.icon(
            key: const Key('askodoxMineAccountAdd'),
            onPressed: () => _editPlace(m, te),
            icon: const Icon(Icons.add_rounded),
            label: Text(askodoxWords(te, 'ఖాతా జోడించు', 'Add an account')),
          ),
          SwitchListTile(
            key: const Key('askodoxMineSayAccount'),
            contentPadding: EdgeInsets.zero,
            value: m.sayAccount,
            title: Text(askodoxWords(te, 'వాయిస్‌లో ఖాతా పేరు చెప్పు', 'Speak the account name too')),
            subtitle: Text(askodoxWords(te, 'ఉదా. "HDFC కరెంట్: ₹240 వచ్చింది" (బ్యాంక్ SMS లో ఖాతా నంబర్ ఉన్నప్పుడు)', 'e.g. "HDFC current: ₹240 came" (when the bank SMS shows the account)')),
            onChanged: (v) => _change((x) => x.sayAccount = v),
          ),
        ]),
      ),
    );
  }

  String _placeName(AskodoxMyPhoneAlerts m, String key, bool te) {
    if (key.isEmpty) return askodoxWords(te, 'ఖాతా తెలియదు', 'Account not known');
    for (final p in m.places) {
      if (p.key == key) return p.name;
    }
    return key.startsWith('bank:') ? 'A/c ••${key.substring(5)}' : key;
  }

  Map<String, String> _labelToPackage(AskodoxMyPhoneAlerts m) => {for (final e in m.apps.entries) e.value: e.key};

  /// Move one history row to another account (by hand).
  Future<void> _moveRow(AskodoxMyPhoneAlerts m, AskodoxJson e, String current, bool te) async {
    final keys = <String>{for (final p in m.places) p.key, current, askodoxUnknownAccount};
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(title: Text(askodoxWords(te, 'ఈ పేమెంట్ ఏ ఖాతాది?', 'Which account is this payment?'), style: const TextStyle(fontWeight: FontWeight.w800))),
          for (final k in keys)
            ListTile(
              key: ValueKey('askodoxMineMoveTo-$k'),
              leading: Icon(k == current ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: Text(_placeName(m, k, te)),
              onTap: () => Navigator.pop(ctx, k),
            ),
        ]),
      ),
    );
    if (picked == null || picked == current) return;
    await _change((x) => x.assigned = {...x.assigned, '${e['local_id']}': picked});
  }

  /// Owner 2026-12-13: a bill row asks "already paid?" -- అవును (no more reminders), కాదు (reminded 2 days before and
  /// on the day), ఇక గుర్తు చేయొద్దు (this company's bills are never said or reminded again; owner 2026-12-20: no ఆపు,
  /// the 'Stop' key and the saved billstop key stay). The answer shows on the row after.
  Widget _withBillAsk(AskodoxMyPhoneAlerts m, AskodoxJson e, bool te, Widget lines) {
    if (e['info'] != 'bill') return lines;
    final id = '${e['local_id']}';
    final party = '${e['party'] ?? ''}'.trim();
    final answer = askodoxBillAnswer(e, m.dismissed);
    Widget pick(String key, String label, Set<String> add) => TextButton(
          key: ValueKey('askodoxBill$key-$id'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 40), padding: const EdgeInsets.symmetric(horizontal: 10)),
          onPressed: () => _change((x) => x.dismissed = {...x.dismissed, ...add}),
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
        );
    final paid = askodoxBillPaidKey(e['amount_paise'], e['due_date']);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      lines,
      if (answer == null)
        Wrap(key: ValueKey('askodoxBillAsk-$id'), crossAxisAlignment: WrapCrossAlignment.center, spacing: 2, children: [
          Text(askodoxWords(te, 'కట్టేశారా?', 'Already paid?'), style: const TextStyle(fontWeight: FontWeight.w700)),
          pick('Yes', askodoxWords(te, 'అవును', 'Yes'), {paid}),
          pick('No', askodoxWords(te, 'కాదు', 'No'), {askodoxBillNotKey(id)}),
          // A bill with no company name cannot quiet "that company": it then just ends this bill's reminders.
          pick('Stop', askodoxWords(te, 'ఇక గుర్తు చేయొద్దు', 'No more reminders'), {paid, if (party.isNotEmpty) askodoxBillStopKey(party)}),
        ])
      else
        Padding(
          key: ValueKey('askodoxBillAnswer-$id'),
          padding: const EdgeInsets.only(top: 2),
          child: Text(
              switch (answer) {
                'paid' => askodoxWords(te, '✓ కట్టేశారు — ఇక గుర్తు చేయను', '✓ Paid — no more reminders'),
                'not' => askodoxWords(te, 'ఇంకా కట్టలేదు — 2 రోజుల ముందు, ఆ రోజు గుర్తు చేస్తాను', 'Not paid yet — reminded 2 days before and on the day'),
                _ => askodoxWords(te, 'ఈ కంపెనీ బిల్లులు ఇక గుర్తు చేయను', "No more reminders for this company's bills"),
              },
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AskodoxLook.good)),
        ),
    ]);
  }

  /// Owner 2026-11-21: one row -- the message it was read from (kept on this phone only), "wrong" corrections that
  /// also teach the phone, and the account. A correction never sends anything anywhere.
  Future<void> _rowSheet(AskodoxMyPhoneAlerts m, AskodoxJson e, String current, bool te) async {
    final id = '${e['local_id']}';
    final raw = [
      '${e['raw_title'] ?? ''}'.trim(),
      '${e['raw_text'] ?? ''}'.trim(),
    ].where((x) => x.isNotEmpty).join('\n');
    final also = e['raw_also'] is List ? (e['raw_also'] as List).map((x) => '$x').where((x) => x.trim().isNotEmpty).toList() : const <String>[];
    final out = e['direction'] == 'out';
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                '${e['direction'] == 'info' ? '' : out ? '−' : '+'}${e['amount_paise'] is num ? askodoxRupees(e['amount_paise']) : '—'}'
                '${'${e['party'] ?? ''}'.isEmpty ? '' : ' · ${e['party']}'}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            if (askodoxRowDoubt(e) case final d?)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(te ? d.$2 : askodoxInWords(d.$1), style: TextStyle(color: AskodoxLook.adapt(const Color(0xFFC15315)), fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 12),
            Text(askodoxWords(te, 'ఈ మెసేజ్ నుంచి చదివాం', 'Read from this message'), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Container(
              key: const Key('askodoxMineRowRaw'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFFFF6E8)), borderRadius: BorderRadius.circular(10)),
              child: SelectableText(
                raw.isEmpty
                    ? (askodoxWords(te, 'ఈ వరుస పాత వెర్షన్‌లో వచ్చింది. అప్పుడు మెసేజ్ దాచలేదు.', 'This row came in an older app version — the message was not kept then.'))
                    : [raw, ...also].join('\n\n'),
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const SizedBox(height: 4),
            Text(askodoxWords(te, 'ఇది ఈ ఫోన్‌లోనే ఉంటుంది, ఎక్కడికీ పంపము.', 'This stays on this phone; it is never sent anywhere.'),
                style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFF5A4530)))),
            const SizedBox(height: 14),
            Text(askodoxWords(te, 'తప్పుగా చదివిందా?', 'Read wrongly?'), style: const TextStyle(fontWeight: FontWeight.w700)),
            if (out || e['excluded'] == true)
              ListTile(
                key: const Key('askodoxMineRowCorrect-in'),
                leading: Icon(Icons.call_received_rounded, color: AskodoxLook.adapt(const Color(0xFF2B8251))),
                title: Text(askodoxWords(te, 'తప్పు: ఇది వచ్చిన డబ్బు', 'Wrong: this money came in')),
                onTap: () => Navigator.pop(ctx, 'in'),
              ),
            if (!out || e['excluded'] == true)
              ListTile(
                key: const Key('askodoxMineRowCorrect-out'),
                leading: Icon(Icons.call_made_rounded, color: AskodoxLook.adapt(const Color(0xFFCF2C17))),
                title: Text(askodoxWords(te, 'తప్పు: ఇది వెళ్ళిన డబ్బు', 'Wrong: this money went out')),
                onTap: () => Navigator.pop(ctx, 'out'),
              ),
            if (e['excluded'] != true || e['info'] == 'ask')
              ListTile(
                key: const Key('askodoxMineRowCorrect-none'),
                leading: const Icon(Icons.block_rounded),
                title: Text(askodoxWords(te, 'ఇది పేమెంట్ కాదు', 'This is not a payment')),
                onTap: () => Navigator.pop(ctx, 'none'),
              ),
            const Divider(),
            ListTile(
              key: const Key('askodoxMineRowAccount'),
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(askodoxWords(te, 'ఖాతా మార్చు', 'Change account')),
              subtitle: Text(_placeName(m, current, te)),
              onTap: () => Navigator.pop(ctx, 'account'),
            ),
            if (askodoxWrongPayOffered(e))
              ListTile(
                key: const Key('askodoxWrongPayOpen'),
                leading: const Icon(Icons.help_outline_rounded),
                title: Text(askodoxWrongPayAskLabel(te)),
                subtitle: Text(askodoxWords(te, 'బ్యాంక్‌కి ఫిర్యాదు రాసి ఇస్తాను', 'I will write the complaint for the bank')),
                onTap: () => Navigator.pop(ctx, 'wrong'),
              ),
          ]),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'wrong') {
      unawaited(context.push('$askodoxWrongPayRoute?id=${Uri.encodeComponent(id)}'));
      return;
    }
    if (choice == 'account') {
      await _moveRow(m, e, current, te);
      return;
    }
    final result = await _bridge.correctEvent(id, choice);
    await _reload();
    if (!mounted) return;
    final learned = result['learned'] == true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(te
            ? (learned ? 'సరిచేశాం. ఇలాంటి మెసేజ్ ఇకపై ఇలాగే చదువుతుంది.' : 'సరిచేశాం.')
            : (learned ? 'Fixed. Messages like this are read this way from now on.' : 'Fixed.'))));
  }

  Widget _historyCard(AskodoxMyPhoneAlerts m, bool te) {
    final toPkg = _labelToPackage(m);
    String accountOf(AskodoxJson e) => askodoxAccountOf(e, m.places, m.assigned, labelToPackage: toPkg);
    final inAccount = _events.where((e) => _account == null || accountOf(e) == _account).toList();
    final shown =
        inAccount.where((e) => _filter == 'all' || (_filter == 'in' ? e['direction'] != 'out' && e['direction'] != 'info' : e['direction'] == 'out')).toList();
    final present = <String>{for (final e in _events) accountOf(e)};
    final chips = <String>[for (final p in m.places) if (present.contains(p.key)) p.key];
    for (final k in present) {
      if (!chips.contains(k) && k.isNotEmpty) chips.add(k);
    }
    if (present.contains(askodoxUnknownAccount)) chips.add(askodoxUnknownAccount);
    final unnamed = askodoxUnnamedTails(_events, m.places);
    final now = DateTime.now();
    final today = askodoxMoneyTotals(inAccount, DateTime(now.year, now.month, now.day));
    final month = askodoxMoneyTotals(inAccount, DateTime(now.year, now.month));
    return Card(
      key: const Key('askodoxMineHistory'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(askodoxWords(te, 'నా హిస్టరీ', 'My history'), style: const TextStyle(fontWeight: FontWeight.w800))),
            TextButton(
              key: const Key('askodoxMineOpenMoney'),
              onPressed: () => context.push('/money'),
              child: Text(askodoxWords(te, 'అన్నీ ఒకే చోట', 'All in one')),
            ),
            TextButton.icon(
              key: const Key('askodoxMineHistoryClear'),
              onPressed: _events.isEmpty
                  ? null
                  : () async {
                      if (await _confirm(askodoxWords(te, 'హిస్టరీ మొత్తం తొలగించాలా?', 'Delete all history?'), askodoxWords(te, 'ఈ ఫోన్‌లోని అన్ని వరుసలు పోతాయి.', 'Every row on this phone is removed.'), te)) {
                        await _bridge.deleteEvents();
                        await _reload();
                      }
                    },
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text(askodoxWords(te, 'అన్నీ', 'Clear all')),
            ),
          ]),
          // A bank account seen in an SMS but not named yet: one tap to name it.
          for (final tail in unnamed.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: AskodoxLook.adapt(const Color(0xFFF7ECDA)),
                borderRadius: BorderRadius.circular(10),
                child: ListTile(
                  key: ValueKey('askodoxMineNameAccount-$tail'),
                  dense: true,
                  leading: const Icon(Icons.account_balance_outlined),
                  title: Text(te ? 'కొత్త ఖాతా ••$tail కనిపించింది' : askodoxFill('New account ••{0} found', [tail])),
                  subtitle: Text(askodoxWords(te, 'పేరు పెట్టండి (ఉదా. HDFC కరెంట్)', 'Give it a name (e.g. HDFC current)')),
                  trailing: Text(askodoxWords(te, 'పేరు పెట్టు', 'Name it'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () => _editPlace(m, te, type: 'bank', tail: tail),
                ),
              ),
            ),
          if (chips.length > 1 || (chips.length == 1 && chips.first.isNotEmpty))
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: const Key('askodoxMineAccountFilter-all'),
                    label: Text(askodoxWords(te, 'అన్ని ఖాతాలు', 'All accounts')),
                    selected: _account == null,
                    onSelected: (_) => setState(() => _account = null),
                  ),
                ),
                for (final k in chips)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('askodoxMineAccountFilter-$k'),
                      label: Text(_placeName(m, k, te)),
                      selected: _account == k,
                      onSelected: (_) => setState(() => _account = k),
                    ),
                  ),
              ]),
            ),
          Wrap(spacing: 8, children: [
            for (final f in const ['all', 'in', 'out'])
              ChoiceChip(
                key: ValueKey('askodoxMineFilter-$f'),
                label: Text(switch (f) { 'in' => askodoxWords(te, 'వచ్చినవి', 'Money in'), 'out' => askodoxWords(te, 'వెళ్ళినవి', 'Money out'), _ => askodoxWords(te, 'అన్నీ', 'All') }),
                selected: _filter == f,
                onSelected: (_) => setState(() => _filter = f),
              ),
          ]),
          if (inAccount.isNotEmpty)
            Padding(
              key: const Key('askodoxMineTotals'),
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                  te
                      ? 'ఈ రోజు: వచ్చింది ${askodoxRupees(today.inPaise)} · పోయింది ${askodoxRupees(today.outPaise)}\nఈ నెల: వచ్చింది ${askodoxRupees(month.inPaise)} · పోయింది ${askodoxRupees(month.outPaise)}'
                      : askodoxFill('Today: in {0} · out {1}\nThis month: in {2} · out {3}', [askodoxRupees(today.inPaise), askodoxRupees(today.outPaise), askodoxRupees(month.inPaise), askodoxRupees(month.outPaise)]),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(askodoxWords(te, 'ఇంకా ఏదీ లేదు.', 'Nothing yet.'), style: const TextStyle(fontSize: 13)),
            ),
          for (final e in shown)
            ListTile(
              key: ValueKey('askodoxMineEvent-${e['local_id']}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              onTap: () => _rowSheet(m, e, accountOf(e), te),
              leading: AskodoxPaymentSourceIcon(
                  event: e,
                  fallback: Icon(e['direction'] == 'out' ? Icons.call_made_rounded : Icons.call_received_rounded,
                      color: e['direction'] == 'out' ? AskodoxLook.adapt(const Color(0xFFCF2C17)) : AskodoxLook.adapt(const Color(0xFF2B8251)))),
              title: Text(
                  '${e['direction'] == 'info' ? (e['info'] == 'suspect' ? '⚠️ ' : e['info'] == 'ask' ? '❓ ' : 'ℹ️ ') : e['doubt'] != null ? '❓ ' : ''}'
                  '${e['direction'] == 'info' ? '' : e['direction'] == 'out' ? '−' : '+'}${e['amount_paise'] is num ? askodoxRupees(e['amount_paise']) : '—'}'
                  '${'${e['party'] ?? ''}'.isEmpty ? '' : ' · ${e['party']}'}',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: e['excluded'] == true ? AskodoxLook.adapt(const Color(0xFF7A5E42)) : null,
                      decoration: e['excluded'] == true ? TextDecoration.lineThrough : null)),
              subtitle: _withBillAsk(m, e, te, Text([
                if (askodoxRowDoubt(e) case final d?) te ? d.$2 : askodoxInWords(d.$1),
                if (e['note'] == 'refund') askodoxWords(te, 'రిఫండ్ జమ', 'Refund received'),
                if (e['note'] == 'cashback') askodoxWords(te, 'క్యాష్‌బ్యాక్', 'Cashback'),
                if (e['note'] == 'interest') askodoxWords(te, 'వడ్డీ', 'Interest'),
                '${e['source_label'] ?? ''}${'${e['also_from'] ?? ''}'.isEmpty ? '' : ' + ${e['also_from']}'}',
                _placeName(m, accountOf(e), te),
                if (askodoxBankConfirmedLabel(e) case final b?) te ? b.$2 : askodoxInWords(b.$1),
                _time(e['detected_at']),
                (te ? askodoxSpokenLabel('${e['spoken']}').$2 : askodoxSpokenLabel('${e['spoken']}').$1),
              ].where((x) => x.isNotEmpty).join(' · '))),
              trailing: IconButton(
                key: ValueKey('askodoxMineEventDelete-${e['local_id']}'),
                tooltip: askodoxWords(te, 'తొలగించు', 'Delete'),
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  await _bridge.deleteEvents(['${e['local_id']}']);
                  await _reload();
                },
              ),
            ),
          if (shown.isNotEmpty)
            Text(
                askodoxWords(te, 'ఏ వరుసనైనా నొక్కితే: చదివిన అసలు మెసేజ్, "తప్పు" సరిచేయడం, ఖాతా మార్చడం.', 'Tap any row to see the message it was read from, mark it "wrong", or change its account.'),
                style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFF5A4530)))),
        ]),
      ),
    );
  }
}

/// Add / edit one money account: type, name, last digits (bank), UPI ID (typed or read from a QR photo), linked apps.
class _PlaceSheet extends ConsumerStatefulWidget {
  const _PlaceSheet({required this.apps, required this.te, this.place, this.type = 'bank', this.tail = '', this.others = const []});
  final Map<String, String> apps;
  final bool te;
  final AskodoxMoneyPlace? place;
  final String type;
  final String tail;
  final List<AskodoxMoneyPlace> others;

  @override
  ConsumerState<_PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends ConsumerState<_PlaceSheet> {
  late String _type = widget.place?.type ?? widget.type;
  late final _name = TextEditingController(text: widget.place?.name ?? '');
  late final _tail = TextEditingController(text: widget.place?.tail ?? widget.tail);
  late final _upi = TextEditingController(text: widget.place?.upi ?? '');
  late Set<String> _apps = {...?widget.place?.apps};
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _tail.dispose();
    _upi.dispose();
    super.dispose();
  }

  Future<void> _scan(String source) async {
    try {
      final text = await ref.read(askodoxQrReaderProvider).read(source);
      final upi = text == null ? null : askodoxUpiFromQr(text);
      setState(() {
        if (upi != null) {
          _upi.text = upi;
          _error = null;
        } else if (text != null) {
          _error = widget.te ? 'ఈ QR లో UPI ID లేదు.' : 'This QR has no UPI ID.';
        }
      });
    } on AskodoxScanException catch (e) {
      setState(() => _error = e.code == 'not_found'
          ? (widget.te ? 'ఫోటోలో QR కనిపించలేదు. దగ్గరగా మళ్ళీ తీయండి.' : 'No QR found in the photo. Try again, closer.')
          : (widget.te ? askodoxTalk('కెమెరా తెరవలేకపోయాం.') : askodoxWordsFor('Could not open the camera.')));
    }
  }

  void _save() {
    final te = widget.te;
    final name = _name.text.trim();
    final tail = _tail.text.replaceAll(RegExp(r'\D'), '');
    final upi = _upi.text.trim();
    if (_type == 'bank' && (tail.length < 3 || tail.length > 4)) {
      setState(() => _error = askodoxWords(te, 'ఖాతా చివరి 3 లేదా 4 అంకెలు ఇవ్వండి.', 'Give the last 3 or 4 digits of the account.'));
      return;
    }
    if ((_type == 'upi' || _type == 'qr') && !upi.contains('@')) {
      setState(() => _error = askodoxWords(te, 'సరైన UPI ID ఇవ్వండి (ఉదా. name@ybl).', 'Give a valid UPI ID (e.g. name@ybl).'));
      return;
    }
    if (name.isEmpty) {
      setState(() => _error = askodoxWords(te, 'పేరు పెట్టండి.', 'Give it a name.'));
      return;
    }
    final key = widget.place?.key ??
        (_type == 'bank' ? askodoxBankKey(tail) : 'place:${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}');
    if (widget.place == null && widget.others.any((p) => p.key == key)) {
      setState(() => _error = askodoxWords(te, 'ఈ ఖాతా ఇప్పటికే ఉంది.', 'This account is already there.'));
      return;
    }
    Navigator.pop(
        context,
        AskodoxMoneyPlace(
            key: key,
            type: _type,
            name: name,
            tail: _type == 'bank' ? tail : '',
            upi: _type == 'bank' || _type == 'wallet' ? '' : upi,
            apps: _apps.toList(),
            fromMethod: widget.place?.fromMethod ?? ''));
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final editing = widget.place != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(editing ? (askodoxWords(te, 'ఖాతా మార్చు', 'Edit account')) : (askodoxWords(te, 'ఖాతా జోడించు', 'Add an account')),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          if (!editing)
            Wrap(spacing: 8, children: [
              for (final t in askodoxMoneyPlaceTypes)
                ChoiceChip(
                  key: ValueKey('askodoxPlaceType-$t'),
                  label: Text(te ? askodoxMoneyPlaceTypeLabel(t).$2 : askodoxMoneyPlaceTypeLabel(t).$1),
                  selected: _type == t,
                  onSelected: (_) => setState(() => _type = t),
                ),
            ]),
          const SizedBox(height: 10),
          if (_type == 'bank')
            TextField(
              key: const Key('askodoxPlaceTail'),
              controller: _tail,
              enabled: !editing,
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: askodoxWords(te, 'ఖాతా చివరి 4 అంకెలు', 'Last 4 digits of the account'),
                  helperText: askodoxWords(te, 'బ్యాంక్ SMS లో "A/c XX6911" లా ఉంటుంది', 'Bank SMS show it as "A/c XX6911"')),
            ),
          if (_type == 'upi' || _type == 'qr') ...[
            TextField(
              key: const Key('askodoxPlaceUpi'),
              controller: _upi,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: te ? 'UPI ID' : 'UPI ID', hintText: 'name@ybl'),
            ),
            Row(children: [
              TextButton.icon(
                  key: const Key('askodoxPlaceQrCamera'),
                  onPressed: () => _scan('camera'),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(askodoxWords(te, 'QR ఫోటో తీయి', 'Photo of the QR'))),
              TextButton.icon(
                  key: const Key('askodoxPlaceQrGallery'),
                  onPressed: () => _scan('photos'),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(askodoxWords(te, 'గ్యాలరీ నుంచి', 'From gallery'))),
            ]),
          ],
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxPlaceName'),
            controller: _name,
            maxLength: 40,
            decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: askodoxWords(te, 'పేరు', 'Name'),
                hintText: switch (_type) {
                  'bank' => askodoxWords(te, 'HDFC కరెంట్', 'HDFC current'),
                  'wallet' => askodoxWords(te, 'Paytm వాలెట్', 'Paytm wallet'),
                  _ => askodoxWords(te, 'షాప్ QR', 'Shop QR'),
                }),
          ),
          Text(askodoxWords(te, 'ఏ యాప్ పేమెంట్లు ఈ ఖాతావి? (ఆప్షనల్)', 'Which apps\' payments belong to this account? (optional)'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 6, children: [
            for (final e in widget.apps.entries)
              FilterChip(
                key: ValueKey('askodoxPlaceApp-${e.key}'),
                label: Text(e.value),
                selected: _apps.contains(e.key),
                onSelected: (v) => setState(() => _apps = v ? {..._apps, e.key} : ({..._apps}..remove(e.key))),
              ),
          ]),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: AskodoxLook.adapt(const Color(0xFFCF2C17)))),
            ),
          const SizedBox(height: 12),
          FilledButton(key: const Key('askodoxPlaceSave'), onPressed: _save, child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ]),
      ),
    );
  }
}

class _AppPicker extends StatefulWidget {
  const _AppPicker({required this.rows, required this.te});
  final List<AskodoxJson> rows;
  final bool te;

  @override
  State<_AppPicker> createState() => _AppPickerState();
}

class _AppPickerState extends State<_AppPicker> {
  String _q = '';
  final _pkg = TextEditingController();

  @override
  void dispose() {
    _pkg.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final rows = widget.rows.where((r) => '${r['label']} ${r['package']}'.toLowerCase().contains(_q.toLowerCase())).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * .75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              key: const Key('askodoxMineAppSearch'),
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: askodoxWords(te, 'యాప్ వెతకండి', 'Search apps')),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Expanded(
            child: ListView(children: [
              for (final r in rows)
                ListTile(
                  key: ValueKey('askodoxMinePick-${r['package']}'),
                  title: Text('${r['label']}'),
                  subtitle: Text('${r['package']}', style: const TextStyle(fontSize: 12)),
                  onTap: () => Navigator.pop(context, r),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Row(children: [
              Expanded(
                child: TextField(
                  key: const Key('askodoxMineAppPackage'),
                  controller: _pkg,
                  decoration: InputDecoration(labelText: askodoxWords(te, 'లేదా ప్యాకేజీ ID టైప్ చేయండి', 'Or type a package id')),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('askodoxMineAppPackageAdd'),
                onPressed: () {
                  final v = _pkg.text.trim();
                  if (v.contains('.') && !v.contains(' ')) Navigator.pop(context, {'package': v, 'label': v.split('.').last});
                },
                child: Text(askodoxWords(te, 'జోడించు', 'Add')),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

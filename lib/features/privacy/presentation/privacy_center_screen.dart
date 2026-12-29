import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../config/theme/askodox_new_look.dart';
import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';
import '../../../core/auth/app_restart.dart';
import '../../../core/auth/forget_account.dart';
import '../../../core/auth/phone_auth.dart' show askodoxPhoneAuthProvider;
import '../../../core/auth/sign_out.dart' show askodoxAccountGoingKey;
import '../../../core/flags/early_access.dart' show askodoxResetEarlyAccess;
import '../../../core/providers/backend_providers.dart';
import '../../../services/push_registration.dart';
import '../../location/application/location_controller.dart';
import '../../../core/startup/startup_hint.dart';
import '../domain/data_notes.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/how_many.dart';

/// "Your privacy" in plain words, with only actions that really work:
/// download my data, forget saved places, delete my account. Details sit
/// behind "Learn more".
class PrivacyCenterScreen extends ConsumerStatefulWidget {
  const PrivacyCenterScreen({super.key, this.item});

  /// A data item to open first (from a one-line note's "Details" link), e.g. `phone`.
  final String? item;

  @override
  ConsumerState<PrivacyCenterScreen> createState() => _PrivacyCenterScreenState();
}

class _PrivacyCenterScreenState extends ConsumerState<PrivacyCenterScreen> {
  bool _busy = false;
  // Full "what we take and why" rows from GET /api/privacy/notices (null until loaded / when offline).
  List<Map<String, Object?>>? _notices;
  String _rights = '';
  List<String> _retention = const [];
  Map<String, Object?> _grievance = const {};
  String _policyUrl = 'https://askodox.com/privacy';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadNotices());
  }

  Future<void> _loadNotices() async {
    if (!mounted) return;
    final lang = _te ? 'te' : 'en';
    final ApiResult<Map<String, Object?>> answer;
    try {
      answer = await ref.read(apiClientProvider).get<Map<String, Object?>>('/api/privacy/notices',
          options: ApiRequestOptions(query: {'language': lang}));
    } catch (_) {
      return; // Offline / unknown: the short lines stay.
    }
    final result = answer;
    if (!mounted || result is! ApiSuccess<Map<String, Object?>>) return;
    final items = (result.data['items'] as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList();
    setState(() {
      _notices = items;
      _rights = '${result.data['rights'] ?? ''}';
      _retention = [for (final r in (result.data['retention'] as List? ?? const [])) '$r'];
      final g = result.data['grievance'];
      _grievance = g is Map ? g.cast<String, Object?>() : const {};
      _policyUrl = '${result.data['policy_url'] ?? _policyUrl}';
    });
  }

  Widget _dataSection() {
    // Offline / not loaded yet: the same one-line notes the app shows elsewhere, so the page is never empty.
    final rows = _notices ??
        askodoxDataNotes.keys.map((id) => <String, Object?>{'id': id, 'short': askodoxDataNoteText(id, telugu: _te)}).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: Text(_t('What we take and why', 'మేము ఏ డేటా ఎందుకు తీసుకుంటాం'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
        // One line for each thing, even when the server says one twice.
        for (final (i, row) in rows.indexed)
          if (rows.indexWhere((r) => r['id'] == row['id']) == i) ExpansionTile(
            key: Key('askodoxPrivacyData-${row['id']}'),
            initiallyExpanded: widget.item == row['id'],
            tilePadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text('${row['title'] ?? row['id']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${row['short'] ?? ''}'),
            childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (key, en, te) in const [
                ('why', 'Why', 'ఎందుకు'),
                ('kept', 'How long', 'ఎంత కాలం'),
                ('shared', 'Who else sees it', 'ఇంకెవరికి కనిపిస్తుంది'),
              ])
                if ('${row[key] ?? ''}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: '${_t(en, te)}: ', style: const TextStyle(fontWeight: FontWeight.w700)),
                      TextSpan(text: '${row[key]}'),
                    ])),
                  ),
            ],
          ),
        if (_retention.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text(_t('How long we keep it', 'ఎంత కాలం ఉంచుతాం'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          ),
          for (final line in _retention)
            Padding(
              key: Key('askodoxPrivacyRetentionRow-$line'),
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
              child: Text('• $line'),
            ),
        ],
        if (_rights.isNotEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 0), child: Text(_rights)),
        if (_grievance.isNotEmpty)
          Card(
            key: const Key('askodoxPrivacyGrievance'),
            margin: const EdgeInsets.fromLTRB(0, 10, 0, 0),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_t('Grievance Officer', 'ఫిర్యాదుల అధికారి'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text('${_grievance['name'] ?? ''}'),
                SelectableText('${_grievance['email'] ?? ''}'),
                const SizedBox(height: 4),
                Text('${_grievance['note'] ?? ''}', style: const TextStyle(fontSize: 12.5)),
              ]),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: SelectableText(_t('Full policy: ', 'పూర్తి పాలసీ: ') + _policyUrl,
              key: const Key('askodoxPrivacyPolicyLink'), style: const TextStyle(fontSize: 12.5)),
        ),
      ],
    );
  }
  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String _t(String en, String te) => _te ? te : askodoxInWords(en);

  ApiRequestOptions get _auth =>
      ApiRequestOptions(timeout: const Duration(seconds: 30), authToken: ref.read(authSessionProvider).tokenPlaceholder);

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _download() async {
    setState(() => _busy = true);
    final result = await ref.read(apiClientProvider).get<Map<String, Object?>>('/api/me/export', options: _auth);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result is! ApiSuccess<Map<String, Object?>>) {
      final often = result is ApiError<Map<String, Object?>> && result.failure.type == ApiFailureType.rateLimit;
      _say(often // the server's end for one day (full audit 2026-12-28): trying again now would not help
          ? askodoxWords(_te, 'ఈ రోజు చాలాసార్లు డౌన్‌లోడ్ చేశారు. రేపు మళ్ళీ ప్రయత్నించండి.', 'You have downloaded your data many times today. Please try again tomorrow.')
          : _t('Could not download your data right now.', askodoxTalk('ఇప్పుడు మీ డేటా డౌన్‌లోడ్ కాలేదు.')));
      return;
    }
    final json = const JsonEncoder.withIndent('  ').convert(result.data);
    final sections = (result.data['data'] as Map?)?.length ?? 0;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t('Your data', 'మీ డేటా')),
        content: Text(_t('ASKODOX has $sections kinds of records for your account. Copy them to keep or share.',
            'మీ ఖాతాకు ASKODOX వద్ద $sections రకాల రికార్డులు ఉన్నాయి. కాపీ చేసుకోండి.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(_t('Close', 'మూసివేయండి'))),
          FilledButton(
            key: const Key('askodoxCopyMyData'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: json));
              if (context.mounted) Navigator.pop(context);
              _say(_t('Copied.', 'కాపీ అయింది.'));
            },
            child: Text(_t('Copy all', 'అన్నీ కాపీ చేయండి')),
          ),
        ],
      ),
    );
  }

  Future<void> _forgetPlaces() async {
    await ref.read(locationControllerProvider.notifier).clearSaved();
    if (mounted) _say(_t('Saved places removed from this phone.', 'సేవ్ చేసిన ప్రాంతాలు ఈ ఫోన్ నుండి తీసేశాం.'));
  }

  Future<void> _deleteAccount() async {
    final typed = TextEditingController();
    final prefs = await SharedPreferences.getInstance();
    final unsent = askodoxUnsentBills(prefs);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          scrollable: true, // small phones, with the keyboard up
          title: Text(_t('Delete your account?', 'మీ ఖాతా తొలగించాలా?')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_t(
              'Your listings are removed, open requests closed and you are signed out everywhere. '
                  'Orders you already made with another person stay on record for them. This cannot be undone.',
              'మీ లిస్టింగ్‌లు తీసేస్తాం, ఓపెన్‌లో ఉన్న రిక్వెస్ట్‌లు మూసేస్తాం, అన్ని చోట్లా సైన్ అవుట్ అవుతారు. '
                  'ఇతరులతో చేసిన ఆర్డర్లు వారి కోసం రికార్డులో ఉంటాయి. ఇది తిరిగి రాదు.',
            )),
            const SizedBox(height: 8),
            Text(_t('Chats, papers, videos and recordings kept on this phone are removed too.',
                'ఈ ఫోన్‌లో ఉన్న చాట్లు, పేపర్లు, వీడియోలు, రికార్డింగ్‌లు కూడా తీసేస్తాం.')),
            if (unsent > 0) ...[
              const SizedBox(height: 8),
              Text(
                  _te
                      ? 'ఈ ఫోన్‌లో వేసిన ${askodoxHowMany(unsent, 'బిల్లు', 'బిల్లులు')} ఇంకా ASKODOX కి చేరలేదు. ${unsent == 1 ? 'అది పోతుంది' : 'అవి పోతాయి'}.'
                      : askodoxFill('{0} bills made on this phone have not reached ASKODOX yet. They will be lost.', [unsent]),
                  key: const Key('askodoxDeleteUnsentBills'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.bad)),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('askodoxDeleteConfirmField'),
              controller: typed,
              onChanged: (_) => setDialogState(() {}),
              decoration: InputDecoration(labelText: _t('Type DELETE to confirm', 'తొలగించాలంటే DELETE టైప్ చేయండి')),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_t('Cancel', 'రద్దు'))),
            FilledButton(
              key: const Key('askodoxConfirmDelete'),
              style: FilledButton.styleFrom(backgroundColor: AskodoxLook.adapt(const Color(0xFFCF2F17)), foregroundColor: AskodoxLook.sheet),
              onPressed: typed.text.trim().toUpperCase() == 'DELETE' ? () => Navigator.pop(context, true) : null,
              child: Text(_t('Delete account', 'ఖాతా తొలగించండి')),
            ),
          ],
        ),
      ),
    );
    // The box is still on the screen while the question fades away.
    unawaited(Future<void>.delayed(const Duration(seconds: 1), typed.dispose));
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    // Everything asked for after the server's answer is taken now: the person may have gone back meanwhile, and this page
    // goes away as soon as nobody is signed in. An account that is gone on the server is forgotten here all the same.
    final account = ref.read(authSessionProvider).user?.id;
    final again = AskodoxAppRestart.of(context);
    final session = ref.read(authSessionProvider.notifier);
    final places = ref.read(locationControllerProvider.notifier);
    final push = ref.read(askodoxPushRegistrationProvider);
    final phoneAuth = ref.read(askodoxPhoneAuthProvider);
    final said = _t('Your account was deleted.', 'మీ ఖాతా తొలగించాం.');
    final api = ref.read(apiClientProvider);
    final options = _auth;
    if ((account ?? '').isNotEmpty) await prefs.setString(askodoxAccountGoingKey, account!);
    final result = await api.delete<Map<String, Object?>>('/api/me?confirm=DELETE', options: options);
    if (mounted) setState(() => _busy = false);
    if (result is! ApiSuccess<Map<String, Object?>>) {
      await prefs.remove(askodoxAccountGoingKey);
      if (mounted) _say(_t('Could not delete the account right now. Please try again.', askodoxTalk('ఇప్పుడు ఖాతా తొలగించలేకపోయాం. మళ్లీ ప్రయత్నించండి.')));
      return;
    }
    if (again != null && mounted) {
      unawaited(showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(canPop: false, child: AlertDialog(key: const Key('askodoxAccountDeleted'), content: Text(said))),
      ));
    }
    // This phone stops receiving pushes (the server already removed the tokens; it is not asked again: this session is over,
    // and its "no" would sign the phone out in the middle of this), and its own Google sign-in ends too: with it the deleted
    // number could still ask for a new session.
    for (final step in [push.signOutDevice, phoneAuth.signOut, places.clearSaved, session.logout]) {
      try {
        await step().timeout(const Duration(seconds: 8));
      } catch (_) {} // one that fails or hangs never keeps the rest on the phone
    }
    await askodoxForgetAccount(prefs, account);
    askodoxResetNewLook();
    askodoxResetEarlyAccess();
    AskodoxStartupHint.onboardingComplete = false;
    AskodoxStartupHint.checkPayVoice = false;
    if (again != null) {
      await Future<void>.delayed(const Duration(milliseconds: 1500)); // the line above can be read
      await askodoxForgetAccountKeys(prefs, account);
      again();
      return;
    }
    if (!mounted) return;
    _say(said);
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(authSessionProvider).user != null;
    Widget promise(String text) => ListTile(
          dense: true,
          leading: Icon(Icons.check_circle_rounded, color: AskodoxLook.adapt(const Color(0xFF2B8239))),
          title: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
        );
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(_t('Your privacy', 'మీ ప్రైవసీ'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Opened from a note's "Details": the data list comes first.
          if (widget.item != null) ...[
            KeyedSubtree(key: const Key('askodoxPrivacyDataList'), child: _dataSection()),
            const Divider(),
          ],
          promise(_t('Exact location stays private, except your shop’s place', 'మీ షాప్ చోటు తప్ప, మీ ఖచ్చితమైన లొకేషన్ ప్రైవేట్‌గా ఉంటుంది')),
          promise(_t('Contact information is protected', 'మీ కాంటాక్ట్ వివరాలు సురక్షితం')),
          promise(_t('ASKODOX shares only what is needed for the request',
              'రిక్వెస్ట్‌కు కావాల్సినంత మాత్రమే ASKODOX షేర్ చేస్తుంది')),
          ExpansionTile(
            key: const Key('askodoxPrivacyLearnMore'),
            title: Text(_t('Learn more', 'మరింత తెలుసుకోండి')),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_t(
                '• Sellers see your area, never your exact location. Customers see where your own shop stands.\n'
                    '• Your phone number is shared only after you and the other person accept a request.\n'
                    '• ASKODOX keeps your requests, listings and orders to run them, and orders stay on record for the other person.\n'
                    '• Your chosen location is saved only on this phone. Once a month the phone tells us just the town’s (or state’s) name, without who you are, to count how many people use ASKODOX there.',
                '• అమ్మేవాళ్ళకు మీ ప్రాంతం మాత్రమే కనిపిస్తుంది, ఖచ్చితమైన లొకేషన్ కాదు. మీకు షాప్ ఉంటే, షాప్ చోటు కస్టమర్లకు కనిపిస్తుంది.\n'
                    '• మీరు, అవతలి వ్యక్తి రిక్వెస్ట్‌కు ఒప్పుకున్నాకే మీ ఫోన్ నంబర్ షేర్ అవుతుంది.\n'
                    '• రిక్వెస్ట్‌లు, లిస్టింగ్‌లు, ఆర్డర్లు నడపడానికి ASKODOX వాటిని ఉంచుతుంది; ఆర్డర్లు అవతలి వ్యక్తి కోసం రికార్డులో ఉంటాయి.\n'
                    '• మీరు ఎంచుకున్న లొకేషన్ ఈ ఫోన్‌లో మాత్రమే సేవ్ అవుతుంది. ఆ ఊళ్ళో ఎంతమంది ASKODOX వాడుతున్నారో లెక్కపెట్టడానికి, నెలకి ఒకసారి ఊరి పేరు మాత్రమే ఫోన్ మాకు చెప్తుంది; మీరెవరో చెప్పదు.',
              )),
            ],
          ),
          const Divider(),
          ListTile(
            key: const Key('askodoxForgetPlaces'),
            leading: const Icon(Icons.location_off_outlined),
            title: Text(_t('Forget saved places on this phone', 'ఈ ఫోన్‌లో సేవ్ చేసిన ప్రాంతాలు తీసేయండి')),
            onTap: _busy ? null : _forgetPlaces,
          ),
          if (signedIn) ...[
            ListTile(
              key: const Key('askodoxDownloadMyData'),
              leading: const Icon(Icons.download_outlined),
              title: Text(_t('Download my data', 'నా డేటా డౌన్‌లోడ్')),
              onTap: _busy ? null : _download,
            ),
            ListTile(
              key: const Key('askodoxDeleteAccount'),
              leading: Icon(Icons.delete_forever_outlined, color: AskodoxLook.adapt(const Color(0xFFCF2F17))),
              title: Text(_t('Delete my account', 'నా ఖాతా తొలగించండి'), style: TextStyle(color: AskodoxLook.adapt(const Color(0xFFCF2F17)))),
              onTap: _busy ? null : _deleteAccount,
            ),
          ],
          if (_busy) const LinearProgressIndicator(),
          if (widget.item == null) ...[
            const Divider(),
            KeyedSubtree(key: const Key('askodoxPrivacyDataList'), child: _dataSection()),
          ],
        ],
      ),
    );
  }
}

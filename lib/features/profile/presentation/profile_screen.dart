import 'dart:async';
import '../../../core/ui/ui_switches.dart' show askodoxEyeShown;
import '../../../shared/widgets/header_menu.dart';
import '../../../core/net/outbound_clicks.dart';
import '../../../config/theme/askodox_look.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/askodox_app_bar.dart';
import '../../../shared/widgets/back_arrow.dart';
import '../../../shared/widgets/chat_pins.dart';
import '../../../shared/widgets/navigator_section.dart';
import '../../home/application/voice_mode.dart';
import '../../../core/diagnostics/test_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/auth/sign_out.dart';
import '../../../core/flags/askodox_release_phase.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../core/startup/after_start.dart';
import '../../../core/update/askodox_update_service.dart';
import '../../home/application/conversation_archive.dart';
import '../../home/application/saved_options.dart';
import '../../home/domain/active_role.dart';
import '../../location/application/location_controller.dart';
import '../../staff/askodox_staff_access.dart';
import '../data/user_profile_repository.dart';
import 'profile_editor.dart';
import 'profile_header.dart';
import '../../../shared/widgets/askodox_mascot.dart';
import '../../settings/developer_diagnostics_screen.dart';
import '../../guide/in_app_guide.dart';
import '../../guide/screen_help_button.dart' show askodoxGuideButtonOn;
import '../../home/presentation/question_mic.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/ui/ui_switches.dart' show askodoxOneSetupOn;
import '../../../core/i18n/talk_lines.dart';

/// Which part of Profile is open: 'me' (default), 'settings' (opened from the
/// header Menu in Phase 1 -- owner 2026-11-09: settings live in the Menu so
/// Profile stays clean) or 'business' (Phase 2).
final askodoxProfileViewProvider = StateProvider<String>((ref) => 'me');

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.view, this.alone = false});

  /// `/profile?view=settings|me|business` (a Home chat shortcut to Settings opens that tab).
  final String? view;

  /// One setup (`/me/account`, owner 2026-12-22): account, privacy and memory only, a page of its own on top. What
  /// Settings already lists (credits, location, notifications, help ...) is not repeated here.
  final bool alone;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _checking = false;
  bool _installing = false;
  double? _progress;
  AskodoxUpdateInfo? _update;
  String? _message;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  Future<void> _checkUpdate() async {
    if (_checking || _installing) return;
    if (!AskodoxUpdateService.enabled) {
      setState(() => _message = askodoxWords(_te, 'సైన్ చేసిన లైవ్ బిల్డ్‌లోనే అప్‌డేట్ పనిచేస్తుంది.', 'Updates work only in the released app.'));
      return;
    }
    setState(() {
      _checking = true;
      _message = null;
    });
    try {
      const service = AskodoxUpdateService();
      final result = await service.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _update = result.update;
        _message = result.update == null
            ? (askodoxWords(_te, 'మీ ASKODOX ఇప్పటికే తాజా వెర్షన్‌లో ఉంది.', 'ASKODOX is already up to date.'))
            : (askodoxWords(_te, 'కొత్త ASKODOX అప్‌డేట్ సిద్ధంగా ఉంది.', 'A new ASKODOX update is ready.'));
      });
    } catch (e) {
      if (mounted) setState(() => _message = 'Update check failed: $e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _install() async {
    final update = _update;
    if (update == null || _installing) return;
    setState(() {
      _installing = true;
      _progress = 0;
    });
    try {
      const service = AskodoxUpdateService();
      await service.downloadAndInstall(update, onProgress: (value) {
        if (mounted) setState(() => _progress = value);
      });
      if (mounted) {
        setState(() => _message = askodoxWords(_te, 'Android అడిగినప్పుడు ఇన్‌స్టాల్ నొక్కండి.', 'Say yes when Android asks to install.'));
      }
    } catch (e) {
      if (mounted) setState(() => _message = 'Update failed: $e');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  // ------------------------------------------------------------- redesign (2026-10-25)
  // Profile = a talk / search bar (type or SPEAK: "notifications", "my shop", "నా వీడియోలు"), then three
  // tabs -- నేను (me) / వ్యాపారం (business) / సెట్టింగ్స్ -- instead of one long list. Recently opened
  // rows come first. A running walkthrough switches to the tab that holds its next button.
  String get _tab => ref.read(askodoxProfileViewProvider);
  set _tab(String value) => ref.read(askodoxProfileViewProvider.notifier).state = value;
  final _search = TextEditingController();
  String _query = '';
  List<String> _recent = const [];
  static const _recentKey = 'askodox.profile.recent.v1';

  @override
  void initState() {
    super.initState();
    AskodoxAfterStart.now(); // the staff rows are looked for here
    _loadRecent();
    _applyView();
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.view != widget.view) _applyView();
  }

  void _applyView() {
    final view = widget.view;
    if (view == null || !const {'me', 'business', 'settings'}.contains(view)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(askodoxProfileViewProvider.notifier).state = view;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_recentKey) ?? const [];
      if (mounted) setState(() => _recent = list);
    } catch (_) {}
  }

  void _remember(String id) {
    final next = [id, ..._recent.where((r) => r != id)].take(4).toList();
    setState(() => _recent = next);
    SharedPreferences.getInstance().then((p) => p.setStringList(_recentKey, next)).catchError((_) => true);
  }

  /// Search words: both languages + extra words people say.
  static bool _matches(_ProfileEntry e, String q) {
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length > 1).toList();
    if (words.isEmpty) return false;
    final hay = '${e.en} ${e.te} ${e.words.join(' ')}'.toLowerCase();
    return words.every(hay.contains) || words.any((w) => w.length > 3 && hay.contains(w));
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final locationState = ref.watch(locationControllerProvider);
    final selectedLocation = locationState.defaultLocation;
    final locationLabel = selectedLocation == null
        ? (askodoxWords(te, 'లొకేషన్ ఎంచుకోండి', 'Choose location'))
        : selectedLocation.address.trim().isNotEmpty
            ? selectedLocation.address
            : selectedLocation.name;
    String t(String en, String telugu) => te ? telugu : askodoxInWords(en);
    final early = ref.watch(askodoxEarlyAccessProvider).valueOrNull ?? EarlyAccessInfo.inactive;
    final signedIn = ref.watch(authSessionProvider).user != null;
    final owned = ref.watch(askodoxRoleProvider).owned;
    final sells = owned.contains(AskodoxUserRole.seller) || owned.contains(AskodoxUserRole.serviceProvider);

    // Every destination once: its tab, words people use for it, and where it goes.
    final entries = <_ProfileEntry>[];
    AskodoxNavRow row(String id, String tab, IconData icon, String en, String telugu, String subEn, String subTe,
        VoidCallback go, {String? guide, String? subtitle, List<String> words = const [], Key? key, String? route}) {
      final entry = _ProfileEntry(id, tab, icon, en, telugu, words, go);
      entries.add(entry);
      return AskodoxNavRow(
          key: key ?? ValueKey(id),
          guide: guide,
          pin: route == null ? null : AskodoxChatPin(id: id, route: route, en: en, te: telugu),
          icon: icon,
          title: t(en, telugu),
          subtitle: subtitle ?? t(subEn, subTe),
          onTap: () {
            _remember(id);
            go();
          });
    }

    // ---- నేను (me): buying, shop scan, advances, rides, tools, roles
    final meSections = <Widget>[
      if (!signedIn)
        AskodoxNavSection(title: t('Account', 'ఖాతా'), icon: Icons.person_outline_rounded, children: [
          AskodoxNavRow(
              key: const Key('askodoxProfileSignIn'),
              icon: Icons.phone_iphone_rounded,
              title: t('Sign in with your phone', 'మీ ఫోన్‌తో సైన్ ఇన్ చేయండి'),
              subtitle: t('Needed only to send requests and see their status.',
                  'రిక్వెస్ట్‌లు పంపడానికి, వాటి సంగతి చూడడానికి మాత్రమే అవసరం.'),
              onTap: () => context.push('/onboarding?signin=1')),
        ]),
      // Phase 1: no Business tab, so no shortcut to it.
      if (sells && askodoxPhase2)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: FilledButton.tonalIcon(
            key: const Key('askodoxProfileGoBusiness'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => setState(() => _tab = 'business'),
            icon: const Icon(Icons.storefront_rounded),
            label: Text(t('My Business — bills, items, enquiries', 'నా వ్యాపారం — బిల్లులు, సరుకులు, ఎంక్వైరీలు'),
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-shopping'),
          // Phase 1 (owner 2026-11-10): one plain list, not half-width tiles.
          grid: askodoxPhase2,
          title: askodoxPhase2 ? t('Shopping & daily use', 'కొనుగోళ్లు & రోజువారీ') : t('Everyday', 'రోజువారీ'),
          icon: Icons.shopping_bag_outlined,
          children: [
            if (askodoxShownNow('profile-shop-scan'))
            row('profile-shop-scan', 'me', Icons.qr_code_scanner, 'Scan & shop in a store', 'షాప్‌లో స్కాన్ చేసి కొనండి',
                'Scan items; show the exit code at the counter.', 'సరుకులు స్కాన్ చేసి కౌంటర్‌లో కోడ్ చూపించండి.',
                () => context.push('/shop-scan'), route: '/shop-scan', words: ['scan', 'supermarket', 'స్కాన్']),
            if (askodoxShownNow('profile-mobility'))
            row('profile-mobility', 'me', Icons.local_taxi_outlined, 'Rides, parcels & carpool', 'రైడ్స్, పార్సెల్స్ & కార్‌పూల్',
                'Book, track, or drive / deliver.', 'బుక్, ట్రాక్, లేదా డ్రైవ్ / డెలివరీ.', () => context.push('/mobility'), route: '/mobility',
                guide: 'screen_mobility', words: ['ride', 'parcel', 'auto', 'taxi', 'రైడ్', 'పార్సెల్']),
            row('profile-buddy', 'me', Icons.pets_outlined, 'My talking friend', 'నా బొమ్మ',
                'Talks back in a funny voice, eats, laughs, makes a video.', 'సరదా గొంతుతో మాట్లాడుతుంది, తింటుంది, నవ్వుతుంది, వీడియో చేస్తుంది.',
                () => context.push('/me/buddy'), route: '/me/buddy', words: ['friend', 'talking', 'బొమ్మ', askodoxWordsFor('buddy'), 'दोस्त']),
            row('profile-guide-help', 'me', askodoxEyeShown ? Icons.visibility_outlined : Icons.support_agent_rounded,
                'Learn ASKODOX', 'నేర్చుకోండి', 'Practice, app tour, voice.', 'ప్రాక్టీస్, యాప్ టూర్, వాయిస్.',
                () => context.push('/me/guide-help'), route: '/me/guide-help', words: ['guide', 'tour', 'help', 'గైడ్', 'టూర్', 'సహాయం']),
            if (askodoxShowSmartTools && askodoxShownNow('profile-smart-tools'))
            row('profile-smart-tools', 'me', Icons.handyman_outlined, 'Smart Tools', 'స్మార్ట్ టూల్స్',
                'Level, compass, calculators, photo inspection.', 'లెవెల్, దిక్సూచి, లెక్కలు, ఫోటో పరిశీలన.',
                () => context.push('/tools'), route: '/tools', words: ['tools', 'calculator', 'compass', 'టూల్స్']),
            if (ref.watch(askodoxSavedOptionsProvider).isNotEmpty) KeyedSubtree(key: const Key('askodoxSavedOptionsTile'), child: ListTile(
                    leading: const Icon(Icons.bookmark_rounded),
                    title: Text('${t('Saved options', 'సేవ్ చేసినవి')} (${ref.watch(askodoxSavedOptionsProvider).length})'),
                    subtitle: Text(t('Options you saved from conversations.', 'సంభాషణల నుండి మీరు సేవ్ చేసినవి.')),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => showModalBottomSheet<void>(
                          context: context,
                          showDragHandle: true,
                          builder: (context) => Consumer(builder: (context, ref, _) {
                            final saved = ref.watch(askodoxSavedOptionsProvider);
                            return SafeArea(
                              child: ListView(shrinkWrap: true, children: [
                                for (final m in saved)
                                  ListTile(
                                    title: Text(m.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                                    subtitle: Text([
                                      if (m.price != null) '₹${m.price!.toStringAsFixed(0)}',
                                      if (m.locationLabel?.trim().isNotEmpty == true) m.locationLabel!,
                                      if (m.sourceName?.trim().isNotEmpty == true) m.sourceName!,
                                    ].join(' · ')),
                                    onTap: () {
                                      final uri = Uri.tryParse(m.destinationUrl ?? '') ?? askodoxDirectionsUri(m);
                                      if (uri != null) {
                                        askodoxOpenOutside(context, uri, source: AskodoxOutSource.resultCard);
                                      }
                                    },
                                    trailing: IconButton(tooltip: askodoxIconTip(Icons.delete_outline_rounded), 
                                      icon: const Icon(Icons.delete_outline_rounded),
                                      onPressed: () => ref.read(askodoxSavedOptionsProvider.notifier).toggle(m),
                                    ),
                                  ),
                              ]),
                            );
                          }),
                        ))),
          ]),
      // Owner 2026-11-19: no duplicates -- shop shortcuts live in the Shopping tab (order by code, shops I follow),
      // My business in the ☰ menu, payment accounts + alerts in the Money tab. This page keeps the person's own things.
      // Personal Finance: the Personal Tax Assistant (existing /intel/* screens) + the person's money records.
      if (askodoxPhase2)
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-finance'),
          grid: true,
          title: t('Personal Finance', 'Personal Finance (నా డబ్బు)'),
          icon: Icons.account_balance_outlined,
          children: [
            row('profile-tax-assistant', 'me', Icons.account_balance_outlined, 'Personal Tax Assistant',
                'Personal Tax Assistant', 'Income tax (new vs old) and GST estimates.',
                'ఇన్‌కమ్ ట్యాక్స్ (కొత్త, పాత), GST అంచనాలు.', () => context.push('/intel/tax'), route: '/intel/tax',
                words: ['tax', 'income tax', 'itr', 'gst', 'పన్ను', 'ట్యాక్స్']),
            row('profile-personal-finance', 'me', Icons.wallet_outlined, 'All money tools', 'డబ్బు టూల్స్ అన్నీ',
                'Tax, GST, smart tricks, scam checks, payment methods.', 'ట్యాక్స్, GST, స్మార్ట్ ట్రిక్స్, మోసాల చెక్‌లు, పేమెంట్ పద్ధతులు.',
                () => context.push('/me/finance'), route: '/me/finance', words: ['finance', 'money', 'fraud', 'scam', 'డబ్బు', 'మోసం']),
            row('profile-shop-advances', 'me', Icons.savings_outlined, 'Shop advances', 'షాప్ అడ్వాన్సులు',
                'Approve what a shop recorded for you.', 'షాప్ రాసినవి చూసి ఒప్పుకోండి.',
                () => context.push('/me/shop-advances'), route: '/me/shop-advances', words: ['advance', 'approve', 'money', 'డబ్బు', 'ఆమోదం']),
          ]),
      // Phase 1 = one role (a customer): no role chips, role editor or opportunities.
      if (askodoxPhase2)
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-roles'),
          mascot: AskodoxMascotRole.entro,
          grid: true,
          title: t('Roles & Opportunities', 'పాత్రలు & అవకాశాలు'),
          icon: Icons.badge_outlined,
          children: [
            if (!signedIn)
            (Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Builder(builder: (context) {
                          // Held roles are edited here only; the conversation
                          // moves the ACTIVE role, highlighted below.
                          final roles = ref.watch(askodoxRoleProvider);
                          return Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                for (final role in {
                                  ...askodoxProfileRoles,
                                  roles.active,
                                })
                                  FilterChip(
                                      key: ValueKey('profileRole-${role.name}'),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      labelStyle: const TextStyle(fontSize: 12.5),
                                      padding: const EdgeInsets.symmetric(horizontal: 2),
                                      selected: roles.owned.contains(role),
                                      side: role == roles.active
                                          ? BorderSide(
                                              color: AskodoxLook.adapt(const Color(0xFF0F5E63)), width: 2)
                                          : null,
                                      avatar: role == roles.active
                                          ? Icon(Icons.bolt_rounded,
                                              size: 18, color: AskodoxLook.adapt(const Color(0xFF0F5E63)))
                                          : null,
                                      label: Text(role == roles.active
                                          ? '${askodoxUserRoleLabel(role, telugu: _te)} · ${t('Active now', 'ఇప్పుడు యాక్టివ్')}'
                                          : askodoxUserRoleLabel(role, telugu: _te)),
                                      onSelected: (value) {
                                        ref.read(askodoxRoleProvider.notifier).toggleOwned(role, value);
                                        // Held roles are part of the one stored profile.
                                        if (ref.read(authSessionProvider).user != null) {
                                          final held = ref.read(askodoxRoleProvider).owned.map((r) => r.name).toList()
                                            ..sort();
                                          ref.read(askodoxUserProfileProvider.notifier).save({'roles': held});
                                        }
                                      }),
                              ]);
                        }),
                        const SizedBox(height: 4),
                        // The ACTIVE role changes only when the person picks it
                        // here (or confirms a switch in chat) -- never silently.
                        Builder(builder: (context) {
                          final roles = ref.watch(askodoxRoleProvider);
                          final held = [for (final r in AskodoxUserRole.values) if (roles.owned.contains(r)) r];
                          if (held.length < 2) return const SizedBox.shrink();
                          return Row(children: [
                            Text(t('Acting as', 'ఇప్పుడు ఈ పాత్రలో'),
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButton<AskodoxUserRole>(
                                key: const Key('askodoxActiveRolePicker'),
                                isExpanded: true,
                                value: held.contains(roles.active) ? roles.active : held.first,
                                items: [
                                  for (final r in held)
                                    DropdownMenuItem(value: r, child: Text(askodoxUserRoleLabel(r, telugu: _te))),
                                ],
                                onChanged: (role) {
                                  if (role == null || role == roles.active) return;
                                  ref.read(askodoxRoleProvider.notifier).setActive(role);
                                  if (ref.read(authSessionProvider).user != null) {
                                    ref.read(askodoxUserProfileProvider.notifier).save({'active_role': role.name});
                                  }
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    key: const Key('askodoxActiveRoleChanged'),
                                    content: Text(askodoxRoleChangedMessage(roles.active, role, telugu: _te)),
                                  ));
                                },
                              ),
                            ),
                          ]);
                        }),
                      ]))),
            if (signedIn)
              AskodoxNavRow(
                  key: const Key('askodoxProfileEditRoles'),
                  icon: Icons.manage_accounts_outlined,
                  title: t('My roles & their details', 'నా పాత్రలు & వాటి వివరాలు'),
                  subtitle: t('Choose roles once; each adds its own box.', 'పాత్రలు ఒక్కసారే ఎంచుకోండి; ప్రతి దానికి బాక్స్ వస్తుంది.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    final profile = ref.read(askodoxUserProfileProvider).valueOrNull;
                    if (profile != null) askodoxOpenProfileEditor(context, ref, profile, telugu: te, section: 'roles');
                  }),
            row('askodoxMyRolesEntry', 'me', Icons.badge_outlined, 'My roles', 'నా పాత్రలు', 'What each role adds.',
                'ప్రతి పాత్ర విభాగాలు.', () => context.push('/profile/roles'), route: '/profile/roles',
                guide: 'screen_roles', key: const Key('askodoxMyRolesEntry'), words: ['role', 'పాత్ర']),
            row('profile-opportunities', 'me', Icons.trending_up_rounded, 'Opportunities near you', 'మీ దగ్గరి అవకాశాలు',
                'What nearby customers ask for.', 'దగ్గరి కస్టమర్లు అడుగుతున్నవి.', () => context.push('/opportunities'), route: '/opportunities',
                guide: 'screen_opportunities', words: ['demand', 'customers', 'అవకాశాలు']),
            if (owned.contains(AskodoxUserRole.deliveryPartner))
              row('askodoxProfileDeliveryOpportunities', 'me', Icons.delivery_dining_rounded, 'Delivery & ride partner',
                  'డెలివరీ & రైడ్ పార్ట్‌నర్', 'Go online and accept nearby requests.',
                  'ఆన్‌లైన్‌కి వెళ్ళి దగ్గరి రిక్వెస్ట్‌లు తీసుకోండి.', () => context.push('/mobility?tab=3'), route: '/mobility?tab=3',
                  guide: 'screen_partner', key: const Key('askodoxProfileDeliveryOpportunities'), words: ['partner', 'driver']),
          ]),
    ];

    // ---- వ్యాపారం (business) -- Phase 2 only. Built only then, so its rows never reach the search index.
    final businessSections = !askodoxPhase2 ? const <Widget>[] : <Widget>[
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-business'),
          mascot: AskodoxMascotRole.bizzo,
          grid: true,
          title: t('My Business', 'నా వ్యాపారం'),
          icon: Icons.storefront_rounded,
          children: [
            row('profile-business-center', 'business', Icons.insights_rounded, 'Business dashboard', 'వ్యాపార డాష్‌బోర్డ్',
                'Bills (POS), requests, new demand.', 'బిల్లులు (POS), రిక్వెస్ట్‌లు, కొత్త డిమాండ్.',
                () => context.push('/business'), route: '/business',
                guide: 'screen_business', words: ['pos', 'bill', 'shop', 'billing', 'బిల్లు', 'షాప్', 'వ్యాపారం']),
            row('profile-my-listings', 'business', Icons.inventory_2_outlined, 'My listings & catalog', 'నా లిస్టింగ్‌లు & కేటలాగ్',
                'What buyers can find from you.', 'కొనేవాళ్ళకు కనిపించేవి.', () => context.push('/listings/mine'), route: '/listings/mine',
                guide: 'screen_listings', words: ['listing', 'products', 'catalog', 'sell', 'అమ్మ', 'లిస్టింగ్']),
            row('profile-payment-methods', 'business', Icons.account_balance_wallet_outlined, 'My payment methods',
                'నా పేమెంట్ పద్ధతులు', 'Your own UPI QR / bank — buyers pay you directly.',
                'మీ UPI QR / బ్యాంక్ — కొనేవారు నేరుగా మీకే కడతారు.', () => context.push('/me/payment-methods'), route: '/me/payment-methods',
                words: ['upi', 'qr', 'bank', 'payment', 'phonepe', 'gpay', 'paytm', 'పేమెంట్', 'బ్యాంక్']),
            row('profile-enquiries', 'business', Icons.mark_email_unread_outlined, 'Customer enquiries', 'కస్టమర్ ఎంక్వైరీలు',
                'Accept or decline; contact shared only after you accept.', 'ఒప్పుకున్నాకే కాంటాక్ట్ షేర్ అవుతుంది.',
                () => context.push('/orders/incoming'), route: '/orders/incoming', guide: 'screen_enquiries', words: ['orders', 'enquiry', 'ఆర్డర్']),
            row('profile-promotions', 'business', Icons.local_offer_outlined, 'Offers & promotions', 'ఆఫర్లు & ప్రమోషన్లు',
                'Create discounts customers see.', 'కస్టమర్లకు కనిపించే తగ్గింపులు.', () => context.push('/business/promotions'), route: '/business/promotions',
                guide: 'screen_promotions', words: ['offer', 'discount', 'ఆఫర్', 'తగ్గింపు']),
            row('profile-automation', 'business', Icons.bolt_rounded, 'Auto-replies', 'ఆటో-రిప్లైలు',
                'Answers sent for you when you are busy.', 'మీరు బిజీగా ఉన్నప్పుడు పంపే జవాబులు.',
                () => context.push('/business/automation'), route: '/business/automation', guide: 'screen_automation', words: ['reply', 'automatic', 'జవాబు']),
          ]),
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-studio'),
          mascot: AskodoxMascotRole.studio,
          grid: true,
          title: t('My Studio', 'నా స్టూడియో'),
          icon: Icons.video_library_outlined,
          children: [
            row('profile-native-video', 'business', Icons.ondemand_video_rounded, 'My videos', 'నా వీడియోలు',
                'Upload, preview and publish after review.', 'అప్‌లోడ్, ప్రివ్యూ, రివ్యూ తర్వాత పబ్లిష్.',
                () => context.push('/videos/native'), route: '/videos/native', guide: 'screen_videos', words: ['video', 'upload', 'వీడియో']),
            row('profile-creations', 'business', Icons.auto_awesome_outlined, 'My creations', 'నా క్రియేషన్స్',
                'AI writing drafts from your own facts.', 'మీ వివరాలతో AI డ్రాఫ్ట్‌లు.', () => context.push('/business/creations'), route: '/business/creations',
                guide: 'screen_creations', words: ['ai', 'write', 'post', 'క్రియేషన్']),
          ]),
    ];

    // ---- సెట్టింగ్స్ (settings): account, preferences, privacy, help, app, sign out
    final settingsSections = <Widget>[
      if (signedIn && (askodoxPhase2 || !widget.alone))
        AskodoxNavSection(
            key: const Key('askodoxProfileSection-account'),
            mascot: AskodoxMascotRole.entro,
            grid: true,
            title: askodoxShownNow('profile-plans') ? t('Account & plans', 'ఖాతా & ప్లాన్లు') : t('Account', 'ఖాతా'),
            icon: Icons.verified_user_outlined,
            children: [
              if (askodoxShownNow('profile-verification'))
              row('profile-verification', 'settings', Icons.verified_user_outlined, 'Verification (KYC)', 'వెరిఫికేషన్ (KYC)',
                  'Verified sellers get more trust.', 'వెరిఫై అయినవారికి ఎక్కువ నమ్మకం.', () => context.push('/verification'), route: '/verification',
                  guide: 'screen_kyc', words: ['kyc', 'verify', 'సరిచూశాం']),
              if (askodoxShownNow('profile-plans'))
              row('profile-plans', 'settings', Icons.workspace_premium_outlined, 'Plans & subscription', 'ప్లాన్లు & సబ్‌స్క్రిప్షన్',
                  'Your plan and what each plan adds.', 'మీ ప్లాన్, ప్రతి ప్లాన్‌లో ఏముంది.', () => context.push('/plans'), route: '/plans',
                  guide: 'screen_plans', words: ['plan', 'subscription', 'ప్లాన్']),
              row('profile-ai-credits', 'settings', Icons.bolt_outlined, 'AI Credits', 'AI క్రెడిట్స్',
                  'Balance, recharge and what each AI use costs.', 'బ్యాలెన్స్, రీఛార్జ్, ఒక్కో AI వాడకానికి ఎంత.',
                  () => context.push('/me/ai-credits'), route: '/me/ai-credits',
                  words: ['credits', 'recharge', 'balance', 'wallet', 'రీఛార్జ్', 'క్రెడిట్స్']),
              if (askodoxShownNow('profile-buyer-agent'))
              row('profile-buyer-agent', 'settings', Icons.smart_toy_outlined, 'My buyer agent', 'నా బయ్యర్ ఏజెంట్',
                  'What waits for you: shop advances, payment methods.', 'మీ కోసం ఆగినవి: షాప్ అడ్వాన్స్‌లు, పేమెంట్ పద్ధతులు.',
                  () => context.push('/me/agent'), route: '/me/agent', words: ['agent', 'assistant', 'pending', 'ఏజెంట్']),
              // Travel Radio is Phase 2 only (owner 2026-11-09): hidden from the Phase 1 Profile.
              if (askodoxShownNow('profile-radio'))
              row('profile-radio', 'settings', Icons.radio_outlined, 'Travel Radio', 'ట్రావెల్ రేడియో',
                  'Hear about places on your route.', 'మీ దారిలోని ప్రాంతాల గురించి వినండి.', () => context.push('/radio'), route: '/radio',
                  guide: 'screen_radio', words: ['radio', 'రేడియో']),
            ]),
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-settings'),
          grid: true,
          title: t('Settings & Privacy', 'సెట్టింగ్స్ & ప్రైవసీ'),
          icon: Icons.settings_outlined,
          children: [
            if (!widget.alone) row('profile-location', 'settings', Icons.location_on_outlined, 'Location', 'లొకేషన్', '', '',
                () => context.push('/location'), route: '/location', guide: 'screen_location', subtitle: locationLabel, words: ['place', 'city', 'ఊరు', 'ప్రాంతం']),
            SwitchListTile(
              key: const Key('askodoxVoiceModeSwitch'),
              dense: true,
              secondary: Icon(Icons.graphic_eq_rounded, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
              title: Text(t('Always speak replies', 'ప్రతి జవాబు వాయిస్‌లో'), style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(t('Off: replies follow how you ask -- typed gets text, mic gets voice. On: every reply is spoken.',
                  'ఆఫ్: మీరు ఎలా అడిగితే అలా -- టైప్ చేస్తే టెక్స్ట్, మైక్‌లో అడిగితే వాయిస్. ఆన్: ప్రతి జవాబు వినిపిస్తుంది.')),
              value: ref.watch(askodoxVoiceModeProvider),
              onChanged: (on) => ref.read(askodoxVoiceModeProvider.notifier).set(on),
            ),
            // Staff only: record what happens during a phone test (screens,
            // replies, which voice played, guide speech, errors) so it can be
            // read back without screenshots. Switches itself off after 7 days.
            if (ref.watch(askodoxTestModeProvider).allowed)
              SwitchListTile(
                key: const Key('askodoxTestModeSwitch'),
                dense: true,
                secondary: Icon(Icons.bug_report_outlined, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                title: Text(t('Test Mode (staff)', 'Test Mode (staff)'), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(t('Records this phone\'s screens, replies, voice and errors for the team. Turns off by itself in 7 days.',
                    'ఈ ఫోన్‌లో స్క్రీన్లు, జవాబులు, వాయిస్, తప్పులు టీమ్ కోసం రికార్డ్ అవుతాయి. 7 రోజుల్లో దానంతట అదే ఆఫ్ అవుతుంది.')),
                value: ref.watch(askodoxTestModeProvider).enabled,
                onChanged: (on) => ref.read(askodoxTestModeProvider.notifier).setEnabled(on),
              ),
            // Voice test guide (owner 2026-12-05): the test sheet read aloud on the real screens. Staff + testers only.
            if (ref.watch(askodoxTestModeProvider).allowed)
              row('askodoxTestGuideEntry', 'settings', Icons.record_voice_over_outlined, 'Voice test guide',
                  'వాయిస్ టెస్ట్ గైడ్', 'Tests read aloud step by step; notes saved by voice.',
                  'టెస్టులు స్టెప్ బై స్టెప్ చదివి చెబుతుంది; తప్పులు మాటతోనే నోట్ అవుతాయి.', () => context.push('/test-guide'),
                  route: '/test-guide', key: const Key('askodoxTestGuideEntry'), words: ['test', 'టెస్ట్', 'tester']),
            if (!widget.alone) row('profile-notifications', 'settings', Icons.notifications_none_rounded, 'Notifications', 'నోటిఫికేషన్స్',
                'Choose what you are told about.', 'ఏ విషయాలు తెలియజేయాలో ఎంచుకోండి.', () => context.push('/settings/notifications'), route: '/settings/notifications',
                guide: 'screen_notifications', words: ['notification', 'alerts', 'నోటిఫికేషన్']),
            if (signedIn)
              row('askodoxProfileMemoryEntry', 'settings', Icons.psychology_alt_outlined, 'Memory & personalization',
                  'మెమరీ & వ్యక్తిగతీకరణ', 'Private; you can correct, delete or switch it off.', 'ప్రైవేట్; సరిచేయండి, తొలగించండి లేదా ఆఫ్ చేయండి.',
                  () => context.push('/profile/memory'), route: '/profile/memory',
                  guide: 'screen_memory', key: const Key('askodoxProfileMemoryEntry'), words: ['memory', 'history', 'మెమరీ', 'చరిత్ర']),
            row('profile-privacy', 'settings', Icons.privacy_tip_outlined, 'Privacy & data', 'గోప్యత & డేటా',
                'See, download or delete your data.', 'మీ డేటా చూడండి, డౌన్‌లోడ్ లేదా తొలగించండి.', () => context.push('/privacy'), route: '/privacy',
                guide: 'screen_privacy', words: ['privacy', 'delete', 'data', 'గోప్యత']),
          ]),
    ];

    // ---- Work tools (owner 2026-11-19): the tools a shop runs on, one row each; they open the existing screens.
    final toolsSections = <Widget>[
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-worktools'),
          title: t('Work tools', 'పని టూల్స్'),
          icon: Icons.handyman_outlined,
          children: [
            row('profile-pos', 'me', Icons.point_of_sale_rounded, 'POS, billing, GST & stock', 'POS, బిల్లింగ్, GST & స్టాక్',
                'Counter bills, invoices, purchases, staff, printer.', 'కౌంటర్ బిల్లులు, ఇన్‌వాయిస్, కొనుగోళ్లు, స్టాఫ్, ప్రింటర్.',
                () => context.push('/pos'), route: '/pos', words: ['pos', 'bill', 'gst', 'stock', 'invoice', 'బిల్', 'స్టాక్']),
            row('profile-crm', 'me', Icons.people_alt_outlined, 'Customers & leads', 'కస్టమర్లు & లీడ్స్',
                'Customers, quotations, follow-ups, dues.', 'కస్టమర్లు, కొటేషన్లు, ఫాలో-అప్‌లు, బాకీలు.',
                () => context.push('/crm'), route: '/crm', words: ['crm', 'customer', 'lead', 'కస్టమర్']),
          ]),
    ];

    // ---- Help & app (Settings view; the in-app update button only in a flagged tester build)
    final helpSections = <Widget>[
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-help'),
          mascot: AskodoxMascotRole.suppo,
          grid: askodoxPhase2,
          title: t('Help & Support', 'సహాయం & సపోర్ట్'),
          icon: Icons.support_agent_rounded,
          children: [
            (AskodoxNavRow(
                  key: const ValueKey('profile-help'),
                  icon: Icons.support_agent_rounded,
                  title: t('Help', 'సహాయం'),
                  subtitle: t('Ask ASKODOX; it connects you to Customer Care if needed.',
                      'ASKODOX ని అడగండి; అవసరమైతే కస్టమర్ కేర్‌కు కలుపుతుంది.'),
                  // Conversation first -> a guide on the real screen -> a
                  // human (Customer Care) when needed.
                  onTap: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        showDragHandle: true,
                        builder: (sheet) => SafeArea(
                          child: SingleChildScrollView(
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              ListTile(
                                key: const ValueKey('help-ask'),
                                leading: const Icon(Icons.chat_bubble_outline_rounded),
                                title: Text(t('Ask ASKODOX', 'ASKODOX ని అడగండి')),
                                onTap: () {
                                  Navigator.pop(sheet);
                                  ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(
                                      t('I need help with ASKODOX', 'నాకు ASKODOX తో సహాయం కావాలి'));
                                  context.go('/');
                                },
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                                child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(t('Show me how (on the real screen)', 'ఎలాగో చూపించు (అసలు స్క్రీన్‌పై)'),
                                        style: const TextStyle(fontWeight: FontWeight.w800))),
                              ),
                              AskodoxGuideList(te: te, onStarted: () => Navigator.pop(sheet)),
                              ListTile(
                                key: const ValueKey('help-support'),
                                leading: const Icon(Icons.support_agent_rounded),
                                title: Text(t('Talk to Customer Care', 'కస్టమర్ కేర్‌తో మాట్లాడండి')),
                                onTap: () {
                                  Navigator.pop(sheet);
                                  ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(
                                      t('I want to talk to Customer Care', 'నేను కస్టమర్ కేర్‌తో మాట్లాడాలి'));
                                  context.go('/');
                                },
                              ),
                            ]),
                          ),
                        ),
                      ))),
            row('profile-feedback', 'settings', Icons.bug_report_outlined, 'Report a problem / Send feedback',
                'సమస్య చెప్పండి / ఫీడ్‌బ్యాక్ పంపండి', '', '', () => context.push(askodoxOneSetupOn ? '/me/ideas' : '/beta-feedback'), route: askodoxOneSetupOn ? '/me/ideas' : '/beta-feedback',
                guide: 'screen_feedback',
                words: ['problem', 'bug', 'feedback', 'సమస్య'],
                subtitle: early.active
                    ? (early.freeTrial
                        ? '${early.label} · ${t('free while in testing', 'టెస్టింగ్ సమయంలో ఉచితం')}'
                        : early.label)
                    : t('Tell us what went wrong.', 'ఏం తప్పు జరిగిందో చెప్పండి.')),
            // Play User Data policy: the privacy policy is one tap away inside the app (owner 2026-11-10).
            row('profile-privacy-policy', 'settings', Icons.policy_outlined, 'Privacy policy & terms',
                'ప్రైవసీ పాలసీ & నిబంధనలు', 'What ASKODOX keeps, why, and your rights.',
                'ASKODOX ఏమి దాస్తుంది, ఎందుకు, మీ హక్కులు.',
                () => launchUrl(Uri.parse('https://askodox.com/privacy/'), mode: LaunchMode.externalApplication),
                words: ['privacy', 'policy', 'terms', 'గోప్యత', 'నిబంధనలు']),
            if (askodoxShowStaffTile && ref.watch(askodoxIsStaffProvider).valueOrNull == true) (ListTile(
                    key: const ValueKey('profile-staff-workspace'),
                    leading: const Icon(Icons.badge_outlined),
                    title: Text(t('Staff Workspace', 'స్టాఫ్ వర్క్‌స్పేస్')),
                    subtitle: Text(t('Add products, links, offers; tasks and support.',
                        'ప్రొడక్ట్స్, లింకులు, ఆఫర్లు; టాస్కులు, సపోర్ట్.')),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: () async {
                      if (!await openStaffWorkspace(context, ref) && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(t('Could not open the Staff Workspace. Check the connection.',
                                askodoxTalk('స్టాఫ్ వర్క్‌స్పేస్ తెరవలేకపోయాం. కనెక్షన్ చూడండి.')))));
                      }
                    })),
          ]),
      if (askodoxShowInAppUpdate)
      AskodoxNavSection(
          key: const Key('askodoxProfileSection-app'),
          title: t('App', 'యాప్'),
          icon: Icons.system_update_alt_rounded,
          children: [
            (Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Icon(Icons.system_update_alt_rounded,
                              color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text(t('App Update', 'యాప్ అప్‌డేట్'),
                                  style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900)))
                        ]),
                        const SizedBox(height: 8),
                        Text(t(
                            'Check and install the latest signed ASKODOX build without reinstalling manually.',
                            'మళ్ళీ మొదటి నుంచి ఇన్‌స్టాల్ చేయకుండానే కొత్త ASKODOX వెర్షన్ చూసి వేసుకోండి.')),
                        if (_message != null) ...[
                          const SizedBox(height: 10),
                          Text(_message!)
                        ],
                        if (_installing) ...[
                          const SizedBox(height: 10),
                          LinearProgressIndicator(value: _progress)
                        ],
                        const SizedBox(height: 12),
                        if (_update == null)
                          FilledButton.icon(
                              onPressed: _checking ? null : _checkUpdate,
                              icon: _checking
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(Icons.refresh_rounded),
                              label: Text(
                                  t('Check for Update', 'అప్‌డేట్ చెక్ చేయండి')))
                        else
                          FilledButton.icon(
                              onPressed: _installing ? null : _install,
                              icon: const Icon(Icons.download_rounded),
                              label: Text(t('Download & Install',
                                  'డౌన్‌లోడ్ & ఇన్‌స్టాల్'))),
                      ]))),
            if (askodoxDiagnosticsAllowed)
              AskodoxNavRow(
                  key: const Key('askodoxDeveloperDiagnosticsEntry'),
                  icon: Icons.developer_mode_rounded,
                  title: t('Developer Diagnostics', 'డెవలపర్ డయాగ్నస్టిక్స్'),
                  subtitle: t('FCM token and Installation ID (development builds only).',
                      'FCM టోకెన్, ఇన్‌స్టాలేషన్ ID (డెవలప్‌మెంట్ బిల్డ్‌లలో మాత్రమే).'),
                  onTap: () => context.push('/settings/diagnostics')),
            // Sign out: always the LAST item of Profile (same flow as the side menu's Logout).
            if (signedIn) Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: OutlinedButton.icon(
                key: const Key('askodoxProfileSignOut'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: AskodoxLook.adapt(const Color(0xFFCF3117)),
                    side: BorderSide(color: AskodoxLook.adapt(const Color(0xFFCF3117))),
                    minimumSize: const Size.fromHeight(48)),
                icon: const Icon(Icons.logout_rounded),
                label: Text(t('Sign out', 'సైన్ అవుట్'), style: const TextStyle(fontWeight: FontWeight.w800)),
                onPressed: () async {
                  if (await askodoxConfirmSignOut(context, te: te) && context.mounted) {
                    await askodoxSignOut(ref, restartFrom: context);
                  }
                },
              ),
            ),
          ]),
    ];

    // Owner 2026-11-19: Tools = work tools only (POS / GST / stock, customers). Help, report a problem and the
    // privacy policy live in Settings; saying "help" / "సహాయం" finds them there.
    entries.add(_ProfileEntry('profile-help', 'settings', Icons.support_agent_rounded, 'Help & Customer Care',
        'సహాయం & కస్టమర్ కేర్', const ['help', 'support', 'care', 'సహాయం', 'కస్టమర్'],
        () => setState(() => _tab = 'settings')));
    // A running walkthrough whose next button sits in another tab: open that tab.
    final guide = ref.watch(askodoxGuideProvider);
    if (guide != null && !guide.done) {
      final target = guide.step.target;
      final hit = entries.where((e) => e.id == target).firstOrNull;
      if (hit != null && hit.tab != _tab) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _tab = hit.tab);
        });
      }
    }

    final query = _query.trim();
    final results = query.isEmpty ? const <_ProfileEntry>[] : entries.where((e) => _matches(e, query)).toList();
    final recent = [for (final id in _recent) ...entries.where((e) => e.id == id)];

    Widget tabButton(Key key, String id, String label, IconData icon) {
      final on = _tab == id;
      return Expanded(
        child: Material(
          color: on ? AskodoxLook.sheet : Colors.transparent,
          elevation: on ? 1 : 0,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _tab = id),
            child: SizedBox(
              height: 44,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 18, color: on ? AskodoxLook.adapt(const Color(0xFF0F5E63)) : AskodoxLook.adapt(const Color(0xFF57432F))),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight: on ? FontWeight.w900 : FontWeight.w600,
                          color: on ? AskodoxLook.adapt(const Color(0xFF2B1A0B)) : AskodoxLook.adapt(const Color(0xFF4E3C2A)))),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    final view = ref.watch(askodoxProfileViewProvider);
    final List<Widget> shown;
    if (askodoxPhase2) {
      shown = switch (view) {
        'business' => businessSections,
        'settings' => [...settingsSections, ...helpSections],
        _ => meSections,
      };
    } else if (view == 'settings') {
      shown = [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(children: [
            IconButton(
              key: const Key('askodoxProfileSettingsBack'),
              tooltip: t('Back to Profile', 'ప్రొఫైల్‌కు'),
              onPressed: () => setState(() => _tab = 'me'),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            Text(t('Settings', 'సెట్టింగ్స్'),
                key: const Key('askodoxProfileSettingsTitle'),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AskodoxLook.adapt(const Color(0xFF2B1A0B)))),
          ]),
        ),
        ...settingsSections,
        ...helpSections,
      ];
    } else {
      shown = [...meSections, ...toolsSections];
    }

    if (widget.alone) {
      return Scaffold(
        key: const Key('askodoxAccountPage'),
        appBar: AskodoxAppBar(
            leading: const AskodoxBackArrow(),
            title: Text(askodoxWords(te, 'ఖాతా & ప్రైవసీ', 'Account & privacy'))),
        body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          // Owner 2026-12-22 ("keep only what is needed"): voice replies, memory, my data. The staff test tools are on
          // /test-guide (tap the patch number in Settings).
          SwitchListTile(
            key: const Key('askodoxVoiceModeSwitch'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            secondary: Icon(Icons.graphic_eq_rounded, color: AskodoxLook.accentText),
            title: Text(askodoxWords(te, 'ప్రతి జవాబు వాయిస్‌లో', 'Always say replies aloud')),
            value: ref.watch(askodoxVoiceModeProvider),
            onChanged: (on) => ref.read(askodoxVoiceModeProvider.notifier).set(on),
          ),
          if (signedIn)
            ListTile(
              key: const Key('askodoxProfileMemoryEntry'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Icon(Icons.psychology_alt_outlined, color: AskodoxLook.accentText),
              title: Text(askodoxWords(te, 'మెమరీ', 'Memory')),
              subtitle: Text(askodoxWords(te, 'మీ గురించి గుర్తున్నవి చూడండి, తొలగించండి', 'See and delete what is remembered about you')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/profile/memory'),
            ),
          ListTile(
            key: const ValueKey('profile-privacy'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: Icon(Icons.privacy_tip_outlined, color: AskodoxLook.accentText),
            title: Text(askodoxWords(te, 'నా డేటా', 'My data')),
            subtitle: Text(askodoxWords(te, 'చూడండి, డౌన్‌లోడ్ చేయండి, ఖాతా తొలగించండి', 'See, download, delete my account')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/privacy'),
          ),
          Divider(color: AskodoxLook.line),
          for (final (id, icon, en, tel, url) in askodoxCompanyLinks)
            if (id != 'contact')
              ListTile(
                key: ValueKey('askodoxAccount-$id'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(icon, color: AskodoxLook.accentText),
                title: Text(askodoxWords(te, tel, en)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => unawaited(askodoxRunMenuChoice(context, ref, url, te: te)),
              ),
        ]),
      );
    }

    return Scaffold(
      backgroundColor: AskodoxLook.page,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // The user's own stored profile (photo, name, mobile, address, language, roles, business).
          AskodoxProfileHeader(telugu: te),
          // Owner 2026-12-19: light / dark / same as phone (the same row as in the ☰ menu).
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: AskodoxThemeRow(te: te, color: AskodoxLook.accentText),
          ),
          if (askodoxGuideButtonOn)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('askodoxProfileGuide'),
                icon: Icon(Icons.face_retouching_natural, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                label: Text(t('Guide: fill my profile', 'గైడ్: నా ప్రొఫైల్ నింపడం'),
                    style: TextStyle(color: AskodoxLook.adapt(const Color(0xFF0F5E63)), fontWeight: FontWeight.w800)),
                onPressed: () {
                  final flow = askodoxGuideById('screen_profile_details');
                  if (flow != null) ref.read(askodoxGuideProvider.notifier).start(flow);
                },
              ),
            ),
          ),
          // Talk or type: "what do you want?" -- finds the right row; one spoken match opens it.
          Container(
            key: const Key('askodoxProfileAsk'),
            padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
            decoration: BoxDecoration(
                color: AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: AskodoxLook.adapt(const Color(0xFFEBD9BF)))),
            child: Row(children: [
              Icon(Icons.search_rounded, color: AskodoxLook.adapt(const Color(0xFF57432F))),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('askodoxProfileSearch'),
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    hintText: askodoxPhase2
                        ? t('What do you need? e.g. notifications, my shop', 'ఏది కావాలి? ఉదా: నోటిఫికేషన్లు, నా షాప్')
                        : t('Search settings, tools, help', 'సెట్టింగ్స్, టూల్స్, సహాయం వెతకండి'),
                  ),
                ),
              ),
              if (_query.isNotEmpty)
                IconButton(
                  tooltip: t('Clear', 'తుడిచేయి'),
                  onPressed: () => setState(() {
                    _search.clear();
                    _query = '';
                  }),
                  icon: const Icon(Icons.close_rounded),
                ),
              AskodoxQuestionMic(
                lang: te ? 'te' : 'en',
                onText: (text) {
                  _search.text = text;
                  final found = entries.where((e) => _matches(e, text)).toList();
                  if (found.length == 1) {
                    // Said clearly: open it at once.
                    setState(() => _query = '');
                    _search.clear();
                    _remember(found.single.id);
                    found.single.go();
                  } else {
                    setState(() => _query = text);
                  }
                },
              ),
            ]),
          ),
          if (query.isNotEmpty) ...[
            const SizedBox(height: 10),
            if (results.isEmpty)
              Card(
                key: const Key('askodoxProfileSearchNone'),
                child: ListTile(
                  leading: Icon(Icons.chat_bubble_outline_rounded, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                  title: Text(t('Not in Profile — ask ASKODOX', 'ప్రొఫైల్‌లో లేదు — ASKODOX ని అడగండి')),
                  subtitle: Text('"$query"'),
                  onTap: () {
                    ref.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(query);
                    context.go('/');
                  },
                ),
              )
            else
              AskodoxNavSection(
                key: const Key('askodoxProfileSearchResults'),
                title: t('Found', 'దొరికినవి'),
                icon: Icons.search_rounded,
                children: [
                  for (final e in results)
                    AskodoxNavRow(
                        key: ValueKey('askodoxProfileSearchResult-${e.id}'),
                        icon: e.icon,
                        title: t(e.en, e.te),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () {
                          _remember(e.id);
                          e.go();
                        }),
                ],
              ),
          ] else ...[
            if (recent.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    Text(t('Recent', 'ఇటీవల'),
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AskodoxLook.adapt(const Color(0xFF57432F)))),
                    for (final e in recent)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: ActionChip(
                          key: ValueKey('askodoxProfileRecent-${e.id}'),
                          visualDensity: VisualDensity.compact,
                          avatar: Icon(e.icon, size: 15, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                          label: Text(t(e.en, e.te), style: const TextStyle(fontSize: 12.5)),
                          onPressed: () {
                            _remember(e.id);
                            e.go();
                          },
                        ),
                      ),
                  ]),
                ),
              ),
            const SizedBox(height: 12),
            // Phase 2 has three tabs; Phase 1 shows one clean page (Settings open from the header Menu).
            if (askodoxPhase2)
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFEBD9BF)), borderRadius: BorderRadius.circular(14)),
                child: Row(children: [
                  tabButton(const Key('askodoxProfileTab-me'), 'me', t('Me', 'నేను'), Icons.person_outline_rounded),
                  tabButton(const Key('askodoxProfileTab-business'), 'business', t('Business', 'వ్యాపారం'), Icons.storefront_outlined),
                  tabButton(const Key('askodoxProfileTab-settings'), 'settings', t('Settings', 'సెట్టింగ్స్'), Icons.settings_outlined),
                ]),
              ),
            ...shown,
          ],
        ]),
      ),
    );
  }
}

class _ProfileEntry {
  const _ProfileEntry(this.id, this.tab, this.icon, this.en, this.te, this.words, this.go);
  final String id;
  final String tab;
  final IconData icon;
  final String en;
  final String te;
  final List<String> words;
  final VoidCallback go;
}

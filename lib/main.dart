import 'config/theme/askodox_theme_choice.dart';
import 'features/phone_os/phone_os.dart' show askodoxLiveMicBroken;
import 'core/flags/early_access.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/api/api_client.dart' show askodoxSessionRenewer;
import 'core/auth/app_restart.dart';
import 'core/auth/forget_account.dart';
import 'core/auth/phone_auth.dart' show askodoxPhoneAuthProvider;
import 'core/auth/session_renew.dart';
import 'core/auth/session_token.dart';
import 'core/auth/sign_out.dart';
import 'core/diagnostics/build_error_view.dart';
import 'core/persistence/startup_prefs.dart';
import 'core/share/own_copies.dart';
import 'core/flags/askodox_remote_flags.dart';
import 'core/providers/backend_providers.dart';
import 'core/update/askodox_update_service.dart';
import 'features/companion/companion_performance_panel.dart';
import 'features/analytics/application/analytics_providers.dart';
import 'features/analytics/domain/analytics_models.dart';
import 'core/startup/after_start.dart';
import 'core/startup/startup_hint.dart';
import 'core/net/kept_http.dart';
import 'core/net/net_quality.dart';
import 'core/net/shop_changes_watch.dart';
import 'features/guide_session/guide_reminders.dart';
import 'shared/widgets/chat_pins.dart' show askodoxLiveOrderChip;
import 'features/home/presentation/askodox_primary_home_screen.dart' show askodoxSpeakTypedReplies, askodoxReplyFollowsInput;
import 'services/in_app_assistant_service.dart' show askodoxAutoOpenAppActions;
import 'features/location/application/location_controller.dart' show LocationController;
import 'features/pos/data/payment_history_keep.dart' show askodoxPayAlertsSessionOver;
import 'features/pos/data/pos_payment_alerts.dart'
    show askodoxAutoJoinStaffVoices, askodoxJoinStaffShopVoices, askodoxPaymentAlertsBridgeProvider;
import 'features/pos/data/pos_repository.dart' show askodoxPosRepositoryProvider;
import 'core/navigation/link_door.dart';
import 'core/navigation/top_route.dart' show askodoxTopRoute;
import 'core/ui/ui_switches.dart';
import 'config/router/app_router.dart' show appRouterProvider;
import 'features/business_story/about_you_interview.dart';
import 'features/signup_interview/interview_logic.dart' show askodoxInterviewSpeaks, askodoxSignupInterviewOn;
import 'features/money_home/pay_voice_first_logic.dart' show askodoxPayVoiceFirstOn, askodoxPayVoiceFirstSpeaks;
import 'features/guide/eye_bar.dart' show askodoxEyeWatchOn;
import 'features/home/domain/result_board.dart';
import 'features/camera_live/live_moments.dart' show AskodoxLiveMomentStore;
import 'features/meeting/meeting_logic.dart' show askodoxTidyMeetingAnswers;
import 'features/morning_brief/morning_brief_screen.dart';
import 'features/privacy/domain/app_counts.dart';
import 'features/shops/domain/shop_link_install.dart';
import 'features/vault/vault_screen.dart';
import 'features/yield/closing_alert.dart';
import 'core/security/app_integrity_check.dart';
import 'core/update/patch_status.dart';
import 'core/update/start_guard.dart';
import 'config/theme/askodox_font_loader.dart';
import 'config/theme/askodox_new_look.dart';
import 'core/i18n/app_words.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // A start that never gets to its first page is noticed, told to the server, and after three in a row a plain page opens.
  AskodoxStartGuard(report: AskodoxStartGuard.reportTo(Uri.tryParse(const String.fromEnvironment('API_BASE_URL').trim())))
      .run(_startApp);
}

void _startApp() {
  AskodoxStartupMetrics.markMain();
  AskodoxAfterStart.waits = true; // staff mark, Test Mode, payment wordings: some seconds after Home is drawn
  AskodoxKeptHttp.warms = true; // the mic or the box opens: the connection for the question is made meanwhile
  askodoxAppWordsOn = true; // 2026-12-22: Hindi / Tamil ... screens get their own words from the server
  askodoxLiveOrderChip = true; // running orders sit above the chat by themselves
  askodoxSpeakTypedReplies = true; // owner 2026-11-19: text + voice on every reply
  askodoxReplyFollowsInput = true; // owner 2026-12-02: typed -> text only, spoken -> voice (ElevenLabs costs)
  // Owner 2026-11-26: no guide chip / intro, no mics inside pages, ONE Ask button on every page (one place: ui_switches).
  askodoxApplyOwnerUi();
  // Owner 2026-12-14 (advice 35, "tick tick tick all the time"): the live mic uses the phone's recogniser, which beeps
  // on every round. Mics record the old, silent way until a beep-free recogniser ships in a new Play build.
  askodoxLiveMicBroken = true;
  // owner 2026-12-09: staff (owner) see every page in Early Access; the pages the interview opened for this person.
  // Two small prefs reads; a tapped notification is opened later (app shell, after the session is restored).
  unawaited(Future.wait([askodoxLoadEarlyAccessFull(), askodoxLoadEarlyAccessUnlocked()]));
  askodoxClosingChip = true; // owner 2026-11-27: after his closing time a chip asks to close the stock
  askodoxVaultChip = true; // owner 2026-11-27: a warranty ending within 30 days shows above the chat
  askodoxSignupInterviewOn = true; // owner 2026-12-06: after sign-up, the interview fills Me + My Business
  askodoxPayVoiceFirstOn = true; // owner 2026-12-13: after sign-in the payment voice is set up FIRST, then the interview
  askodoxPayVoiceFirstSpeaks = true; // owner 2026-12-13: each payment voice step is spoken, tap by tap
  askodoxEyeWatchOn = true; // owner 2026-12-07: the eye on every page's bar speaks by itself (errors, empty boxes, new pages)
  askodoxInterviewSpeaks = true; // owner 2026-12-06: every interview question is spoken ("నాకు చదవడం రాదు")
  askodoxAboutYouChip = true; // owner canvas 2026-11-29 (Interview): first run, "tell me about you" above the chat
  askodoxResultsInAnswer = true; // owner 2026-12-02: result cards inside the answer, no board above the chat
  askodoxMorningBriefChip = true; // owner 2026-11-27: "ఈ రోజు N పనులు" above the chat when something waits
  askodoxGuideReminderChip = true; // owner 2026-11-26: setup left / a feature that fits, as a chip above the chat
  askodoxAutoOpenAppActions = true; // owner 2026-11-20: a named screen opens at once, no extra tap
  LocationController.askOnStart = true; // owner 2026-11-20: first open asks Allow, the town names itself
  askodoxAutoJoinStaffVoices = true; // owner 2026-11-20: staff phones hear their shop's payments, no setup
  // A restart scope around the ONE provider container: sign-out rebuilds the
  // app with fresh state (no data of the previous account survives in memory).
  // owner 2026-12-10: show when a Shorebird patch is downloading / ready / in (reads only, never blocks start).
  unawaited(AskodoxPatchWatcher.instance.start());
  runApp(const AskodoxAppRestart(child: AskodoxAppRoot()));
  // Owner 2026-12-19: light / dark / same as phone, read once (never blocks the first screen).
  unawaited(askodoxLoadThemeChoice());
  unawaited(askodoxLoadNewLook()); // owner 2026-12-27: the new look, for the accounts the server named
  // Speed fix 7 (2026-12-11): letters for the 8 scripts not inside the app -- kept ones from disk, the app
  // language's family fetched once if missing (askodox_font_loader.dart). Never blocks the first screen.
  unawaited(_startFontLoader());
  // Pictures of what the live camera caught are kept a week, also when its page is never opened again (2026-12-28).
  Timer(const Duration(seconds: 12), () => unawaited(_tidyPhone()));
}

/// Some seconds after the first page: what only passed through this phone goes (full audit 2026-12-28).
Future<void> _tidyPhone() async {
  final now = DateTime.now();
  await const AskodoxLiveMomentStore().tidy(now);
  await askodoxCleanPassingCopies(build: await const AskodoxUpdateService().installedBuildNumber());
  await askodoxTidyMeetingAnswers(now);
  await askodoxDropLoosePhotos(await SharedPreferences.getInstance(), now: now);
}

Future<void> _startFontLoader() async {
  String? language;
  try {
    language = (await askodoxStartupPrefs()).getString('askodox.locale');
  } catch (_) {}
  await AskodoxFontLoader.instance.start(languageCode: language);
}

/// The app with everything that happens once when it starts (session, first checks). Public so a test can start the WHOLE
/// app the way a phone does.
class AskodoxAppRoot extends ConsumerStatefulWidget {
  const AskodoxAppRoot({super.key});

  @override
  ConsumerState<AskodoxAppRoot> createState() => _AskodoxAppRootState();
}

class _AskodoxAppRootState extends ConsumerState<AskodoxAppRoot> {
  Timer? _sessionTimer;
  // Once per app process (a sign-out restart does not ask again).
  static bool _updateChecked = false;
  bool _sessionChecked = false;
  static bool _linkedShopOpened = false;
  late final AskodoxSessionRenewal _renewal = AskodoxSessionRenewal(
    client: ref.read(apiClientProvider),
    phoneAuth: ref.read(askodoxPhoneAuthProvider),
    currentToken: () => ref.read(authSessionProvider).tokenPlaceholder,
    onToken: _saveRenewedToken,
    onSessionOver: _sessionOver,
  );

  @override
  void initState() {
    super.initState();
    askodoxInstallBuildErrorView(ref.read(appConfigProvider).apiBaseUrl);
    // Owner 2026-12-07: a request answered 401 renews the session silently and is sent once more.
    askodoxSessionRenewer = _renewal.renew;
    // The few services without a provider (voice, photo reading) send this person's sign-in too.
    askodoxSessionTokenOf = _token;
    LocationController.onPlaceSaved = () => unawaited(_appCounts()); // the first place of the month may come later than the start
    // Owner 2026-11-23 (ASKODOX Lite step 2): watch the net; slow / none -> Lite mode by itself.
    final netBase = ref.read(appConfigProvider).apiBaseUrl;
    if (netBase != null && netBase.hasScheme) AskodoxNetQuality.instance.start(askodoxHealthProbe(netBase));
    // Speed fix 5 (owner 2026-12-10): open shop pages refresh the moment the shop changes.
    if (netBase != null && netBase.hasScheme) AskodoxShopWatch.live = true;
    Future.microtask(() async {
      await ref.read(authSessionProvider.notifier).restore();
      await ref.read(analyticsServiceProvider).record(
            AnalyticsEvent(type: AnalyticsEventType.appOpened, occurredAt: DateTime.now()),
          );
      await _restoreOnboardingIdentity();
      // Command Center flags for this app: defaults until they arrive; a
      // failed fetch keeps the cached / default values.
      ref.read(askodoxRemoteFlagsProvider);
      // Shop link phase 2 (owner 2026-11-25): installed from a shop's link -> counted once, that shop opens.
      unawaited(_shopLinkInstall());
      // Owner 2026-12-01: Play Integrity, watch mode (counts genuine / changed copies; blocks nothing).
      unawaited(askodoxReportAppIntegrity(ref.read(apiClientProvider)));
    });

    AskodoxLinkDoor.waiting.addListener(_openLink);
    ref.listenManual(authSessionProvider, (_, __) => unawaited(_openLink()));
    _sessionTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_hasUsableSession()) {
        _sessionTimer?.cancel();
        return;
      }
      await _restoreOnboardingIdentity();
    });

  }

  /// A signed-in user WITH a session token. The stored session restores the
  /// user but not the token (APK 1276: "Sign in required -- no session token
  /// was sent" on selling / listings), so the token is restored here too.
  bool _hasUsableSession() {
    final session = ref.read(authSessionProvider);
    final token = (session.tokenPlaceholder ?? '').trim();
    return session.user != null && token.isNotEmpty && token != 'OTP_VERIFIED';
  }

  String _token() => ref.read(authSessionProvider).tokenPlaceholder ?? '';

  Future<void> _shopLinkInstall() async {
    try {
      final prefs = await askodoxStartupPrefs();
      await askodoxReportShopLinkInstall(ref.read(apiClientProvider), prefs);
      await _openLinkedShop();
    } catch (_) {
      // a count never blocks start-up
    }
    await _appCounts();
  }

  /// Town and way of installing, counted with nobody in them (owner 2026-12-29): only for who is signed in, sent without it.
  Future<void> _appCounts() async {
    if (!mounted || !_hasUsableSession()) return;
    try {
      await askodoxTellAppCounts(ref.read(apiClientProvider), await askodoxStartupPrefs());
    } catch (_) {
      // told at the next start
    }
  }

  /// Opens the shop whose link brought this install: once, and only for a signed-in person.
  Future<void> _openLinkedShop() async {
    if (_linkedShopOpened || !_hasUsableSession()) return;
    try {
      final prefs = await askodoxStartupPrefs();
      final id = await askodoxTakeShopLinkToOpen(prefs);
      if (id == null || !mounted) return;
      _linkedShopOpened = true;
      await Future<void>.delayed(const Duration(milliseconds: 1500)); // Home settles first
      if (!mounted) return;
      if (askodoxTopRoute(ref.read(appRouterProvider)).$1 != '/') {
        // Another page is already open (the payment voice setup speaks): never on top of it. Kept for the next start.
        await prefs.setString(askodoxShopLinkOpenKey, id);
        return;
      }
      askodoxComeAsCustomer(ref);
      unawaited(ref.read(appRouterProvider).push('/order-desk?code=${Uri.encodeQueryComponent(id)}'));
    } catch (_) {}
  }

  bool _linkOpening = false;

  /// A link of ours that was tapped (a shop's link in WhatsApp) opens what it names, as a customer, over Home: at once when the
  /// person is signed in, else when they have signed in.
  Future<void> _openLink() async {
    if (_linkOpening || AskodoxLinkDoor.waiting.value == null || !_hasUsableSession()) return;
    _linkOpening = true;
    try {
      // At a start the saved sign-in builds the pages once more: open only when Home stands still for two looks.
      for (var still = 0; still < 2;) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!mounted || AskodoxLinkDoor.waiting.value == null) return;
        still = askodoxTopRoute(ref.read(appRouterProvider)).$1 == '/' ? still + 1 : 0;
      }
      final to = AskodoxLinkDoor.waiting.value!;
      askodoxComeAsCustomer(ref);
      unawaited(ref.read(appRouterProvider).push(to));
      if (!_routerWatched) {
        _routerWatched = true;
        ref.listenManual(appRouterProvider, (before, _) => _linkAgain(before == null ? '/' : askodoxTopRoute(before).$1));
      }
      _linkOpened = to;
      _linkAt = DateTime.now();
      AskodoxLinkDoor.waiting.value = null;
    } finally {
      _linkOpening = false;
    }
  }

  String? _linkOpened;
  DateTime _linkAt = DateTime(2027);
  bool _routerWatched = false;

  /// The sign-in came back a little later and all pages were made anew, the one the link had opened went with them: once more, unless
  /// they had gone back Home from it ([was] = the page in front before).
  void _linkAgain(String was) {
    final to = _linkOpened;
    _linkOpened = null;
    if (to == null || was == '/' || was.isEmpty || DateTime.now().difference(_linkAt) > const Duration(seconds: 30)) return;
    scheduleMicrotask(() => AskodoxLinkDoor.waiting.value = to);
  }

  /// Home looks once per start whether this phone's payment voice works and whether the introduction was never begun.
  void _askOnHome() {
    AskodoxStartupHint.checkInterview = askodoxSignupInterviewOn;
    AskodoxStartupHint.checkPayVoice = askodoxPayVoiceFirstOn;
  }

  Future<void> _restoreOnboardingIdentity() async {
    if (_hasUsableSession()) {
      // Owner phone 2026-12-09 ("where is the introduction, where is the interview?"): people who signed in before the
      // introduction + interview existed never saw it. Home asks the server once per app start and opens it when this
      // account has not finished (or said 'skip' to) it.
      _askOnHome();
      unawaited(_openLinkedShop());
      await _verifySession(ref.read(authSessionProvider).tokenPlaceholder);
      return;
    }
    final SharedPreferences prefs;
    try {
      prefs = await askodoxStartupPrefs();
    } on AskodoxStorageUnavailable {
      return; // storage unreadable right now: change nothing, never block start-up
    }
    if (prefs.getBool('askodox.onboarding.complete') != true) return;
    AskodoxStartupHint.onboardingComplete = true;
    final mobile = prefs.getString('askodox.profile.mobile')?.trim() ?? '';
    final name = prefs.getString('askodox.profile.name')?.trim() ?? '';
    if (mobile.isEmpty || name.isEmpty) return;
    // Added 2026-09-16 (round 10): the real signed session token saved by
    // onboarding_screen.dart's _finish() after OTP verification -- see
    // AuthController.completeOnboarding for why this replaces the old
    // fabricated 'OTP_VERIFIED' placeholder.
    final token = prefs.getString('askodox.auth.token')?.trim();
    if (ref.read(authSessionProvider).user != null && (token == null || token.isEmpty)) {
      // Nothing better to restore: keep the session; the screens offer
      // "sign in again" when the server rejects it. No retry loop.
      _sessionTimer?.cancel();
      return;
    }
    // Owner 2026-12-27 ("no payment sound on the outside phone"): EVERY ordinary start comes through here (the stored
    // session has no token), and it never asked Home to look -- a phone whose setup was missed was never asked again.
    _askOnHome();
    final written = ref.read(authSessionProvider.notifier).completeOnboarding(
          mobile: mobile,
          displayName: name,
          token: (token == null || token.isEmpty) ? null : token,
          atOnce: true,
        );
    // A shop's staff phone joins its shop NOW: Home was built from the saved person, before the token was back. Begun
    // before the session is written down: Home asks about this phone's own payment voice as soon as the session is there,
    // and waits for this joining; begun later, a staff phone was asked to switch on what it does not need.
    _joinShops(token ?? '');
    await written;
    _sessionTimer?.cancel();
    await _verifySession(token);
  }

  /// This phone's shops get the sign-in of now: a staff phone speaks its shop's payments, the counter phone's listener goes
  /// on reporting them. Once per sign-in.
  void _joinShops(String token) =>
      unawaited(askodoxJoinStaffShopVoices(ref.read(askodoxPosRepositoryProvider), ref.read(askodoxPaymentAlertsBridgeProvider),
          baseUrl: ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '', token: token));

  /// Never show an authenticated profile without a valid identity: the
  /// stored session is checked with the server once per start. 401 (expired,
  /// signed out, revoked) -> signed out on this phone and back to sign-in;
  /// offline / server error -> kept (checked again on the next start).
  Future<void> _verifySession(String? token) async {
    if (_sessionChecked || token == null || token.isEmpty || token == 'DEMO_ONLY') return;
    _sessionChecked = true;
    final (:check, :issuedAt) = await askodoxReadSession(ref.read(apiClientProvider), token);
    if (check == AskodoxSessionCheck.valid) {
      // An active phone never reaches the 30-day end: a session older than a week gets a new token.
      if (issuedAt != null) unawaited(_renewal.renewIfOld(token, issuedAt: issuedAt).then((_) {}, onError: (Object _) {}));
      // The account is there: a deletion that was asked for here, never reached the server.
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(askodoxAccountGoingKey)) await prefs.remove(askodoxAccountGoingKey);
      return;
    }
    if (check != AskodoxSessionCheck.invalid || !mounted) return;
    // Over on the server: the phone's own Firebase sign-in may renew it silently before anything is asked.
    if (await _renewal.renew(token) != null) return;
  }

  Future<void> _saveRenewedToken(String token) async {
    try {
      final prefs = await askodoxStartupPrefs();
      await prefs.setString('askodox.auth.token', token);
    } on AskodoxStorageUnavailable {
      // still used for this run; saved on the next renewal
    }
    await ref.read(authSessionProvider.notifier).replaceToken(token);
    if (mounted) _joinShops(token);
  }

  /// The server says this session cannot come back (account deleted / test reset / blocked, or no Firebase
  /// sign-in on this phone): signed out cleanly and back to number -> OTP -- never a loop of 401s.
  Future<void> _sessionOver() async {
    if (!mounted) return;
    try {
      await ref.read(askodoxPhoneAuthProvider).signOut();
    } catch (_) {}
    final account = ref.read(authSessionProvider).user?.id;
    final SharedPreferences prefs;
    try {
      prefs = await askodoxStartupPrefs();
    } on AskodoxStorageUnavailable {
      return;
    }
    if (askodoxAccountIsGoing(prefs, account)) {
      await askodoxForgetAccount(prefs, account); // deleted from this phone, and the app was closed before it was finished
    } else {
      await askodoxPayAlertsSessionOver(prefs, account);
      await askodoxStashAccountData(prefs, account);
    }
    askodoxResetNewLook();
    askodoxResetEarlyAccess(); // as at a sign-out: the next number starts with no staff view
    unawaited(askodoxCleanPassingCopies(olderThan: Duration.zero));
    await ref.read(authSessionProvider.notifier).logout();
    if (mounted) AskodoxAppRestart.restart(context);
  }

  Future<void> _checkForUpdate(BuildContext context) async {
    if (_updateChecked || !AskodoxUpdateService.enabled) return;
    _updateChecked = true;
    try {
      const service = AskodoxUpdateService();
      final result = await service.checkForUpdate();
      final update = result.update;
      if (!mounted || !context.mounted || update == null) return;

      final te = Localizations.localeOf(context).languageCode == 'te';
      final install = await showDialog<bool>(
        context: context,
        barrierDismissible: !update.mandatory,
        builder: (dialogContext) => AlertDialog(
          title: Text(askodoxWords(te, 'ASKODOX కొత్త అప్‌డేట్ వచ్చింది', 'ASKODOX update available')),
          content: Text(
            te
                ? 'కొత్త వెర్షన్ ${update.version} సిద్ధంగా ఉంది. యాప్‌లోనే అప్‌డేట్ చేసుకోవచ్చు.'
                : askodoxFill('Version {0} is ready. You can update directly inside ASKODOX.', [update.version]),
          ),
          actions: [
            if (!update.mandatory)
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(askodoxWords(te, 'తర్వాత', 'Later')),
              ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.system_update_alt_rounded),
              label: Text(askodoxWords(te, 'ఇప్పుడే అప్‌డేట్ చేయండి', 'Update now')),
            ),
          ],
        ),
      );
      if (install != true || !mounted || !context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(askodoxWords(te, 'అప్‌డేట్ డౌన్‌లోడ్ అవుతోంది…', 'Downloading update…'))),
      );
      await service.downloadAndInstall(update);
    } catch (_) {
      // Update checks must never block normal ASKODOX usage.
    }
  }

  @override
  void dispose() {
    AskodoxLinkDoor.waiting.removeListener(_openLink);
    _sessionTimer?.cancel();
    if (askodoxSessionRenewer == _renewal.renew) askodoxSessionRenewer = null;
    if (askodoxSessionTokenOf == _token) askodoxSessionTokenOf = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PodxApp(onReady: _checkForUpdate);
}

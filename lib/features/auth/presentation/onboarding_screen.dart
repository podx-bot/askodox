import '../../../config/theme/askodox_new_look.dart';
import '../../../core/ui/ui_switches.dart' show askodoxEyeShown;
import '../../signup_interview/interview_logic.dart' show askodoxSignupInterviewOn;
import '../../money_home/pay_voice_first_logic.dart' show askodoxPayVoiceFirstOn, askodoxPayVoiceFirstLocation;
import '../../../config/theme/askodox_look.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../config/localization/askodox_language_catalog.dart';
import '../../../config/theme/askodox_font_loader.dart';
import '../../../core/app_files/app_picture.dart';
import '../../../core/net/outbound_clicks.dart' show askodoxOpenOutside;
import '../../../config/router/app_router.dart' show appRouterProvider;
import '../../../core/api/api_models.dart';
import '../../../core/auth/app_restart.dart';
import '../../../core/i18n/app_words.dart' show askodoxInWords;
import '../../../core/auth/auth_log.dart';
import '../../../core/auth/pending_code.dart';
import '../../../core/auth/phone_auth.dart';
import '../../../core/auth/phone_number.dart';
import '../../../core/auth/sms_code_listener.dart';
import '../../../core/auth/sign_out.dart' show askodoxRestoreAccountData;
import '../../../core/persistence/startup_prefs.dart';
import '../../../core/providers/app_settings_provider.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../core/update/askodox_update_service.dart';
import '../../guide/guide_switch.dart';
import '../../home/presentation/question_mic.dart';
import '../../guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider, askodoxGuideById, askodoxGuideProvider, askodoxGuideSpeakerProvider;
import '../../home/domain/active_role.dart';
import '../../pos/data/payment_history_keep.dart' show askodoxPayAlertOwnerKey, askodoxPayAlertsSignedIn, askodoxPayVoiceAccountKeys;
import '../../pos/data/pos_payment_alerts.dart' show askodoxJoinStaffShopVoices, askodoxPaymentAlertsBridgeProvider;
import '../../pos/data/pos_repository.dart' show askodoxPosRepositoryProvider;
import '../../profile/data/user_profile_repository.dart';
import '../../privacy/domain/data_notes.dart';
import '../../../core/startup/startup_hint.dart';
import '../../guide/eye_bar.dart' show askodoxEyeOnProvider, askodoxEyeWatchOn, askodoxGuideSayProvider;
import '../domain/opening_words.dart';
import '../domain/signup_voice.dart';
import 'opening_look.dart';
import '../../../shared/widgets/show_me_pulse.dart';


/// Digits of the server's account id ("app-phone-919876543210" ->
/// "919876543210"); null when the server sent none (older backend).
String? askodoxAccountDigits(String? appUserId) {
  final m = RegExp(r'^app-phone-(\d{10,15})$').firstMatch((appUserId ?? '').trim());
  return m?.group(1);
}

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, this.signIn = false});

  /// Opened from an action that needs identity (send a request, contact a
  /// seller): straight to phone + OTP, then back to where the user was.
  final bool signIn;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

/// Roles a new person can pick at sign-up (server key, app role, en, te).
/// "Buy & request" is always on; the others add sections later in Profile.
const askodoxSignUpRoles = <(String, AskodoxUserRole, String, String)>[
  ('buyer', AskodoxUserRole.buyer, 'Buy & request', 'కొనడం & అడగడం'),
  ('seller', AskodoxUserRole.seller, 'Sell products', 'ఉత్పత్తులు అమ్మడం'),
  ('service_provider', AskodoxUserRole.serviceProvider, 'Offer services', 'సేవలు అందించడం'),
  ('job_seeker', AskodoxUserRole.jobSeeker, 'Find work', 'పని వెతకడం'),
  ('delivery_partner', AskodoxUserRole.deliveryPartner, 'Deliver or drive', 'డెలివరీ / డ్రైవ్ చేయడం'),
];

/// Seconds to wait from a 429 answer (Retry-After header, else "wait N seconds").
int? askodoxRetryAfterSeconds(ApiFailure failure) {
  final header = int.tryParse(failure.header('retry-after') ?? '');
  if (header != null) return header;
  final m = RegExp(r'(\d+)\s*second').firstMatch(failure.message ?? '');
  return m == null ? null : int.tryParse(m.group(1)!);
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  static const _completeKey = 'askodox.onboarding.complete';
  static const _mobileKey = 'askodox.profile.mobile';
  static const _nameKey = 'askodox.profile.name';
  static const _localeKey = 'askodox.locale';
  // The real signed session token (POST /onboarding/otp/verify or
  // /onboarding/firebase/verify); main.dart reads it back on start.
  static const _tokenKey = 'askodox.auth.token';

  final _mobile = TextEditingController(text: '+91 ');
  final _otp = TextEditingController();
  final _name = TextEditingController();
  final _nameFocus = FocusNode(debugLabel: 'askodox-name-focus');
  String? _verifiedToken;
  // The server's ONE account id for this number ("app-phone-<digits>").
  String? _verifiedAccount;
  bool _returning = false;
  final Set<String> _roles = {'buyer'};

  // Which way the number is proven: Firebase phone sign-in (only when the
  // server says it is switched on AND this build has Firebase) or the
  // server's own code (WhatsApp / SMS).
  bool _useFirebase = false;
  bool _methodsKnown = false;
  bool _serverFellToFirebase = false;
  Future<void>? _methodsLoaded;
  // Firebase error that sent this attempt to the server code (shown with its result).
  String? _firebaseFallbackCode;
  bool _serverOtp = true;
  int _resendSeconds = 45;
  String? _verificationId;
  int? _resendToken;
  String? _e164;

  /// A lost code session already sent ONE new code by itself (owner 2026-12-07); the next time the person decides.
  bool _autoResent = false;
  // How the last code was sent ("whatsapp", "sms", "firebase"); shown on the code step.
  String? _channel;
  int _attempt = 0;
  int _resendIn = 0;
  Timer? _resendTimer;

  int _step = 0;

  /// The first open, before the sign-in steps (owner 2027-01-02, docs/designs/opening-pages): 0 the first page, 1 language, 2 the three
  /// picture pages (`_slide`), 3 terms, 4 = the sign-in steps below (`_step`). Skipped when signing in again. Location is asked when a
  /// nearby answer needs it (and once on the first Home open).
  int _pre = 0;
  int _slide = 0;

  /// True when the four first-open screens were skipped (signing in again, or a language already chosen).
  bool _preSkipped = false;
  bool _termsRead = false;
  bool _termsTicked = false;
  final _termsScroll = ScrollController();
  static const _termsKey = 'askodox.terms.accepted.v1';

  /// This PHONE and the first pages: 'begun' = a language was chosen, the terms not yet accepted (closed there, it goes on with the
  /// terms); 'done' = accepted, so it starts at the number, also for who took the phone's own language.
  static const _openingKey = 'askodox.opening.v1';
  bool _guideIntroAsked = false;

  /// Owner 2026-12-07: every sign-up step says its one line by itself (once), from the very first screen.
  String _spokenStage = '';
  bool _showMe = false;
  Timer? _showMeTimer;
  String? _spokenError;

  /// The name as the mic heard it, waiting for the person's yes ('' = nothing heard); what the mic is doing now.
  String _nameHeard = '';
  String _nameMic = 'idle';
  final _micKey = GlobalKey(debugLabel: 'askodox-name-mic');

  String get _stage => askodoxSignupStageOf(pre: _pre, step: _step, page: _slide);

  /// The step's main button pulses with a pointing hand for a while after its line is said (SHOW, not only say).
  Widget _show(Widget button) => AskodoxShowMe(active: _showMe, radius: 30, child: button);

  Future<void> _speakStage(String stage, {bool again = false}) async {
    if (stage.isEmpty || !askodoxEyeWatchOn || !mounted || _nameMic != 'idle') return; // never into an open mic
    if (!again && ref.read(askodoxGuideProvider) != null) return; // the sign-in walkthrough speaks its own steps
    if (!again && askodoxEyeShown && !ref.read(askodoxEyeOnProvider)) return; // sign-up is spoken without the eye too
    final lang = _languageCode;
    final pick = askodoxSignupLine(stage, lang);
    var line = pick.line;
    if (line.isEmpty) return;
    if (pick.needsTranslation) {
      final said = await ref.read(askodoxGuideSayProvider)(line, lang);
      if (said.isNotEmpty) line = said;
    }
    if (!mounted || _nameMic != 'idle') return;
    if (!again && _stage != stage) return; // the person already moved on
    if (again && stage == 'terms') {
      // Asked for by the speaker button: the terms themselves are read, for who cannot read them.
      final terms = [_t('termsTitle').replaceAll('\n', ' '), for (var i = 1; i <= 6; i++) _t('terms$i')].join(' ');
      unawaited(ref.read(askodoxAnswerSpeakerProvider)(terms, lang).then((_) {}, onError: (Object _) {}));
      return;
    }
    unawaited(ref.read(askodoxGuideSpeakerProvider)(line, lang).catchError((Object _) {}));
    _showMeTimer?.cancel();
    setState(() => _showMe = true);
    _showMeTimer = Timer(const Duration(seconds: 12), () {
      if (mounted) setState(() => _showMe = false);
    });
  }

  /// A refused step (wrong number, wrong code, no network...) is said aloud at once: CORRECT, not only show red text.
  void _speakError(String error) {
    if (!askodoxEyeWatchOn || !mounted || (askodoxEyeShown && !ref.read(askodoxEyeOnProvider))) return;
    unawaited(ref.read(askodoxGuideSpeakerProvider)(error, _languageCode).catchError((Object _) {}));
  }

  /// The first open explains the guide switch once; turned ON there, the sign-in walkthrough starts at once.
  Future<void> _guideIntro() async {
    if (!mounted) return;
    final on = await askodoxGuideIntroOnce(context, ref);
    final flow = askodoxGuideById('signin');
    if (!on || !mounted || flow == null || ref.read(askodoxGuideProvider) != null) return;
    ref.read(askodoxGuideProvider.notifier).start(flow);
  }
  bool _loading = true;
  bool _storageFailed = false;
  bool _busy = false;
  bool _usingDeviceLanguage = true;
  String _languageCode = 'en';
  String? _error;
  bool _canRetry = false;

  // App lifecycle in the sign-in trail: shows whether a Firebase answer came
  // while ASKODOX was behind the browser check (paused) or in front.
  AppLifecycleListener? _lifecycle;

  // NO SMS User Consent prompt on sign-in (owner 2026-12-03, production): the "Allow ASKODOX to read this
  // message?" popup sent the app inactive -> resumed, and every Firebase verify after it failed with
  // invalid-verification-id (29 Nov: no-app at the same place) -- the popup lost Firebase's native session.
  // The code now comes from Firebase's own auto-retrieval (verifyPhoneNumber timeout 60 s, signs in by itself)
  // or the person types it; 6 digits verify at once, the Verify button always works.
  final _otpFocus = FocusNode(debugLabel: 'askodox-otp-focus');

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      askodoxAuthLog('app.lifecycle', {'state': state.name, 'step': _step});
      // Back from the SMS app: the code field is ready to type or paste into.
      if (state == AppLifecycleState.resumed && _step == 2 && !_busy && _otp.text.isEmpty) _focusOtp();
    });
    unawaited(AskodoxFontLoader.instance.ensure(AskodoxLook.freshFont)); // the letters of these pages; the phone's own until they are here
    _restore();
    unawaited(_reportLastCrash());
  }

  /// The app closed unexpectedly last time: send the native crash record
  /// (exception type + top frames, no user data) with the sign-in trail.
  Future<void> _reportLastCrash() async {
    try {
      final record = await ref.read(askodoxSmsCodeSourceProvider).takeLastCrash();
      if (record == null || record.isEmpty || !mounted) return;
      askodoxAuthTrail.reset();
      askodoxAuthLog('native.crash', askodoxCrashFields(record));
      _sendTrace('crash', stage: 'app', code: askodoxCrashFields(record)['type'] ?? 'unknown');
    } catch (_) {}
  }

  /// The code step opened: keyboard up on the code field. No SMS prompt is
  /// started (see above); Firebase may still sign in by itself meanwhile.
  void _onCodeStepOpened() => _focusOtp();

  void _focusOtp() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _step == 2 && !_busy) _otpFocus.requestFocus();
    });
  }

  /// The ordered trail of this sign-in attempt -> server diagnostics (Railway
  /// logs "signin.trace"). Event names, codes and timings only; best effort.
  void _sendTrace(String outcome, {String stage = '', String code = ''}) {
    final lines = askodoxAuthTrail.lines;
    if (lines.isEmpty) return;
    final safeCode = code.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '-');
    try {
      unawaited(ref
          .read(apiClientProvider)
          .post<Map<String, dynamic>>('/onboarding/diagnostics/trace', body: {
            'outcome': outcome,
            'stage': stage,
            'code': safeCode.length > 60 ? safeCode.substring(0, 60) : safeCode,
            'app_version': askodoxTraceAppTag(AskodoxUpdateService.compiledBuildNumber,
                e2e: askodoxE2eFakeSmsSend, web: kIsWeb),
            'lines': lines,
          })
          .then((_) {}, onError: (_) {}));
    } catch (_) {}
  }

  Future<void> _restore() async {
    final SharedPreferences prefs;
    try {
      prefs = await askodoxStartupPrefs();
    } on AskodoxStorageUnavailable catch (e) {
      askodoxAuthLog('startup.storage_unavailable', {'reason': e.reason});
      if (mounted) {
        setState(() {
          _storageFailed = true;
          _loading = false;
        });
      }
      return;
    }
    if (!mounted) return;
    if (prefs.getBool(_completeKey) == true && !widget.signIn) {
      askodoxAuthLog('startup.onboarding', {'complete': true});
      AskodoxStartupHint.onboardingComplete = true;
      // Keep the spinner up while leaving: un-hiding first flashed the language page.
      context.go('/');
      return;
    }
    askodoxAuthLog('startup.onboarding', {'complete': false, 'sign_in': widget.signIn});
    if (widget.signIn) {
      _name.text = prefs.getString(_nameKey)?.trim() ?? '';
      final mobile = prefs.getString(_mobileKey)?.trim() ?? '';
      if (mobile.isNotEmpty) _mobile.text = askodoxE164(mobile) ?? mobile;
      _step = 1;
      _pre = 4;
      _preSkipped = true;
    }

    final saved = prefs.getString(_localeKey)?.trim();
    if (AskodoxLanguageCatalog.supports(saved)) {
      _languageCode = AskodoxLanguageCatalog.normalize(saved);
      _usingDeviceLanguage = false;
      // Language already chosen on this phone (e.g. after sign-out): start at
      // the number; the language stays one tap away.
      _step = 1;
      _pre = 4;
      _preSkipped = true;
    } else {
      _languageCode = _deviceLanguageCode();
      _usingDeviceLanguage = true;
      ref.read(appSettingsProvider.notifier).useSystemLocale();
    }
    final opening = prefs.getString(_openingKey);
    if (!widget.signIn && opening != null) {
      _step = 1;
      _pre = opening == 'begun' ? 3 : 4;
      _preSkipped = _pre == 4;
    }
    // The app was closed (or Android ended it) while the code was on its way: the SAME Firebase session comes back
    // with the code step, so the code from the SMS still works (owner 2026-12-07).
    final pending = kIsWeb ? null : AskodoxPendingCode.read(prefs);
    if (pending != null) {
      askodoxAuthLog('restore.code_step', {'age_s': DateTime.now().difference(pending.sentAt).inSeconds});
      _mobile.text = pending.e164;
      _e164 = pending.e164;
      _verificationId = pending.verificationId;
      _resendToken = pending.resendToken;
      _useFirebase = true;
      _channel = 'firebase';
      _step = 2;
      _pre = 4;
      _preSkipped = true;
    }
    AskodoxAppPictures.instance.warm(_pre < 4
        ? [askodoxOpeningPictures.welcome, askodoxOpeningPictures.bag, for (final p in AskodoxOpeningSlides.pages) p.$2, askodoxOpeningPictures.code]
        : [askodoxOpeningPictures.code]);
    setState(() => _loading = false);
    _methodsLoaded = _loadMethods();
    if (pending != null) {
      _startCountdown(pending.resendWaitLeft(_resendSeconds, DateTime.now()));
      _onCodeStepOpened();
    }
  }

  /// Keeps this code step's Firebase session on the phone (see [AskodoxPendingCode]); best effort.
  Future<void> _keepPending() async {
    final e164 = _e164, vid = _verificationId;
    if (kIsWeb || e164 == null || vid == null) return;
    try {
      final prefs = await askodoxStartupPrefs();
      await AskodoxPendingCode(e164: e164, verificationId: vid, resendToken: _resendToken, sentAt: DateTime.now())
          .save(prefs);
    } catch (_) {}
  }

  Future<void> _dropPending() async {
    try {
      await AskodoxPendingCode.clear(await askodoxStartupPrefs());
    } catch (_) {}
  }

  /// Owner 2026-11-19: ASKODOX sign-in is Firebase SMS. When the server's "methods" answer is slow or missing,
  /// a build that carries the Firebase values still uses Firebase -- it never drops to the server (WhatsApp) code.
  void _firebaseWhenServerSilent() {
    if (!mounted || _methodsKnown) return;
    if (ref.read(askodoxPhoneAuthProvider).available) setState(() => _useFirebase = true);
  }

  /// Best effort: an older server (or the offline mock) without this route
  /// keeps the server code as the way in.
  Future<void> _loadMethods() async {
    ApiResult<Map<String, dynamic>> result;
    try {
      result = await ref.read(apiClientProvider).get<Map<String, dynamic>>('/onboarding/methods');
    } catch (_) {
      _firebaseWhenServerSilent();
      return;
    }
    if (!mounted) return;
    if (result is! ApiSuccess<Map<String, dynamic>>) {
      _firebaseWhenServerSilent();
      return;
    }
    final data = result.data;
    _methodsKnown = true;
    setState(() {
      _useFirebase = data['firebase_phone_auth'] == true && ref.read(askodoxPhoneAuthProvider).available;
      _serverOtp = data['server_otp'] != false;
      _resendSeconds = (data['resend_seconds'] as num?)?.toInt() ?? 45;
    });
  }

  String _deviceLanguageCode() {
    final code = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return AskodoxLanguageCatalog.supports(code)
        ? AskodoxLanguageCatalog.normalize(code)
        : AskodoxLanguageCatalog.english.code;
  }

  @override
  void dispose() {
    _showMeTimer?.cancel();
    _lifecycle?.dispose();
    _otpFocus.dispose();
    _resendTimer?.cancel();
    _mobile.dispose();
    _otp.dispose();
    _name.dispose();
    _nameFocus.dispose();
    _termsScroll.dispose();
    super.dispose();
  }

  String _t(String key) => askodoxOpeningWord(key, _languageCode);

  /// A language's name in its own letters.
  String _languageName(String code) => askodoxNativeLanguageName[code] ?? AskodoxLanguageCatalog.byCode(code).name;

  void _startCountdown(int seconds) {
    _resendTimer?.cancel();
    setState(() => _resendIn = seconds < 0 ? 0 : seconds);
    if (_resendIn == 0) return;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _resendIn = _resendIn > 0 ? _resendIn - 1 : 0);
      if (_resendIn == 0) timer.cancel();
    });
  }

  void _fail(ApiFailure failure, {required String stage}) {
    final network = failure.type == ApiFailureType.network || failure.type == ApiFailureType.timeout;
    askodoxAuthLog('$stage.failed', {'http': failure.statusCode ?? 'none', 'type': failure.type.name});
    _sendTrace('failed', stage: stage, code: 'http-${failure.statusCode ?? failure.type.name}');
    final wrong = (failure.message ?? '').trim() == askodoxOpeningWords['wrongOtp']!.$1;
    _announce(network ? _t('network') : (wrong ? _t('wrongOtp') : failure.message ?? failure.localizedMessage(_languageCode)),
        retry: network);
  }

  void _say(String code, {required String stage, String? detail}) {
    // A broken connection is named as such even when Firebase calls it
    // 'unknown' ("Software caused connection abort"): never a sent code.
    final network = askodoxPhoneAuthNetworkFailure(code, detail);
    final (en, te) = askodoxPhoneAuthMessage(network ? 'network-request-failed' : code);
    askodoxAuthLog('$stage.firebase_failed', {'code': code, 'network': network});
    _sendTrace('failed', stage: stage, code: code);
    // The Firebase error code is always shown so a problem can be reported
    // exactly; for 'unknown' Firebase's own (redacted) message is added.
    final extra = code == 'unknown' && detail != null && detail.isNotEmpty ? ' – $detail' : '';
    _announce('${_languageCode == 'te' ? te : askodoxInWords(en)} (Firebase: $code$extra)',
        retry: network || code == 'unknown');
  }

  /// Firebase sent the code (or verified automatically) AFTER this attempt was
  /// already answered -- e.g. it reported 'unknown' around the reCAPTCHA step
  /// and then sent the SMS anyway. The code step opens; nothing is reset and
  /// the verification id from Firebase is kept. A newer attempt ("Change
  /// number", another Send) makes this one stale.
  void _onLateFirebaseEvent(AskodoxPhoneAuthStart event, int attempt) {
    if (!mounted || attempt != _attempt || _step > 2) return;
    switch (event) {
      case AskodoxPhoneCodeSent(:final verificationId, :final resendToken):
        askodoxAuthLog('send_otp.late_code_sent', {'path': 'firebase'});
        _sendTrace('late_code_sent', stage: 'send_otp');
        ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
        setState(() {
          _busy = false;
          _error = null;
          _canRetry = false;
          _useFirebase = true;
          _verificationId = verificationId;
          _resendToken = resendToken;
          _channel = 'firebase';
          _step = 2;
        });
        unawaited(_keepPending());
        _startCountdown(_resendSeconds);
        _onCodeStepOpened();
      case AskodoxPhoneAutoVerified(:final idToken):
        askodoxAuthLog('send_otp.late_auto_verified', {'path': 'firebase'});
        unawaited(_completeWithFirebase(idToken));
      case AskodoxPhoneAuthFailed():
        break; // failures never arrive late (the session drops them)
    }
  }

  /// A passing line never lies over the page's main button.
  static const _aboveButton = EdgeInsets.fromLTRB(20, 0, 20, 100);

  /// Every failure is visible: inline under the form AND as a snackbar above
  /// the keyboard (the inline text alone can sit behind the keyboard).
  void _announce(String message, {bool retry = false}) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
      _canRetry = retry;
    });
    if (_pre >= 4 && _step == 2) _focusOtp(); // the field was closed while the code was checked: the keyboard comes back
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(
      key: const Key('askodoxSignInErrorSnack'),
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      margin: _aboveButton,
      duration: const Duration(seconds: 5),
    ));
  }

  /// Back to the number: any code request still on its way is ignored.
  void _changeNumber() {
    _attempt++;
    _autoResent = false;
    unawaited(_dropPending());
    _resendTimer?.cancel();
    setState(() {
      _otp.clear();
      _verificationId = null;
      _resendIn = 0;
      _busy = false;
      _error = null;
      _step = 1;
    });
  }

  /// Send OTP: never ends silently. Any exception becomes a visible error.
  Future<void> _sendOtp({bool resend = false}) async {
    _firebaseFallbackCode = null;
    _serverFellToFirebase = false;
    _autoResent = false;
    if (resend) _otp.clear();
    try {
      await _sendOtpSteps(resend: resend);
    } catch (error) {
      askodoxAuthLog('send_otp.exception', {'type': error.runtimeType.toString()});
      _announce('${_t('unexpected')} (${error.runtimeType})', retry: true);
    }
  }

  Future<void> _sendOtpSteps({bool resend = false}) async {
    final e164 = askodoxE164(_mobile.text);
    // Firebase SMS is the primary way in: never race into the fallback because
    // the server's answer about sign-in methods has not arrived yet.
    if (_methodsLoaded != null && !resend) {
      await _methodsLoaded!.timeout(const Duration(seconds: 6), onTimeout: () {});
      _firebaseWhenServerSilent();
    }
    askodoxAuthTrail.reset();
    askodoxAuthLog('send_otp.tap', {
      'valid': e164 != null,
      'path': _useFirebase ? 'firebase' : 'server',
      'resend': resend,
      if (e164 != null) 'number': askodoxMaskedPhone(e164),
    });
    if (e164 == null) {
      _announce(_t('invalidMobile'));
      return;
    }
    final attempt = ++_attempt;
    setState(() {
      _e164 = e164;
      _busy = true;
      _error = null;
      _canRetry = false;
    });
    if (_useFirebase) {
      final started = await ref.read(askodoxPhoneAuthProvider).start(e164,
          resendToken: resend ? _resendToken : null, onLate: (event) => _onLateFirebaseEvent(event, attempt));
      if (!mounted || attempt != _attempt) return;
      setState(() => _busy = false);
      switch (started) {
        case AskodoxPhoneCodeSent(:final verificationId, :final resendToken):
          askodoxAuthLog('send_otp.code_sent', {'path': 'firebase'});
          _sendTrace('code_sent', stage: 'send_otp');
          setState(() {
            _verificationId = verificationId;
            _resendToken = resendToken;
            _channel = 'firebase';
            _step = 2;
          });
          unawaited(_keepPending());
          _startCountdown(_resendSeconds);
          _onCodeStepOpened();
        case AskodoxPhoneAutoVerified(:final idToken):
          askodoxAuthLog('send_otp.auto_verified', {'path': 'firebase'});
          _sendTrace('auto_verified', stage: 'send_otp');
          await _completeWithFirebase(idToken);
        case AskodoxPhoneAuthFailed(:final code, :final detail):
          const setupProblems = {
            'not-configured', 'app-not-authorized', 'operation-not-allowed', 'missing-client-identifier',
            'invalid-app-credential', 'internal-error', 'no-id-token',
          };
          if (setupProblems.contains(code) && _serverOtp) {
            // Firebase is not ready for this app: the server's own code works.
            askodoxAuthLog('send_otp.firebase_fallback', {'code': code});
            _firebaseFallbackCode = code;
            setState(() => _useFirebase = false);
            return _sendOtpSteps(resend: resend);
          }
          _say(code, stage: 'send_otp', detail: detail);
      }
      return;
    }
    final result = await ref.read(apiClientProvider).post<Map<String, dynamic>>(
      '/onboarding/otp/send',
      body: {'mobile': e164},
    );
    if (!mounted || attempt != _attempt) return;
    setState(() => _busy = false);
    if (result is ApiSuccess<Map<String, dynamic>>) {
      askodoxAuthLog('send_otp.sent', {'path': 'server', 'channel': '${result.data['channel']}'});
      setState(() {
        _channel = result.data['channel']?.toString();
        _step = 2;
      });
      _startCountdown((result.data['resend_after_seconds'] as num?)?.toInt() ?? _resendSeconds);
      _onCodeStepOpened();
    } else if (result is ApiError<Map<String, dynamic>>) {
      final wait = result.failure.statusCode == 429 ? askodoxRetryAfterSeconds(result.failure) : null;
      if (wait != null) {
        // A code is already on its way: enter it, resend when the timer ends.
        askodoxAuthLog('send_otp.rate_limited', {'wait_s': wait});
        setState(() {
          _step = 2;
          _error = _t('waitResend');
        });
        _startCountdown(wait);
        _onCodeStepOpened();
        return;
      }
      if (_firebaseFallbackCode == null && !_serverFellToFirebase && ref.read(askodoxPhoneAuthProvider).available) {
        // Owner 2026-11-19: the server code (WhatsApp / SMS) could not be delivered -> Firebase SMS starts at once.
        askodoxAuthLog('send_otp.server_failed_to_firebase', {'http': result.failure.statusCode ?? 'none'});
        _serverFellToFirebase = true;
        setState(() => _useFirebase = true);
        return _sendOtpSteps(resend: resend);
      }
      if (_firebaseFallbackCode != null) {
        // Both ways failed: say why Google SMS was not used, then why the fallback failed.
        final (en, te) = askodoxPhoneAuthMessage(_firebaseFallbackCode!);
        askodoxAuthLog('send_otp.fallback_failed', {'firebase': _firebaseFallbackCode, 'http': result.failure.statusCode ?? 'none'});
        _announce('${_languageCode == 'te' ? te : askodoxInWords(en)} (Firebase: $_firebaseFallbackCode)\n'
            '${result.failure.message ?? result.failure.localizedMessage(_languageCode)}');
        return;
      }
      _fail(result.failure, stage: 'send_otp');
    }
  }

  /// Verify: never ends silently either (the code itself is never logged).
  Future<void> _verifyOtp() async {
    try {
      await _verifyOtpSteps();
    } catch (error) {
      askodoxAuthLog('verify_otp.exception', {'type': error.runtimeType.toString()});
      _announce('${_t('unexpected')} (${error.runtimeType})', retry: true);
    }
  }

  Future<void> _verifyOtpSteps() async {
    final code = _otp.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      _announce(_t('invalidOtp'));
      return;
    }
    // The code is checked on the SAME session as the last send: a Firebase code (channel firebase) never goes to the
    // server, and a lost Firebase session sends a new code instead of a dead end (owner 2026-12-07).
    final viaFirebase = _channel == 'firebase' || (_useFirebase && _verificationId != null);
    askodoxAuthLog('verify_otp.tap', {'path': viaFirebase ? 'firebase' : 'server'});
    if (viaFirebase && _verificationId == null) {
      await _recoverLostSession('missing-verification-id');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _canRetry = false;
    });
    if (viaFirebase) {
      try {
        final idToken = await ref.read(askodoxPhoneAuthProvider).confirm(_verificationId!, code);
        if (!mounted) return;
        await _completeWithFirebase(idToken);
      } on AskodoxPhoneAuthError catch (e) {
        if (!mounted) return;
        if (_completing || _verifiedToken != null) {
          // Firebase's auto-retrieval already signed in with this SMS: the typed code lost the race, not an error.
          askodoxAuthLog('verify_otp.after_auto_verify', {'code': e.code});
          return;
        }
        setState(() => _busy = false);
        if (askodoxLostSessionCodes.contains(e.code)) {
          await _recoverLostSession(e.code);
          return;
        }
        _say(e.code, stage: 'verify_otp', detail: e.detail);
      }
      return;
    }
    final result = await ref.read(apiClientProvider).post<Map<String, dynamic>>(
      '/onboarding/otp/verify',
      body: {'mobile': _e164 ?? askodoxE164(_mobile.text) ?? _mobile.text.trim(), 'otp': code},
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result is ApiSuccess<Map<String, dynamic>>) {
      askodoxAuthLog('verify_otp.ok', {'path': 'server'});
      await _onVerified(result.data);
    } else if (result is ApiError<Map<String, dynamic>>) {
      final message = (result.failure.message ?? '').toLowerCase();
      if (message.contains('expired') || message.contains('request a new otp')) {
        // The old code is gone: a new one can be requested right away.
        _otp.clear();
        _startCountdown(0);
      }
      _fail(result.failure, stage: 'verify_otp');
    }
  }

  /// The code step lost its Firebase session (id missing / replaced / ran out -- e.g. invalid-verification-id). The
  /// person did nothing wrong: ONE new code goes out at once by Google SMS with a plain line saying so; if that
  /// happens again, Resend is ready at once and the person decides. Never a dead end, never the server path.
  Future<void> _recoverLostSession(String code) async {
    askodoxAuthLog('verify_otp.session_lost', {'code': code, 'auto_resend': !_autoResent});
    _sendTrace('failed', stage: 'verify_otp', code: code);
    unawaited(_dropPending());
    _verificationId = null;
    _otp.clear();
    if (_autoResent || !ref.read(askodoxPhoneAuthProvider).available) {
      _startCountdown(0);
      final (en, te) = askodoxPhoneAuthMessage(code);
      _announce(_languageCode == 'te' ? te : askodoxInWords(en), retry: true);
      return;
    }
    _autoResent = true;
    _tell(_t('sessionLost'));
    setState(() => _useFirebase = true);
    await _sendOtpSteps();
    if (mounted && _step == 2 && _error == null && _verificationId != null) _tell(_t('newCodeSent'));
  }

  /// A plain line above the keyboard (not an error).
  void _tell(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(
      key: const Key('askodoxSignInInfoSnack'),
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      margin: _aboveButton,
      duration: const Duration(seconds: 5),
    ));
  }

  // One sign-in at a time: Firebase's own auto-verification and the SMS
  // autofill can both arrive for the same code.
  bool _completing = false;

  Future<void> _completeWithFirebase(String idToken) async {
    if (_completing || _verifiedToken != null) {
      askodoxAuthLog('firebase_verify.duplicate_ignored');
      return;
    }
    _completing = true;
    try {
      await _completeWithFirebaseOnce(idToken);
    } finally {
      // A signed-in attempt stays "completing": nothing may sign in twice.
      if (_verifiedToken == null) _completing = false;
    }
  }

  Future<void> _completeWithFirebaseOnce(String idToken) async {
    setState(() => _busy = true);
    final result = await ref.read(apiClientProvider).post<Map<String, dynamic>>(
      '/onboarding/firebase/verify',
      body: {'id_token': idToken},
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result is ApiSuccess<Map<String, dynamic>>) {
      askodoxAuthLog('firebase_verify.ok');
      _sendTrace('signed_in', stage: 'firebase_verify');
      await _onVerified(result.data);
    } else if (result is ApiError<Map<String, dynamic>>) {
      _fail(result.failure, stage: 'firebase_verify');
    }
  }

  /// A verified number: a returning person gets their profile back at once
  /// (nothing is created twice); a new person adds a name and roles.
  Future<void> _onVerified(Map<String, dynamic> data) async {
    _resendTimer?.cancel();
    unawaited(_dropPending());
    _verifiedToken = data['token']?.toString();
    _verifiedAccount = data['app_user_id']?.toString();
    final profile = data['profile'] is Map ? Map<String, dynamic>.from(data['profile'] as Map) : const <String, dynamic>{};
    final savedName = (profile['name'] ?? '').toString().trim();
    _returning = data['returning'] == true && savedName.isNotEmpty;
    if (_returning) {
      _name.text = savedName;
      final language = (profile['language'] ?? '').toString();
      if (_usingDeviceLanguage && AskodoxLanguageCatalog.supports(language)) {
        _languageCode = AskodoxLanguageCatalog.normalize(language);
        ref.read(appSettingsProvider.notifier).setLocale(Locale(_languageCode));
      }
      await _finish();
      return;
    }
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar(); // what was wrong with the code is over
    AskodoxAppPictures.instance.warm([askodoxOpeningPictures.bag, askodoxOpeningPictures.owner]);
    setState(() => _step = 3);
    // The mic stands first now (owner 2027-01-02): the keyboard opens when the person taps the box. A browser has no such mic.
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _nameFocus.requestFocus();
      });
    }
  }

  void _nameDone() {
    if (_name.text.trim().length < 2) {
      setState(() => _error = _t('invalidName'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _nameHeard = '';
      _step = 4;
    });
  }

  Future<void> _finish() async {
    if (_name.text.trim().length < 2) {
      setState(() {
        _error = _t('invalidName');
        _step = 3;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    final goOn = _goOn();
    final prefs = await SharedPreferences.getInstance();
    final account = askodoxAccountDigits(_verifiedAccount) ?? (_e164 ?? _mobile.text.trim());
    // Another number was on this phone before (signed out by an older version, which left these behind): its "asked today"
    // and its "no" are not this person's.
    final before = prefs.getString(askodoxPayAlertOwnerKey) ?? '';
    if (before.isNotEmpty && before != 'phone-${account.replaceAll(RegExp(r'\D'), '')}') {
      for (final key in askodoxPayVoiceAccountKeys) {
        await prefs.remove(key);
      }
    }
    // This account's own phone-side data (chats, saved options, roles) comes
    // back if it was put away at sign-out on this phone.
    final restored = await askodoxRestoreAccountData(prefs, 'phone-${account.replaceAll(RegExp(r'\D'), '')}');
    await askodoxLoadNewLook(); // the look this account had on this phone
    await prefs.setString(_mobileKey, account);
    await prefs.setString(_nameKey, _name.text.trim());
    final token = _verifiedToken?.trim();
    if (token != null && token.isNotEmpty) {
      await prefs.setString(_tokenKey, token);
    }
    // Owner 2026-12-16: this number's payment history, apps and voice come back as they were before the sign-out.
    try {
      await askodoxPayAlertsSignedIn(prefs, 'phone-${account.replaceAll(RegExp(r'\D'), '')}',
          baseUrl: ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '', token: token ?? '');
    } catch (_) {}
    if (!mounted) return;
    AskodoxStartupHint.onboardingComplete = true;
    AskodoxStartupHint.justOnboarded = true;
    AskodoxStartupHint.signedInNow = true;
    // Owner 2026-12-07: a returning number whose interview never finished gets it too (Home checks once).
    AskodoxStartupHint.checkInterview = askodoxSignupInterviewOn && !widget.signIn;
    // Owner 2026-12-13: the payment voice is set up on THIS phone first (new and returning numbers alike); Home checks.
    AskodoxStartupHint.checkPayVoice = askodoxPayVoiceFirstOn;
    // The session is live at once (no restart needed to act).
    await ref.read(authSessionProvider.notifier).completeOnboarding(
          mobile: account,
          displayName: _name.text.trim(),
          token: (token == null || token.isEmpty) ? null : token,
        );
    // Only now, and never waited for: written earlier, the app's own start-up timer could finish the sign-up first -- this
    // page was gone and the typed name, language and roles were never saved. No wait from here to the end.
    unawaited(prefs.setBool(_completeKey, true));
    // A NEW person's name, language and roles go to the ONE stored profile;
    // a returning person's saved profile is never overwritten here.
    if (!_returning && token != null && token.isNotEmpty) {
      final roles = [for (final r in askodoxSignUpRoles) if (_roles.contains(r.$1)) r.$1];
      unawaited(ref
          .read(askodoxUserProfileProvider.notifier)
          .save({'name': _name.text.trim(), 'language': _languageCode, 'roles': roles})
          .catchError((Object _) => false));
      final controller = ref.read(askodoxRoleProvider.notifier);
      for (final r in askodoxSignUpRoles) {
        if (_roles.contains(r.$1) && r.$2 != AskodoxUserRole.buyer) controller.toggleOwned(r.$2, true);
      }
    }
    if (!mounted) return;
    if (restored && !widget.signIn && AskodoxAppRestart.restart(context)) return;
    if (widget.signIn && context.canPop()) {
      context.pop(true);
    } else if (askodoxSignupInterviewOn && !_returning && token != null && token.isNotEmpty) {
      // A NEW person goes straight into the short talk that fills Me + My Business (owner 2026-12-06).
      AskodoxStartupHint.checkInterview = false;
      if (askodoxPayVoiceFirstOn) {
        // Owner 2026-12-13: payment voice FIRST (closed testing: the phone speaks every payment for 14 days), then the
        // introduction. The setup goes straight on where the phone has nothing to set up (web / iPhone).
        AskodoxStartupHint.checkPayVoice = false;
        _joinStaffVoices(token);
        goOn(askodoxPayVoiceFirstLocation('/me/interview'));
      } else {
        goOn('/me/interview');
      }
    } else {
      goOn('/');
    }
  }

  /// Where this page goes when it is done. Signing in REPLACES the app's router in the same turn (app_router.dart follows the
  /// session); what is said to the old one is lost with it: a new number never saw the payment voice setup nor the
  /// introduction (owner 2026-12-27, "the sound comes only on my staff phone"). Read before the first wait; a page that
  /// stands in another router (a test) keeps its own.
  void Function(String location) _goOn() {
    final own = GoRouter.maybeOf(context);
    final inApp = own != null && ref.exists(appRouterProvider) && identical(own, ref.read(appRouterProvider));
    return (location) => (inApp ? ref.read(appRouterProvider) : own)?.go(location);
  }

  /// A staff number hears its shop's payments from the first minute (Home, which also does this, comes later here).
  void _joinStaffVoices(String token) {
    try {
      unawaited(askodoxJoinStaffShopVoices(ref.read(askodoxPosRepositoryProvider), ref.read(askodoxPaymentAlertsBridgeProvider),
          baseUrl: ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '', token: token));
    } catch (_) {}
  }

  Future<void> _keepOpening(String state) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_openingKey, state);
    } catch (_) {}
  }

  void _useDeviceLanguage() {
    final code = _deviceLanguageCode();
    ref.read(appSettingsProvider.notifier).useSystemLocale();
    if (_pre < 4) unawaited(_keepOpening('begun'));
    setState(() {
      _languageCode = code;
      _usingDeviceLanguage = true;
      _step = 1;
      if (_pre < 4) _pre = 2;
      _slide = 0;
      _error = null;
    });
  }

  void _chooseLanguage(String code) {
    final normalized = AskodoxLanguageCatalog.normalize(code);
    ref.read(appSettingsProvider.notifier).setLocale(Locale(normalized));
    if (_pre < 4) unawaited(_keepOpening('begun'));
    setState(() {
      _languageCode = normalized;
      _usingDeviceLanguage = false;
      _step = 1;
      if (_pre < 4) _pre = 2;
      _slide = 0;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    if (!_loading && stage != _spokenStage) {
      _spokenStage = stage;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_speakStage(stage)));
    }
    if (_error != _spokenError) {
      _spokenError = _error;
      final said = _error;
      if (said != null && said.trim().isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _speakError(said));
    }
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_storageFailed) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'ASKODOX could not open its storage on this phone. Your data is safe.',
                    key: Key('askodoxStorageFailed'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('askodoxStorageRetry'),
                    onPressed: () {
                      setState(() {
                        _storageFailed = false;
                        _loading = true;
                      });
                      _restore();
                    },
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (!_guideIntroAsked) {
      _guideIntroAsked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_guideIntro()));
    }
    final first = _pre < 4; // the first open; later the same language page comes back from the number page
    if (_pre == 0 || _pre == 2) {
      return _backOneStep(AskodoxOpeningStage(
        child: _pre == 0
            ? AskodoxOpeningWelcome(language: _languageCode, show: _show, onBegin: () => setState(() => _pre = 1))
            : AskodoxOpeningSlides(
                language: _languageCode,
                show: _show,
                page: _slide,
                onPage: (page) => setState(() => _slide = page),
                onHear: () => unawaited(_speakStage(_stage, again: true)),
                onDone: () => setState(() => _pre = 3),
              ),
      ));
    }
    final languages = _pre == 1 || (!first && _step == 0);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final pictured = !first && (_step == 1 || _step == 2) && !keyboard && MediaQuery.sizeOf(context).height >= askodoxOpeningPictureFrom;
    final light = languages || pictured || Theme.of(context).brightness == Brightness.dark;
    return _backOneStep(AnnotatedRegion<SystemUiOverlayStyle>(
      value: light ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Theme(
        data: askodoxOpeningTheme(Theme.of(context)),
        child: Scaffold(
          backgroundColor: languages || pictured ? AskodoxLook.dock : AskodoxLook.bgTop,
          // Each page starts at its own top, never where the page before was scrolled to.
          body: KeyedSubtree(key: ValueKey('askodoxPage-$_stage'), child: switch (_stage) {
            'language' => _languagePage(),
            'terms' => _termsPage(),
            'number' => _numberPage(keyboard),
            'code' => _codePage(keyboard),
            'name' => _namePage(keyboard),
            _ => _usePage(),
          }),
        ),
      ),
    ));
  }

  /// Back goes one page (or one picture) back here. On the first page, the number and the code it leaves, as it always did: who goes to
  /// read the SMS comes back to the same code step (the pending code is kept).
  Widget _backOneStep(Widget page) {
    final inside = _pre < 4 ? _pre > 0 : (_step == 0 || _step == 4);
    return PopScope(
      canPop: !inside,
      onPopInvokedWithResult: (popped, _) {
        if (popped || !mounted) return;
        setState(() {
          _error = null;
          if (_pre == 2 && _slide > 0) {
            _slide--;
          } else if (_pre < 4) {
            _slide = _pre == 3 ? AskodoxOpeningSlides.pages.length - 1 : 0;
            _pre = _pre > 0 ? _pre - 1 : 0;
          } else {
            _step = _step == 0 ? 1 : 3;
          }
        });
      },
      child: page,
    );
  }

  /// Hear this step's line again (owner 2026-12-07: it is said once by itself).
  Widget _hear() => AskodoxOpeningHear(
      key: const Key('askodoxSignupHear'), label: _t('hear'), onTap: () => unawaited(_speakStage(_stage, again: true)));

  /// Where the person is: first open = terms, number, code, name, use (5); signing in again skips the terms (4).
  Widget _top() => Row(children: [
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: AskodoxOpeningSteps(
              key: const Key('askodoxOnboardingStepCount'),
              step: _pre < 4 ? 1 : (_preSkipped ? 0 : 1) + (_step < 1 ? 1 : _step),
              of: _preSkipped ? 4 : 5,
            ),
          ),
        ),
        // Owner 2026-11-23: the guide ON / OFF switch (drawn only where it is switched on).
        const AskodoxGuideChip(),
        _hear(),
      ]);

  Widget _title(String key) => AskodoxOpeningTitle(_t(key));

  /// What went wrong stands right under the thing it is about, with the way out.
  List<Widget> _trouble() => [
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!,
              key: const Key('askodoxSignInError'),
              style: askodoxOpeningText(Theme.of(context).colorScheme.error, 16).copyWith(fontWeight: FontWeight.w600)),
          if (_canRetry)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('askodoxSignInRetry'),
                onPressed: _busy ? null : (_step == 2 ? _verifyOtp : _sendOtp),
                icon: const Icon(Icons.refresh_rounded),
                label: Text(_t('retry')),
              ),
            ),
        ],
      ];

  /// The page's main button; [hand] = false where the voice speaks of something else (the mic).
  Widget _main(String key, {required Key id, VoidCallback? onTap, String? busy, bool hand = true}) => (hand ? _show : askodoxAsItIs)(FilledButton(
        key: id,
        onPressed: _busy ? null : onTap,
        child: _busy && busy != null
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
                const SizedBox(width: 12),
                Flexible(child: Text(_t(busy))),
              ])
            : AskodoxButtonWord(_t(key)),
      ));

  Widget _languagePage() {
    final device = _deviceLanguageCode();
    final chosen = _usingDeviceLanguage ? device : _languageCode;
    return AskodoxOpeningLanguages(
      title: _t('languageTitle'),
      languages: askodoxLanguagesInOrder(device),
      chosen: chosen,
      onPick: _chooseLanguage,
      corner: _hear(),
      // No pointing hand here: what is said is "tap your language", and that is a box above.
      button: FilledButton(
        key: const Key('askodoxLanguageContinue'),
        onPressed: _usingDeviceLanguage ? _useDeviceLanguage : () => _chooseLanguage(chosen),
        child: AskodoxButtonWord(askodoxGoOnIn(chosen, _languageName(chosen))),
      ),
    );
  }

  /// The terms are read, then ticked: the tick opens only when the person has come to the end of them.
  Widget _termsPage() {
    void check() {
      if (!mounted || !_termsScroll.hasClients || _termsRead) return;
      final p = _termsScroll.position;
      if (p.maxScrollExtent <= 0 || p.pixels >= p.maxScrollExtent - 8) setState(() => _termsRead = true);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => check());
    return NotificationListener<ScrollNotification>(
      onNotification: (_) {
        check();
        return false;
      },
      child: AskodoxOpeningFrame(
        scroll: _termsScroll,
        scrollKey: const Key('askodoxTermsScroll'),
        footer: [
          if (!_termsRead) Text(_t('termsMore'), style: askodoxOpeningText(AskodoxLook.muted, 15)),
          CheckboxListTile(
            key: const Key('askodoxTermsTick'),
            value: _termsTicked,
            onChanged: _termsRead ? (v) => setState(() => _termsTicked = v == true) : null,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            activeColor: AskodoxLook.tileTeal,
            checkColor: AskodoxLook.dockInk,
            title: Text(_t('termsCheck'),
                style: askodoxOpeningText(_termsRead ? AskodoxLook.text : AskodoxLook.muted, 17).copyWith(fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 6),
          _show(FilledButton(
            key: const Key('askodoxTermsAccept'),
            onPressed: _termsRead && _termsTicked ? _acceptTerms : null,
            child: AskodoxButtonWord(_t('termsAccept')),
          )),
        ],
        children: [
          _top(),
          _title('termsTitle'),
          const SizedBox(height: 2),
          Text(_t('termsHint'), style: askodoxOpeningText(AskodoxLook.muted, 16)),
          const SizedBox(height: 14),
          DecoratedBox(
            decoration: BoxDecoration(
                color: AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AskodoxLook.line, width: 1.5)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
              child: Column(children: [
                for (var i = 1; i <= 6; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: AskodoxLook.saidTint, shape: BoxShape.circle),
                        child: Icon(Icons.check_rounded, size: 19, color: AskodoxLook.accentText),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_t('terms$i'), style: askodoxOpeningText(AskodoxLook.text, 17))),
                    ]),
                  ),
              ]),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('askodoxTermsFull'),
              onPressed: () => unawaited(askodoxOpenOutside(context, Uri.parse('https://askodox.com/terms/'), source: 'signin')),
              child: Text(_t('termsFull')),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _acceptTerms() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_termsKey, true);
    } catch (_) {}
    await _keepOpening('done');
    if (!mounted) return;
    setState(() {
      _pre = 4;
      _step = 1;
    });
  }

  Widget _numberPage(bool keyboard) => AskodoxOpeningFrame(
        picture: askodoxOpeningPictures.code,
        keyboard: keyboard,
        footer: [_main('sendOtp', id: const Key('askodoxSendOtp'), onTap: _sendOtp, busy: 'sending')],
        children: [
          _top(),
          _title('numberTitle'),
          const SizedBox(height: 12),
          MergeSemantics(
            key: const ValueKey('askodoxNumberField'),
            child: Semantics(
              label: _t('mobile'),
              // The whole number is seen at once, also with the phone's letters set very big.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.1,
                child: TextField(
                  key: const ValueKey('mobile-input'),
                  controller: _mobile,
                  enabled: !_busy,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
                  textDirection: TextDirection.ltr,
                  style: askodoxOpeningTitle(AskodoxLook.text, askodoxNarrowPhone(context) ? 21 : 24).copyWith(height: 1.3, letterSpacing: .6),
                  onSubmitted: (_) => _busy ? null : _sendOtp(),
                ),
              ),
            ),
          ),
          ..._trouble(),
          const SizedBox(height: 10),
          Text(_t('numberInfo'), style: askodoxOpeningText(AskodoxLook.muted, 16)),
          // Said only to who needs it: a number that does not start with +91.
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _mobile,
            builder: (_, value, __) => value.text.trimLeft().startsWith('+91')
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(_t('countryHint'), style: askodoxOpeningText(AskodoxLook.muted, 15)),
                  ),
          ),
          AskodoxDataNote('phone', telugu: _languageCode == 'te'),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('askodoxChangeLanguage'),
              onPressed: _busy ? null : () => setState(() => _step = 0),
              icon: const Icon(Icons.language_rounded),
              label: Text(_languageName(_languageCode)),
            ),
          ),
        ],
      );

  Widget _codePage(bool keyboard) => AskodoxOpeningFrame(
        picture: askodoxOpeningPictures.code,
        keyboard: keyboard,
        footer: [_main('verifyOtp', id: const Key('askodoxVerifyOtp'), onTap: _verifyOtp, busy: 'verifying')],
        children: [
          _top(),
          _title('codeTitle'),
          const SizedBox(height: 4),
          Text('${_t('codeSent')} ${_e164 == null ? _mobile.text.trim() : askodoxDisplayPhone(_e164!).replaceAll(' ', '\u00A0')}', // a number never breaks in two
              key: const Key('askodoxOtpSentTo'), style: askodoxOpeningText(AskodoxLook.text, 17)),
          if (_channel != null)
            Text(
                switch (_channel) {
                  'whatsapp' || 'whatsapp_template' => _t('sentWhatsapp'),
                  'firebase' || 'sms' => _t('sentSms'),
                  _ => '',
                },
                key: const Key('askodoxOtpChannel'),
                style: askodoxOpeningText(AskodoxLook.muted, 15)),
          const SizedBox(height: 14),
          AskodoxCodeBoxes(
            key: const ValueKey('askodoxCodeBoxes'),
            controller: _otp,
            focus: _otpFocus,
            enabled: !_busy,
            label: _t('otp'),
            onChanged: (value) {
              if (value.length == 6 && !_busy) _verifyOtp();
            },
          ),
          ..._trouble(),
          const SizedBox(height: 6),
          Wrap(alignment: WrapAlignment.spaceBetween, children: [
            TextButton(key: const Key('askodoxChangeNumber'), onPressed: _changeNumber, child: Text(_t('changeNumber'))),
            TextButton(
              key: const Key('askodoxResendOtp'),
              onPressed: _busy || _resendIn > 0 ? null : () => _sendOtp(resend: true),
              child: Text(_resendIn > 0 ? _t('resendIn').replaceFirst('{0}', '0:${_resendIn.toString().padLeft(2, '0')}') : _t('resend')),
            ),
          ]),
        ],
      );

  /// The name as it was heard; the box holds it and the person says yes, change or no. Nothing is kept before the yes.
  void _nameSaid(String words) {
    final name = askodoxNameFromSaid(words);
    setState(() {
      _error = name.length < 2 ? _t('invalidName') : null;
      _nameHeard = name.length < 2 ? '' : name;
      if (_nameHeard.isNotEmpty) _name.text = name;
    });
    // Said back, for who cannot read it. Only what was SAID here; typed words are never read aloud.
    if (_nameHeard.isEmpty || !askodoxEyeWatchOn) return;
    unawaited(ref
        .read(askodoxAnswerSpeakerProvider)(_t('nameAsk').replaceFirst('{0}', name), _languageCode)
        .then((_) {}, onError: (Object _) {}));
  }

  Widget _namePage(bool keyboard) {
    final heard = _nameHeard.isNotEmpty;
    final small = MediaQuery.sizeOf(context).height < 700;
    // ONE mic that stays itself wherever it stands (a global key): opening the keyboard or changing places never cuts a word off. A browser
    // has no such mic; while the keyboard is open the box needs the room.
    final mic = Offstage(
      key: const ValueKey('askodoxNameMicBlock'),
      offstage: keyboard,
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: AskodoxOpeningMic(
          small: small,
          child: AskodoxShowMe(
            active: _showMe,
            radius: 60,
            child: KeyedSubtree(
              key: const Key('askodoxNameMic'),
              child: AskodoxQuestionMic(
                key: _micKey,
                lang: _languageCode,
                always: true,
                followCentre: false,
                big: true,
                recordingInk: AskodoxLook.onAccent,
                maxDuration: const Duration(seconds: 15),
                stopWhenQuiet: const Duration(milliseconds: 1600),
                onTrouble: (line) => _announce(line),
                onPhase: (phase) {
                  if (!mounted) return;
                  setState(() {
                    _nameMic = phase;
                    if (phase != 'idle') _showMe = false; // it was found: no hand over the running mic
                  });
                },
                onText: _nameSaid,
              ),
            ),
          ),
        ),
      ),
    );
    final says = Padding(
      key: const ValueKey('askodoxNameMicLine'),
      padding: const EdgeInsets.only(top: 10),
      child: Text(
          _t(switch (_nameMic) {
            'recording' => 'nameListening',
            'reading' => 'nameReading',
            _ => heard ? 'nameHeard' : 'nameTap',
          }),
          key: const Key('askodoxNameMicSays'),
          textAlign: TextAlign.center,
          style: askodoxOpeningText(heard ? AskodoxLook.text : AskodoxLook.muted, 18)),
    );
    final heardFirst = small && heard; // on a small phone what was heard comes before the mic, above the three answers
    return AskodoxOpeningFrame(
      keyboard: keyboard,
      footer: [
        if (heard)
          AskodoxOpeningAnswers(
            yes: _t('yes'),
            change: _t('change'),
            no: _t('no'),
            onYes: _nameDone,
            onChange: () {
              setState(() => _nameHeard = '');
              _nameFocus.requestFocus();
              _name.selection = TextSelection.collapsed(offset: _name.text.length);
            },
            onNo: () => setState(() {
              _nameHeard = '';
              _name.clear();
            }),
          )
        else
          _main('next', id: const Key('askodoxNameNext'), onTap: _nameDone, hand: kIsWeb),
      ],
      children: [
        _top(),
        _title('nameTitle'),
        if (!kIsWeb && !heardFirst) mic,
        if (!kIsWeb && (!keyboard || heard)) says,
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('name-input'),
          focusNode: _nameFocus,
          controller: _name,
          keyboardType: TextInputType.name,
          textInputAction: TextInputAction.next,
          textCapitalization: TextCapitalization.words,
          enableSuggestions: true,
          autocorrect: true,
          textAlign: TextAlign.center,
          style: askodoxOpeningTitle(AskodoxLook.text, 24).copyWith(height: 1.35),
          onChanged: (_) {
            if (_nameHeard.isNotEmpty) setState(() => _nameHeard = ''); // typed over: an ordinary box again
          },
          onSubmitted: (_) => _nameDone(),
          decoration: InputDecoration(
              hintText: kIsWeb ? _t('name') : _t('nameHint'),
              hintMaxLines: 2,
              hintStyle: askodoxOpeningText(AskodoxLook.muted, 18)),
        ),
        if (!kIsWeb && heardFirst) mic,
        ..._trouble(),
        if (!kIsWeb) AskodoxDataNote('voice', telugu: _languageCode == 'te'),
      ],
    );
  }

  Widget _usePage() {
    void turn(String role) => setState(() => _roles.contains(role) ? _roles.remove(role) : _roles.add(role));
    Widget tile(String role, String picture, IconData icon) => AskodoxUseTile(
          key: ValueKey('askodoxSignUpRole-$role'),
          label: _t('use-$role'),
          picture: picture,
          icon: icon,
          picked: _roles.contains(role),
          onTap: role == 'buyer' ? null : () => turn(role), // everybody buys: that one stays on
        );
    return AskodoxOpeningFrame(
      footer: [_main('next', id: const Key('askodoxFinishSignUp'), onTap: _finish, busy: 'nameReading')],
      children: [
        _top(),
        _title('useTitle'),
        const SizedBox(height: 2),
        Text(_t('useInfo'), style: askodoxOpeningText(AskodoxLook.muted, 16)),
        const SizedBox(height: 14),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: tile('buyer', askodoxOpeningPictures.bag, Icons.shopping_bag_rounded)),
            const SizedBox(width: 12),
            Expanded(child: tile('seller', askodoxOpeningPictures.owner, Icons.storefront_rounded)),
          ]),
        ),
        for (final (role, icon) in const [
          ('service_provider', Icons.build_rounded),
          ('delivery_partner', Icons.delivery_dining_rounded),
          ('job_seeker', Icons.work_outline_rounded),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: AskodoxUseRow(
              key: ValueKey('askodoxSignUpRole-$role'),
              label: _t('use-$role'),
              icon: icon,
              picked: _roles.contains(role),
              onTap: () => turn(role),
            ),
          ),
        ..._trouble(),
      ],
    );
  }
}

/// Each language written in its own script (owner 2026-12-09: a neat language grid at the entrance).
const askodoxNativeLanguageName = <String, String>{
  'en': 'English', 'as': 'অসমীয়া', 'bn': 'বাংলা', 'brx': 'बड़ो', 'doi': 'डोगरी', 'gu': 'ગુજરાતી', 'hi': 'हिन्दी',
  'kn': 'ಕನ್ನಡ', 'ks': 'कॉशुर', 'kok': 'कोंकणी', 'mai': 'मैथिली', 'ml': 'മലയാളം', 'mni': 'মৈতৈলোন্', 'mr': 'मराठी',
  'ne': 'नेपाली', 'or': 'ଓଡ଼ିଆ', 'pa': 'ਪੰਜਾਬੀ', 'sa': 'संस्कृतम्', 'sat': 'ᱥᱟᱱᱛᱟᱲᱤ', 'sd': 'सिंधी', 'ta': 'தமிழ்',
  'te': 'తెలుగు', 'ur': 'اردو',
};

/// All 23 languages as (code, its own name, its English name): [first], then the ones most people here speak, then the rest.
List<(String, String, String)> askodoxLanguagesInOrder(String first) {
  final codes = <String>{
    first, 'te', 'hi', 'en', 'ta', 'kn', 'ml', 'mr', 'bn', 'gu', 'pa',
    for (final l in AskodoxLanguageCatalog.all) l.code,
  };
  return [
    for (final code in codes)
      if (AskodoxLanguageCatalog.supports(code))
        (code, askodoxNativeLanguageName[code] ?? AskodoxLanguageCatalog.byCode(code).name, AskodoxLanguageCatalog.byCode(code).name),
  ];
}

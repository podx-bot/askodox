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
import '../../../config/router/app_router.dart' show appRouterProvider;
import '../../../core/api/api_models.dart';
import '../../../core/auth/app_restart.dart';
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
import '../../location/application/location_controller.dart';
import '../../guide/in_app_guide.dart' show askodoxGuideById, askodoxGuideProvider, askodoxGuideSpeakerProvider;
import '../../home/domain/active_role.dart';
import '../../pos/data/payment_history_keep.dart' show askodoxPayAlertOwnerKey, askodoxPayAlertsSignedIn, askodoxPayVoiceAccountKeys;
import '../../pos/data/pos_payment_alerts.dart' show askodoxJoinStaffShopVoices, askodoxPaymentAlertsBridgeProvider;
import '../../pos/data/pos_repository.dart' show askodoxPosRepositoryProvider;
import '../../profile/data/user_profile_repository.dart';
import '../../privacy/domain/data_notes.dart';
import '../../../core/startup/startup_hint.dart';
import '../../guide/eye_bar.dart' show askodoxEyeOnProvider, askodoxEyeWatchOn, askodoxGuideSayProvider;
import '../domain/signup_voice.dart';
import 'package:podx/shared/widgets/askodox_brand.dart';
import '../../../shared/widgets/show_me_pulse.dart';
import '../../../core/i18n/talk_lines.dart';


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

  /// Owner 2026-11-26: before the number, the first open goes location (0) -> language (1) -> the helper's
  /// introduction (2) -> terms (3); 4 = the sign-in steps below (`_step`). Skipped when signing in again.
  // Owner 2026-12-04 (app audit + "only yes / no / stop"): the first open starts at the language. The location page and
  // the helper intro are no longer screens of their own: location is asked when a nearby answer needs it (and once on
  // the first Home open), the helper greets on Home. Stages: 1 language -> 3 terms -> 4 the sign-in steps.
  int _pre = 1;

  /// True when the four first-open screens were skipped (signing in again, or a language already chosen).
  bool _preSkipped = false;
  bool _locationAsked = false;
  bool _introSpoken = false;
  bool _termsRead = false;
  bool _termsTicked = false;
  final _termsScroll = ScrollController();
  static const _termsKey = 'askodox.terms.accepted.v1';
  bool _guideIntroAsked = false;

  /// Owner 2026-12-07: every sign-up step says its one line by itself (once), from the very first screen.
  String _spokenStage = '';
  bool _showMe = false;
  Timer? _showMeTimer;
  String? _spokenError;

  /// The step's main button pulses with a pointing hand for a while after its line is said (SHOW, not only say).
  Widget _show(Widget button) => AskodoxShowMe(active: _showMe, child: button);

  Future<void> _speakStage(String stage, {bool again = false}) async {
    if (stage.isEmpty || !askodoxEyeWatchOn || !mounted) return;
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
    if (!mounted) return;
    if (!again && askodoxSignupStageOf(pre: _pre, step: _step) != stage) return; // the person already moved on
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

  String _t(String key) {
    const values = <String, Map<String, String>>{
      'locTitle': {'en': 'Your location', 'te': 'మీ లొకేషన్', 'hi': 'आपकी लोकेशन'},
      'locBody': {
        'en': 'We need your place to show shops and work near you.',
        'te': 'మీ దగ్గర ఉన్న షాపులు, పనులు చూపించడానికి మీ చోటు కావాలి.',
        'hi': 'आपके पास की दुकानें और काम दिखाने के लिए आपकी जगह चाहिए।',
      },
      'locAuto': {'en': 'Taken automatically', 'te': 'ఆటోమేటిక్‌గా తీసుకున్నాం', 'hi': 'अपने-आप ले ली गई'},
      'locWaiting': {'en': 'Allow location when the phone asks', 'te': 'ఫోన్ అడిగినప్పుడు లొకేషన్‌కు అనుమతి ఇవ్వండి', 'hi': 'फ़ोन पूछे तो लोकेशन की अनुमति दें'},
      'locKept': {
        'en': 'Your place stays on your phone (your shop’s place, if you have one, is for customers). You can change it later by hand.',
        'te': 'మీ చోటు మీ ఫోన్‌లోనే ఉంటుంది (షాప్ ఉంటే, షాప్ చోటు మాత్రం కస్టమర్లకు). తర్వాత చేత్తో మార్చుకోవచ్చు.',
        'hi': 'आपकी जगह आपके फ़ोन में ही रहती है (दुकान हो तो दुकान की जगह ग्राहकों को दिखती है)। बाद में खुद बदल सकते हैं।',
      },
      'locAllow': {'en': 'Allow location', 'te': 'లొకేషన్ ఇవ్వండి', 'hi': 'लोकेशन की अनुमति दें'},
      'introHello': {'en': 'Hello', 'te': 'నమస్కారం', 'hi': 'नमस्ते'},
      'introBody1': {
        'en': 'I am your assistant. I will explain this app in full and help you get ready to use it.',
        'te': 'నేను మీ సహాయకురాలిని. ఈ యాప్ గురించి పూర్తిగా వివరంగా చెప్పి, మీరు వాడుకోవడానికి రెడీ చేయడంలో సహాయం చేస్తాను.',
        'hi': 'मैं आपकी सहायक हूँ। मैं आपको यह ऐप पूरा समझाऊँगी और इसे चलाने के लिए तैयार होने में मदद करूँगी।',
      },
      'introBody2': {
        'en': 'If you like, let us begin.',
        'te': 'మీకు ఇష్టమైతే మొదలుపెడదాం.',
        'hi': 'आपको ठीक लगे तो शुरू करें।',
      },
      'introHear': {'en': 'Hear it again', 'te': 'మళ్ళీ వినండి', 'hi': 'फिर से सुनें'},
      'introGo': {'en': 'OK, let us begin', 'te': 'ఓకే, మొదలుపెడదాం', 'hi': 'ठीक है, शुरू करें'},
      'termsTitle': {'en': 'Terms and conditions', 'te': 'నిబంధనలు, షరతులు', 'hi': 'नियम और शर्तें'},
      'termsHint': {
        'en': 'Read it fully and scroll to the end.',
        'te': 'పూర్తిగా చదివి, కింది వరకు స్క్రోల్ చేయండి.',
        'hi': 'पूरा पढ़ें और नीचे तक स्क्रॉल करें।',
      },
      'termsMore': {'en': 'More below. Read to the end to tick.', 'te': 'ఇంకా కింద ఉంది. చివరి వరకు చదివితే టిక్ చేయగలరు.', 'hi': 'नीचे और है। अंत तक पढ़ें, फिर टिक करें।'},
      'termsDone': {'en': 'You have read it all.', 'te': 'చివరి వరకు చదివారు.', 'hi': 'आपने पूरा पढ़ लिया।'},
      'termsCheck': {'en': 'I have read and I agree', 'te': 'నేను చదివాను, అంగీకరిస్తున్నాను', 'hi': 'मैंने पढ़ लिया, मैं सहमत हूँ'},
      'termsAccept': {'en': 'I agree', 'te': 'అంగీకరిస్తున్నాను', 'hi': 'मैं सहमत हूँ'},
      'terms1': {
        'en': 'This app uses your details only to help you.',
        'te': 'ఈ యాప్ మీకు సహాయం చేయడానికి మాత్రమే మీ వివరాలు వాడుతుంది.',
        'hi': 'यह ऐप आपकी जानकारी सिर्फ़ आपकी मदद के लिए इस्तेमाल करता है।',
      },
      'terms2': {
        'en': 'Your data is never sold or given to anyone.',
        'te': 'మీ డేటా ఎవరికీ అమ్మము, ఇవ్వము.',
        'hi': 'आपका डेटा किसी को बेचा या दिया नहीं जाता।',
      },
      'terms3': {
        'en': 'If you ask, all your data is deleted and does not stay in our database.',
        'te': 'మీరు కోరితే మీ డేటా మొత్తం తొలగిస్తాం, మా డేటాబేస్‌లో ఉండదు.',
        'hi': 'आप कहें तो आपका सारा डेटा हटा दिया जाता है, हमारे डेटाबेस में नहीं रहता।',
      },
      'terms4': {
        'en': 'ASKODOX never holds your money. Payment goes straight to the other person.',
        'te': 'మీ డబ్బు ASKODOX దగ్గర ఉండదు. చెల్లింపు నేరుగా అవతలి వారికే వెళ్తుంది.',
        'hi': 'आपका पैसा ASKODOX के पास नहीं रहता। पेमेंट सीधे सामने वाले को जाता है।',
      },
      'terms5': {
        'en': 'You choose what to tell. Anything you do not want to share can be left out.',
        'te': 'ఏం చెప్పాలో మీ ఇష్టం. చెప్పడం ఇష్టం లేనిది వదిలేయొచ్చు.',
        'hi': 'क्या बताना है आपकी मर्जी। जो न बताना चाहें, छोड़ सकते हैं।',
      },
      'terms6': {
        'en': 'If these terms change, we tell you before.',
        'te': 'ఈ నిబంధనలు మారితే మీకు ముందే చెప్తాం.',
        'hi': 'ये शर्तें बदलें तो हम पहले बताएँगे।',
      },
      'step': {'en': 'Step', 'te': 'దశ', 'hi': 'स्टेप'},
      'of': {'en': 'of', 'te': '/', 'hi': '/'},
      'languageTitle': {'en': 'Language', 'te': 'భాష', 'hi': 'भाषा'},
      'autoSelected': {
        'en': 'Device language selected automatically',
        'te': 'ఫోన్ భాష ఆటోమేటిక్‌గా ఎంపికైంది',
        'hi': 'डिवाइस की भाषा अपने-आप चुनी गई है',
      },
      'changeLanguage': {'en': 'Or choose another language', 'te': 'లేదా మరో భాషను ఎంచుకోండి', 'hi': 'या दूसरी भाषा चुनें'},
      'continue': {'en': 'Continue', 'te': 'కొనసాగించండి', 'hi': 'जारी रखें'},
      'mobileTitle': {'en': 'Sign in or create your account', 'te': 'సైన్ ఇన్ చేయండి లేదా కొత్త ఖాతా తెరవండి', 'hi': 'साइन इन करें या खाता बनाएँ'},
      'otpInfo': {
        'en': 'Enter your mobile number. We will send a 6-digit verification code.',
        'te': 'మీ మొబైల్ నంబర్ టైప్ చేయండి. 6 అంకెల వెరిఫికేషన్ కోడ్ పంపిస్తాము.',
        'hi': 'अपना मोबाइल नंबर दर्ज करें। हम 6 अंकों का वेरिफ़िकेशन कोड भेजेंगे।',
      },
      'countryHint': {
        'en': 'India: just the 10 digits. Other countries: start with + and the country code.',
        'te': 'భారత్: 10 అంకెలు చాలు. వేరే దేశాలు: +, కంట్రీ కోడ్‌తో మొదలుపెట్టండి.',
        'hi': 'भारत: सिर्फ़ 10 अंक। दूसरे देश: + और देश कोड से शुरू करें।',
      },
      'mobile': {'en': 'Mobile number', 'te': 'మొబైల్ నంబర్', 'hi': 'मोबाइल नंबर'},
      'sendOtp': {'en': 'Send OTP', 'te': 'OTP పంపండి', 'hi': 'OTP भेजें'},
      'sending': {'en': 'Sending…', 'te': 'పంపుతోంది…', 'hi': 'भेज रहे हैं…'},
      'verifyTitle': {'en': 'Verify OTP', 'te': 'OTP వెరిఫై చేయండి', 'hi': 'OTP वेरिफ़ाई करें'},
      'codeSent': {'en': 'Enter the code sent to', 'te': 'ఈ నంబర్‌కు పంపిన కోడ్ టైప్ చేయండి', 'hi': 'इस नंबर पर भेजा गया कोड दर्ज करें'},
      'otp': {'en': '6-digit OTP', 'te': '6 అంకెల OTP', 'hi': '6 अंकों का OTP'},
      'verifyOtp': {'en': 'Verify OTP', 'te': 'OTP వెరిఫై చేయండి', 'hi': 'OTP वेरिफ़ाई करें'},
      'verifying': {'en': 'Verifying…', 'te': 'వెరిఫై అవుతోంది…', 'hi': 'वेरिफ़ाई हो रहा है…'},
      'resend': {'en': 'Resend OTP', 'te': 'OTP మళ్లీ పంపండి', 'hi': 'OTP फिर भेजें'},
      'resendIn': {'en': 'Resend OTP in', 'te': 'OTP మళ్లీ పంపడానికి', 'hi': 'OTP दोबारा भेजने में'},
      'changeNumber': {'en': 'Change number', 'te': 'నంబర్ మార్చండి', 'hi': 'नंबर बदलें'},
      'retry': {'en': 'Try again', 'te': 'మళ్లీ ప్రయత్నించండి', 'hi': 'फिर कोशिश करें'},
      'profileTitle': {'en': 'Create your profile', 'te': 'మీ ప్రొఫైల్ తయారు చేయండి', 'hi': 'अपनी प्रोफ़ाइल बनाएँ'},
      'profileInfo': {
        'en': 'You can add or change your photo and other details later in Profile.',
        'te': 'ఫోటో, మిగతా వివరాలు తర్వాత ప్రొఫైల్‌లో చేర్చవచ్చు, మార్చవచ్చు.',
        'hi': 'फ़ोटो और दूसरी जानकारी बाद में Profile में जोड़ या बदल सकते हैं।',
      },
      'name': {'en': 'Your name', 'te': 'మీ పేరు', 'hi': 'आपका नाम'},
      'roleTitle': {'en': 'What will you use ASKODOX for?', 'te': 'ASKODOX ని దేనికి వాడతారు?', 'hi': 'आप ASKODOX किसलिए इस्तेमाल करेंगे?'},
      'roleInfo': {
        'en': 'Pick all that fit. You can change this any time in Profile -> My roles.',
        'te': 'సరిపోయేవన్నీ ఎంచుకోండి. ప్రొఫైల్ -> నా పాత్రలు పేజీలో ఎప్పుడైనా మార్చవచ్చు.',
        'hi': 'जो भी लागू हों चुनें। Profile में कभी भी बदल सकते हैं।',
      },
      'toAskodox': {'en': 'Continue to ASKODOX', 'te': 'ASKODOXలోకి వెళ్ళండి', 'hi': 'ASKODOX में जाएँ'},
      'invalidMobile': {
        'en': 'Enter a valid mobile number with country code.',
        'te': 'కంట్రీ కోడ్‌తో సరైన మొబైల్ నంబర్ టైప్ చేయండి.',
        'hi': 'देश कोड के साथ सही मोबाइल नंबर दर्ज करें।',
      },
      'invalidOtp': {'en': 'Enter the 6-digit OTP.', 'te': '6 అంకెల OTP టైప్ చేయండి.', 'hi': '6 अंकों का OTP दर्ज करें।'},
      'invalidName': {'en': 'Enter your name.', 'te': 'మీ పేరు టైప్ చేయండి.', 'hi': 'अपना नाम दर्ज करें।'},
      'network': {
        'en': 'No connection. Check the internet and try again.',
        'te': 'కనెక్షన్ లేదు. ఇంటర్నెట్ చూసి మళ్లీ ప్రయత్నించండి.',
        'hi': 'कनेक्शन नहीं है। इंटरनेट जाँचें और फिर कोशिश करें।',
      },
      'waitResend': {
        'en': 'A code was sent a moment ago. Enter it, or wait to request a new one.',
        'te': 'కొద్దిసేపటి క్రితం కోడ్ పంపాం. దాన్ని టైప్ చేయండి, లేదా కొత్తది కోసం కొంచెం ఆగండి.',
        'hi': 'अभी-अभी कोड भेजा गया। उसे दर्ज करें, या नए के लिए थोड़ा रुकें।',
      },
      'welcomeBack': {'en': 'Welcome back', 'te': 'మళ్లీ స్వాగతం', 'hi': 'फिर से स्वागत है'},
      'sentWhatsapp': {'en': 'Code sent on WhatsApp.', 'te': 'WhatsAppలో కోడ్ పంపాం.', 'hi': 'WhatsApp पर कोड भेजा गया।'},
      'sentSms': {'en': 'Code sent by SMS.', 'te': 'SMS ద్వారా కోడ్ పంపాం.', 'hi': 'SMS से कोड भेजा गया।'},
      'sessionLost': {
        'en': 'That code session was lost. Sending you a new code by SMS now.',
        'te': 'ఆ కోడ్ సెషన్ పోయింది. కొత్త కోడ్ ఇప్పుడే SMS లో పంపుతున్నాం.',
        'hi': 'वह कोड अब काम नहीं करेगा। अभी SMS से नया कोड भेज रहे हैं।',
      },
      'newCodeSent': {
        'en': 'New code sent. Enter the code from the newest SMS.',
        'te': 'కొత్త కోడ్ పంపాం. కొత్తగా వచ్చిన SMS లోని కోడ్ టైప్ చేయండి.',
        'hi': 'नया कोड भेजा गया। सबसे नए SMS का कोड दर्ज करें।',
      },
      'sentFirebase': {'en': 'Code sent by SMS (Google).', 'te': 'SMS ద్వారా కోడ్ పంపాం (Google).', 'hi': 'SMS से कोड भेजा गया (Google)।'},
      'unexpected': {
        'en': 'Something went wrong while sending the code. Try again.',
        'te': 'కోడ్ పంపుతున్నప్పుడు సమస్య వచ్చింది. మళ్లీ ప్రయత్నించండి.',
        'hi': 'कोड भेजते समय समस्या हुई। फिर कोशिश करें।',
      },
    };
    return askodoxTalk(values[key]?[_languageCode] ?? values[key]?['en'] ?? key);
  }

  String _languageName(String code) => AskodoxLanguageCatalog.byCode(code).name;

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
    _announce(network ? _t('network') : (failure.message ?? failure.localizedMessage(_languageCode)), retry: network);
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
    _announce('${_languageCode == 'te' ? te : en} (Firebase: $code$extra)',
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

  /// Every failure is visible: inline under the form AND as a snackbar above
  /// the keyboard (the inline text alone can sit behind the keyboard).
  void _announce(String message, {bool retry = false}) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
      _canRetry = retry;
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(
      key: const Key('askodoxSignInErrorSnack'),
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 6),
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
        _announce('${_languageCode == 'te' ? te : en} (Firebase: $_firebaseFallbackCode)\n'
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
      _announce(_languageCode == 'te' ? te : en, retry: true);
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
    setState(() => _step = 3);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _nameFocus.requestFocus();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted || !_nameFocus.hasFocus) return;
      await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  void _nameDone() {
    if (_name.text.trim().length < 2) {
      setState(() => _error = _t('invalidName'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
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

  void _useDeviceLanguage() {
    final code = _deviceLanguageCode();
    ref.read(appSettingsProvider.notifier).useSystemLocale();
    setState(() {
      _languageCode = code;
      _usingDeviceLanguage = true;
      _step = 1;
      if (_pre < 4) _pre = 3;
      _error = null;
    });
  }

  void _chooseLanguage(String code) {
    final normalized = AskodoxLanguageCatalog.normalize(code);
    ref.read(appSettingsProvider.notifier).setLocale(Locale(normalized));
    setState(() {
      _languageCode = normalized;
      _usingDeviceLanguage = false;
      _step = 1;
      if (_pre < 4) _pre = 3;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final stage = askodoxSignupStageOf(pre: _pre, step: _step);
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
    return Scaffold(
      body: SafeArea(
        child: Theme(
          data: Theme.of(context).copyWith(
            filledButtonTheme: FilledButtonThemeData(
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
            inputDecorationTheme: InputDecorationTheme(
                filled: true,
                fillColor: AskodoxLook.sheet,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: AskodoxLook.line, width: 1.5)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: AskodoxLook.line, width: 1.5)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: AskodoxLook.accentText, width: 2)))),
          child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Center(
              child: SizedBox(
                width: constraints.maxWidth > 520 ? 520 : double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Owner 2026-11-23: the guide ON / OFF switch, explained once on the first open.
                    const Align(alignment: Alignment.centerRight, child: AskodoxGuideChip()),
                    // Canvas intro header: a saffron "A" tile + the name, left aligned.
                    const Align(alignment: Alignment.centerLeft, child: AskodoxBrand(size: 40)),
                    const SizedBox(height: 8),
                    // First open = 6 steps (language, terms, number, code, name, side); signing in again skips the first
                    // two, so that run counts its own 4 (owner phone 2026-12-15: its first page said "step 2 of 5").
                    Row(children: [
                      Expanded(
                        child: Text(
                            _preSkipped
                                ? '${_t('step')} ${_step < 1 ? 1 : _step} ${_t('of')} 4'
                                : '${_t('step')} ${_pre < 4 ? (_pre <= 1 ? 1 : 2) : 2 + _step} ${_t('of')} 6',
                            key: const Key('askodoxOnboardingStepCount'),
                            style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
                      ),
                      // Owner 2026-12-07: hear this step's line again (it is said once by itself).
                      IconButton(
                        key: const Key('askodoxSignupHear'),
                        tooltip: _languageCode == 'te' ? 'మళ్ళీ వినిపించు' : 'Hear it again',
                        onPressed: () => unawaited(_speakStage(askodoxSignupStageOf(pre: _pre, step: _step), again: true)),
                        icon: Icon(Icons.volume_up_rounded, color: AskodoxLook.accentText),
                      ),
                    ]),
                    const SizedBox(height: 28),
                    if (_pre == 0) ..._locationStep(),
                    if (_pre == 1 || (_pre == 4 && _step == 0)) ..._languageStep(context),
                    if (_pre == 2) ..._helperIntroStep(),
                    if (_pre == 3) ..._termsStep(),
                    if (_pre >= 4 && _step == 1) ..._mobileStep(),
                    if (_pre >= 4 && _step == 2) ..._otpStep(),
                    if (_pre >= 4 && _step == 3) ..._profileStep(),
                    if (_pre >= 4 && _step == 4) ..._roleStep(),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Text(_error!,
                          key: const Key('askodoxSignInError'),
                          style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600)),
                      if (_canRetry)
                        TextButton.icon(
                          key: const Key('askodoxSignInRetry'),
                          onPressed: _busy ? null : (_step == 2 ? _verifyOtp : _sendOtp),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(_t('retry')),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }

  /// Step 1 (owner 2026-11-26): the place is taken by itself -- the phone's own Allow dialog, then the town's name.
  List<Widget> _locationStep() {
    if (!_locationAsked && LocationController.askOnStart) {
      _locationAsked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(ref.read(locationControllerProvider.notifier).requestPermission());
      });
    }
    final place = ref.watch(locationControllerProvider).displayLocation;
    return [
      Text(_t('locTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      Text(_t('locBody')),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const Icon(Icons.my_location_rounded),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(place == null ? _t('locWaiting') : _t('locAuto'),
                    key: const Key('askodoxOnboardLocation'), style: const TextStyle(fontWeight: FontWeight.w700)),
                if (place != null) ...[const SizedBox(height: 4), Text(place)],
              ]),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Text(_t('locKept'), style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
      AskodoxDataNote('location', telugu: _languageCode == 'te'),
      const SizedBox(height: 14),
      // Canvas "Perm": what the app will ask the phone for, and why, one row each.
      for (final (icon, en, te) in const [
        (Icons.location_on_rounded, 'Location|Taken automatically', 'లొకేషన్|ఆటోమేటిక్‌గా తీసుకుంటాను'),
        (Icons.sms_rounded, 'SMS|For payment sound', 'SMS|పేమెంట్ సౌండ్ కోసం'),
        (Icons.photo_camera_rounded, 'Camera & photos|For item and bill photos', 'కెమెరా & ఫోటోలు|ఐటెమ్ ఫోటో, బిల్ ఫోటో కోసం'),
        (Icons.mic_rounded, 'Mic|To speak instead of typing', 'మైక్|మాట్లాడి చెప్పడానికి'),
        (Icons.notifications_rounded, 'Notifications|For payments and reminders', 'నోటిఫికేషన్లు|పేమెంట్, రిమైండర్ల కోసం'),
      ])
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
              color: AskodoxLook.sheet,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AskodoxLook.line, width: 1.5)),
          child: Row(children: [
            Icon(icon, color: AskodoxLook.accentText),
            const SizedBox(width: 12),
            Expanded(
              child: Builder(builder: (_) {
                final parts = (_languageCode == 'te' ? te : en).split('|');
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(parts[0], style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(parts[1], style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
                ]);
              }),
            ),
          ]),
        ),
      AskodoxDataNote('voice', telugu: _languageCode == 'te'),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('askodoxLocationContinue'),
        onPressed: () => setState(() => _pre = 1),
        child: Text(_t('continue')),
      ),
      if (place == null)
        TextButton(
          key: const Key('askodoxLocationAllow'),
          onPressed: () => unawaited(ref.read(locationControllerProvider.notifier).requestPermission()),
          child: Text(_t('locAllow')),
        ),
    ];
  }

  /// Step 3: the helper (a Telugu-sounding woman's voice, the app's one voice) says hello and offers to get the person ready.
  List<Widget> _helperIntroStep() {
    final line = '${_t('introBody1')} ${_t('introBody2')}';
    if (!_introSpoken && LocationController.askOnStart) {
      _introSpoken = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(ref.read(askodoxGuideSpeakerProvider)('${_t('introHello')}. $line', _languageCode));
      });
    }
    return [
      Center(child: Icon(Icons.record_voice_over_rounded, size: 72, color: Theme.of(context).colorScheme.primary)),
      const SizedBox(height: 16),
      Text(_t('introHello'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_t('introBody1'), style: const TextStyle(fontSize: 15)),
            const SizedBox(height: 10),
            Text(_t('introBody2'), style: const TextStyle(fontSize: 15)),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        key: const Key('askodoxIntroHear'),
        onPressed: () => unawaited(ref.read(askodoxGuideSpeakerProvider)('${_t('introHello')}. $line', _languageCode).catchError((_) {})),
        icon: const Icon(Icons.volume_up_rounded),
        label: Text(_t('introHear')),
      ),
      const SizedBox(height: 8),
      FilledButton(key: const Key('askodoxIntroGo'), onPressed: () => setState(() => _pre = 3), child: Text(_t('introGo'))),
    ];
  }

  /// Step 4: the terms are opened as a page to read; the tick unlocks only after the person has scrolled to the end.
  List<Widget> _termsStep() {
    void check() {
      if (!_termsScroll.hasClients || _termsRead) return;
      final p = _termsScroll.position;
      if (p.maxScrollExtent <= 0 || p.pixels >= p.maxScrollExtent - 8) setState(() => _termsRead = true);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => check());
    final lines = [for (var i = 1; i <= 6; i++) '$i. ${_t('terms$i')}'];
    return [
      Text(_t('termsTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      Text(_t('termsHint')),
      const SizedBox(height: 12),
      Container(
        height: 300,
        decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(20), border: Border.all(color: AskodoxLook.adapt(const Color(0xFFFCEED9)))),
        child: NotificationListener<ScrollNotification>(
          onNotification: (_) {
            check();
            return false;
          },
          child: Scrollbar(
            controller: _termsScroll,
            thumbVisibility: true,
            child: ListView(
              key: const Key('askodoxTermsScroll'),
              controller: _termsScroll,
              padding: const EdgeInsets.all(16),
              children: [for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(l, style: const TextStyle(fontSize: 14, height: 1.6)))],
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text(_termsRead ? _t('termsDone') : _t('termsMore'),
          style: TextStyle(fontSize: 12.5, color: _termsRead ? AskodoxLook.adapt(const Color(0xFF2A8450)) : AskodoxLook.adapt(const Color(0xFF57432F)))),
      CheckboxListTile(
        key: const Key('askodoxTermsTick'),
        value: _termsTicked,
        onChanged: _termsRead ? (v) => setState(() => _termsTicked = v == true) : null,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(_t('termsCheck')),
      ),
      _show(FilledButton(
        key: const Key('askodoxTermsAccept'),
        onPressed: _termsRead && _termsTicked ? _acceptTerms : null,
        child: Text(_t('termsAccept')),
      )),
    ];
  }

  Future<void> _acceptTerms() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_termsKey, true);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _pre = 4;
      _step = 1;
    });
  }

  List<Widget> _languageStep(BuildContext context) => [
        Text(_t('languageTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Icon(Icons.language_rounded),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_t('autoSelected'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text('${_languageName(_deviceLanguageCode())} • Auto'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(key: const Key('askodoxLanguageContinue'), onPressed: _useDeviceLanguage, child: Text('${_t('continue')} • ${_languageName(_deviceLanguageCode())}')),
        const SizedBox(height: 20),
        Text(_t('changeLanguage'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        // Owner phone 2026-12-09 ("the entrance looks very ugly"): a neat 2-column grid, each language in its own
        // script with the English name under it -- not one long list of 23 tall rows.
        LayoutBuilder(builder: (context, box) {
          final w = (box.maxWidth - 10) / 2;
          return Wrap(spacing: 10, runSpacing: 10, children: [
            for (final language in AskodoxLanguageCatalog.all)
              SizedBox(
                width: w,
                child: Builder(builder: (context) {
                  final chosen = !_usingDeviceLanguage && language.code == _languageCode;
                  final native = askodoxNativeLanguageName[language.code] ?? language.name;
                  return Material(
                    color: chosen ? AskodoxLook.bg : AskodoxLook.sheet,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: chosen ? AskodoxLook.accentText : AskodoxLook.line, width: 1.5)),
                    child: InkWell(
                      key: ValueKey('askodoxLanguageBox-${language.code}'),
                      customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      onTap: () => _chooseLanguage(language.code),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                              Text(native,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                              if (native != language.name)
                                Text(language.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.5, color: AskodoxLook.muted)),
                            ]),
                          ),
                          if (chosen) Icon(Icons.check_circle_rounded, color: AskodoxLook.accentText, size: 20),
                        ]),
                      ),
                    ),
                  );
                }),
              ),
          ]);
        }),
      ];

  List<Widget> _mobileStep() => [
        Text(_t('mobileTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(_t('otpInfo')),
        const SizedBox(height: 18),
        TextField(
          key: const ValueKey('mobile-input'),
          controller: _mobile,
          enabled: !_busy,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
          onSubmitted: (_) => _busy ? null : _sendOtp(),
          decoration: InputDecoration(
              labelText: _t('mobile'), helperText: _t('countryHint'), helperMaxLines: 2, border: const OutlineInputBorder()),
        ),
        AskodoxDataNote('phone', telugu: _languageCode == 'te'),
        const SizedBox(height: 16),
        _show(FilledButton(
          key: const Key('askodoxSendOtp'),
          onPressed: _busy ? null : _sendOtp,
          child: _busy
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Text(_t('sending')),
                ])
              : Text(_t('sendOtp')),
        )),
        TextButton(
          onPressed: _busy ? null : () => setState(() => _step = 0),
          child: Text('${_t('languageTitle')}: ${_usingDeviceLanguage ? '${_languageName(_deviceLanguageCode())} (Auto)' : _languageName(_languageCode)}'),
        ),
      ];

  List<Widget> _otpStep() => [
        Text(_t('verifyTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text('${_t('codeSent')} ${_e164 == null ? _mobile.text.trim() : askodoxDisplayPhone(_e164!)}',
            key: const Key('askodoxOtpSentTo')),
        if (_channel != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
                switch (_channel) {
                  'whatsapp' || 'whatsapp_template' => _t('sentWhatsapp'),
                  'firebase' => _t('sentFirebase'),
                  'sms' => _t('sentSms'),
                  _ => '',
                },
                key: const Key('askodoxOtpChannel'),
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFF4E3C2A)))),
          ),
        const SizedBox(height: 18),
        TextField(
          key: const ValueKey('otp-input'),
          controller: _otp,
          focusNode: _otpFocus,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          // No autofillHints.oneTimeCode: that hint makes Google's own SMS-code
          // autofill start its own SMS request (a popup over the app) -- the same
          // inactive / resumed jump that broke Firebase's session. The code comes
          // from Firebase auto-retrieval or is typed (6 digits verify at once).
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 6,
          onChanged: (value) {
            if (value.length == 6 && !_busy) _verifyOtp();
          },
          decoration: InputDecoration(labelText: _t('otp'), border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        _show(FilledButton(
          key: const Key('askodoxVerifyOtp'),
          onPressed: _busy ? null : _verifyOtp,
          child: _busy
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Text(_t('verifying')),
                ])
              : Text(_t('verifyOtp')),
        )),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          TextButton(
            key: const Key('askodoxChangeNumber'),
            onPressed: _changeNumber,
            child: Text(_t('changeNumber')),
          ),
          TextButton(
            key: const Key('askodoxResendOtp'),
            onPressed: _busy || _resendIn > 0 ? null : () => _sendOtp(resend: true),
            child: Text(_resendIn > 0
                ? '${_t('resendIn')} 0:${_resendIn.toString().padLeft(2, '0')}'
                : _t('resend')),
          ),
        ]),
      ];

  List<Widget> _profileStep() => [
        Text(_t('profileTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(_t('profileInfo')),
        const SizedBox(height: 18),
        TextField(
          key: const ValueKey('name-input'),
          focusNode: _nameFocus,
          controller: _name,
          autofocus: true,
          keyboardType: TextInputType.name,
          textInputAction: TextInputAction.next,
          textCapitalization: TextCapitalization.words,
          enableSuggestions: true,
          autocorrect: true,
          onTap: () {
            if (!_nameFocus.hasFocus) _nameFocus.requestFocus();
          },
          onSubmitted: (_) => _nameDone(),
          decoration: InputDecoration(labelText: _t('name'), border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        _show(FilledButton(key: const Key('askodoxNameNext'), onPressed: _nameDone, child: Text(_t('continue')))),
      ];

  List<Widget> _roleStep() => [
        Text(_t('roleTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(_t('roleInfo')),
        const SizedBox(height: 14),
        for (final r in askodoxSignUpRoles)
          CheckboxListTile(
            key: ValueKey('askodoxSignUpRole-${r.$1}'),
            value: _roles.contains(r.$1),
            onChanged: r.$1 == 'buyer'
                ? null
                : (on) => setState(() => on == true ? _roles.add(r.$1) : _roles.remove(r.$1)),
            title: Text(_languageCode == 'te' ? r.$4 : r.$3),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        const SizedBox(height: 12),
        _show(FilledButton(key: const Key('askodoxFinishSignUp'), onPressed: _busy ? null : _finish, child: Text(_t('toAskodox')))),
      ];
}

/// Each language written in its own script (owner 2026-12-09: a neat language grid at the entrance).
const askodoxNativeLanguageName = <String, String>{
  'en': 'English', 'as': 'অসমীয়া', 'bn': 'বাংলা', 'brx': 'बड़ो', 'doi': 'डोगरी', 'gu': 'ગુજરાતી', 'hi': 'हिन्दी',
  'kn': 'ಕನ್ನಡ', 'ks': 'कॉशुर', 'kok': 'कोंकणी', 'mai': 'मैथिली', 'ml': 'മലയാളം', 'mni': 'মৈতৈলোন্', 'mr': 'मराठी',
  'ne': 'नेपाली', 'or': 'ଓଡ଼ିଆ', 'pa': 'ਪੰਜਾਬੀ', 'sa': 'संस्कृतम्', 'sat': 'ᱥᱟᱱᱛᱟᱲᱤ', 'sd': 'सिंधी', 'ta': 'தமிழ்',
  'te': 'తెలుగు', 'ur': 'اردو',
};

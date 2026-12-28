import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/push_registration.dart' show AskodoxFirebaseConfig;
import 'auth_log.dart';
import '../i18n/talk_lines.dart';

/// Firebase phone sign-in behind one seam (tests use a fake).
///
/// Firebase sends the SMS and proves the number; the app then hands the
/// Firebase ID token to ASKODOX (POST /onboarding/firebase/verify), which
/// verifies it on the server before any session exists. The code itself is
/// never stored or logged.
sealed class AskodoxPhoneAuthStart {
  const AskodoxPhoneAuthStart();
}

class AskodoxPhoneCodeSent extends AskodoxPhoneAuthStart {
  const AskodoxPhoneCodeSent(this.verificationId, this.resendToken);
  final String verificationId;
  final int? resendToken;
}

/// Android verified the SMS by itself (auto-retrieval / instant verification).
class AskodoxPhoneAutoVerified extends AskodoxPhoneAuthStart {
  const AskodoxPhoneAutoVerified(this.idToken);
  final String idToken;
}

class AskodoxPhoneAuthFailed extends AskodoxPhoneAuthStart {
  const AskodoxPhoneAuthFailed(this.code, [this.detail]);
  final String code;

  /// Firebase's own message (digits redacted) -- shown for 'unknown' errors.
  final String? detail;
}

/// ONE Firebase phone verification, whatever order its callbacks arrive in.
///
/// Firebase can call `verificationFailed` and still send the SMS and call
/// `codeSent` afterwards (seen on APK 1334 after the reCAPTCHA browser step:
/// "Firebase: unknown" while the SMS arrived). A one-shot "first callback
/// wins" result then hides the code step forever. Here:
/// * a SOFT failure (unknown / web-context / missing-activity ...) waits
///   [grace] for a `codeSent` before it is reported;
/// * `codeSent` / auto-verification arriving AFTER a reported failure are
///   delivered to [onLate] (the screen then opens the code step);
/// * a failure arriving after `codeSent` never overrides it (no false error,
///   no false success: the code step still needs the real SMS code).
class AskodoxPhoneVerificationSession {
  AskodoxPhoneVerificationSession({this.grace = const Duration(seconds: 25), this.onLate});

  static const softFailures = {
    'unknown',
    'web-context-cancelled',
    'web-context-already-presented',
    'web-internal-error',
    'web-network-request-failed',
    'missing-activity-for-recaptcha',
  };

  final Duration grace;
  final void Function(AskodoxPhoneAuthStart event)? onLate;
  final _done = Completer<AskodoxPhoneAuthStart>();
  Timer? _graceTimer;
  AskodoxPhoneAuthFailed? _pending;

  Future<AskodoxPhoneAuthStart> get result => _done.future;
  bool get settled => _done.isCompleted;

  void _settle(AskodoxPhoneAuthStart event) {
    if (!_done.isCompleted) {
      _graceTimer?.cancel();
      askodoxAuthLog('firebase.settled', {
        'result': switch (event) {
          AskodoxPhoneCodeSent() => 'code_sent',
          AskodoxPhoneAutoVerified() => 'auto_verified',
          AskodoxPhoneAuthFailed(:final code) => 'failed_$code',
        },
      });
      _done.complete(event);
    } else if (event is! AskodoxPhoneAuthFailed) {
      askodoxAuthLog('firebase.late_event', {'event': event is AskodoxPhoneCodeSent ? 'code_sent' : 'auto_verified'});
      onLate?.call(event);
    }
  }

  void codeSent(String verificationId, int? resendToken) {
    askodoxAuthLog('firebase.code_sent', {'after_failure': _pending != null || settled});
    _settle(AskodoxPhoneCodeSent(verificationId, resendToken));
  }

  void autoVerified(String idToken) {
    askodoxAuthLog('firebase.auto_verified', {'after_failure': _pending != null || settled});
    _settle(AskodoxPhoneAutoVerified(idToken));
  }

  void failed(String code, [String? message]) {
    final detail = message == null ? null : askodoxRedactDigits(message).trim();
    askodoxAuthLog('firebase.verification_failed', {'code': code, 'settled': settled, 'message': detail ?? ''});
    if (_done.isCompleted) return; // never overrides a code that was already sent
    final failure = AskodoxPhoneAuthFailed(code, detail);
    if (softFailures.contains(code)) {
      _pending ??= failure;
      _graceTimer ??= Timer(grace, () => _settle(_pending!));
      return;
    }
    _settle(failure);
  }

  /// No answer at all in time: the pending soft failure, else 'timeout'.
  void expire() {
    askodoxAuthLog('firebase.expired', {'pending': _pending?.code ?? 'none', 'settled': settled});
    _settle(_pending ?? const AskodoxPhoneAuthFailed('timeout'));
  }

  void dispose() => _graceTimer?.cancel();
}

class AskodoxPhoneAuthError implements Exception {
  const AskodoxPhoneAuthError(this.code, [this.detail]);
  final String code;

  /// Firebase's own message (digits redacted) -- shown for 'unknown' errors.
  final String? detail;
  @override
  String toString() => 'AskodoxPhoneAuthError($code)';
}

abstract class AskodoxPhoneAuth {
  /// This build can use Firebase phone sign-in (Firebase values present).
  bool get available;

  /// Starts verification. [onLate] receives a `codeSent` / auto-verification
  /// that arrives after the returned result (see AskodoxPhoneVerificationSession).
  Future<AskodoxPhoneAuthStart> start(String e164,
      {int? resendToken, void Function(AskodoxPhoneAuthStart event)? onLate});

  /// The Firebase ID token for the typed code (throws [AskodoxPhoneAuthError]).
  Future<String> confirm(String verificationId, String code);

  /// A fresh Firebase ID token of the person already signed in with Firebase on this phone (Google SMS proved the
  /// number earlier), or null. Used ONLY to renew an ASKODOX session silently after a 401 (session_renew.dart);
  /// the server still refuses it for a deleted / test-reset account.
  Future<String?> currentIdToken();

  Future<void> signOut();
}

/// Firebase codes that mean "this code step lost its verification session" (the id was lost, replaced, or ran
/// out): the person is not at fault -- a NEW code is sent at once (onboarding `_recoverLostSession`).
const askodoxLostSessionCodes = {
  'invalid-verification-id',
  'missing-verification-id',
  'session-lost',
  'session-expired',
  'code-expired',
};

/// The build tag sent with sign-in traces: CI emulator builds ("e2e-") and the web build ("web-") are never mixed
/// with real phones in the server's "signin.trace" log (owner 2026-12-07: six "app=1" failures were the CI
/// emulator test, which sends a FAKE verification id on purpose).
String askodoxTraceAppTag(int build, {required bool e2e, required bool web}) {
  if (e2e) return 'e2e-$build';
  if (web) return 'web-$build';
  return build <= 1 ? 'dev-$build' : '$build';
}

/// How long Firebase waits to read the SMS by itself (auto-retrieval) before
/// the person types the code. Never zero: zero switches auto-retrieval off.
const askodoxFirebaseAutoRetrievalTimeout = Duration(seconds: 60);

class FirebasePhoneAuth implements AskodoxPhoneAuth {
  const FirebasePhoneAuth();

  @override
  bool get available => AskodoxFirebaseConfig.configured;

  @override
  Future<AskodoxPhoneAuthStart> start(String e164,
      {int? resendToken, void Function(AskodoxPhoneAuthStart event)? onLate}) async {
    try {
      if (!await AskodoxFirebaseConfig.ensureInitialized()) return const AskodoxPhoneAuthFailed('not-configured');
    } on FirebaseException catch (e) {
      return AskodoxPhoneAuthFailed('init-${e.code}');
    } catch (_) {
      return const AskodoxPhoneAuthFailed('init-failed');
    }
    try {
      return kIsWeb ? await _startWeb(e164) : await _start(e164, resendToken, onLate);
    } on FirebaseAuthException catch (e) {
      askodoxAuthLog('firebase.start_exception', {'code': e.code});
      return AskodoxPhoneAuthFailed(e.code, e.message == null ? null : askodoxRedactDigits(e.message!));
    } on FirebaseException catch (e) {
      return AskodoxPhoneAuthFailed(e.code);
    } catch (e) {
      // Platform errors (e.g. a missing native config) must never leave the
      // button spinning silently.
      return AskodoxPhoneAuthFailed('platform-${e.runtimeType}');
    }
  }

  /// Web: `verifyPhoneNumber` does not exist in the browser; Firebase sends the SMS through
  /// `signInWithPhoneNumber` (invisible reCAPTCHA) and gives a [ConfirmationResult]. That object IS the session:
  /// it is kept here by its verification id, so the code typed later is confirmed on the SAME session as the last
  /// send (a newer send replaces it; the code step always holds the newest id).
  static final Map<String, ConfirmationResult> _webSessions = {};

  Future<AskodoxPhoneAuthStart> _startWeb(String e164) async {
    askodoxAuthLog('firebase.verify_start', {'resend': false, 'web': true});
    final result = await FirebaseAuth.instance.signInWithPhoneNumber(e164);
    askodoxAuthLog('firebase.verify_requested', {'web': true});
    final id = result.verificationId;
    _webSessions
      ..clear()
      ..[id] = result;
    askodoxAuthLog('firebase.code_sent', {'after_failure': false, 'web': true});
    return AskodoxPhoneCodeSent(id, null);
  }

  Future<String> _confirmWeb(String verificationId, String code) async {
    final session = _webSessions[verificationId];
    if (session == null) {
      // The page was reloaded (or another tab sent a newer code): this code step has no session any more.
      askodoxAuthLog('firebase.confirm_failed', {'code': 'session-lost', 'message': '', 'web': true});
      throw const AskodoxPhoneAuthError('session-lost');
    }
    final user = (await session.confirm(code)).user;
    final token = await user?.getIdToken();
    if (token == null) throw const AskodoxPhoneAuthError('no-id-token');
    _webSessions.remove(verificationId);
    return token;
  }

  Future<AskodoxPhoneAuthStart> _start(
      String e164, int? resendToken, void Function(AskodoxPhoneAuthStart event)? onLate) async {
    // The callbacks stay registered after this method returns; the session
    // routes anything that arrives later to [onLate].
    final session = AskodoxPhoneVerificationSession(onLate: onLate);
    askodoxAuthLog('firebase.verify_start', {'resend': resendToken != null});
    await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: e164,
      forceResendingToken: resendToken,
      // Firebase's own SMS auto-retrieval ON (owner 2026-12-03): it reads the
      // code through the SMS Retriever API (no popup, no SMS permission) and
      // calls verificationCompleted -> signed in by itself. ASKODOX's SMS User
      // Consent prompt is gone from sign-in: that popup made every verify fail
      // with invalid-verification-id, and its broadcast (no message text) is
      // what crashed Firebase's receiver on APK 1339 -- so never start the
      // consent prompt again while this is on. Typing the code always works.
      timeout: askodoxFirebaseAutoRetrievalTimeout,
      verificationCompleted: (credential) async {
        try {
          final user = (await FirebaseAuth.instance.signInWithCredential(credential)).user;
          final token = await user?.getIdToken();
          if (token == null) {
            session.failed('no-id-token');
          } else {
            session.autoVerified(token);
          }
        } on FirebaseAuthException catch (e) {
          session.failed(e.code, e.message);
        }
      },
      verificationFailed: (e) => session.failed(e.code, e.message),
      codeSent: (verificationId, token) => session.codeSent(verificationId, token),
      codeAutoRetrievalTimeout: (_) => askodoxAuthLog('firebase.auto_retrieval_timeout'),
    );
    askodoxAuthLog('firebase.verify_requested');
    // The reCAPTCHA browser step can take a while; the session itself waits.
    final expiry = Timer(const Duration(seconds: 120), session.expire);
    try {
      return await session.result;
    } finally {
      expiry.cancel();
    }
  }

  @override
  Future<String> confirm(String verificationId, String code) async {
    try {
      // The Firebase app must exist before the credential is made (production log: firebase.confirm_failed
      // code=no-app "No Firebase App '[DEFAULT]'" -- start() had not run in this app process, e.g. after a restart
      // with the code already sent). Single-flight init, same as start().
      if (!await AskodoxFirebaseConfig.ensureInitialized()) {
        askodoxAuthLog('firebase.confirm_failed', {'code': 'not-configured', 'message': ''});
        throw const AskodoxPhoneAuthError('not-configured');
      }
      if (kIsWeb) return await _confirmWeb(verificationId, code);
      final credential = PhoneAuthProvider.credential(verificationId: verificationId, smsCode: code);
      final user = (await FirebaseAuth.instance.signInWithCredential(credential)).user;
      final token = await user?.getIdToken();
      if (token == null) throw const AskodoxPhoneAuthError('no-id-token');
      return token;
    } on FirebaseAuthException catch (e) {
      final detail = e.message == null ? null : askodoxRedactDigits(e.message!).trim();
      askodoxAuthLog('firebase.confirm_failed', {'code': e.code, 'message': detail ?? ''});
      throw AskodoxPhoneAuthError(e.code, detail);
    } on AskodoxPhoneAuthError {
      rethrow;
    } on FirebaseException catch (e) {
      // A plain FirebaseException (not an auth one) used to be reported only as "platform-FirebaseException",
      // hiding its real code (owner phone test 2026-11-19: verify failed 20 ms after the code was filled).
      final detail = e.message == null ? null : askodoxRedactDigits(e.message!).trim();
      askodoxAuthLog('firebase.confirm_failed', {'code': e.code, 'plugin': e.plugin, 'message': detail ?? ''});
      throw AskodoxPhoneAuthError('${e.plugin}-${e.code}', detail);
    } catch (e) {
      throw AskodoxPhoneAuthError('platform-${e.runtimeType}');
    }
  }

  @override
  Future<String?> currentIdToken() async {
    try {
      if (!await AskodoxFirebaseConfig.ensureInitialized()) return null;
      return await FirebaseAuth.instance.currentUser?.getIdToken(true);
    } catch (_) {
      return null; // no Firebase user / offline: the caller treats it as "cannot renew silently"
    }
  }

  @override
  Future<void> signOut() async {
    if (!AskodoxFirebaseConfig.configured) return;
    try {
      if (await AskodoxFirebaseConfig.ensureInitialized()) await FirebaseAuth.instance.signOut();
    } catch (_) {}
  }
}

/// Emulator end-to-end tests only (CI `otp-autofill-e2e`): Firebase is not
/// asked to SEND an SMS (the emulator gets one from the test script); the
/// typed / autofilled code still goes through the REAL Firebase confirm. Never
/// set for any build that is published.
const askodoxE2eFakeSmsSend = bool.fromEnvironment('ASKODOX_E2E_FAKE_SMS_SEND');

class AskodoxE2ePhoneAuth implements AskodoxPhoneAuth {
  const AskodoxE2ePhoneAuth();
  static const _real = FirebasePhoneAuth();

  @override
  bool get available => _real.available;

  @override
  Future<AskodoxPhoneAuthStart> start(String e164,
      {int? resendToken, void Function(AskodoxPhoneAuthStart event)? onLate}) async {
    askodoxAuthLog('firebase.e2e_fake_send');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return const AskodoxPhoneCodeSent('askodox-e2e-not-a-real-verification', null);
  }

  @override
  Future<String> confirm(String verificationId, String code) => _real.confirm(verificationId, code);

  @override
  Future<String?> currentIdToken() => _real.currentIdToken();

  @override
  Future<void> signOut() => _real.signOut();
}

final askodoxPhoneAuthProvider =
    Provider<AskodoxPhoneAuth>((ref) => askodoxE2eFakeSmsSend ? const AskodoxE2ePhoneAuth() : const FirebasePhoneAuth());

/// What to tell the person for a Firebase error code (English, Telugu).
(String, String) askodoxPhoneAuthMessage(String code) => switch (code) {
      'invalid-verification-code' => ('Incorrect OTP.', askodoxTalk('OTP తప్పు.')),
      'invalid-verification-id' || 'missing-verification-id' || 'session-lost' => (
          'This code step lost its session. Tap Resend OTP for a new code.',
          askodoxTalk('ఈ కోడ్ సెషన్ పోయింది. కొత్త కోడ్ కోసం "OTP మళ్లీ పంపండి" నొక్కండి.')
        ),
      'session-expired' || 'code-expired' => ('OTP expired. Request a new OTP.', 'OTP గడువు ముగిసింది. కొత్త OTP అడగండి.'),
      'too-many-requests' || 'quota-exceeded' => (
          'Too many attempts. Please wait and try again.',
          askodoxTalk('చాలా ప్రయత్నాలు. కొద్దిసేపు ఆగి మళ్లీ ప్రయత్నించండి.')
        ),
      'network-request-failed' || 'timeout' => (
          'The connection to Google broke while sending the code. Check the internet, stay in ASKODOX until the code '
              'arrives, and try again.',
          askodoxTalk('కోడ్ పంపుతున్నప్పుడు Googleతో కనెక్షన్ తెగిపోయింది. ఇంటర్నెట్ చూసి, కోడ్ వచ్చే వరకు ASKODOXలోనే ఉండి, మళ్లీ ప్రయత్నించండి.')
        ),
      'invalid-phone-number' => ('Enter a valid mobile number with country code.', 'కంట్రీ కోడ్‌తో సరైన మొబైల్ నంబర్ టైప్ చేయండి.'),
      'app-not-authorized' || 'invalid-app-credential' || 'missing-client-identifier' => (
          'This app is not yet authorised for phone sign-in in Firebase (release SHA fingerprints).',
          'Firebaseలో ఈ యాప్‌కు ఫోన్ సైన్-ఇన్ అనుమతి ఇంకా లేదు (release SHA fingerprints).'
        ),
      'operation-not-allowed' => (
          'Phone sign-in is not switched on in Firebase.',
          'Firebaseలో ఫోన్ సైన్-ఇన్ ఆన్ చేయలేదు.'
        ),
      _ => ('Verification failed. Try again.', askodoxTalk('ధృవీకరణ విఫలమైంది. మళ్లీ ప్రయత్నించండి.')),
    };

/// A Firebase failure caused by the network connection itself (the request
/// never got its answer) -- Firebase reports some of them as 'unknown' with the
/// socket error in its message ("Software caused connection abort" = Android
/// closed the app's connection, e.g. while the app was in the background
/// during the browser check). Never a sent code: the person must retry.
bool askodoxPhoneAuthNetworkFailure(String code, [String? detail]) {
  if (code == 'network-request-failed' || code == 'timeout') return true;
  if (code != 'unknown' && code != 'internal-error') return false;
  final text = (detail ?? '').toLowerCase();
  const signs = [
    'connection abort', 'connection reset', 'network', 'timeout', 'timed out', 'unable to resolve host',
    'failed to connect', 'unreachable', 'broken pipe', 'socket',
  ];
  return signs.any(text.contains);
}

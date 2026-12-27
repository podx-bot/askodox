/// What this app process already knows about start-up, so a rebuilt router
/// (it is rebuilt when the sign-in session changes) never shows the
/// onboarding / language page again to someone who finished onboarding.
/// Cleared on sign-out and account deletion. In memory only.
class AskodoxStartupHint {
  AskodoxStartupHint._();

  static bool onboardingComplete = false;

  /// Set when sign-up finishes in THIS process: Home then opens the welcome guide once.
  static bool justOnboarded = false;

  /// Somebody signed in / signed up in THIS run of the app. False = an ordinary start: the checks below then ask less
  /// (owner 2026-12-27 round, docs/designs/payment-voice-outside-phone/).
  static bool signedInNow = false;

  /// Set when sign-up finishes: Home asks the server once whether this account's sign-up interview is done and opens
  /// it when not (owner 2026-12-07: a returning number went straight to Home with no interview).
  static bool checkInterview = false;

  /// Set at start (signed in) and when sign-in finishes: Home opens the payment voice setup FIRST when this phone has
  /// not finished it or its voice stopped (owner 2026-12-13: closed testing, the phone must speak for 14 days).
  static bool checkPayVoice = false;

  /// Home says whether somebody is using it (writing, talking, asked something in this run): no page opens over that.
  static bool Function()? homeBusy;

  /// Where a freshly built router should start.
  static String get initialLocation => onboardingComplete ? '/' : '/onboarding';
}

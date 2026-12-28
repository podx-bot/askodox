/// Clear, neat letters in every Indian language (owner 2026-11-27: "whatever the font that is clearest and neatest
/// for each language, put that; everything must be clear, in all languages").
///
/// One Noto Sans family per script (SIL OFL). They are only FALLBACKS: a letter the phone's own font draws well stays
/// as it is, a letter it lacks (or draws as a box, as on the web) comes from here.
/// Scripts: Telugu; Devanagari (Hindi, Marathi, Nepali, Sanskrit, Konkani, Maithili, Dogri, Bodo); Bengali (Bengali,
/// Assamese); Gujarati; Kannada; Malayalam; Odia; Gurmukhi (Punjabi); Tamil; Arabic (Urdu, Sindhi, Kashmiri);
/// Ol Chiki (Santali); Meetei Mayek (Manipuri).
///
/// App size (speed fix 7, 2026-12-11): Telugu, Devanagari, Ol Chiki and Meetei Mayek ship inside the app
/// (assets/fonts/noto, pubspec.yaml). The other eight are fetched once from the backend (backend/app/assets/app_files) and kept on the phone -- see
/// askodox_font_loader.dart. Until then the phone's own font draws those letters (Android has them all).
/// A new script = add its family here, in [askodoxDownloadedFontFamilies] or pubspec.yaml, and its languages in
/// [askodoxFontFamilyForLanguage] (test/config/askodox_fonts_test.dart checks they match).
const askodoxFontFallback = <String>[
  'NotoSansTelugu',
  'NotoSansDevanagari',
  'NotoSansBengali',
  'NotoSansGujarati',
  'NotoSansKannada',
  'NotoSansMalayalam',
  'NotoSansOriya',
  'NotoSansGurmukhi',
  'NotoSansTamil',
  'NotoSansArabic',
  'NotoSansOlChiki',
  'NotoSansMeeteiMayek',
];

/// Bundled in pubspec.yaml: every user gets these on day one.
/// Ol Chiki and Meetei Mayek are tiny (~16 KB each) and the rarest on phones, and the language grid at the entrance
/// writes Santali / Manipuri in them before anything can be fetched, so they stay inside too.
const askodoxBundledFontFamilies = <String>['NotoSansTelugu', 'NotoSansDevanagari', 'NotoSansOlChiki', 'NotoSansMeeteiMayek'];

/// Fetched once from the backend (`/api/app-files/<family>-Regular.ttf` and `-Bold.ttf`).
const askodoxDownloadedFontFamilies = <String>[
  'NotoSansBengali',
  'NotoSansGujarati',
  'NotoSansKannada',
  'NotoSansMalayalam',
  'NotoSansOriya',
  'NotoSansGurmukhi',
  'NotoSansTamil',
  'NotoSansArabic',
];

/// The new look's own letters (owner 2026-12-27, docs/designs/new-look): fetched the same way, only when that look is on.
const askodoxLookFontFamilies = <String>['AnekTelugu'];

/// The downloaded family an app language's letters need, or null when the bundled fonts already cover it.
String? askodoxFontFamilyForLanguage(String? code) => switch ((code ?? '').trim().toLowerCase()) {
      'bn' || 'as' => 'NotoSansBengali',
      'gu' => 'NotoSansGujarati',
      'kn' => 'NotoSansKannada',
      'ml' => 'NotoSansMalayalam',
      'or' => 'NotoSansOriya',
      'pa' => 'NotoSansGurmukhi',
      'ta' => 'NotoSansTamil',
      'ur' || 'sd' || 'ks' => 'NotoSansArabic',
      _ => null,
    };

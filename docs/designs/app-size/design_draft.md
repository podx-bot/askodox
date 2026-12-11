# App size (speed fix 7 of 9) -- design draft, 2026-12-11

Owner ask (2026-12-10): faster, more automatic, and "యాప్ సైజు పెరగకూడదు" (the app must not grow).
Analysis doc fix 7: drop the companion engine page from the bundle, mascots PNG -> WebP, keep Telugu / Hindi /
English letters inside and fetch the other scripts on first use, add a size guard.

## Measured (files pubspec.yaml bundles)

| Item | Before | After |
|---|---|---|
| 8 Noto script families x 2 weights (Bengali, Gujarati, Kannada, Malayalam, Odia, Gurmukhi, Tamil, Arabic) | 2.84 MB | 0 (backend) |
| `assets/companion/engine.html` (Human HD page) | 695 KB | 0 (backend) |
| 21 mascots, 192x192 RGB | 872 KB PNG | 131 KB WebP q88 |
| Everything bundled | ~5.5 MB | 1.3 MB |

Compressed inside the .aab the fonts shrink ~45 %, the page ~75 %, so the Play download shrinks by roughly 2 MB.

## Plan

A. **Backend serves the files**: `GET /api/app-files/{name}` (backend/app/api/routes/app_files.py). Fixed list
   (20 font files, `companion-engine.html`, `OFL.txt`), anything else 404, so no other file on disk is reachable.
   Files live in `backend/app/assets/app_files/` (already inside the Docker image: `COPY backend/app`).
   Fonts `max-age=30 days`, the page 1 day, `Access-Control-Allow-Origin: *` for the web build.

B. **Fonts** (`lib/config/theme/askodox_font_loader.dart`):
   - Telugu + Devanagari stay bundled (Telugu is the app's main letters; Hindi family covers 8 languages). Ol Chiki
     and Meetei Mayek (16 KB each, rarest on phones, shown in the entrance language grid) stay bundled too (review 5).
   - `askodoxFontFallback` still lists all 12 names. Flutter skips a family name that is not registered, so the
     phone's own font draws those letters until ours arrive (Android ships Noto for all these scripts).
   - Start (after `runApp`, never awaited): register the families the saved app language / phone languages need
     from disk; 4 s later fetch any of them still missing (once); then register other kept families from disk. Choosing another language
     (`setLocale`) fetches its family.
   - Fetched bytes must look like a font (TTF/OTF magic, >= 1 KB); written to `*.part` then renamed; else dropped.
   - Web keeps no files and fetches all eight (browser cache).
   - Off in `flutter test` unless a test turns it on.

C. **Human HD page**: `askodoxCompanionPage()` keeps it in memory for the run and on disk, re-checked once a day
   (a failed re-check keeps the disk copy); a failed fetch throws and the view's
   existing `catchError -> _giveUp('error')` hands over to the light companion. No picker selects Human HD today,
   so only an old saved setting or the lab screen reach it.

D. **Mascots**: WebP files, `askodox_mascot.dart` paths updated (only user of the folder).

E. **Size guard**: `test/config/app_size_guard_test.dart` sums every pubspec asset; budget 1500 KB; no PNG mascots;
   no engine page in pubspec. `askodox_fonts_test.dart` checks bundled vs downloaded lists, the backend list, and
   that every app language maps to a font.

## Every business / every user
Fonts are per language, not per business; every one of the 23 app languages has letters either bundled, fetched,
or from the phone. Offline first run in Tamil: phone font draws Tamil (no boxes on Android); ours arrive on the next
start with network.

## Ships with
The next .aab (pubspec asset change = native bundle). Backend part deploys on merge and is harmless before the
app uses it.

## FINAL (after review, see consolidated_review_report.md)
A. Backend route as above, plus `Content-Security-Policy: sandbox` on the html.
B. Fonts: 8 families fetched; Telugu, Devanagari, Ol Chiki, Meetei Mayek bundled. Start order: needed-from-disk,
   delay, fetch missing needed, other kept from disk; every registration goes through `ensure()` (no double register).
C. Companion page cached (memory + disk, daily re-check); lab screen catches a failed fetch.
D. Mascots WebP (main mascot at q95).
E. Size guard budget 1500 KB (bundle 1.3 MB). Needs a new .aab: an old release has no .webp mascots, so this can
   never ride a Shorebird patch (the patch step has no --allow-asset-diffs and refuses asset changes).

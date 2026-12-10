# Dart-only change = Shorebird patch, never a new .aab (owner 2026-12-10)

- After a merge, check what changed since the Shorebird release the phones run (newest Shorebird `release` run,
  e.g. `1.0.0+1989`): `git diff --name-only <release sha> origin/main`.
- NO change under `android/`, `pubspec.yaml` / `pubspec.lock`, `shorebird.yaml`, the native build scripts
  (`tool/apply_android_*.sh`, `tool/play_manifest_strip.py`) = Dart-only: dispatch `.github/workflows/shorebird.yml`
  with `mode: patch` (`release_version` = that release). Do NOT start a Play bundle, do NOT ask for a Play upload.
- A native change (Kotlin, manifest, gradle, a new / changed plugin) = a new Shorebird `release` (.aab, uploaded to Play
  once); only then give a Play bundle link. Later Dart fixes patch that new release.
- Phones take a patch on the next app restart (close and open the app twice to be sure).

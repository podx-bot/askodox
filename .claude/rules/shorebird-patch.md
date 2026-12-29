# Dart-only change = Shorebird patch, never a new .aab (owner 2026-12-10)

- After a merge, check what changed since the Shorebird release the phones run (newest Shorebird `release` run,
  e.g. `1.0.0+1989`): `git diff --name-only <release sha> origin/main`.
- NO change under `android/`, `pubspec.yaml` / `pubspec.lock`, `shorebird.yaml`, the native build scripts
  (`tool/apply_android_*.sh`, `tool/play_manifest_strip.py`) = Dart-only: dispatch `.github/workflows/shorebird.yml`
  with `mode: patch` (`release_version` = that release). Do NOT start a Play bundle, do NOT ask for a Play upload.
- A native change (Kotlin, manifest, gradle, a new / changed plugin) = a new Shorebird `release` (.aab, uploaded to Play
  once); only then give a Play bundle link. Later Dart fixes patch that new release.
- SHARE (full audit 2026-12-28): `rollout` empty = every phone while only testers have the app. Once ASKODOX is open to everybody
  (repository variable `ASKODOX_APP_PUBLIC` = `yes`) a patch starts with 10 of 100 phones: after an hour without an "app does not
  open" alert dispatch `mode: rollout`, `rollout: 100`. A bad patch: `mode: rollback`. Steps: docs/RELEASE_ROLLBACK.md.
- The merge message on main must not hold `[skip ci]`: the patch waits for that commit's green checks.
- Phones take a patch on the next app restart (close and open the app twice to be sure).
- A patch is the WHOLE Dart code of the branch it is built from. When main holds a native change the release lacks
  (2026-12-11: #858 camera eyes), build patches from the patch branch named in CLAUDE.md (one per release: 2012 `claude/patch-2012-p2`, 2011
  `claude/patch-2011-p3`, 1990 `claude/patch-1990-p4`):
  cherry-pick each Dart-only merge onto it. Never patch from a different base: the earlier patches' changes vanish.
- A patch cannot change the tree-shaken icon font: keep every icon the release draws reachable, add no new icon and no
  framework widget that draws one (CheckedPopupMenuItem = Icons.done, ExpansionTile, Dropdown ...). Shorebird refuses
  with "Not publishing: assets changed since the release".

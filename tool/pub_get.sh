#!/usr/bin/env bash
# The app's packages, exactly the versions of pubspec.lock (full audit 2026-12-28: without a lock every build took what was
# newest that day; one such surprise gave phones an endless white page, another made Shorebird refuse patches).
# Use this instead of a bare `flutter pub get`, and always AFTER `flutter create`: that command writes its own short list
# over pubspec.lock. A new version = a pull request of its own that changes pubspec.lock, before a new Play release.
set -euo pipefail
cd "$(dirname "$0")/.."
if git cat-file -e HEAD:pubspec.lock 2>/dev/null; then
  git show HEAD:pubspec.lock > pubspec.lock
  flutter pub get --enforce-lockfile
else
  # patch branches of older releases have no lock file: they hold their versions in pubspec.yaml
  flutter pub get
fi

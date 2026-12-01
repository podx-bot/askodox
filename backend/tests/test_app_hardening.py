"""Owner 2026-12-01: release builds are hard to reverse engineer (Dart renamed, Kotlin shrunk by R8)."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIVE = (ROOT / ".github/workflows/android-live-build.yml").read_text()
GRADLE = (ROOT / "android/app/build.gradle.kts").read_text()


def test_every_release_build_is_obfuscated():
    builds = re.findall(r"flutter build (?:apk|appbundle) --release[^\n]*\\\n([^\n]*)", LIVE)
    assert len(builds) == 3
    assert all("--obfuscate --split-debug-info=build/debug-info" in line for line in builds)


def test_obfuscation_map_is_never_public():
    for line in LIVE.splitlines():
        if "gh release" in line:
            assert "debug-info" not in line


def test_release_uses_r8_without_resource_shrink():
    assert "isMinifyEnabled = true" in GRADLE and "isShrinkResources = false" in GRADLE
    rules = (ROOT / "android/app/proguard-rules.pro").read_text()
    assert "-dontwarn com.google.android.play.core.**" in rules and "io.flutter.plugins.firebase.messaging" in rules

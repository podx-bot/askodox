"""Telugu / Hindi letters in drawn pictures need Raqm text shaping (deploy log 2026-12-04: "Raqm layout was requested,
but Raqm is not available" -> vowel signs on the wrong letter in posters and picture stories)."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_every_server_image_installs_the_text_shaping_libraries():
    for name in ("Dockerfile", "backend/Dockerfile"):
        text = (ROOT / name).read_text(encoding="utf-8")
        for lib in ("libraqm0", "libfribidi0", "libharfbuzz0b"):
            assert lib in text, f"{name} must install {lib}"

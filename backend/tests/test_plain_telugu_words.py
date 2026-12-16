"""Words the owner read wrongly on his phone never come back (2026-12-16: the bookish word for "optional" looked like the
word for "must"). Say it plainly: కావాలంటే / కావాలంటే రాయండి."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONFUSING = {"ఐచ్ఛిక": "కావాలంటే",
             # Owner 2026-12-16: one shop's numbers are its secret; a starting figure is only "our estimate".
             "షాప్ అనుభవం:": "ఊహించిన లెక్క మాత్రమే", "From a chicken shop": "Only an estimate"}


def test_confusing_telugu_words_stay_out():
    found = []
    for folder, kinds in (("lib", (".dart", ".arb")), ("backend/app", (".py", ".html", ".js", ".json")),
                          ("website", (".html", ".js"))):
        for path in (ROOT / folder).rglob("*"):
            if path.suffix not in kinds or not path.is_file() or "node_modules" in path.parts:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
            found += [f"{path.relative_to(ROOT)}: say '{plain}'" for word, plain in CONFUSING.items() if word in text]
    assert not found, "\n".join(found)

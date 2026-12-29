import json
from pathlib import Path

import pytest

from app.services import spoken_sum as s

ALL = json.loads((Path(__file__).resolve().parents[2] / "test" / "fixtures" / "spoken_sums.json").read_text())


@pytest.mark.parametrize("row", ALL["sums"], ids=lambda r: r["f"] or "nothing")
def test_the_sum(row):
    assert s.worked(row["f"], {k: row[k] for k in ("x", "n", "total") if k in row}) == row["v"]


@pytest.mark.parametrize("row", ALL["compares"], ids=lambda r: r["f"])
def test_the_comparison(row):
    assert s.holds(row["f"], {k: row[k] for k in ("x", "n", "total") if k in row}) is row["v"]


def test_an_answer_with_a_sum_in_it():
    assert s.fill("రెండున్నర కిలోలు {=2.5*240} రూపాయలు.") == "రెండున్నర కిలోలు 600 రూపాయలు."
    assert s.fill("{= 1.365 * 240 }") == "327.60" and s.fill("no sum") == "no sum"
    assert s.fill("{=x*2} రూపాయలు") == "" and s.fill("{rate}") == "" and s.fill("a } b") == ""

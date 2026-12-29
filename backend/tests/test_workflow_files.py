"""A workflow starts on, or reads, a file by its name: a file that is gone means a check that never runs, or tests old code
(full audit 2026-12-28: three gates still tested the old search page and the old demo seed that nothing used)."""
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = sorted((ROOT / ".github" / "workflows").glob("*.yml"))
NAMED = re.compile(r"(?<![\w./-])((?:lib|test|backend|tool|docs|website)/[\w./-]+\.(?:dart|py|sh|json|js|html|md))(?![\w*])")


@pytest.mark.parametrize("workflow", WORKFLOWS, ids=lambda p: p.name)
def test_every_file_a_workflow_starts_on_is_there(workflow):
    lines = workflow.read_text(encoding="utf-8").splitlines()
    named = {m for line in lines if re.match(r"\s*-\s*['\"]?(lib|test|backend|tool|docs|website)/", line) for m in NAMED.findall(line)}
    gone = sorted(n for n in named if not (ROOT / n).exists())
    assert not gone, f"{workflow.name} names files that are gone: {gone}"


def test_the_old_search_and_demo_seed_stay_gone():
    for old in ("lib/features/search/application/product_discovery_controller.dart",
                "lib/features/search/data/mock_product_discovery_repository.dart",
                "lib/features/search/domain/product_discovery_repository.dart", "lib/features/search/domain/search_models.dart",
                "lib/services/vision_api_service.dart", "backend/app/services/demo_seed_service.py"):
        assert not (ROOT / old).exists(), old
        name = Path(old).name
        assert not [w.name for w in WORKFLOWS if name in w.read_text(encoding="utf-8")], name
    assert "demo_seed" not in (ROOT / "docs" / "approved_features.json").read_text(encoding="utf-8")

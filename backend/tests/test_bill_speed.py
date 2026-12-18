"""Counter camera P0 (owner 2026-12-18, "10x faster than a person -- measure it"): seconds per bill, by way."""
from datetime import datetime, timezone

import pytest

from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000401"


@pytest.fixture()
def env(tmp_path):
    now = [datetime(2026, 12, 18, 6, 0, tzinfo=timezone.utc)]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    biz = store.create_business(OWNER, {"name": "Tea Point", "template": "general", "invoice_prefix": "TP",
                                        "state_code": "37"})["id"]
    tea = store.add_product(biz, OWNER, {"name": "Tea", "unit": "pcs", "price_paise": 1000})["id"]
    return store, biz, tea


def _bill(store, biz, tea, txn, **extra):
    return store.create_invoice(biz, OWNER, {"client_txn_id": txn, "lines": [{"product_id": tea, "qty_milli": 2000}],
                                             "pay_full_method": "cash", **extra})


def test_timing_written_once_and_summed(env):
    store, biz, tea = env
    _bill(store, biz, tea, "txn-speed-0001", way="tap", took_ms=10000)
    _bill(store, biz, tea, "txn-speed-0001", way="tap", took_ms=99000)  # replay: same bill, no second row
    _bill(store, biz, tea, "txn-speed-0002", way="voice", took_ms=4000)
    _bill(store, biz, tea, "txn-speed-0003", way="tap", took_ms=20000)
    _bill(store, biz, tea, "txn-speed-0004")  # not timed
    _bill(store, biz, tea, "txn-speed-0005", way="tap", took_ms=0)  # nonsense dropped
    _bill(store, biz, tea, "txn-speed-0006", way="magic", took_ms=3000)  # unknown way dropped
    out = store.bill_speed(biz, OWNER)
    assert out["ways"]["tap"] == {"bills": 2, "avg_s": 15.0, "median_s": 15.0}
    assert out["ways"]["voice"]["bills"] == 1
    assert out["by_person"]["bills"] == 3
    assert out["camera"]["bills"] == 0
    day = store.day_summary(biz, OWNER, "2026-12-18")
    assert day["bill_speed"]["by_person"]["bills"] == 3


def test_price_preview_is_exact_and_leaves_nothing(env):
    store, biz, tea = env
    out = store.price_preview(biz, OWNER, {"lines": [{"product_id": tea, "qty_milli": 3000}]})
    assert out["grand_total_paise"] == 3000
    assert store.day_summary(biz, OWNER, "2026-12-18")["invoices"] == 0
    first = _bill(store, biz, tea, "txn-speed-0100")
    assert first["number"].endswith("1")  # numbering untouched by the preview
    with pytest.raises(PosError):
        store.price_preview(biz, "app-phone-9999999999", {"lines": [{"product_id": tea, "qty_milli": 1000}]})

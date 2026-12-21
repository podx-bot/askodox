"""A starting rate from many shops' rates, said only as ASKODOX's estimate (owner 2026-12-01 / 2026-12-16).

One shop's rate is that shop's secret: a guess shown to another owner must never BE one shop's rate or be worded as
"other shops' rate" / "a shop's experience". So:

* at least ``MIN_SHOPS`` different shops must have the same item (fewer = no guess at all);
* the average of the rates (the lowest and highest left out from 5 shops up, so one odd rate does not pull it) is
  rounded to a usual step, so it is an estimate and not any one shop's number;
* every screen calls it "అంచనా" (estimate), never "వేరే షాపుల్లో" (in other shops).
"""
from __future__ import annotations

import statistics
from typing import Iterable, Optional

MIN_SHOPS = 3


def _step(paise: float) -> int:
    """The rounding step for a rate: 50 paise under Rs 20, Rs 1 under Rs 100, Rs 5 under Rs 1000, else Rs 10."""
    if paise < 2_000:
        return 50
    if paise < 10_000:
        return 100
    if paise < 100_000:
        return 500
    return 1_000


def estimate(rates_by_shop: Iterable[int]) -> Optional[int]:
    """One rate per shop (paise) -> the rounded average rate, or None with fewer than ``MIN_SHOPS`` shops."""
    values = sorted(int(v) for v in rates_by_shop if v and int(v) > 0)
    if len(values) < MIN_SHOPS:
        return None
    if len(values) >= 5:
        values = values[1:-1]
    middle = statistics.fmean(values)
    step = _step(middle)
    return max(step, int(round(middle / step)) * step)

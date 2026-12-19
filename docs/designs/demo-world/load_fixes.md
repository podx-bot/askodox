# Load fixes found by the demo-world test (2026-12-19)

Test: `tool/demo_world/load.py` on a GitHub runner (test server, demo shops; customers open the shop page, see the
menu, place / track / cancel orders while owners accept and bill). Before: p95 3.7 s at 10 people, 17 s at 200,
~25 requests a second, some `database is locked` 500s.

1. `PosStore._connect` = per-file pool (`_ConnectionPool`, `_PooledConnection.close()` gives the connection back,
   rolled back if a transaction was left open; never-closed `with store._connect() as conn:` connections are dropped
   as before; the file's identity is checked). A new connection reads the whole schema (~2.5 ms), 6-10 per request.
2. `PosFrontDesk.escalate_due(business_ids)`: a buyer's tracking read moves only the shops of their own orders; all
   shops are moved by periodic job `desk_escalate` (20 s). Every look used to lock and scan every shop's orders.
   Index `idx_pos_desk_stage(stage, updated_at)`.
3. `ShopLinks.count` waits 1 s at most for the write lock (was 15 s per page view).

Guard: `backend/tests/test_load_fixes.py`. Server only (no Shorebird patch, no .aab).

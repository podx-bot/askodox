# Auto delivery & rides (owner decisions 2026-12-01)

- ONE dispatcher loop (`backend/app/services/dispatch.py`) for BOTH engines: network (`delivery_jobs.py`) and a shop's
  own people (`pos_delivery_jobs.py`, `ask: "auto"`). Never a per-category loop: food, grocery, medical, parcel,
  bike / auto / cab, goods and home-service visits only differ by `kind` (prices: `fare_estimate.KIND_VEHICLE`,
  outside apps: `outside_apps.APPS`).
- Loop: nearest free + best rated first, ONE person 20 s, decline = one-tap reason, after 2 misses 3 at once (first
  accept wins); a quote opens a 20 s window, lowest wins unless the customer picks. The loop moves on every read AND
  the periodic job `dispatch_tick` (15 s) -- never rely on the 30 s runner alone.
- Bid model: the partner sees fair / medium / high + minimum (`fare_estimate.suggest`); `check_quote` refuses under
  the minimum or over the 2x peak.
- Location: ONLY from the person on the ACTIVE trip and only after "location shared during trips"
  (`trip_live.py`). Joining and going online require it; withdrawing takes the partner offline and deletes their
  points. Points deleted after 24 h. Never add tracking while free / off duty, never a background tracker without the
  owner's OK.
- Nobody found: say so honestly; Uber = its official universal link with pickup / drop; Ola / Rapido / Namma Yatri /
  Porter = open the app only. NO Ola / Uber / Rapido API, never scraping. Count every hand-off (`outside_demand`).
- Join invite: general card (chat, ☰ menu, shop-link pages), 0% commission. Never target other apps' drivers.
- Shop orders: auto-accept when in stock + the owner's own rules (`shop_order_rules.py`, said in the chat); a reject
  carries reason + alternative + refund line; the owner overrides in one tap. Tests that walk the manual accept flow
  switch auto-accept off with the `_owner_accepts_by_hand` fixture.
- UI is chat-only (cream + teal): `AskodoxTripCard`, `AskodoxTripStrip`, `AskodoxJoinCard`; no separate pages.

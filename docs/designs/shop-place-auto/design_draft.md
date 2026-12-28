# The shop's place is taken by itself (owner 2026-12-27, evening)

## V2 -- BINDING (after 3 fresh reviewers + verifiers; it wins over everything below)

The owner said yes to: no card in the Home chat; two days of bills at the same spot = saved by itself; told once; change / no.
The reviewers showed that this alone would publish HOMES (tailors, home food, a bill queue sent from home, a plumber's
customer). So "found" and "shown to customers" are two steps, and only shops people walk into skip the tap.

1. FOUND, on the phone. Only a bill made NOW on this phone counts: `createInvoice`, `quickBill`, `deskFast`, `billOrder`,
   `selfShopBill`, and a bill the shop talk wrote. Never the offline queue or a held bill sent later (`here: false`,
   `offline: true`). Left out on purpose (often done away from the shop): `deskBill`, `cameraWorkSale`, `calcBillConfirm`,
   the counter camera's yes. Same spot = within 80 m, each fix <= 50 m, not mocked, precise location, two India days AND at
   least 8 hours apart; the better of the two fixes is kept. At most 3 GPS tries a day, 20 minutes apart, good or bad.
2. SHOWN BY ITSELF only when the server says `take_place: "save"`: EVERY pick of the shop is in `business_kit.WALK_IN_SUBS`
   (data: chicken, kirana, medical shop ...; nothing that is often run from a home) and he picked it himself (the short
   setup's broad kind is no pick: ask; clothes, readymade and salon are asked too), he never said no to a place of this shop
   (`place_ask`: "Is your shop here?" no in the automatic setup, or his own pin taken away), the owner wrote no address, no other
   shop of the same owner stands within 80 m, and this phone can show a notification (else he would not know). Saved with
   `place_by: "work"`; the found words are kept privately (`place_words`), never as the public address.
3. ONE YES everywhere else (`take_place: "ask"`): the found spot stays on the phone, nobody sees it, one notification and one
   card ask "Shall I show it to customers?". `take_place: ""` (has a place / he took it off / the trade works at the
   customer's place, `business_kit.VISIT_SUBS`) = the phone never looks.
4. THE CARD `AskodoxShopPlaceFoundCard` stands on "My shop setup" (Settings; its row says so), Business details and the shop link page, never in
   the Home chat, until it is answered. (Found while building: with the one setup My Business Home is only a door to the chat,
   so a card there would never be seen.) Two forms: already shown ("customers see this place now") and waiting ("nobody sees it yet"). Yes = PUT the same
   point as his own, with the words. Change = the map. No = DELETE: the pin goes, `place_off` stays, never taken again by
   itself; "you can still show it on the map here".
5. TAKING IT OFF is as easy: Business details has one line under the map, "Take it off the map", for any pin. DELETE at once.
6. `save_profile` never sets `place_off`. Private keys are carried on; a different pin drops them; blank lat / lng while
   `place_by` is "work" keeps the pin (that page never showed it). BEGIN IMMEDIATE.
7. Attendance ignores a pin while `place_by == "work"`, and a settings save no longer copies the profile's pin. When his OWN
   pin leaves the public map and there is staff, the private `staff_pin` keeps their check-in; the next place he marks wins at
   once. No staff = nothing is kept.
8. The question card (`AskodoxShopPlaceCard`, now with a shop id) stands on the shop link page, steps 1 and 3, for an owner
   whose shop has no place. A "no" there is quiet for a week, for the taker too.
9. `flow_watch`: step `place` is gone; rows stuck as escalated on it go on with the next step.
10. Promises kept true in the same PR: data note, Privacy Center, sign-up line, six website lines ("except your shop's place").
    Deleting the account removes the pin and the private keys of the person's shops.

Code review (3 fresh reviewers + verifiers, same evening), all fixed: an answer lost on the way still tells him (a kept spot =
not told yet); his answer on a page is heard in the same app run (the shop is read each time); the phone is looked at with its
own location service, which never opens Google's "Location Accuracy" window over a bill; the found card shows the map where it
asks and goes once he marks another place; "No" is not asked again by the other card; Undo in the automatic setup counts as No.
Second look (2 more): Save on Business details waits while an answer travels (it would put the place back); "No" at Save takes
any place off for good; the attendance copy never beats a newly marked place.
KNOWN LIMIT: if he turned off only the notification category "ASKODOX updates" in Android, the phone cannot see that from Dart
and he learns it from the card in Settings only; next Kotlin release: a check of the category itself.

Told by ONE local notification (no server push: it can be off, lost or doubled). Not built: place from staff phones, from
attendance, moving a shop that has a place. Play Data safety: location was already declared as collected.

---

# First draft (history)

Owner, after the map with the pin worked on his phone (patch 6): "when the location comes by itself, it should be taken by
itself, no? Why does this [the card "Where is your shop? Will you show it on the map?"] come here, in the Home chat?"

## 1. Today
- `AskodoxShopPlaceCard` (`lib/features/money_home/shop_place_card.dart`) stands above the Home chat (`chat_pins.dart`
  `_ShopPlaceOrOffer`) and on the My Business Home (`money_home_screen.dart` banner) for the OWNER of a shop whose profile
  has no pin. Yes = map (the phone's own place is already under the pin) -> "This place" -> `PUT /api/shops/{id}/pin`.
  No = quiet 7 days on this phone (`askodox.shopplace.quiet.v1.<shop>`).
- `flow_watch.py` step `place` ("You have not said where your shop is yet") is a second card + push about the same thing. It
  reads `pos_businesses.address` only, so it still asks after the pin and the address were saved in `shop_profiles`.
- The pin is PUBLIC: shop page, shop link page, "way to the shop" of customers and delivery people, near-shop lists,
  delivery distance, offers near the shop.
- `data_notices.py` + `data_notes.dart` promise: "Location only finds shops near you. Your exact spot is never shown."

## 2. What the owner gets
- No card about the shop's place above the Home chat or on My Business Home, ever.
- The place comes from the shop's own work: when the owner makes a bill on this phone, the phone reads where it is (only if
  location is already allowed; it never asks here). The same spot on TWO different days of work = the shop. It is saved by
  itself, once, and only when the shop has no place.
- He is told once: one notification "I put your shop on the map: near <landmark>. Tap to see or change it." It opens the
  business details page, where a card with a small still map asks "Is this your shop's place?" అవును / సరిచెయ్యి / కాదు.
  Yes = the card goes. Change = the map. No = the place is removed and is never taken by itself again for this shop.
- Not a bill maker, or location not allowed: nothing on Home. The question comes where the place is needed: the shop link
  page (`/pos/:id/link`, first step) shows the old three-answer card. The other places that need it already ask in place
  (notification offers "near the shop", attendance, business details, auto setup, sign-up interview).

## 3. Why two days and not the first bill
A bill made once at home in the evening would publish the owner's HOME to customers. The first bill of a day is the one that
is read; two days at the same spot (within 80 m) is where the shop works. A business run from home gives the home: that IS the
shop's place, he is told, and one tap removes it.

## 4. Server (`shop_follows.py`, `routes/shop_follows.py`)
- Two private keys in the profile JSON, never in PROFILE_FIELDS, so never public: `place_by` ("work" until he answers) and
  `place_off` ("1" after he removed the place).
- `_state` for the owner only: `take_place` = no pin and not `place_off`; `place_by`.
- `PUT /api/shops/{id}/pin` body gets `by` ("" | "work"), default "". `by=""`: as today, and it clears both keys.
  `by="work"`: inside the same BEGIN IMMEDIATE, only when there is no pin and no `place_off`; else nothing is written and the
  answer carries `taken: false`. When written: `place_by="work"`, `taken: true`, and one push to the owner (event key
  `shop_place:<business_id>`, `push_service.notify_async`, route `/me/business/<id>/profile`), Telugu or English by what the
  app says (`language`).
- `DELETE /api/shops/{id}/pin` (owner): lat / lng / place_by go, `place_off="1"`.
- `save_profile` rebuilds the JSON from PROFILE_FIELDS: it carries `place_off` on, sets it when a pin that was there is gone
  in the new save, and drops `place_by` (he saved the page with the place in view).
- `flow_watch.py`: step `place` goes out of `seller_join` (and STEP_NAMES). A running ask with that step has no matching
  step any more: `asks` already skips it, `_tick` moves it on to the next step.

## 5. App
- `lib/features/shops/application/shop_place_taker.dart`: `AskodoxShopPlaceTaker.worked(shopId)`, fire and forget, never
  throws, never delays a bill. Off unless `askodoxTakeShopPlace` (ui_switches; on in `askodoxApplyOwnerUi`).
  Order (cheap first): one run at a time -> this shop already settled in this app run? -> he once said no on this phone (the
  quiet key exists)? -> today already read? -> location allowed (`checkPermission`, never `ensurePermission`), precise
  (`isApproximate` false) -> `shopState`: `take_place == true` (an older server without the field = do nothing) -> one GPS fix
  (`getCurrentPosition`), not mocked, accuracy known and <= 50 m -> compare with the kept spot.
  Kept on the phone: `askodox.shopplace.seen.v1` = {shop: {lat, lng, day}}, ONE spot per shop (India day). Same spot on
  another day -> name it (place name + nearest landmark, the same two lookups the map page uses, 6 s limit, words may stay
  empty) -> PUT by=work -> the entry is deleted. Another spot -> the new one replaces the old. Added to
  `askodoxAccountScopedKeys`.
- Signals: `AskodoxPosRepository` calls `onWork(businessId)` after a successful `createInvoice`, `deskFast` (counter) and
  `quickBill`; the shop talk's answer that made a bill carries the shop id so the chat calls the same taker.
- Business details page: card `AskodoxShopPlaceTold` on top while `place_by == "work"`.
- `AskodoxShopPlaceCard` stays as a widget, shown only on the shop link page for an owner without a place.
- The hang test `home_map_opens_test.dart` (a page opened by hand inside a Home tab froze the app, patch 5) must keep
  guarding that: it opens the map page from the Home tab's context instead of through the card.

## 6. Words that must stay true
- Location note: short te "దగ్గర షాపులు చూపడానికి లొకేషన్. మీ షాప్ చోటు తప్ప, మీ ఖచ్చితమైన చోటు ఎవరికీ చూపించం." /
  en "Location finds shops near you. Your exact spot is never shown, except your shop's place." (<= 90 letters).
  `why`, `kept`, `shared` say: a shop owner's place while making bills becomes the shop's place, shown to customers, told
  once, removable in Business details.

## 7. Not in this round
- The place from staff phones, from attendance check-ins (its own pin stays apart: owner decision pending), from the camera.
- Moving a shop: a shop that already has a place is never changed by itself.
- Asking for the location permission: Home already asks once per install.

## 8. Cost
One GPS fix a day on the owner's phone until the place is known, one landmark lookup and one push per shop. No AI.

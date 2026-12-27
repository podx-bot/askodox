# A ride on the map: From, To, the way, time, price, "shall I book?" (owner 2026-12-27)

## Owner (his phone, 1.0.0+2018, the first real ride slip)
"In this can I not change the location or put another one? Normally there are two, From and To. From: the map opens and they
pick their place. To: the same. Then the auto picture from here to there, about how much time, about 40 rupees, shall I book?
Details and time, all of it. What is this?"
What he saw: a plain paper of text rows. "railway station" had silently become the middle of the town (0.5 km, ₹40), because
Google's geocoder answers "railway station, Vuyyuru" with the town itself when it knows no such station. Two input boxes at the
bottom (the talk's own and the page bar), demo tabs on top; half the screen was not the ride.

## What is built (staff + testers, `/shopkeeper-talk?mode=demand&real=1`)
1. **The trip card** (`lib/features/shopkeeper_talk/trip_slip.dart`, `AskodoxTripSlip`) instead of the text paper while a ride
   or parcel is not booked yet. Top to bottom: From row, To row (each whole row is a button -> `AskodoxMapPinPicker`, opened at
   the present pin), a swap button; the map with both pins and the road line (tap = nothing, it is a picture); one line
   "2.4 km · about 9 minutes"; the vehicles of the way as tiles with picture, name and price, the chosen one marked; pay line;
   "₹40. Shall I book?" + Yes / Change / No. Change = "what do you want to change?" words focus the box. A row whose place was not
   found says "Show it on the map" in red, and there is no price and no Yes until both ends stand.
2. **It is there from the start**: opening the page with nothing said shows the card with From = where the phone is (when
   known) and an empty To, under the greeting. Picking To makes it a ride with an auto; words still work for everything
   (parcel, AC repair, a shop's goods). When the talk becomes a home visit or a shop's order the card goes away.
3. **Taps cost nothing and are instant**: marking a place, swapping, choosing a vehicle = code only, no model call
   (`demand_real.turn` answers `by_code`). Body fields: existing `mark` + `marked`, new `vehicle`, new `swap`.
4. **The right place or none**: `Real._place`. The geocoder's answer counts only when it is a place, not a whole town /
   district / PIN (Google `types`: locality, postal_code, administrative_area_*, country, political without a finer type).
   A coarse or missing answer -> `search_places` (Places text search) near the person, nearest fitting one within `FAR_KM`;
   that also finds a town said by its name in any script. Nothing -> they mark it. The label shown is the place's own name and
   area, never a plus code ("9R8V+XCV").
5. **Server answer** gets `trip` (null when not a ride / parcel before booking): `{way, from:{words,label,lat,lng}|null, to:...,
   km, minutes, line (Google encoded polyline, '' when unknown), vehicles:[{id,name,rupees}], vehicle, rupees, open}`. Old
   apps ignore it and keep the paper. The amounts come from the same `_numbers` as the slip; a yes is still for the `card`.
6. **The page is the ride's**: opened with words from the Home chat = no demo tabs and no "go to demo" link. The page bar is
   not drawn on a talk page also when it was opened on top of Home (today the pattern check misses a pushed page).

## Not in it
After the yes the page works as before (people asked, who comes, number, pay). No live map of the driver here yet. Ordinary
users keep the fare card. No booking at a later hour. Nothing new is stored; the road line lives only in the talk's state.

## Rules kept
Prices and road in code; no place leaves before the yes; yes / change / no; real people asked only after the yes; a changed
amount is a new card. No new icon that the 2018 release lacks (Shorebird). Every language: `askodoxWords`, server words te / en / hi.

# BINDING after three fresh reviews (2026-12-27); wins over the text above
1. Every tap goes through ONE door `Real.tap(mark | swap | vehicle | pay | way)`: first the old slip, km and prices are gone, then the slip is laid again. An error = no slip, no Yes, the
   reason in `trip.problem`. No model call, no chat bubble, no reply line in the new app; the talk still remembers "from X, to Y, vehicle, pay" as the person's own words.
2. `card_of` holds both pins and the km while nothing is booked. `trip.card` is the card the Yes sends; the text slip is not drawn while `trip` is there.
3. `trip` comes for the customer while nothing is booked and the way is '' / ride / parcel. First tap with no way = ride + auto (parcel = parcel bike); two chips on top: I travel / a parcel. `needs` = what is missing;
   no Yes while it holds anything. Empty From is filled only from the phone's exact place (`here_exact`: follows the phone, not stale, not rough); never from a town picked by hand.
4. Place: geocoder with our town added counts only when it is not a whole town; then Places with THEIR words near the anchor (here, else the other end), first answer within FAR_KM; then the geocoder with their words
   alone. "My home" and a place already not found are never looked up again. A pin put by hand stays unless this turn's own words name another place that the geocoder knows.
5. Minutes and road line are kept beside `road` (`way_info`), survive the next words; unknown = left out. Text: "the ride takes about N minutes", never to be read as the arrival.
6. No = by code: To and price go, "not booked". Change = a sheet: From / To / say it. Pay = two chips, cash chosen after a tap.
7. The driver never reads "where you are": the place's name goes to him.
8. Small phone: card = last item of the list; map only with both ends, 100 px under 700 px height; price, two short lines and Yes / Change / No stand above the box.
9. The second box: `askodoxEyeBarShownOn` never asked `askodoxAskTalkPages` (not a pushed-page fault).
10. Pictures: two_wheeler, directions_car, local_shipping_rounded, swap_horiz_rounded turned, trip_origin, location_on; the auto is painted.
Cost, worst: about Rs 4 of Google calls for a ride with a place that is hard to find; taps between known pins one route each. Not cached yet.

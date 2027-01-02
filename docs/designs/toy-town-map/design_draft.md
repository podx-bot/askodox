# The delivery map as a toy town of the REAL town (owner 2027-01-02)

## Owner
15:38 "is this just an example, or can our real place be turned into this?" -> 20:25 "does it change by town, by road?" -> film + live sample of Vuyyuru, Vijayawada, Visakhapatnam ->
21:20 "does every one of these cost money, or only once when a new place comes?" -> 21:22 **"Yes"** to: put it into the app's delivery page, together with the cheaper way of counting the minutes.

## What a buyer sees
Own order, somebody has it or goes for it (`live.state` given / picked), new look only (`AskodoxLook.fresh`, his account) until he says everybody:
1. `/order-desk/track/:oid`: the small Google map (112 px) becomes the toy town, about 42 % of the screen high, first thing under the big line. It follows the one who brings it, no finger
   needed (the list scrolls over it). A tap = the whole screen.
2. Whole screen (`AskodoxTownScreen`, pushed, no route): turn / tilt by one finger, closer by two, a sheet with the minutes line, the four steps, "call the one who brings it" stays where it is today.
   A button "Google Maps" = the map that was there before (also what comes by itself when the toy town cannot be drawn).
Nothing to approve there, so no yes / change / no.

## Where the town comes from, what it costs
* Roads, water, houses: OpenStreetMap, as vector tiles z14 (one = 2.3 km) of OpenFreeMap (already in our policy and on the link pages). THE PHONE fetches them itself while the map is shown, as any
  map does, and keeps them in its own cache. Nothing is collected or stored by our server: OpenFreeMap's terms allow showing maps, not collecting. So: no AI, no paid call, no storage.
  (He was told "the server prepares a new town once": now not even that.)
* Later, when many use it: our own copy for India (free downloads exist) behind the same address in one place (`live_map.TILES`).
* Heights, colours, roofs and trees are ours; a house is never invented. Villages lack houses on OpenStreetMap: roads and trees only. Google's open building outlines could fill it later.
* Google's route, minutes and geocoded points may not be used together with a map that is not Google's (Maps Service Terms 6.2, 19.2). So on this page the way AND the minutes are our own.

## The page (`backend/app/assets/web_map/town/`: `town-map.html`, `town.js`, `tiles.js`, `ways.js`, `three-lib.js`)
Served by `GET /api/town-map` + `/api/town-map/{tag}/{name}` (immutable, tag = hash of the files), CSP: scripts only ours, connect only ours + the tiles. The page itself knows nobody: the app hands it
`askodoxTown({shop, drop, rider, state, words, big})` by JavaScript, no place ever stands in an address. It answers on the channel `AskodoxTown`: `ready`, `failed` (why), `minutes` (n), `tap`.
1. `tiles.js`: reads a vector tile (own small reader): transportation, building, water, waterway, landuse / landcover / park.
2. `ways.js`: the road net out of the lines (crossings found by geometry, because a straight road loses its crossing points in the tile; a bridge does not meet the road below), the quickest way by kind of
   road; one-way only for big roads, and not at all when that finds nothing. Off the way by more than 45 m = a new way from where the rider is. Minutes = the time left on the way x how fast THIS rider
   really went in the last minutes (so a jam is felt), always "about". While the goods are still to be fetched: no minutes (today's rule).
3. `town.js`: squares of 160 m, drawn only near the rider and dropped behind him. Houses = smallest rectangle round the real outline, ground painted on a canvas, water below it with a bank, trees
   only where nothing stands. Draws only when something moves.
Old or weak phone (no WebGL, 2 GB or less), no net for the tiles, no way found, more than 12 tiles (about 8 km): `failed` -> the map of today, said nowhere.

## Google asked less (every ride / parcel of the network; a shop's own deliveries never asked Google)
`trip_live.eta`: today a paid route a minute. New: the first answer is kept for this leg (line + minutes), the rider's newest point is laid on that line, minutes left = share of the way left x how fast he
really goes. Asked again only when he is off the line (150 m), for the next leg, or after 15 minutes. `trip_eta` gets `line`, `whole_minutes`, `asked_at`; gone at the end of the trip as today.

## Not in it
Rides (`trip_card.dart`) and link pages (`/t/`, `/r/`): next, after he has seen it on his phone. iPhone. Traffic. Names of roads.

## Privacy
Same people see the same places as today. New: the phone asks OpenFreeMap for squares of 2.3 km round the shop and the home (as the link pages do for the rider's place); no account, no exact point.
Policy words checked against `docs/legal/register.json`.

# BINDING after one fresh review (2027-01-02); wins over the text above
1. The whole screen asks the server itself (8 s) and closes when nothing is left to show; only ONE town is drawn at a time; the small one rests when it is not seen and stays alive when scrolled away.
2. The card stands above the steps but below everything that asks for an answer (pay first, change, trouble, "I got it"); 38 % of the screen, 30 % with big letters, 190 to 360 px.
3. The phone is asked first (`deviceHealth`: 2.7 GB and not low on memory, net not slow); no "ready" in 14 s = today's map. The page tells our log one word and a number (`ASKODOX TOWN MAP:`), never a place.
4. `live` carries `seen_at` (when his phone told the point): only a new point counts for his pace; older than 90 s = grey ring + "last seen here N min ago". `more_stops` (he holds another picked order)
   = no minutes, and the line says why. One number: the page's own minutes on this page; the chat card and the link pages keep the server's.
5. Names of the map's makers stand on the map itself, the big screen links them. Our files go out pressed. Every outside address stays in `live_map.TILES` (the law check reads .py and .dart only).
6. `trip_live.eta`: never twice in 60 s, after six asks of a leg once in five minutes, a straight line in between; the first answer is Google's own (the cancel rules compare with it); looked up only near
   where he was (a way that meets itself); past the stop = asked again; a halt counts for at most half, 0.7 to 1.6; a point older than 5 minutes = no minutes; the kept line goes with the trip, a
   withdrawal and the 24 h purge.
7. Houses beside the way are at most two floors and the way shows faintly through what stands before it: the rider is never hidden.
Seen on the real map of six places (`town-map-check.yml`): Vuyyuru 4,999 houses, Vijayawada 36,808 in the squares round one delivery. Not done, before EVERYBODY gets it:
- A pin that came out of Google's place search may not stand on another map (terms 6.2): keep where a pin came from (`pin_from` phone / finger / search) and show today's map for "search".
- OpenFreeMap promises nothing about staying up: our own copy of India.
- + / - buttons for who cannot pinch; night colours; the look on a real 3 GB phone.

# One name on top: Me or one of my businesses (owner 2027-01-02)

Owner (his phone, patch 44): "I chose Amaravathi Grand on the three lines, still it says Me. What is business, what is what must be planned right; something must
be clean. Find a good solution, else let us make two apps." Shown: three pictures. His answer: "This is OK, the plan is good. But you build it for the one sentence 'how much did I
sell today'. WHATEVER they say about that business: hear the details, confirm once whether it is about the business they registered or something else, and then move: that is good too."

Root: the shop is chosen in one place (three lines), the side in two others (the name on top, the chat box's button). A chosen shop never moved the side.

NEW LOOK ONLY (`AskodoxLook.fresh`), like side-chips / home-for-you.

## 1. One thing to choose: a PLACE (`AskodoxMyPlace`, `askodoxPlaceProvider`)
A place = Me, or ONE of their businesses (own or where they work). There is no "My Business" without a name any more, no second switch.
1. Header pill = the place's own name ("నేను" / "అమరావతి గ్రాండ్"), person / shop sign, small down arrow, up to 46% of the width; the logo gives way, then stands alone. Tap = the list: Me, every
   business with its kind, New shop. In a business the whole bar is teal with light letters; on Me the page's cream.
2. ☰: the same list (`AskodoxPlaceList`) stands open at the top. The old shop row and its fold go (new look).
3. The chat box's button (Auto): its list loses Me / My Business. "Kept by hand" (`askodoxSideFixedProvider`) is gone. Auto + the works of this place stay.
4. TWO functions. `askodoxGoToPlace` = chosen by hand on top / on ☰: the chat itself does it (`AskodoxChatRequest.goTo`): the answer on its way first, then the talk goes to the history and the
   place's own Home comes; a talk with a yes waiting stays on the screen. `askodoxSetPlace` = only where one stands (a shop chosen inside a page or a card, the way back, an old talk).
5. No shop yet: last row "కొత్త షాప్ / పని" = that side's Home with "what do you do?"; there the name is "నా బిజినెస్".
6. Talks: a kept talk knows its side AND its business (`shop`), it belongs to the LAST place it was in; whether it was sent back by hand is kept too. ☰ shows the newest five of this place (an old
   talk that does not say stands everywhere it may belong to); "All history" has all, each with its name. Opening one goes to its place; its business closed or left = it opens where they stand.
7. The last name is kept on the phone: no net / a slow start still shows it.

## 2. By itself (any words about the business, not one sentence)
The AI gets THEIR businesses as facts: number, name, kinds, owner or staff, which is in view. What it returns is small facts, code draws the lines (`my_places.py`):
- `side` me / shop / same = whose matter it is, by meaning. ANYTHING about a business is shop: its books, plans, doubts, workers, goods and machines wanted FOR it.
- `points` + `shop` = the words that point to one business and its number. A number without the person's own words behind it does not count (real model: "a stove for the kitchen", said in the hotel,
  came back as the chicken shop); then it is the one they stand in, or stood in last.
- `for_words` + `said_for` shop / home = who the wanted thing is for, only when they SAID it. Same rule.
- `shop_use`, `home_use` = could any shop / any home use such a thing. About the thing alone.
Asking: standing in a business, they want something, both could use it, nobody said for which = ONE question with two chips ("అమరావతి గ్రాండ్" / "నా కోసం"), once per talk part, made by code, never
while a card / a yes is open. First tries let the AI ask: it asked for a fridge and forgot a TV, an AC, a plumber; one "fits" judgement followed the side it had already chosen. Two plain facts about
the thing work (see 6).
- On Me, a wish to buy is Me without a question.
- "to buy or to sell?" for a bare item with a quantity stays.
- Every WRITE of the shop talk names the shop in its yes when there are several (instead of asking "which shop?" first).
The move shows one line in the talk: "చికెన్ షాప్ కి మారాను" + "తిరిగి నేను". Back = this talk stays there (`held`): other places are only a chip; a running shop talk does not pull them in again.
Answer = `switch_mode` + `switch_shop` (id). Old apps ignore the second and keep the old rules (capability `place_on_top`).

## 3. The shop's books answer
- The business the words are about goes to the shop talk; a running shop talk says which business answered.
- Planner `steps`: false for figures / records of their own shop (his phone 11:45: a how-to guide came instead; the words are not in the log, so this is the likely cause, not proven).
- Directions ("where is ...") for `place_on_top`: the name on top, then the button beside +. In 12 languages.

## 4. Home's ready lines per business
More than one living business: the AI writes four lines for EACH (`shops: {id: [..]}`, the first four); a fifth keeps the fixed lines. `shop` stays for older apps.

## 5. Not in it
Two apps (told: every owner also buys; two installs, two sign-ins, everything done twice). Full pages keep their own bars. Free / paid by side is unchanged. The move is not spoken in voice mode.

## 6. Checks
Real model, `side-check.yml` (`place_check.py`: a hotel and a chicken shop, 74 sentences, 6 languages): first run 64, then 67 and 66, with the plain facts 70. Left: a saree asked about once, a plumber not.
Pictures: `look-shots` (`top-1..6`). Tests: `one_name_on_top_test.dart`, `test_my_places.py`.

## 7. Fresh review (one reader, 14 findings)
All taken. Two in another way: "a write with no place asks which shop" -> every yes names the shop; "say the move aloud" -> not now.

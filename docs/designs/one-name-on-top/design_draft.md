# One name on top: Me or one of my businesses (owner 2027-01-02)

Owner (his phone, patch 44): "I chose Amaravathi Grand on the three lines, still it says Me. What is business, what is what must be planned right; something must
be clean. Find a good solution, else let us make two apps." Shown: three pictures. His answer: "This is OK, the plan is good. But you build it for the one sentence 'how much did I
sell today'. WHATEVER they say about that business: hear the details, confirm once whether it is about the business they registered or something else, and then move: that is good too."

Root: the shop is chosen in one place (three lines), the side in two others (the name on top, the chat box's button). A chosen shop never moved the side.

NEW LOOK ONLY (`AskodoxLook.fresh`), like side-chips / home-for-you.

## 1. One thing to choose: a PLACE
A place = Me, or ONE of their businesses (own or where they work). There is no "My Business" without a name any more, no second switch.
1. Header pill = the place's own name ("నేను" / "అమరావతి గ్రాండ్"), person / shop sign, small down arrow. Tap = the list: Me, every business, New shop. A business in view: the header bar is teal
   with light letters; Me: the page's cream. No shop yet: the pill says Me, the list has Me + New shop.
2. ☰: the same list stands open at the top (place in view ticked). The old shop row, its fold and the Me / My Business pills go.
3. The chat box's button (Auto): its list loses Me / My Business. "Kept by hand" (`askodoxSideFixedProvider`) goes: a stored true is cleared. Auto + the works of this place stay.
4. Choosing = ONE function `askodoxGoToPlace(ref, shopId | null)`: shop, side, button back on Auto, Home's lines again. Every door that picks a shop uses it. An open talk is kept in
   history and the place's own Home comes (a talk belongs to one place); words typed and not sent stay.
5. Talks: a kept talk knows its side; now its shop too (`shop`). ☰ shows the newest five of THIS place (an older shop talk without a shop id shows in every business);
   "All history" has all. Opening an old talk goes to its place.

## 2. By itself (any words about the business, not one sentence)
The AI gets THEIR businesses as facts: number, name, kind(s) of the kit, owner or staff, which is in view. It returns with every answer
- `side`: me / shop / same / **ask**
- `shop`: the number of the business the words are about (their name, or what only that kind of business has: table, room, biryani rate / cut, live birds).
Meaning decides, never a word list:
- shop = anything about running, knowing, changing, advertising, staffing, supplying or improving their business -- its books, its plans, its doubts ("how can I get more customers", "licence",
  "should I raise the biryani rate"), AND buying or hiring for it when they say so or when only such a business uses it. (Before: buying was always Me. Owner today: what the shop needs stays with the shop.)
- me = their own life, home, family, a job for themselves.
- ask = they own a business, and the same words fit both it and their home, and neither the words nor the talk say which ("frize konali", "a boy is needed", "25 kg rice" said INSIDE a business).
  ONE question with the names, chips made by code: each business that could be meant, and "For me". Asked once for one matter; the answer is never asked again in that talk.
- On Me, a bare wish to buy is Me without a question (that is where they stand). Two businesses could both be meant: the one in view, else the last one used; the answer says its name; only a WRITE with no
  place in view asks which.
- "to buy or to sell?" for a bare item with a quantity stays as it is.
The move shows one line in the talk: "అమరావతి గ్రాండ్‌కి మారాను" + "తిరిగి నేను" (back to where they were). Back = this talk stays there; then the AI only offers a chip.
Between two businesses the same line and way back.

Answer = `switch_mode` (as today) + `switch_shop` (id). Old apps ignore the second; they keep the old rules (capability `place_on_top` chooses the block).

## 3. The shop's books answer
- The AI's `shop` goes to the shop talk as the shop in view.
- Planner `steps`: false for everything about their own shop's books and day (his phone 11:45: a how-to guide came instead; the words are not in the log, so this is the likely cause, not proven).
- Directions ("where is ...") for `place_on_top`: tap the name on top, choose the shop, then the button beside +.

## 4. Home's ready lines per business
More than one living business: the AI writes four lines for EACH (`shops: {id: [..]}`), the app shows those of the one in view; `shop` stays for older apps (= the first).

## 5. Not in it
Two apps (told: every owner also buys; two installs, two sign-ins, everything done twice). Full pages keep their own bars. Free / paid by side is unchanged.
No new write: every write still asks its own yes.

## 6. Checks
Real model `side-check.yml`: + two businesses (hotel, chicken shop): about 25 sentences of every kind of business matter, ask cases, answers to the question, buying for the shop, me from inside a shop.
Pictures: `look-shots` Me, list open, shop, moved line; small phone, big letters, long name. Tests: choosing in ☰ moves the side; drawer filter; old talk opens its place; back stays.

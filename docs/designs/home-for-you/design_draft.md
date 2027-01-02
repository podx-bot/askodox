# The first page follows the person (owner 2027-01-02)

Owner's words (on PR 1268, in short): "do these change only when I say so? The Home cards are only fixed. Show them by the buyer's way; if
the person also has a business, go to business and show business. Registered a business now = business. Looking for a job for some months, later
giving jobs = registers under business. It keeps changing like that: does it change by itself?"

What was true before: the side (Me / My Business) followed the words (PR 1268 makes that sure). But the ready lines of Home were FOUR FIXED
LINES for Me and four for the shop, the same for everybody, and the big offer on Home existed only for a shop.

## 1. What changes for a person
1. Ready lines (the gold tab on Home): four for Me and four for My Business, made for THIS person: what they buy, look for, asked lately, whether they look
   for work or for workers, what kind of shop they have. New life, new lines; nobody sets anything.
2. Me side: ONE big offer on Home like the shop's ("You were looking for a fridge. Shall I show some?": Show / Later), only from a need that is still open.
3. The side the app opens on (Auto; a start, or the empty Home coming back): left less than 3 hours ago = where it was; else My Business for whoever OWNS
   a shop, Me for whoever has none; who only works in one = where it was left. A side kept by hand stays. A tapped shop link still opens as a customer.
4. A business registered anywhere in the app = My Business at once, that shop in view.
5. No shop yet and on My Business: lines about starting / registering, giving work, selling their own work -- not "what happened in my shop today".
6. `side` (PR 1268): looking for a job = Me; giving a job in their shop, selling their own work / service, joining to earn = My Business (owner 2026-12-29: who earns registers
   under business, who spends is Me). A helper or a repair person for the home = Me.

## 2. Who decides
The AI writes the lines from what ASKODOX already knows (never a table "job seeker -> these lines"). Code decides only: when to ask again, what may never be
shown, and the floor (the old fixed four) when there is nothing.

`backend/app/services/home_for_you.py`, `GET /api/me/home-asks?lang=` (signed in):
`{me: [..4], shop: [..4], offer: {id, words, say} | null, own_shop: bool, making: bool}`

- Known: `told(db, user)` = the same lines the chat's brain gets (facts said, needs + offers with their status, last chats; respects "memory off" and "forget all") + their
  shops (name, kinds of the kit, owner or staff).
- Nothing known = no AI call, empty lists, the app keeps its fixed four.
- Kept in `home_lines` (one row a person and language). Made again in the background, the caller never waits: at once when the SHAPE changed (shops, kinds, roles, language,
  first time); when only the talk changed: 6 h after the last and at most twice a day. `making: true` = the app looks once more after 8 s.
- One small call (Haiku, ~1,200 tokens in, 250 out, about Rs 0.2; ASKODOX pays; at most twice a day + changes of shape).
- Language: the screens' own, like the rest of the page; the one they asked for, or the one they speak when they said they read its letters, wins. (Telugu in English letters
  came back badly written from the small model: real check, first run.)
- Checks in code (`clean`): 2-6 words, at most 40 letters, no link, phone number or a number nobody said, no health / debt / salary / religion words
  (`memory_facts.blocked`), one script, no doubles; a list with fewer than 2 good lines is dropped. The offer also needs an open need or a chat of the last 14 days.
- Somebody else may look at the phone: no names of people, no illness, no debts in lines or offer.
- Deleted with the account and with "delete everything remembered".

## 3. App
- `lib/features/home/data/home_for_you.dart`: store = kept copy on the phone first (no wait, works without net), then the server after the first quiet seconds;
  asked again when Home comes back (not more than once in 10 minutes) and at once after a new shop.
- `_homeAsks` reads it per side; missing = the fixed four. Keys `askodoxHomeAsk-<i>` unchanged.
- `AskodoxFreshHome`: on Me, no number of its own question: the offer uses the same widget (`askodoxHomeOffer-you`), Show = said to the chat as the person's words, Later = this offer never again.
- `askodoxOpeningSide` (pure) + phone keys `askodox.mode.at.v1`, `askodox.mode.ownshop.v1`, `askodox.home.you.v1`, `askodox.home.you.no.v1` (account-scoped).

## 4. Not in it
- The Auto button's list of works keeps its own order. The shop's big offers stay from the books (new orders, dues, low stock).
- No push from these lines.

## 5. Fresh review (2027-01-02, one reviewer who never saw the chat) -- all taken
Lines flipped with the language of the last answer and used up the day -> the screens' language, a row per language, one cap. No brake for everybody -> four at once, setting
`home_lines.daily_max` (2,000 a day, 0 = off). A "No" came back in other words -> the offer's id is the need's. Deleted memory stayed on the phone or came back from a job that was
running -> `forgotten()`, checked again before saving, one chat deleted counts too. The private words took a clinic's own work away -> only on the Me side and in the offer. Staff
opened on Me every morning -> as left. A shop closed for good counted -> no. The 3-hour rule only at a cold start -> the empty Home too. One way to make a shop was missed -> added.
Doctor / lawyer / loan needs are never an offer.

## 6. Real model (`home-lines-check.yml`, 11 lives)
Run 1: 4 of 10 (too long, private matters repeated, Telugu in English letters). Now the AI first names what is private (`leave_out`), code keeps those words off; the page's
letters are asked for once more when they are wrong.

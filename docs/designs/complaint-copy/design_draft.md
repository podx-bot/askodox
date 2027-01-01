# The complaint copy: ticket number, the words as recorded, two clocks (owner 2027-01-01, "Yes")

Owner: "by the e-commerce law, the time, the date, which copies must be given and how: is all of that, the format too, built?" It was not.
He said yes to: the copy, the ticket number and the two time limits, for testers only first (his chicken shop's link).

## What the law asks (Consumer Protection (E-Commerce) Rules 2020, as amended by G.S.R. 789(E), in force 2027-01-01)
Rule 4(5): acknowledge a complaint within 48 hours, give the person a copy of the complaint AS RECORDED, settle it within one month of
receipt. Rule 5(3)(b): a ticket number for each complaint, to follow it. No fixed format was found. Not legal advice; a lawyer confirms.
Our own word on the website is stricter (answer 24 hours, settled 15 days): the copy shows both days, the clock warns on both.

## What is there
`order_care.py` = one open case for one trouble of one order (`care_cases`), its state worked out from the order, `pos_fair`, `pos_returns`;
opened by the customer (order page, link page, two talks) or by the clock. Open to staff + testers until `care.everybody` = 1 (`allow`).
It keeps one `words` field (cut, joined with " | "), no number, no history of steps, no copy, no month clock.

## What is built: `care_ticket.py` (data + rules), `care_ticket_page.py` (page + PDF)
Three small tables, no person's id or number in them:
- `care_tickets` (no PK, case_id UNIQUE, order_id, business_id, kind, token UNIQUE, received_at, told_at, seen_at, warned, settled_at)
- `care_said` (case_id, at, words): every word of the customer, exactly as it came (up to 1,000 letters), each with its own time
- `care_steps` (case_id, at, state, te, en, hi): what the customer was told, as it was worded then (`lines_of`, never what staff wrote)

1. NUMBER `AD-<yy><mm>-<4+ digits>` (India month, next number inside the write transaction). Given when a CUSTOMER tells a trouble, or when
   they bring a case the clock had found to a person. A trouble only the clock found has none: nobody complained. One case = one ticket; told
   again while open = one more line in `care_said`. After it is closed, told again = a new ticket. A cancel done at once = no case, no ticket.
2. AS RECORDED: in a talk the model writes `words`; the copy must hold the PERSON'S own words: `report(..., said=)` = the text they typed or
   spoke in that turn. The shop goes on seeing `words`.
3. THE COPY IS GIVEN AT ONCE, by itself. Page `/t/care/{token}` (proxied already; random token = the proof, as for the order page; no
   script; te / hi / en by `?lang=`; no-store, noindex) + `/t/care/{token}/copy.pdf` to keep or print. The link form goes straight to it; the
   order page (link and app) keeps its link also after the case is closed; an app user gets one push. `told_at` = that time.
   On it: number, received (date, time), order no / date / things, shop + phone, kind, every word with its time, number of photos, steps
   with times, our day (15 days), the law's day (one month), what came of it, Grievance Officer (ASKODOX + mail, phone only when
   `ASKODOX_GRIEVANCE_PHONE` is set; name on the website, owner 2026-12-22), National Consumer Helpline 1915.
   A box "one more word" adds to an open one (shop and staff see it too; 10 at most).
4. TWO CLOCKS in `care_tick`: day 10 (5 left of our word), day 15, 5 days before the month, the month over. Each once: one push to support
   + owner with the number and the days (never the person), and the case goes to an ASKODOX person if it is not there yet.
   One month = the same day next month, India time (31 January -> 28 February).
5. STAFF: number, received, told, opened, days left, every word (masked) and step on the "order troubles" page; number + days in the lists.
   SHOP: the number beside the trouble. APP: number + "See the copy" on the order page card.
6. FORGET: with the account the words and steps go and the page closes, number and days stay; with the case (180 days after it is closed)
   everything goes.

## Not built
Photos on the link page's form. SMS / WhatsApp / mail of the copy (there is no sender): a person without the app has it on the page they are on.
Support tickets that are not about an order (`hybrid_support`). Officer's phone number, GST number on the shop page, 30-day lowest price,
ranking words, yearly dark-pattern certificate, joining the helpline: told to the owner, each its own step.

Ends with the person's yes / change / no? Nothing new to answer: the copy comes by itself. Every kind of shop: the same code.

---

# AFTER ONE FRESH REVIEW (2027-01-01) -- this part wins over what stands above

1. ONE TROUBLE, ONE NUMBER. The price-off row (`pos_fair`) whose case was closed by silence is not opened again until something moves on it;
   a case the clock opens once more from it never gets a second number. "Take it back" and "call me" after a complaint add their words to it.
   Asking to cancel, or telling "I paid", is no complaint until the shop's no does not satisfy them (`opened_by` = `told`).
2. WORDS. `said` goes through report / answer / person / take_back, from both talks (`own_words`: this turn and the turns it was only asked
   about), always written even when nothing else changes; words we made up never stand as theirs; no words = the copy says so. What was told
   on the price-off screen or the delivery page (late too) keeps its own time, words and number of photos.
3. READ ONLY. The copy has no form: anybody it is shown to can change nothing and does not reach the order page from it. More words and
   answers are given on the order page; the copy says so, and says when silence ends it (3 days). A shop's NO to a complaint is never closed
   by silence: a person looks.
4. WHAT SHOP AND STAFF WROTE goes on it with numbers hidden, and is said to be theirs. The customer's own words stay as they are on their copy.
5. FORGET: words, steps and page go with the account (also of the same number's orders on shop links), number and dates stay; `business_id`
   on all three tables (test reset). Closing is read from the case, no second `settled_at`.
6. An old NO of the price-off row is no answer to a new complaint (`FAIR_OVER` older than the case).
7. Refusals of the link's form are said in words. `allow` is asked before the write transaction; opening the copy never waits for a save.
8. Limits: 60 pages, 10 papers a minute from one address. The paper draws every Indian script with our own letters (`poster_draw`).
9. "Our day" = the day we aim to tell the outcome by; who gives money back stands on the copy.
NOT in it, besides the list above: a return asked with "damaged / wrong item" (`pos_returns`) has its own page and no ticket yet; emoji and a
few rare scripts may not print on the paper (the page shows them).

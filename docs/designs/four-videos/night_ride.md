# A ride at night (part 2 of four-videos) -- 2026-12-29 (the part V2 at the end wins)

**For:** somebody riding with a driver found through ASKODOX, most of all alone and late. **Done when:** home can follow the ride
without the person having to remember it, and leaving the ride early never happens without knowing what is lost.

What is true today: a customer can cancel until the driver has arrived, not after boarding; the live place comes from the DRIVER's phone,
so it goes on when the customer's phone is dead; the family link exists (`/r/<token>`), nothing offers it.

## A. Cancelling once a driver has accepted
One sheet, its own words, on the trip card: "ఎందుకు రద్దు?" = ఇక అవసరం లేదు / ఆలస్యం అవుతోంది / డ్రైవర్ రద్దు చేయమన్నారు / వద్దు, రైడ్ ఉంచు. The fee,
if one is due, is said on the same sheet (never two sheets). Before a driver accepted: one tap as today.
"డ్రైవర్ రద్దు చేయమన్నారు": one plain warning: "రద్దు చేసి అదే బండి ఎక్కకండి. ఎక్కితే మీరు ఎక్కడున్నారో ఇంట్లో వాళ్ళకి కనిపించదు, SOS పనిచేయదు." = రద్దు చేయి / రైడ్ ఉంచు.
Then: no fee is written for the customer (it was the driver's wish), reason `driver_asked` is kept with the job; staff see drivers with 3 in 30 days
(alert, no automatic punishment). A customer who gives this reason more than twice in 30 days gets the ordinary fee rule. The driver is told only "cancelled".
The talk (`demand_real`) asks the same by words; the model never decides the fee.
The older mobility page's cancel does what the trip's own cancel does (driver told, search stopped, place ended).

## B. Offer to send the ride home
A passenger ride, driver accepted or later, not shared yet: at night (21:00 to 05:00 India time, decided by the server: `offer_share: "night"`) or
when the phone has 15 % or less and is not charging (decided on the phone, `deviceHealth`, once a minute, only while this card is in front):
one calm box above the buttons. Night: "రాత్రి ప్రయాణం. ఇంట్లో వాళ్ళకి ఈ రైడ్ పంపనా?" Battery: "ఫోన్ ఛార్జ్ {n}% ఉంది. ఆగిపోయేలోపు ఈ రైడ్ ఇంట్లో వాళ్ళకి పంపండి. మీ ఫోన్ ఆగినా వాళ్ళకి కనిపిస్తుంది."
= పంపు (share sheet, they pick who) / అవసరం లేదు (not again for this ride). Never by itself, no contact is read or kept. 112 stays where it is, first in danger.

## C. The end is the passenger's word too
When the driver ends a passenger ride and his last point (under 5 minutes old) is more than 700 m from the drop, the card and the push ask
"మీరు దిగారా?" = దిగాను / ఇంకా బండిలోనే ఉన్నాను. "Still in it": the ride runs again (status back to on the way, live place and SOS on, staff alerted), allowed
for 30 minutes after the end, not after the ride was confirmed. No answer: nothing changes, but the family page says so (below).
Without a drop point or a fresh point nothing is asked: it is not known.

## D. The family page
After the end it says for one hour "రైడ్ ముగిసిందని డ్రైవర్ చెప్పారు, HH:MM", no map; when C is open and unanswered also the last place. The passenger's own
"దిగాను" / confirm ends it at once. A cancelled ride's page dies after an hour. "112 was called" becomes "SOS నొక్కారు" (the phone only opens the dialer).

## E. Not built
A trusted contact kept in ASKODOX (needs their consent), location from the customer's phone, anything while the app is closed on the customer's side
beyond the push, a recording of sound.

## F. Tests
Fee and reason rules (server decides), limit of the reason, old route, night hours at the edges in IST, offer once and never when shared, battery with / without
charging and with no answer from the phone, end near / far / unknown, "still in it" window, confirmed ride refused, driver cannot reopen or see the question,
family page in each state with no number / fare / code, words in te / hi / en. Dart + server: a patch on 2018, staff first.

## V2 -- BINDING (after a fresh reader; built as written here)
- **The ride is never given back to the driver.** Its status stays "ended"; the question is a row of its own (`trip_ends`: open / in / out), an unanswered
  question is good for two hours, "still in it" holds until "I got down" (a day at most). It is asked whenever the end is NOT proven at the drop: more than 700 m away, a point older than 5 minutes, or none. Only the passenger sees and
  answers it. Stars from an older app do not switch off help that is on.
- "Still in it": SOS and the family link go on, a red staff alert at once, the owner's phone too.
- Why it was cancelled lives in `trip_cancel_whys` only. "The driver asked me" twice in 30 days costs the customer nothing (the amount is kept there for
  staff); after that the ordinary fee holds. Three DIFFERENT customers in 30 days = staff look at that driver, nothing by itself.
- The offer to send it home is refused once per ride on the server (`trip_share_no`). Battery comes before night when both are true. A driver's SOS
  makes the driver's own link, never the passenger's.
- The family page shows a place only with its India time, a calm line when it is older than 3 minutes, and never "112 was called".
- Taking back the location agreement does not wipe a ride that runs or had an SOS; the ordinary purge does.
- Every door is the same: the older `/api/delivery/jobs/*` ends, cancels and boards by the same rules.
- After the code review: "they told us they got down" only when they did (a star or a confirm is no answer); that ride stands first on Home; the driver
  switching his agreement off never wipes its last place.

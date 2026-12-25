# Joining ASKODOX by a talk (owner 2026-12-25)

Owner: "Now registration. Register the business kits; take the hospital kit first. A hospital comes to join; start and do the
whole flow. Claude is ASKODOX now, I am from the hospital's management. Keep the demo where Claude sells and I buy as one mode,
put the registration mode as another; or do this as a demo too."

## What it is
`/shopkeeper-talk` has two modes on top: **buy** (as before) and **join**. In join mode ASKODOX (the AI) receives a business and
talks with its owner until the business is written down. Nothing fixed on the way: no question list, no form, no category
cards. The ONE fixed thing is the last paper (all that was written, yes / change / no), like the bill in the buyer demo.

## How (backend/app/services/join_talk.py)
- Same tool loop, store, erasure and 30 days as the shopkeeper talk (`TalkStore`, state `join: true`).
- THE FILE = what the business said: kind (Business Kit key), name, place, hours, `people` (doctor, teacher, barber: what, days,
  hours, minutes each, fee, room), `things` with prices, free `facts`, `answers` for customers, `wishes` = what ASKODOX does not do yet.
- Tools: `write` (put in / change / take out), `show_paper` (the last paper), `go_in_as_customer`.
- A name, fee or minutes nobody said is not kept (code), unless it stands on a photo shown in that very answer (doctors' board, rate list).
- What ASKODOX does for this kind = `kit_pages.pages_for` + `MORE`; nothing else may be promised: "not yet", and it is kept as a wish.
- What a good talk covers for this way of working = `COVER` (one row per way of working of the kit, a floor, never a script), so
  every business kit is ready, not only the hospital. Test: every flow has a row.
- After the yes: `shelf_from(file)` turns the file into the shelf of the buyer demo. "Come in as a patient" opens that very hospital:
  its own doctors, hours, fees; the seller may not add anything to it (`registered`).

## Not in it
- No real business is made. Next step, after the owner has tried it: the same yes calls `shop_autosetup.create` +
  `HospitalKit.save_doctor` for real people. Open question for him then: must ASKODOX check a hospital's papers before patients see it?
- Papers and identity numbers (PAN, Aadhaar, bank, OTP) are never asked in the talk.

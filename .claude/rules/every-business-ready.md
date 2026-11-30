# Every business ready, unasked (owner 2026-11-30)

- When the owner names ONE business or service (cinema tickets, a bus owner with 100 buses, a chicken shop, a
  school), build it for ALL businesses of that kind and for the user asks around it -- never a one-off.
- New ways of working go into `business_kit.py` (flows, sub-categories, catalogue, questions) and its Command Center
  resource; old rows are added with `seed_missing` (never overwrite what staff changed).
- A service ASKODOX does not run (movie / bus / train / flight tickets, hotel rooms, recharges, insurance ...): the
  chat gives the useful part first, then ONE honest line that booking it in ASKODOX is not available yet, and offers
  the best outside app (`OUTSIDE_SERVICES_AND_LEARNING_RULES`). Never claim ASKODOX books it.
- A business that sells seats (cinema, bus, event hall) uses ONE engine: `pos_seats.py` (kit way 8).
- Advice to a business comes WITH its setup (`business_tips.py`: each tip has the route of its setup page). A change
  that touches customers or money waits for the owner's one "సరే".
- Skill: `askodox-every-business-ready`.

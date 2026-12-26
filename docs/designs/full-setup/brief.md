# ASKODOX full setup, A to Z (owner 2026-12-26, 21:58). A brief for the builder, not a reviewed design.

Read with `../talk-only/brief.md` (cards go, the brain talks) and the top of `../market-money/design_draft.md` (no commission, month plans + GST).

## 1. What everything costs (ESTIMATES unless "seen"; Rs 88 a dollar; measure before selling)
Correction: talks were reported at Rs 2.5-6.4 with a Haiku price ten times too high. At the real price (0.10 / 0.50 dollar a million) a whole
talk is about Rs 0.3-0.75. THE VOICE is the big cost: v4 Turbo 0.04 dollar per 1,000 letters, a talk of 15 spoken replies = about Rs 7.

| For one order (3 talks, half of them spoken) | Rs |
|---|---|
| Haiku | 2 |
| Voice answers | 10.5 |
| Hearing (speech to text) | 1 |
| Sign-in SMS (0.07 dollar each, one new person in three orders) | 2.5 |
| Maps, search, push | 1 |
| Customer care | 1 |
| Rounded up | 20 |

Camera (Haiku): phone counts by itself where it can; Rs 3 to 12.5 a shop a day, racks up to 9.5 more. Take Rs 600-750 a month for a shop using all.
Month bills: Railway about Rs 1,300 (seen, 14.82 dollars projected); ElevenLabs Creator 22 dollars (seen: 150,714 of 213,252 credits used);
Shorebird free to 5,000 patch installs a month, then 20 dollars. To ask / read in Command Center: Google Cloud, Firebase, Serper, OpenAI, Gemini,
GitHub, domain, Claude work itself. The owner's own figure for all fixed costs: Rs 20-30 thousand a month, plus about 12 thousand Claude.

## 2. Plans (price without GST) and what is left
| | 2,999 | 7,999 | 24,999 |
|---|---|---|---|
| Online orders | 100 | 300 | 1,000 |
| Credits for big jobs | 3,000 | 7,000 | 20,000 |
| Camera AI | add-on Rs 499 | in it, with a day limit | in it, with a bigger day limit |
| Left today (after 2.36% payment fee) | ~615 | ~476 | ~1,553 |
| Left when voice costs half | ~1,140 | ~2,050 | ~6,800 |

Cost work FIRST, or the plans earn almost nothing: (a) speak only to who speaks or has asked for voice; (b) short spoken line, rest written;
(c) every fixed or often said sentence recorded once and reused; names / amounts from recorded parts as payment voice does; (d) phone voice as
the free choice, never two voices in one talk; (e) Haiku everywhere, Sonnet only with the person's yes; (f) prompt cache; (g) camera: the phone
counts, the AI looks only when the scene changed and the phone is unsure; (h) sign-in kept for long, so no second SMS.
When a limit is reached nothing stops in the middle: 80% notice, then the shop chooses the next plan or Rs 30 an order. The shop free core never stops.

## 3. Trial: 15 days or 50 orders, whichever ends first
50 orders + camera with a day limit + 500 credits = at most about Rs 1,350 a shop; 20 shops = about Rs 27,000. One trial a shop / phone / GSTIN /
UPI. A money limit for ALL trials together in Command Center; at the limit new shops wait. Day 1 first order test with the shop; day 7 "this much
came"; day 13 result + plan offer; day 15 no plan = online orders pause, shop work stays free, nothing is deleted.

## 4. One journey, nobody disappointed
SELLER: number + OTP -> talk or camera -> kit, items, prices, hours, delivery, own UPI (small test payment) -> a TEST ORDER seen from the customer's
side -> open. BUYER: number + OTP (looking needs none) -> says the need -> own sellers near first, then approved affiliate shops, honestly named ->
talk, bargain, bill, yes -> pays the shop -> steps told by themselves -> it came -> "is it all right?" -> yes: stars / no: care.
DELIVERY / WORKER / SERVICE: same join by talk, papers, free / busy, offer, number, money, rating.
Every step has: what may go wrong, who is told, by when, the way out. Must exist: shop does not answer, item finished, price changed, paid but
order lost, money sent twice, nobody to deliver, late, wrong / broken, "not me", no net, app closed, wrong place, refund not given by the shop.
CARE by AI: reads the order, payment word, photos; offers a fair way; the shop gives money back; no answer from the shop in time -> warned -> not shown
to new customers -> a person of ASKODOX. ASKODOX never holds the money and never promises it back itself.

## 5. ASKODOX's own company agents (not in the app: server + Command Center only)
ONE engine, roles = data (extend `agents_meeting.py` CEO / CFO of PR #1189, `pos_agents.py` stays the shop's team). Never a program per agent.
| Role | Reads | Brings each day |
|---|---|---|
| CEO | everything below | three things for today, one decision |
| CFO | `ai_usage_meter`, `real` bills, plans, trials, GST owed | cost per order, left per plan, limit warnings |
| Sellers | sign-ups that stopped, trials, shops with no orders | who to help, ready words |
| Marketing | what people asked and did not find, areas, affiliate | which offer, where, for whom |
| Social media | shop's allowed photos, results of old posts | the week's posts ready: picture, words, time |
| Quality / audit | failed talks, slow answers, errors, unhappy orders | what broke, how many people, repair task |
| Care | open problems | what waits longer than promised |
Counts are made by code at night; Haiku writes one short report; nothing runs while a customer waits. The owner says yes / change / no. No agent pays,
posts, messages people, changes prices or code by itself. Posting: ASKODOX's own YouTube can be used; Facebook / Instagram only after Meta's
approval, until then "copy and post" on the owner's phone. App: no new page, no new library, no background work.

## 6. Command Center: one page "ఆస్కోడాక్స్ ఈ రోజు"
Money in, cost by service (Haiku, voice, camera, SMS, search, maps, server), cost per order, left per plan; trials (days, orders, rupees used); the journey
as steps with how many stopped at each; care waiting; the agents' reports with yes / change / no; every switch, price and limit editable; each cost marked
MEASURED or ESTIMATE; a bill typed in each month to compare. Use `usage_report`, `own_bills`, `ops_alerts`, `support_desk`; no second copy.

## 7. Running side by side
Affiliate results keep working all the time; own sellers come first where they fit; no one is shown a product as ours when it is not.
One town first; more only when orders there are answered, delivered and liked. Load: test with many people at once before each widening.

## 8. Order of work
A. merge #1191, #1189. B. measure cost for real + cost work of section 2. C. must-know lists, talk only: buying in a real shop. D. seller joining + trial.
E. plans + GST + today page. F. care. G. rides, delivery, workers, services, insurance lead. H. company agents, then social media plan. I. maps, small
errors, load test, phone test, one Play file 2018. Each part: design, fresh review, real AI test, demo on his phone, his ok, then everybody.

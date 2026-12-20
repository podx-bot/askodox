# Other names of an item: "2 ఛాయ్" finds Tea (owner 2026-12-20)

## 1. The ask
Owner, test tea shop, mic: "2 ఛాయ్" -> "ఛాయ్ అర్థం కాలేదు". Chai = tea. Every region / language / state says
things its own way: ఉల్లిపాయలు / పెద్ద ఉల్లిపాయలు / ఉల్లిగడ్డలు / onion / प्याज; ఆలు / ఆలుగడ్డలు / బంగాళదుంపలు /
potato / aloo. "Why can't ASKODOX recognise all of these? It must." Standing rules: one example = every item, every
language, every region, every business; not a fixed word list; when unsure ask a one-tap "టీ నా?", never "I don't
understand"; the user only says yes / no.

## 2. Why it failed (checked in code + production logs)
- No `/desk/assist` call and no chat call near the test: the order was read ON THE PHONE by the counter bill
  (`askodoxHearBill` -> `askodoxParsePosOrder` -> `askodoxMatchItems`, `lib/features/pos/domain/pos_commands.dart`).
- `askodoxMatchItems` knows only the item's own `name` / `name_te`: exact, every word, short word, SOUND
  (`pos_name_sound.dart`), part of the name. "ఛాయ్" (chy) and "Tea" / "టీ" (t) share no letters or sound -> no match,
  no candidate -> doubt card `"ఛాయ్" అర్థం కాలేదు` (`bill_steps_screen.dart` `_askCard`).
- Same hole on the server word matcher `pos_menu_voice.assist` (chat menu card `PosFrontDesk.chat_card`, the desk's
  fallback when no model answers). Only the entrance-desk AI (`pos_menu_ai`, 2026-12-18) reads meaning.
- Rule `pos-spoken-orders.md` forbids hand word tables ("biryani" = "బిర్యానీ"): sound covers spelling / script,
  nothing covers a DIFFERENT word for the same thing. That gap is this design.

## 3. Design: three layers, one field
Every item row the phone or the server matches against carries `aliases`: other names of the SAME thing. The
matchers treat each alias exactly like another name of the item (exact, every word, sound, part). Nothing else in
the matchers changes, so "any script = any script" keeps working for the aliases too.

### L1 Other names made once per item name (AI, global, cached)
- Table `item_name_words(name_key PRIMARY KEY, words_json, made_at, tries)`; `name_key` = normalized
  `name | name_te` (lower, one space). One row serves every shop with that item name ("Tea" is made once for India).
- `item_names.words_for(name, name_te)` -> list. Missing names are queued; a background thread (`fill`) asks the
  model in batches of up to 25 names: "other names people in India use for EXACTLY this thing: other Indian
  languages in their own script AND in English letters, regional / colloquial names, the common English name.
  Never a different product, brand, size, strength, flavour or a dish made from it." Max 12 words per name, each
  word 1-4 words long, letters only. Code drops: a word equal to the name, digits-only, > 40 chars, words that are
  filler / unit / pay words, and any word that is an alias of ANOTHER item of the same shop is offered as a
  choice, never added alone (see L4).
- Medicines, brands, sizes: the prompt says a brand / generic / strength is a different thing (Crocin != Dolo). A
  pharmacy item gets only spelling / language variants of its own name.
- Cost guard: model = `write_text` (Haiku first). At most 400 names a day app-wide (`ITEM_NAMES_DAILY`), a failed
  name is retried at most 3 times, never more than once a day. The shop core stays free (no AI Credits taken,
  rule `shop-free-core.md`).

### L2 Names this shop taught (learned, instant)
- Table `item_name_learned(business_id, said_key, product_id, uses, updated_at, PRIMARY KEY(business_id, said_key))`.
- Written when a person at THIS shop picks an item for a phrase that matched nothing or more than one item
  (doubt card / review sheet pick; "టీ నా?" yes). The same phrase picked again for another item replaces it.
- Served in `aliases` of that product for this shop only.
- Across shops: the same said phrase picked for the same item `name_key` in 3+ different shops is added to that
  name's global words (L1 row) -- the app learns India's names from real counters, never from one shop alone.

### L3 Meaning on the spot (AI over this shop's own menu)
- A phrase that L1 + L2 + sound still cannot place: the phone calls `POST /api/pos/businesses/{id}/names/meaning`
  `{phrases: [...] (max 6, 60 chars)}` -> `{phrases: [{said, ids: [...]}]}`. The model sees only this shop's item
  lines (id | name | name_te) and may answer only ids from it, at most 3 per phrase; anything else is dropped.
  Cached per (shop, said_key) for 7 days. Max 300 calls / shop / day. Staff with bill rights only.
- The card then asks ONE thing: `"ఛాయ్" — టీ నా?` with the item as the big button (2-3 items = one button each),
  "ఇది వదిలేయి" as now. Yes = the line is added with the spoken count AND L2 learns it.
- No net / no model / no answer: the card shows "ఇందులో ఏది?" with the shop's items (up to 6, most sold today
  first, else menu order) -- a pick also learns (L2). The words "అర్థం కాలేదు" never stand alone on the card again.

### L4 Safety (what does not change)
- An alias shared by two items of the shop (e.g. "biryani" generated for two biryanis) = both offered, never one
  added (the existing tie rule in `askodoxMatchItems`).
- `AskodoxHeardBill.ready` is unchanged: a word nothing explains, a price, "no", two readings -> a tap. A name
  found through an alias is as sure as the item's own name (it IS its name), so "2 ఛాయ్ cash" is a one-word bill
  once L1 / L2 hold "ఛాయ్" for Tea.
- Aliases never rename the item: bills, KOT, receipts, the menu card always show the shop's own name.

## 4. Where it plugs in
- Server: new `app/services/item_names.py` (tables, `attach(conn_or_db, business_id, rows)`, `words_for`, queue +
  `fill` thread, `learn`, `meaning`). `attach` adds `aliases` to: `GET /api/pos/businesses/{id}/products`,
  `GET .../desk/menu` (`menu_admin`), `PosFrontDesk._menu` (so `chat_card`, desk `assist` word matcher and the
  desk AI prompt all see them). `pos_menu_voice._name_variants` includes `aliases`. `pos_menu_ai._menu_lines`
  shows up to 4 aliases (helps the model). Routes in `app/api/routes/pos.py`: `POST .../names/meaning`,
  `POST .../names/learn {said, product_id}`. Registry `item_other_names`.
- App: `AskodoxPosItemRef.aliases` (default const []), every `_refs` builder passes `m['aliases']`
  (bill steps, sale screen, order review, desk menu steps). `askodoxMatchItems` / sound / suggest / `_inSomeName`
  read `[name, nameTe, ...aliases]`. Bill steps `_askCard`: no candidates -> meaning call -> "X నా?" -> pick learns.
  Order review sheet (sale screen): a pick on a row whose phrase matched nothing / many -> learn. New
  `lib/features/pos/data/item_names_api.dart` (meaning + learn calls on the repository).
- Dart-only + server -> Shorebird patch on release 1.0.0+2016 (branch `claude/patch-2016-p1`), no new .aab, no new
  icon (the card uses existing buttons).

## 5. Every business / every user
- Tea / tiffin / restaurant: chai, kaapi, idly/iddli, pesarattu; kirana / vegetables: onion, potato, tomato
  (tamatar / ramamulakkaya / thakkali), coriander (kottimeera / dhaniya); dairy (paalu / doodh); bakery; meat
  (kodi / murga / chicken); pharmacy (spelling only); hardware / clothes (regional names of the same thing).
- Every screen that reads an item name: counter bill (voice + typed), sale page + review sheet, chat menu card,
  entrance desk (word matcher fallback + AI prompt), desk menu voice. Buyers (chat, desk) and sellers (counter).
- Languages: names are made for Telugu, Hindi, Tamil, Kannada, Malayalam, Marathi, Bengali, Gujarati, Punjabi,
  Odia, Urdu-in-Latin and English; sound matching then covers spellings of each.

## 6. Tests
- Dart `test/features/pos/spoken_order_any_script_test.dart`: owner's case first ("2 ఛాయ్" with Tea +
  aliases -> Tea x2), "రెండు చాయ్", "2 chai", "दो चाय", "ఒక కిలో ఉల్లిగడ్డలు" / "పెద్ద ఉల్లిపాయలు" / "1 kg pyaz"
  (Onion), "ఆలుగడ్డలు" / "బంగాళదుంపలు" / "aloo" (Potato); shared alias -> two candidates; no aliases -> old
  behaviour. Fast bill: "2 ఛాయ్ cash" ready.
- Backend: `item_names` attach / learn (3 shops -> global) / meaning drops foreign ids / caps; `pos_menu_voice.assist`
  with aliases; prompt guard (no hand word table in code).

## 7. After two fresh reviews (BINDING: this section wins over 1-6)
1. Two kinds of other names on every item row:
   - `aliases` = SURE names: words THIS shop taught (L2). Matched like the item's own name (exact, every word, short
     word, sound) but NOT in "name inside the phrase" or the suggest step. `askodoxUnexplainedWords` reads them, so
     "2 ఛాయ్ cash" is a one-word bill once the shop taught it.
   - `maybe` = AI-made words (L1, global) and words promoted from other shops. Used ONLY when the item's names and
     `aliases` found nothing: the item becomes a CANDIDATE, never a line. The card asks `"ఛాయ్" — టీ నా?` with
     అవును / సరిచెయ్యి / కాదు. అవును = the line (spoken count) + L2 learns it. సరిచెయ్యి = the shop's items to pick
     (a pick learns too). కాదు = leave that part (as "ఇది వదిలేయి" today).
   - `askodoxSameItem` (adding a new item) keeps reading the item's own names only.
2. Word hygiene on BOTH sides: an alias / maybe word is dropped when it is a number, a number word, a unit, filler,
   add / remove, pay (cash / upi / due ...), "no / stop" word of that side's parser, shorter than 2 letters, longer
   than 40, or equal to the item's own name. The fast bill's pay-word guard (`named`) keeps using own names only.
3. No AI words for an item name that holds a digit ("Dolo 650", "Chicken 65") or for a medical / pharmacy shop
   (business `template` / category says so): those get L2 (taught) only.
4. Said key = the item words only (`command.query`: count, unit, filler gone), lower case, one space, max 4 words.
5. Server matcher: `aliases` are their own variants in `_name_variants` (never merged into the name's list); an item
   reached only through an alias scores at most 0.98 so ties are asked; `maybe` hits never `add`: they give
   intent `clarify` with those options. `chat_card` focus reads aliases too.
6. Aliases are added only where matching happens: `menu_admin`, `/products` route (staff), `_assist`,
   `chat_card` (a copy for matching). Buyer-facing payloads never carry `aliases` / `maybe`.
7. Promotion to India-wide `maybe`: the same said key picked for the same item name by 3+ different shop OWNERS.
8. Background fill: per process thread, claims a name with one atomic `INSERT OR IGNORE ... state='working'`;
   the request only adds to an in-memory set. App-wide caps: 400 new names a day (L1), 3000 meaning calls a day
   (L3), 300 a shop a day; counted in the table (`item_name_calls(day, business_id, n)`). Model = `write_text`
   (Haiku first), no AI Credits (shop core free).
9. Teaching is instant on the phone: the picked word is put into the item's `aliases` in the screen's own list at
   once; the learn call is fire-and-forget (no net = learned next time it is picked).
10. "2 ఛాయ్" with nothing found at all is still an order attempt (a count + a word): `AskodoxHeardDoubt.ask` makes
    it understood, the card opens, asks the server (L3), else shows the items list. The snack
    "అర్థం కాలేదు" stays only for a sentence with no item-like part.
11. Deploy order: server first, then the 2016 patch. An older server sends no `aliases` / `maybe` (defaults []).

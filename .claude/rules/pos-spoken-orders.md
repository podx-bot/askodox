---
paths:
  - "lib/features/pos/domain/pos_commands.dart"
  - "lib/features/pos/domain/pos_name_sound.dart"
  - "lib/features/pos/presentation/pos_order_review.dart"
  - "lib/features/pos/presentation/pos_sale_screen.dart"
  - "lib/features/steps/presentation/bill_steps_screen.dart"
  - "backend/app/services/name_sound.py"
  - "backend/app/services/pos_menu_voice.py"
---

# Spoken / typed bill orders — read before touching these files

Owner 2026-11-24: "రెండు చికెన్ బిర్యానీ ఒక ఫ్రై పీస్ బిర్యానీ ఒక ఫ్యామిలీ ప్యాక్ చికెన్ దమ్ బిర్యానీ పార్సెల్" showed
"Item not found" three times — the menu names were in English, the order in Telugu. ASKODOX is for every shop and every
language: never assume the menu and the speech use the same script.

- **Any script matches any script.** `askodoxMatchItems` = exact -> every word in the name -> by SOUND
  (`pos_name_sound.dart`: Indic letters -> Latin -> consonant skeleton) -> name inside the phrase. Never remove the sound
  step; never add per-dish word lists (no "biryani" = "బిర్యానీ" tables).
- **Two twins, one rule.** `lib/features/pos/domain/pos_name_sound.dart` and `backend/app/services/name_sound.py` must
  give the same sound for the same word (soft c = s, Indic digits, nukta). Change both or neither.
- **Order words are not names**: parcel / పార్సెల్ / takeaway / please / ఇవ్వండి live in `_fillerWords`; a spoken full
  stop is dropped (`_plain`), a decimal point is kept.
- **A unit word inside a name** ("Family Pack ...", "Fry Piece Biryani") still counts for the match and then is not the
  unit. Counted units (pcs / plate / pack / box) are one count. **A number inside a name** ("Chicken 65") is not the
  quantity.
- **Other names of the same thing** (owner 2026-12-20, "2 ఛాయ్" = Tea; design `docs/designs/item-other-names/`):
  a DIFFERENT word is never a hand table. Item rows carry `aliases` (this shop taught them by a pick: matched like the
  own name) and `maybe` (AI-made per item name / 3+ owners: only OFFERED, "ఛాయ్ — టీ నా?"). A word nothing fits but
  said with a count opens the card (`AskodoxHeardDoubt.ask`): the shop's AI (`names/meaning`) or the shop's items.
  Never "అర్థం కాలేదు" alone; a pick teaches the shop (`names/learn`). Server twin: `item_names.py`.
- **Half a name is offered, never added**: `askodoxSuggestItems` -> `candidates` (needsChoice, even with one). The
  cashier's own pick (`pick:`) always wins and keeps the spoken quantity.
- **Every owner-reported phrase becomes a case in `test/features/pos/spoken_order_any_script_test.dart` first**, then the
  fix. Keep the old cases in `pos_test.dart` / `pos_smart_test.dart` / `zero_setup_round_test.dart` passing.
- **One-word bill** (owner 2026-12-16, `lib/features/fast_bill/`): only a fully clear CASH order is a bill by itself. A word
  nothing explains, two counts, a price, "no", two readings, tiles already on = a person taps. Never loosen
  `AskodoxHeardBill.ready`; a bill is written on the phone when made and only ever re-sent under the SAME `client_txn_id`
  (never "not made" while the server's answer is unknown). Tests: `test/features/fast_bill/`.

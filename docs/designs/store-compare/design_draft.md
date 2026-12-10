# Store compare: every store, a question or two first, one price row (design draft)

Owner 2026-12-10 (Claude test note 13 + chat): "Why only Amazon and Flipkart? Aren't there other products on other
pages? Isn't it better to find the cheapest by comparing prices? Ask them the questions, and show and open the
products that fit the page they want." Before this: PR #854 made inline result cards one swipe row and made store
cards open a product page (never a store's search page).

Status: REVIEWED by 2 fresh reviewers (2026-12-10, `consolidated_review_report.md`); every finding is fixed below
(section 11). No code yet.

## 1. What the person sees (the whole flow)

1. Person: "CCTV camera కావాలి" (any language, typed or spoken).
2. If the ask is broad, ASKODOX asks **at most 2 short questions, one at a time**. Each question has tap chips plus
   "నేరుగా చూపించు / Just show me". Example for CCTV: "ఇంట్లోనా, బయటా?" [ఇంట్లో] [బయట] [రెండూ], then
   "బడ్జెట్ ఎంత?" [₹1,500 లోపు] [₹1,500-3,000] [₹3,000+]. A precise ask ("CP Plus 2MP outdoor wifi camera under
   2000") gets **no** question.
3. Answer card: first one line of guidance (what to look for, in plain words), then **one swipe row "ధరల పోలిక / Price
   compare"**: product cards from many stores, **lowest stated price first**, the lowest marked "తక్కువ ధర".
   Every card shows: photo, product name, price as the page states it + "పేజీలో చూసుకోండి" (page price, check), store
   name, and one button that opens **that product's own page**.
4. Below that row, the existing kinds (nearby shops, used, videos) stay as they are in the same swipe row of #854.
5. Follow-ups already work on these cards ("cheapest", "compare these two", "under 2000").

Done-ness: the person only taps (chips / a card) or says yes / no / stop. Nothing is bought, nothing is sent.

## 2. Stores: one data list, picked by kind of product

- New DATA table `store_directory` (Python list seeded once into a new Command Center schema resource
  `store_directory`, `seed_missing` style -- staff rows are never overwritten). One row per store:
  `key, name, host, kinds (comma words: electronics, mobiles, appliances, fashion, beauty, home, furniture,
  grocery, pharmacy, sports, books, toys, auto), product_path (regex fragment: "/dp/", "/p/"), active, priority`.
- Seed (India, all public sites): Amazon.in, Flipkart, Meesho, Croma, Reliance Digital, Vijay Sales, Tata CLiQ,
  JioMart, Snapdeal, Myntra, Ajio, Nykaa, Pepperfry, IKEA India, Decathlon, 1mg, PharmEasy, FirstCry, BigBasket.
  (Brand stores like samsung.com/in can be added by staff.)
- `kinds` decide which stores fit an ask: the product's kind comes from the brain's category / the taxonomy
  (`taxonomy.py`) -- never a per-product word list. CCTV -> electronics -> Amazon, Flipkart, Croma, Reliance Digital,
  Vijay Sales, Tata CLiQ, JioMart, Snapdeal.
- This REPLACES the hard-coded three of `affiliate_catalog.PLATFORMS` as the source of `sites` in
  `_marketplace_and_catalog` (`universal_deals.py:1638`). `PLATFORMS` keeps its affiliate meaning (commission links);
  the existing `organic_enabled` switch keeps working for those three. Staff `sources` with `site_search` still join.

## 3. Searching: bounded, cheap, honest

- Pick the top **6 fitting stores by priority** (setting `compare.max_stores`, default 6, max 10).
- Queries: the existing ONE combined `"{subject} site:a OR site:b ..."` query, split into **2 queries of 3 stores**
  (one long OR query returns mostly one store). Then the existing "search page only -> one product-page retry"
  (max 3). Hard cap **5 web-search calls per ask** (`compare.max_calls`), counted in one place.
- Same 600 s cache (`external_call_budget`); the same subject within 10 min costs nothing.
- Only product pages are kept (`_PRODUCT_PATH` or the store's own `product_path`); search / category pages never.
- `per_site` 2, total row max `compare.max_cards` (default 8).
- Cost estimate: Serper ~₹0.03 a call -> ≤ ₹0.15 per compare ask (ESTIMATE, logged per ask as
  `ASKODOX STORE COMPARE calls= stores= cards=`).

## 4. Price sort: only stated prices, never invented

- Price = `price_truth.classify` on the result's title / snippet (as today). A row with no stated price goes AFTER
  the priced rows; `starting_from` / `page_level` / conditional offer prices are never "the lowest" (they sort after
  plain selling prices of the same band). `price_verified` stays False and the card always says "page price".
- "తక్కువ ధర" badge only on the lowest plain selling price, and only when at least 2 cards have prices.
- Sorting is done ONCE on the server (`result_orchestrator`: new `compare` ordering for the `online` section when
  the ask is a product), so the app does not re-sort (contract rule). Section `online` keeps its name and key.
- The brain's guidance line never states a price from memory (existing `DECISION_GUIDANCE_RULES` +
  `askodoxReconcileReplyPrices`).

## 5. The questions: the brain asks, the floor is data

- The main path stays the decision brain (`search_ready` / `next_question` / `suggestions` chips). Add to its prompt
  one rule: for a PRODUCT ask, if 1-2 facts would change which product fits (type / where used / size / budget),
  ask the most important one with 2-4 chips + a "just show me" chip; never more than 2 questions for one need; a
  precise ask is ready at once. By meaning, any language -- no keyword list.
- Floor for when the brain is down: `advisor_categories` + `advisor_questions` rows. Add generic rows for the
  store kinds (electronics: "where will you use it", budget; fashion: size, budget; ...) -- per KIND, never per
  product. CCTV gets them through `electronics`.
- "నేరుగా చూపించు" / "Just show me" always searches at once (existing `askodoxSearchGate` "user asked now").

## 6. Every kind of business / ask (rule every-business-ready)

- Works for any PRODUCT ask (phones, sarees, mixer, medicines OTC, books). Not for services, fresh food, property,
  used items (they keep their own paths: nearby, used, jobs).
- Medicines: store kind `pharmacy` shows prices only; the guidance line says to buy prescription medicine only with
  a prescription (existing care rules). No dose advice.
- A shop on ASKODOX that sells the same item stays FIRST (section `local` before `online`, unchanged) -- local shops
  are never pushed below online stores.

## 7. Trust and sales psychology (new customer reading it)

- Honest labels: "page price, check before buying", store name visible, no fake urgency, no "only 2 left", no
  invented discounts. ASKODOX earns nothing on organic store cards and never says "best deal" -- it says
  "lowest price shown".
- Why I should trust it: the card opens the real store page where the price can be seen; nothing is bought inside.
- First doubt "is this the same product?" -> cards show the product's own name from the page, not a guess.

## 8. Languages, phones, voice

- Chips + labels in the screen language (te / hi / en lines in code; other languages through the existing
  `guide/ask` mode `say` translation once).
- Small phones: cards stay the compact 180 px width of the #854 row; the row scrolls sideways.
- Voice: the spoken part says the lowest price and store ("తక్కువ ధర ₹1,699, Croma లో -- పేజీలో చూసుకోండి"),
  never all cards.

## 9. Pieces to build

1. `backend/app/services/store_directory.py` (seed + `stores_for(kind, limit)`), schema resource + nav entry
   (`admin_console_nav.py`), Command Center seed once.
2. `universal_deals._marketplace_and_catalog`: sites from `store_directory` (+ PLATFORMS switch + `sources`).
3. `universal_external_result_service.marketplaces`: split queries, `product_path` per store, call cap, log line.
4. `result_orchestrator`: price order for product `online` rows + `lowest` flag on the one row.
5. Brain prompt rule (section 5) + advisor kind rows.
6. App: card badge "తక్కువ ధర" (`askodoxLowestPrice-<id>`), "page price" line, row title "ధరల పోలిక".
7. Tests: store pick by kind (electronics vs fashion vs pharmacy), call cap, listing never kept, price order with
   missing / starting_from prices, lowest badge rules, no question for a precise ask (prompt test), app badge.
8. Registry entry `store_compare_price_row`.

All Dart + server: ships as a Shorebird patch on the current release.

## 10. Not in this design (later / never)

- No scraping store pages for live prices or stock (search snippets only).
- No affiliate links added to organic cards; no cart / checkout.
- No price history / alerts (a later "tell me when it drops" can reuse `availability watches`).

## 11. Review fixes (binding -- these override the sections above where they differ)

1. **Stores live in the existing `sources` resource, no new `store_directory`.** Seed the 19 stores once as ACTIVE
   `site_search` rows (seed-missing, staff edits kept), `sectors` = the kinds, `priority` = order. Add only: an
   optional `product_path` field, a priority sort + cap in `universal_sources.site_hosts` (returns
   `{src-<id>: (host, name, product_path)}`), health stays in `source_health` (keys `src-`). `PLATFORMS` (Amazon /
   Flipkart / Meesho) stay as they are. No new nav entry.
2. **Kind = `universal_sources.applies`** (brain category / domain / subject words vs `sectors`). Seed `sectors`
   with generic words (electronics, camera, cctv, phone, tv, laptop, appliance, fashion, saree, ...). Nothing
   matches = only the 3 PLATFORMS stores (as today), never all 19.
3. **Product page check per store everywhere:** one helper `product_page(url, product_path)` used by the listing
   drop, the retry and `classify_page`; seed paths: Myntra `/buy`, BigBasket `/pd/`, Tata CLiQ `/p-mp`, FirstCry
   `/product-detail`, 1mg `/otc/`, Croma `/p/`, Reliance Digital `/p/`, Vijay Sales numeric id, JioMart `/p/`,
   Snapdeal `/product/`, Ajio `/p/`, Nykaa `/p/`, Pepperfry `/product/`, Decathlon `/p/`, PharmEasy `/otc/`.
   `_STORE_HOSTS` also reads the source hosts.
4. **Call cap counted in ONE place inside `marketplaces()`:** 2 split queries + retries for the top-3-priority
   stores only, hard max `compare.max_calls` 5 (registered in `SETTING_BOUNDS`). `online()` / videos unchanged
   (their own one call each). Log `ASKODOX STORE COMPARE calls= stores= cards= searched=`. Watch Serper use a week.
5. **Duplicates:** canonical URL (no query / `ref` / tracking) dedupe before `per_site`; two rows of one store with
   the same product name = one.
6. **Lowest badge only when it is safe:** only `price_kind` `selling` or `offer` (never `page_level`,
   `starting_from`, EMI, "off"); rows under 30% of the median price of the others are dropped as accessories /
   wrong items; needs 2+ such prices. Wording: "చూపిన వాటిలో తక్కువ ధర · పేజీ ధర" / "Lowest shown · page price".
7. **Sort once in `universal_deals`** (before `matches` AND sections are built), so old apps, `follow_up_router`
   and the orchestrator all see one order. Contract field on the row: `lowest_price: true` (one row) +
   `price_kind`; parsed in `UniversalMatch`, added to the registry response keys. Staff catalog / affiliate rows
   keep their place at the head (owner 2026-11-21: ours among the results), not in the price sort.
8. **UI:** the existing inline rail `askodoxRail-all` keeps its per-card segment label (marketplace rows =
   `AskodoxResultSegment.online`, label "ఆన్‌లైన్ స్టోర్లు"); no new row title. Inside the online segment the
   server order is kept (`askodoxGroupResults` keeps order within a segment). Badge key `askodoxLowestPrice-<id>`.
   Section order for these asks: unchanged `DEFAULT_ORDER` (local first); used `deals` only appear when the person
   asked for used.
9. **Questions:** the brain only (ai-decides-cards). The advisor floor runs only when the brain is down and adds
   ONE generic `appliances` / electronics category with aliases (cctv, camera, ...) using the existing generic
   questions; a precise ask is never held. Counter: the deal's `dynamicFields['asked']` (max 2 for one need).
   "Just show me" chip text goes through `askodoxSearchGate` `userAskedNow`.
10. **Honesty in info:** `info.searched` lists the stores searched; the reply never says "all stores". A store that
    blocks or gives no product page is recorded in `source_health`, no card.
11. **Pharmacy:** the guidance line always carries the prescription line on pharmacy rows; rows the brain flags as
    prescription-only are dropped.
12. **Voice:** says "page price" and the store only when 2+ priced cards exist.
13. **Tests updated on purpose** (same PR): `test_marketplace_searches_again...` call count, fixtures that return
    one list for every query (dedupe makes them stable).

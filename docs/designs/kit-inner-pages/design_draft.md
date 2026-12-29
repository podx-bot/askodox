# Inner pages by the Business Kit (owner 2026-12-29)

Owner: "a chicken shop must show kilos by itself and ask packs or kilos; why does a clothes size chart stand in it; set all
inner pages by the kit; keep a ready product list for every kit; check every attribute, every option, every feature with demo
shops, and that courier, home delivery, pickup, cash and demo UPI really go through."

1. ONE table for all 213 kinds, no per-category code: `backend/app/services/kit_items.py`
   - `WAYS` = ways of selling: units (first = where a new item starts), ready packs, quantities people buy, boxes that fit.
   - `assets/kit_items.txt` = each kind -> its way + its ready items (te + en, unit). Never a brand, never a price.
   - `assets/kit_details.txt` = the details asked, every answer in te / hi / en; `only=kg+pack` = not asked of an egg.
   - `CHARTS` / `CHART_SUBS` / `EXCHANGE_SUBS` = who gets size charts and old-item exchange at all.
2. It reaches the app inside the shop (`kit.forms`); app side = `AskodoxShopForms`. No `forms` (older server) = the page as before.
3. A new item with no unit said takes the kit's (`PosStore.default_unit`); its own unit from the ready list wins (eggs), a
   packet with a barcode is a piece. A unit somebody said is never changed. SAVED ITEMS ARE NEVER CHANGED BY THEMSELVES:
   "How is it sold?" on the item page reads price and stock back and waits for the yes.
4. The shop's catalogue is `kit.<sub>.<sub>` (`catalogue_templates.template` knows it). An owner who picked another ready
   catalogue by hand keeps it; picking his own kind again follows the kit. A detail saved under another list is kept.
5. How each box is filled: units, packs, quantities, answers, measures = one tap; only his price and his own names are typed
   or said (the bar's mic writes into the box in focus).
6. Checked by `tool/demo_world/inner_pages.py` (one demo shop a kind) and `backend/tests/test_kit_items.py`.

Not in it: a drawing of each ready item; Hindi names of the ready items (English shows); size numbers are the usual ones,
the owner checks them against his goods. No fresh reviewers were run: the whole-kit demo run took their place.

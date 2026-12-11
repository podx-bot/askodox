# Outbound click stats for partners (design draft v1, 2026-12-11)

## 1. Owner's ask (his words, summarised)
ASKODOX shows Amazon, Flipkart, Meesho, insurance and other sites. Amazon refused affiliate access until real
traffic. He wants numbers ready: how many people ASKODOX sends to each site a day / week / month, from which search,
which category, growing how fast, so a partner sees the traffic and gives affiliate links / commission / APIs.
In the Command Center, with a one-tap partner report (PDF) holding totals only. Purchases cannot be known without
affiliate links: the report says so plainly.

## 2. What exists today (checked in code)
- `POST /deals/external/click` (`universal_deals.py`, mounted only by `server.py`) logs result-card + reply-chip taps into
  `external_commerce_events` (provider id, full URL, masked user). No category, no search words, no screen, no unique
  visitors, no Command Center view, nothing for other link paths.
- Partner Hub `/go/{click_id}`, sponsored `/go/sp/`, affiliate `/go/af/` count their own redirects (partner rows only).
- Most outbound taps are NOT counted: links inside chat answers (`rich_reply.dart`), answer-card `open_url`
  (`answer_card_view.dart`), trip / service / shop-menu / news links.

## 3. Design
### 3.1 Server: `backend/app/services/outbound_clicks.py` (dependency-free)
Table `outbound_clicks`: id, at (UTC ISO), day (IST date), site (key), domain (host without www), kind
(shopping / insurance_finance / travel / food / jobs / video / maps / social / news / other), category (slug <= 40,
'' -> 'other'), source (fixed set: result_card, reply_chip, chat_link, answer_card, shop_link, trip, service, news,
other), search (<= 80 chars, lower-case, '' when private-looking: same `_PRIVATE` test as `search_cache.is_shareable`),
visitor (HMAC-SHA256(session secret, "outbound:" + id)[:20]: signed-in user id, else the app install id, else IP+day;
never reversible without the server secret, never shown), signed_in, state, city, partner (1 when the link was a
labelled affiliate / partner / sponsored link). Index (day, site), (day, kind).
- URL rules: only http / https; ASKODOX's own hosts (askodox.com, *.askodox.com, the API host) skipped; tel / upi /
  sms / mailto / intent / wa.me / whatsapp skipped (not a site visit). Query string and path are NOT stored, only host.
- `SITES`: known hosts -> (key, label, kind): amazon (amazon.in/.com, amzn.to, amzn.in, a.co), flipkart (flipkart.com,
  fkrt.it, fkrt.cc, dl.flipkart.com), meesho, myntra (myntra.com, myntr.it), ajio, nykaa, jiomart, bigbasket, blinkit,
  zepto, swiggy, zomato, tatacliq, snapdeal, croma, reliancedigital, firstcry, lenskart, pepperfry, policybazaar, acko,
  digit (godigit.com), bajaj (bajajfinserv.in, bajajallianz.com), paisabazaar, bankbazaar, hdfc / icici / sbi
  card + insurance sites, lic, earnkaro (earnkaro.com, ekaro.in), wishlink, makemytrip, goibibo, redbus, irctc, ixigo,
  cleartrip, yatra, abhibus, naukri, indeed, linkedin, youtube (+youtu.be), google maps, instagram, facebook.
  Unknown host -> registrable domain (last 2 labels, 3 for co.in / gov.in / org.in / ac.in / net.in / co.uk ...),
  kind other.
- Region: `place` (the deal's location words) -> state from a fixed list of Indian states / UTs (English + Telugu for
  AP / Telangana), city = first comma part only when <= 30 chars, letters only (no door number / PIN). Both optional.
- Same visitor + same domain within 10 s = one click (double taps).
- `stats(days, kind=None)`: totals {clicks, visitors}, previous same-length period + growth %, by site, by category,
  by source, by state, daily series, top searches (count + visitors). Staff view.
- `report(site, days)`: one site's numbers, k-anonymity: a search line only with >= 3 different visitors, a city only
  with >= 5, states with >= 3. No visitor ids, no raw rows. Includes the line "Purchases: not measured (no affiliate /
  conversion tracking with this partner yet)". Also `report(site=None)` = all sites (for a general pitch).
- PDF: a tiny built-in PDF writer (Helvetica, A4, text + table rows + daily bars; English, 'Rs.' not the rupee sign)
  so no new dependency. Also an HTML version of the same report.
- Retention: rows older than 400 days removed by the periodic job (13 months gives a year-on-year view). Row in
  `data_notices.RETENTION` (`outbound_clicks`, 400 days).

### 3.2 Routes `backend/app/api/routes/outbound_clicks.py` (registered in app_factory)
- `POST /api/out/click` {url, source, category, search, place, partner, install_id}: bearer optional; rate limit 120/min
  per visitor; always answers {counted: bool} fast; never blocks the app.
- `GET /admin/cc/outbound?days=1|7|30|90&kind=` (analytics:view) -> stats.
- `GET /admin/cc/outbound/report?site=&days=&format=pdf|html` (analytics:view, audited) -> download
  `askodox-traffic-<site>-<days>d.pdf`.

### 3.3 Command Center page `outbound` ("బయటి sites కి వెళ్ళినవాళ్ళు", analytics:view)
Period chips (ఈ రోజు / 7 రోజులు / 30 రోజులు / 90 రోజులు), kind chips; totals card (clicks, వేర్వేరు users, growth vs
last period); daily bars; table per site (clicks, users, top category) with a "Partner report PDF" button per row and
one "అన్ని sites report" button; categories; top searches; states. One tell line on top: what this counts, that buys
are not known until affiliate links come, and to send the PDF when talking to a partner.

### 3.4 App (Dart only -> Shorebird patch)
`lib/core/net/outbound_clicks.dart`: `askodoxCountOutbound(context|ref, uri, {source, category, search, place,
partner})` fire-and-forget POST through `askodoxSignedApiProvider` + install id; never awaits before opening; a
bad / own / tel URL is dropped on the phone too. Wired into: result card `_openDestination`, reply link chips (with the
same request context), chat answer links (`rich_reply.dart`), answer card `open_url`, shop menu links, trip / service /
news cards where they open a website. Old `/deals/external/click` call kept (other code reads that table).

### 3.5 Privacy policy
Add a line under "Stores you choose to visit": ASKODOX counts the tap (site, kind of item, searched words without
numbers, general area), never your name or number, and shares only totals with stores / partners. Retention line.

## 4. Not in this round
- Taps on askodox.com web pages (shop link pages count their own); buys / conversions (need partner postbacks, already
  supported by `/deals/external/conversion` when a partner turns it on).
- Opening sites inside an in-app browser (all links open in the phone's browser / app today).

## 5. Checks
Backend tests `backend/tests/test_outbound_clicks.py`: host -> site / kind, skips, private search dropped, dedupe,
stats + growth, report thresholds, PDF starts with %PDF and parses with pypdf, retention purge, admin permission.
Dart test: payload builder drops tel / own host. Registry entry `outbound_click_stats`.

## 6. Review (1 fresh reviewer, 2026-12-11) -- what changed (v2, binding over sections 3-5)
1. The phone sends the REAL web destination (destinationUrl, else webFallbackUrl), never ASKODOX's own `/go/` address;
   an app deep link (amazon:// , intent://...;package=) is mapped to the site by scheme / package on the server.
2. Abuse: rate limit by IP (`rate_limit.check`) AND by signed-in user (`check_key`); `partner` is decided on the server
   from the host (affiliate short links: amzn.to, fkrt.it, ekaro.in, wishlink, cuelinks...) plus the phone's flag only
   for rows the server itself showed as partner (`/go/` click ids); `verified` = signed in with a valid token. Staff +
   tester numbers (`test_runs.who_tests`) are stored as `team=1` and LEFT OUT of every partner report; the Command
   Center shows them as a separate "team taps" number (owner and staff are phone-testing right now).
3. Visitor = the app install id always, hashed with `OUTBOUND_VISITOR_SECRET` (falls back to the session secret).
   No install id -> the tap counts, the visitor is empty and is left out of user counts (no IP+day fallback).
4. One Dart wrapper `askodoxOpenOutside(context, uri, source:, ...)` counts and opens; every website-opening path in
   section 3.4 plus `_openExternal`, news, video, mobility, money study / memberships / plans / intelligence links use
   it. Maps directions, tel, UPI, WhatsApp, SMS are not site visits and keep their own launch. A guard test freezes
   today's list of files that still call `launchUrl` with a web address, so new code must use the wrapper.
5. Privacy: searches with health / money-trouble / body words (fixed list, te + en) are dropped like numbers are;
   "top searches" need >= 3 different visitors in the staff view too. Raw rows kept 90 days; a daily total table
   (`outbound_daily`, no visitor ids, no searches) kept 400 days for the year view. Retention row in the same te / en form.
6. The partner report reads ONLY the new table. The words say "taps" (counted when the person taps the link).
7. Duplicate check (same visitor + host within 10 s) in a small in-memory LRU, no extra index; staff stats are plain
   SQL over <= 90 days of raw rows (indexed on day) -- fine for today's volume; the daily table carries longer views.
8. Patch base: the Dart squash is cherry-picked onto `claude/patch-1990-p4` (CLAUDE.md), no new icon used
   (`Icons.open_in_new_rounded` etc. only where already drawn). Nav entry `_v("outbound", "analytics:view", ...)`.
9. `place` comes only from a deal's location (chat answer links have none); `category` = deal category, else empty
   ("other"); day = IST `YYYY-MM-DD`.
10. Partner report credibility: growth % hidden when the earlier period had < 100 taps (numbers shown instead);
   a "How we count" box (Android app taps, duplicates within 10 s removed, ASKODOX staff / testers left out, signed-in
   share, made at <time IST>); clicks per user, new vs returning users, state split, category mix.
   Not measured yet, said plainly: purchases, impressions / click-through rate. Next ideas (not built): count result
   card views for CTR; a UTM tag on non-affiliate links so partners see it in their own analytics.

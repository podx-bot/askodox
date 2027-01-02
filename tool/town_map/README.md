# The toy town map

Page: `backend/app/assets/web_map/town/` (served by `/api/town-map`, design `docs/designs/toy-town-map/`).

- `python tool/town_map/look.py` draws the made-up town of `backend/tests/town_tiles.py` (no internet), `--real` six real places. GitHub does the
  real ones on every change (`town-map-check.yml`, pictures on branch `look-town-map`).
- `three-lib.js` = only the parts of three.js 0.188.0 (MIT) the page uses. To make it again, in an empty folder:
  `npm i three@0.188.0 esbuild@0.25.10`, copy `three-lib.src.js` there, then
  `npx esbuild three-lib.src.js --bundle --minify --format=esm --legal-comments=inline --outfile=<repo>/backend/app/assets/web_map/town/three-lib.js`
- How it does on real phones: the deploy log, `ASKODOX TOWN MAP: ready-<ms>`, `speed-<pictures a second>`, or why not (`phone`, `far`, `way`, `net`, `slow`). Never a place.

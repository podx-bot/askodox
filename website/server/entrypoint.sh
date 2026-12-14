#!/bin/sh
# Build the site from config + ASKODOX_SITE_* variables, then serve it.
set -eu
python3 /app/build.py --out /srv/site --redirects /srv/generated.caddy
# The iPhone web app at /app/ (owner 2026-12-14): newest CI build at start, then a look every 10 minutes. In the
# background, so a slow download never holds up the health check.
( while true; do python3 /app/fetch_app.py --out /srv/site/app || true; sleep 600; done ) &
exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile

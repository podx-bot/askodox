# ASKODOX website — isolated from the backend image (repo root Dockerfile).
FROM caddy:2.10-alpine

RUN apk add --no-cache python3

WORKDIR /app
COPY build.py pages.py demos.py i18n.py ./
COPY locales ./locales
COPY config ./config
COPY static ./static
COPY server/Caddyfile /etc/caddy/Caddyfile
COPY server/wait /etc/caddy/wait
COPY server/entrypoint.sh /app/entrypoint.sh
COPY server/fetch_app.py /app/fetch_app.py

# Fail the image build early if the site can't be generated or the server would not start with this Caddyfile: a failed
# build leaves the running website as it is.
RUN python3 build.py --out /srv/site --redirects /srv/generated.caddy \
	&& caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile \
	&& rm -rf /srv/site /srv/generated.caddy

ENV PORT=8080
EXPOSE 8080
CMD ["/app/entrypoint.sh"]

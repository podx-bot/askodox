FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Telugu / Hindi letters in drawn pictures (posters, picture stories, PDFs) need text shaping: Pillow's Raqm layout
# loads libraqm + FriBiDi + HarfBuzz from the system. Without them the deploy log says "Raqm is not available" and
# vowel signs land on the wrong letter (2026-12-04).
RUN apt-get update \
    && apt-get install -y --no-install-recommends libraqm0 libfribidi0 libharfbuzz0b \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app
COPY server.py serve.py ./

# Our code is compiled here, once, and not at every start: a start is about a second shorter (full audit 2026-12-28).
# A file with a mistake stops the build, not the server.
RUN python -m compileall -q --invalidation-mode unchecked-hash app server.py serve.py

EXPOSE 8000

CMD ["python", "serve.py"]

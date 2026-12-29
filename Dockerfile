FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Telugu / Hindi letters in drawn pictures (posters, picture stories, PDFs) need text shaping: Pillow's Raqm layout
# loads libraqm + FriBiDi + HarfBuzz from the system. Without them the deploy log says "Raqm is not available" and
# vowel signs land on the wrong letter (2026-12-04). The colour emoji font = the free cartoon pictures of the picture
# stories (explainer.py `_emoji_picture`, owner 2026-12-04).
RUN apt-get update \
    && apt-get install -y --no-install-recommends libraqm0 libfribidi0 libharfbuzz0b fonts-noto-color-emoji \
    && rm -rf /var/lib/apt/lists/*

COPY backend/requirements.txt ./requirements.txt
RUN pip install --no-cache-dir -r requirements.txt

COPY backend/app ./app
COPY backend/server.py backend/serve.py ./

# Our code is compiled here, once, and not at every start: a start is about a second shorter (full audit 2026-12-28).
# A file with a mistake stops the build, not the server.
RUN python -m compileall -q --invalidation-mode unchecked-hash app server.py serve.py

EXPOSE 8000

# One process; serve.py opens more beside it only while the crowd is here (ASKODOX_PROCESSES_MAX, 1 = never).
CMD ["python", "serve.py"]

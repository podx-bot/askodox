"""Page content for the ASKODOX website.

Every claim here must stay true. Feature availability is never written by
hand: use fbadge(cfg, "<feature id>") so the label follows config/site.json.
"""
from __future__ import annotations

import math

from build import Page, badge, e, fbadge, icon, t
from demos import (consent_demo, deals_demo, fallback_flow, label_legend, no_match, results_demo,
                   video_demo, video_flow)


# ---------------------------------------------------------------------------
# Shared fragments
# ---------------------------------------------------------------------------

def page_hero(title: str, lead: str, crumb: str, ctas: str = "") -> str:
    return f"""<section class="page-hero">
  <div class="wrap">
    <p class="crumbs"><a href="/">Home</a> / <span>{e(crumb)}</span></p>
    <h1>{e(title)}</h1>
    <p>{e(lead)}</p>
    {f'<div class="btn-row">{ctas}</div>' if ctas else ''}
  </div>
</section>"""


def cta_band(title: str, text: str, ctas: str) -> str:
    return f"""<section class="section-tight zone-day"><div class="wrap">
  <div class="cta-band"><h2>{e(title)}</h2><p>{e(text)}</p><div class="btn-row">{ctas}</div></div>
</div></section>"""


def blocks(items: list[tuple[str, str, str]]) -> str:
    out = []
    for title, text, status in items:
        out.append(f"<div><h3>{e(title)} {status}</h3><p>{text}</p></div>")
    return '<div class="blocks">' + "".join(out) + "</div>"


def mail(cfg: dict, kind: str = "support_email") -> str:
    m = cfg["contact"][kind]
    return f'<a href="mailto:{e(m)}">{e(m)}</a>'


def store_buttons(cfg: dict) -> str:
    app = cfg["app"]
    def one(url: str, ico: str, small_live: str, big: str, fid: str) -> str:
        if url:
            return f'<a class="store" href="{e(url)}" rel="noopener">{icon(ico)}<span><small>{e(small_live)}</small><b>{e(big)}</b></span></a>'
        status = cfg["feature"][fid]["status"]
        small = "In beta, coming soon to" if status == "beta" else "Coming soon to"
        return f'<span class="store" aria-disabled="true">{icon(ico)}<span><small>{small}</small><b>{e(big)}</b></span></span>'
    return '<div class="btn-row">' + one(app.get("play_store_url"), "android", "Get it on", "Google Play", "android_app") + one(app.get("app_store_url"), "apple", "Download on the", "App Store", "ios_app") + "</div>"


def phone_static() -> str:
    return """<div class="phone app-phone" aria-hidden="true"><div class="phone-screen">
  <div class="phone-bar"><askodox-companion></askodox-companion><div><b>ASKODOX</b><small>Here to help</small></div></div>
  <div class="chat">
    <div class="msg msg-user"><span class="msg-mode">Voice</span>Need someone to fix my AC tomorrow morning</div>
    <div class="msg msg-ai">Split or window AC? Is it not cooling, or not turning on?<div class="msg-chips"><span>AC repair</span><span>Tomorrow</span><span>Morning</span></div></div>
    <div class="msg msg-user">Split, not cooling</div>
    <div class="msg msg-ai">Two technicians near you have morning slots.<div class="result"><i>●</i><div><b>AC technician</b><small>1.8 km · 9–11 am</small></div><em>Nearby</em></div><span class="msg-action">Send request</span></div>
  </div>
  <div class="phone-input"><span>Ask ASKODOX</span></div>
</div></div>"""


def globe_svg() -> str:
    cx, cy, r = 200, 200, 150
    parts = [f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#gg)" stroke="#30375F"/>']
    for lat in range(-60, 61, 30):
        y = cy - r * math.sin(math.radians(lat))
        rx = r * math.cos(math.radians(lat))
        parts.append(f'<ellipse cx="{cx}" cy="{y:.1f}" rx="{rx:.1f}" ry="{rx * 0.18:.1f}" fill="none" stroke="#30375F" stroke-width="1"/>')
    for lon in range(-75, 76, 25):
        rx = abs(r * math.sin(math.radians(lon)))
        parts.append(f'<ellipse cx="{cx}" cy="{cy}" rx="{rx:.1f}" ry="{r}" fill="none" stroke="#30375F" stroke-width="1"/>')
    pins = [(120, 150, "Hello"), (250, 120, "Hola"), (290, 210, "నమస్తే"), (150, 250, "مرحبا"), (230, 290, "Bonjour"), (95, 205, "Olá"), (310, 150, "你好")]
    for x, y, word in pins:
        parts.append(f'<circle cx="{x}" cy="{y}" r="5" fill="#39C8FF"/><circle cx="{x}" cy="{y}" r="12" fill="none" stroke="#39C8FF" stroke-opacity=".35"/>')
        parts.append(f'<text x="{x + 14}" y="{y + 4}" fill="#E2DAFF" font-size="14" font-family="Bricolage Grotesque, sans-serif">{e(word)}</text>')
    return ('<svg class="globe" viewBox="0 0 400 400" role="img" aria-label="A globe with greetings in several languages">'
            '<defs><radialGradient id="gg" cx=".35" cy=".3"><stop offset="0" stop-color="#2a2370"/><stop offset="1" stop-color="#090B1D"/></radialGradient></defs>'
            + "".join(parts) + "</svg>")


def map_svg() -> str:
    roads = "".join(f'<path d="{d}" stroke="#1d2247" stroke-width="{w}" fill="none"/>' for d, w in [
        ("M-20 120 C 120 100, 220 160, 520 110", 14), ("M60 -20 C 90 120, 150 260, 120 420", 12), ("M-20 300 C 140 280, 300 330, 520 290", 10),
        ("M330 -20 C 300 120, 360 260, 330 420", 10), ("M-20 210 L 520 230", 6), ("M220 -20 L 240 420", 6)])
    rings = "".join(f'<circle cx="230" cy="210" r="{r}" fill="none" stroke="#603EFF" stroke-opacity="{o}" stroke-dasharray="4 6"/>' for r, o in [(60, .7), (115, .45), (170, .25)])
    pins = "".join(f'<g transform="translate({x} {y})"><circle r="7" fill="{c}"/><circle r="15" fill="none" stroke="{c}" stroke-opacity=".35"/></g>' for x, y, c in [(180, 170, "#B48CFF"), (300, 250, "#B48CFF"), (140, 280, "#8A5CF6"), (330, 140, "#8A5CF6"), (420, 330, "#4f4a8a")])
    me = '<g transform="translate(230 210)"><circle r="11" fill="#39C8FF"/><circle r="5" fill="#fff"/></g>'
    return f'<svg class="map" viewBox="0 0 500 400" preserveAspectRatio="xMidYMid slice" aria-hidden="true"><rect width="500" height="400" fill="#0b0d22"/>{roads}{rings}{pins}{me}</svg>'


# ---------------------------------------------------------------------------
# Home
# ---------------------------------------------------------------------------

def home(cfg: dict) -> Page:
    b = cfg["brand"]
    entries = [
        ("#ask-form", "spark", "entry.ask", ""),
        ("/discover/#products", "bag", "entry.products", "A laptop for video editing under $900"),
        ("/discover/#services", "tools", "entry.services", "Find a plumber who can come tonight"),
        ("/discover/#nearby", "pin", "entry.nearby", "Good tailors near me"),
        ("/discover/#online", "globe", "entry.online", "Where can I buy this online?"),
        ("/deals/", "tag", "entry.deals", "Any good offers on running shoes this week?"),
        ("/videos/", "play", "entry.videos", "Show me video reviews comparing two phones"),
        ("/sellers/", "store", "entry.sell", ""),
    ]
    entry_html = "".join(
        f'<li class="{"entry-sell" if href == "/sellers/" else ""}"><a href="{href}"' + (f' data-example="{e(ex)}"' if ex else "") + f">{icon(ic)}{e(t(key))}</a></li>"
        for href, ic, key, ex in entries
    )
    tabs = [("plumber", "Fix something tonight"), ("laptop", "Choose a product"), ("bike", "Sell something once"), ("catering", "Plan an event"), ("photographer", "Find work"), ("document", "Understand a document")]
    tab_html = "".join(f'<button type="button" role="tab" aria-controls="journey-panel" data-scene="{k}" aria-selected="{"true" if i == 0 else "false"}" tabindex="{0 if i == 0 else -1}">{e(lbl)}</button>' for i, (k, lbl) in enumerate(tabs))
    steps = [
        ("A need", "Something to buy, fix, sell, learn or decide."),
        ("Ask ASKODOX", "In your own words: type, speak, show a photo or share a file."),
        ("It understands", "It picks out what matters and asks only what it needs to."),
        ("It discovers", "Nearby first, online too: products, people, services, information."),
        ("It helps you decide", "Clear comparisons and honest trade-offs."),
        ("It connects", "With the right person, with your consent."),
        ("You move forward", "And ASKODOX keeps you updated."),
    ]
    steps_html = "".join(f"<li><div><strong>{e(a)}</strong><span>{e(d)}</span></div></li>" for a, d in steps)
    roles = [("buyer", "Buyer", True), ("seller", "Seller", False), ("provider", "Service provider", False), ("freelancer", "Freelancer or professional", False), ("creator", "Creator or influencer", False), ("business", "Business", False), ("oneoff", "Selling one thing", False), ("survey", "Survey participant", False), ("curious", "Just looking for help", False)]
    roles_html = "".join(f'<button type="button" data-role="{k}" aria-pressed="{"true" if on else "false"}">{e(lbl)}</button>' for k, lbl, on in roles)
    modes = [("type", "type", "home.mode.type", "text_ask"), ("voice", "mic", "home.mode.voice", "voice_ask"), ("photo", "camera", "home.mode.photo", "image_ask"),
             ("file", "file", "home.mode.file", "file_ask"), ("location", "locate", "home.mode.location", "nearby")]
    mode_html = "".join(f'<li><button type="button" data-ask-mode="{k}">{icon(ic)}<span>{e(t(lbl))}</span></button></li>' for k, ic, lbl, _ in modes)

    body = f"""
<section class="hero" aria-labelledby="hero-title">
  <div class="wrap hero-inner">
    <askodox-companion data-rise style="--i:0" aria-hidden="true"></askodox-companion>
    <h1 id="hero-title"><span class="wordmark" data-rise style="--i:1">{e(b['name'])}</span><span class="tagline" data-rise style="--i:2">{e(b['tagline'])}</span></h1>
    <p class="hero-sub" data-rise style="--i:3">{e(t('home.hero.sub'))}</p>
    <form class="ask" id="ask-form" role="search" data-rise style="--i:4" action="/how-it-works/">
      <label class="ask-label" for="ask-input">{e(b['ask_prompt'])}</label>
      <div class="ask-box">
        <input id="ask-input" name="q" type="text" autocomplete="off" enterkeyhint="send" placeholder="{e(t('home.hero.placeholder'))}">
        <button class="ask-tool optional" type="button" data-ask-mode="photo" aria-label="Ask with a photo">{icon('camera')}</button>
        <button class="ask-tool optional" type="button" data-ask-mode="file" aria-label="Ask with a file">{icon('file')}</button>
        <button class="ask-tool" type="button" data-ask-mode="voice" aria-label="Ask by voice">{icon('mic')}</button>
        <button class="ask-go" type="submit" aria-label="Ask">{icon('send')}</button>
      </div>
      <div class="ask-reading" id="ask-reading" aria-live="polite"></div>
      <ul class="ask-modes" aria-label="{e(t('home.hero.tools'))}">{mode_html}</ul>
    </form>
    <ul class="entry" data-rise style="--i:5" aria-label="Ways to start">{entry_html}</ul>
  </div>
</section>

<section class="section zone-deep" id="journey" aria-labelledby="journey-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="journey-title">{e(t('home.journey.title'))}</h2>
      <p>{e(t('home.journey.text'))}</p>
    </div>
    <div class="need-tabs" role="tablist" aria-label="Example situations">{tab_html}</div>
    <div class="journey-grid" id="journey-panel" role="tabpanel" aria-label="Example conversation">
      <div>
        <ol class="steps">{steps_html}</ol>
        <p class="demo-note">Illustrative example with sample data. Places and results shown are not real listings.</p>
      </div>
      <div class="phone" role="img" aria-label="An ASKODOX conversation playing on a phone">
        <div class="phone-screen">
          <div class="phone-bar"><askodox-companion></askodox-companion><div><b>ASKODOX</b><small>Here to help</small></div><span class="phone-sample">Sample</span></div>
          <div class="chat" id="demo-chat" aria-live="off"></div>
          <div class="phone-input">{icon('camera')}<span>Ask ASKODOX</span>{icon('mic')}</div>
        </div>
      </div>
    </div>
  </div>
</section>

<section class="section zone-day" id="results" aria-labelledby="results-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="results-title">{e(t('home.results.title'))}</h2>
      <p>{e(t('home.results.text'))}</p>
    </div>
    {results_demo(cfg)}
    <details class="legend-box"><summary>What each label means</summary>{label_legend()}</details>
  </div>
</section>

<section class="section zone-mist" id="nearby" aria-labelledby="nearby-title">
  <div class="wrap">
    <div class="split">
      <div class="split-copy">
        <h2 id="nearby-title">{e(t('home.fallback.title'))}</h2>
        <p>Often the best option is around the corner. Sometimes it's online. ASKODOX looks close by first, widens the search if it needs to, and tells you which is which.</p>
        <ul class="ticks">
          <li><span>Uses your location only when you allow it, and never shows your exact location to others, except the place of your own shop.</span></li>
          <li><span>Asks only the questions it still needs, like size, date or budget. {fbadge(cfg, 'location_aware')}</span></li>
          <li><span>Works by neighbourhood, city or country. {fbadge(cfg, 'nearby')}</span></li>
        </ul>
      </div>
      <div class="discover-visual" role="img" aria-label="A map with nearby options around you, and online options alongside">
        {map_svg()}
        <div class="dv-card"><span class="dv-tag near">Nearby</span><b>Tailor</b><small>650 m · open till 8 pm</small></div>
        <div class="dv-card"><span class="dv-tag near">Nearby</span><b>Alterations studio</b><small>1.2 km · same-day</small></div>
        <div class="dv-stack"><div class="dv-card"><span class="dv-tag web">Online</span><b>Hemming kit, how-to video</b><small>Delivery in 2 days</small></div></div>
      </div>
    </div>
    {fallback_flow(cfg)}
    <h3 class="sub-h" id="no-match">{e(t('home.nomatch.title'))}</h3>
    {no_match(cfg)}
  </div>
</section>

<section class="section zone-day" aria-labelledby="modes-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="modes-title">Ask the way that's easiest for you</h2>
      <p>Switch between them in the same conversation. ASKODOX keeps the context.</p>
    </div>
    <div class="modes">
      <div class="mode"><div class="mode-icon">{icon('type')}</div><h3>Type it</h3><p><q>Gift ideas for my dad, he loves gardening, under £40.</q></p>{fbadge(cfg, 'text_ask')}</div>
      <div class="mode"><div class="mode-icon">{icon('mic')}</div><h3>Say it</h3><p><q>Need a driver to the airport at 5 tomorrow morning.</q> In your own language, as you'd say it to a friend.</p>{fbadge(cfg, 'voice_ask')}</div>
      <div class="mode"><div class="mode-icon">{icon('camera')}</div><h3>Show it</h3><p>A photo of a part, a product or a problem. <q>Where can I get this fixed?</q></p>{fbadge(cfg, 'image_ask')}</div>
      <div class="mode"><div class="mode-icon">{icon('file')}</div><h3>Share it</h3><p>A quote, a bill, an agreement or a video. <q>Is this a fair price?</q></p>{fbadge(cfg, 'file_ask')}</div>
    </div>
  </div>
</section>

<section class="section zone-deep" id="videos" aria-labelledby="videos-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="videos-title">{e(t('home.videos.title'))}</h2>
      <p>Reviews, owner stories, how-tos, comparisons, seller and creator videos, connected to your question and to real options near you.</p>
    </div>
    {video_flow(cfg)}
    {video_demo(cfg)}
    <ul class="section-foot"><li>Helpful videos in answers {fbadge(cfg, 'video_results')}</li><li>Ask about a video you share {fbadge(cfg, 'video_questions')}</li><li>Watch and ask inside ASKODOX {fbadge(cfg, 'watch_and_ask')}</li><li><a href="/videos/">More about videos</a></li></ul>
  </div>
</section>

<section class="section zone-day" aria-labelledby="roles-title">
  <div class="wrap roles">
    <div>
      <div class="section-head" style="margin-bottom:1.5rem">
        <h2 id="roles-title">{e(t('home.roles.title'))}</h2>
        <p>Buy on Monday, sell on Saturday, offer your skills on Sunday. ASKODOX follows what you say you want to do, not a box you signed up in.</p>
      </div>
      <div class="role-picker" id="role-picker" role="group" aria-label="What do you do? Choose all that fit">{roles_html}</div>
      <p class="role-hint">Choose all that fit.</p>
    </div>
    <div class="role-out" id="role-out" aria-live="polite">
      <h3>Buying</h3>
      <ul><li><b>Ask</b><span>Describe what you want in your own words.</span></li><li><b>Compare</b><span>Nearby and online options side by side.</span></li><li><b>Connect</b><span>Send a request; your number is shared only if you choose.</span></li></ul>
    </div>
  </div>
</section>

<section class="section zone-mist" id="deals" aria-labelledby="deals-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="deals-title">{e(t('home.deals.title'))}</h2>
      <p>Not a wall of coupons. When an offer applies to your request, ASKODOX shows it beside the other options and explains the conditions. Partner and affiliate links are always labelled.</p>
    </div>
    {deals_demo(cfg)}
    <ul class="section-foot"><li>ASKODOX offers {fbadge(cfg, 'offers')}</li><li>Partner deals {fbadge(cfg, 'partner_deals')}</li><li>Coupon codes {fbadge(cfg, 'coupons')}</li><li><a href="/deals/">More about deals</a></li></ul>
  </div>
</section>

<section class="section zone-night" aria-labelledby="connect-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="connect-title">{e(t('home.connect.title'))}</h2>
      <p>ASKODOX introduces you to the right person. Phone numbers stay hidden until the seller or provider accepts the request. {fbadge(cfg, 'consent_connect')}</p>
    </div>
    <ol class="flow">
      <li><h3>You ask</h3><p>A buyer, customer or client says what they need.</p></li>
      <li class="locked"><h3>A request goes out</h3><p>Only to relevant sellers or providers. They see the need and your area, not your number.</p></li>
      <li class="locked"><h3>They accept</h3><p>The seller or provider chooses to take it on.</p></li>
      <li class="unlocked"><h3>You're connected</h3><p>Contact details are shared, and you talk directly. No middleman in your conversation.</p></li>
    </ol>
    {consent_demo(cfg)}
  </div>
</section>

<section class="section zone-day" aria-labelledby="trust-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="trust-title">{e(t('home.trust.title'))}</h2>
      <p>These are the rules ASKODOX is built around, and the signals it shows you.</p>
    </div>
    <ul class="trust">
      <li><h3>You control your contact details</h3><p>Shared only after a request is accepted.</p></li>
      <li><h3>Your location stays yours</h3><p>Used when you allow it. Others see your area, never your exact spot. Only the place of your own shop is shown, to its customers.</p></li>
      <li><h3>Honest labels</h3><p>Unverified prices, Online, Used, Offer and Affiliate are always marked. When ASKODOX isn't sure, it says so.</p></li>
      <li><h3>Paid links are labelled</h3><p>Partner or affiliate links are always disclosed. <a href="/affiliate-disclosure/">How it works</a></p></li>
      <li><h3>Your data, your choice</h3><p>Download or delete your data from the app, or ask us by email.</p></li>
      <li><h3>Real people behind it</h3><p>Write to us and a person reads it: {mail(cfg)}</p></li>
    </ul>
    <div class="signals">
      <h3>Trust signals on results</h3>
      <ul>
        <li>{icon('check')}<span>Phone-verified account</span>{fbadge(cfg, 'phone_verified')}</li>
        <li>{icon('star')}<span>Reviews only after a completed request</span>{fbadge(cfg, 'reviews')}</li>
        <li>{icon('shield')}<span>Business verification</span>{fbadge(cfg, 'business_verification')}</li>
      </ul>
    </div>
  </div>
</section>

<section class="section zone-deep" aria-labelledby="global-title">
  <div class="wrap global">
    <div>{globe_svg()}</div>
    <div>
      <div class="section-head" style="margin-bottom:0">
        <h2 id="global-title">{e(t('home.global.title'))}</h2>
        <p>ASKODOX is built to work in any country, language and currency, while staying useful at the level of your own neighbourhood.</p>
      </div>
      <div class="facts">
        <div><b>Languages</b><span>The app speaks English and Telugu today, with more on the way. {fbadge(cfg, 'languages')}</span></div>
        <div><b>Currencies</b><span>Built to handle prices in any currency, shown the way you expect.</span></div>
        <div><b>Places</b><span>Nearby discovery is tuned for India first, with more countries planned.</span></div>
        <div><b>Partners</b><span>Built to plug into partners and services around the world as they're approved.</span></div>
      </div>
    </div>
  </div>
</section>

<section class="section zone-night" aria-labelledby="app-title">
  <div class="wrap app-band">
    <div>
      <div class="section-head" style="margin-bottom:1.5rem">
        <h2 id="app-title">{e(t('home.app.title'))}</h2>
        <p>The ASKODOX app is where the full conversation happens. Android is in early access now. {fbadge(cfg, 'android_app')}</p>
      </div>
      <ul class="app-caps">
        <li>{icon('mic')}<span>Speak in your language</span></li>
        <li>{icon('camera')}<span>Show a photo</span></li>
        <li>{icon('file')}<span>Share a file or video</span></li>
        <li>{icon('locate')}<span>Discover near you</span></li>
        <li>{icon('chat')}<span>Requests and updates</span></li>
        <li>{icon('spark')}<span>The ASKODOX companion</span></li>
      </ul>
      {store_buttons(cfg)}
      <p class="muted" style="margin-top:1rem">Store links appear here only once the apps are published. <a href="/join/">Ask for early access</a>.</p>
    </div>
    {phone_static()}
  </div>
</section>

<section class="section zone-day" id="join" aria-labelledby="join-title">
  <div class="wrap">
    <div class="section-head">
      <h2 id="join-title">{e(t('home.join.title'))}</h2>
      <p>Start in the way that fits you today. You can add more roles any time.</p>
    </div>
    {join_cards()}
  </div>
</section>

<dialog class="sheet" id="ask-sheet" aria-labelledby="sheet-title">
  <button class="sheet-close" type="button" aria-label="Close">×</button>
  <div class="sheet-body"></div>
</dialog>
"""
    return Page("/", "Home", f"ASKODOX helps you ask for anything you need, discover nearby and online options, decide with confidence and connect directly with the right people. {b['tagline']}", body, priority="1.0")


MORE_ROLES = [
    ("creator", "Creator or influencer", "Make useful videos and reviews.", "/videos/#creators"),
    ("freelancer", "Freelancer or professional", "Offer your skills to people who need them.", "/join/#provider"),
    ("business", "Business", "Shops, brands and service companies.", "/partners/"),
    ("oneoff", "Selling one thing", "Snap a photo, say a price.", "/join/#seller"),
    ("survey", "Survey participant", "Share your opinion. Coming soon.", "/join/#more"),
    ("curious", "Just looking for help", "Ask anything, no sign-up needed to learn more.", "/how-it-works/"),
]


def join_cards() -> str:
    more = "".join(f'<li><a href="{href}"><b>{e(title)}</b><span>{e(desc)}</span></a></li>' for _, title, desc, href in MORE_ROLES)
    return f"""<div class="join">
      <a href="/join/#buyer"><b>Join as a buyer</b><span>Ask, compare and connect.</span><em>Get early access</em></a>
      <a href="/join/#seller"><b>Join as a seller</b><span>List what you sell and receive requests.</span><em>Start selling</em></a>
      <a href="/join/#provider"><b>Join as a service provider</b><span>Get relevant requests from people nearby.</span><em>Offer your service</em></a>
      <a href="/join/#refer"><b>Refer a business</b><span>Know someone good? Tell us about them.</span><em>Refer them</em></a>
    </div>
    <details class="more-ways" id="more"><summary>More ways to join</summary><ul>{more}</ul><p class="muted">One account can hold several roles. ASKODOX follows what you want to do each time.</p></details>"""


# ---------------------------------------------------------------------------
# Inner pages
# ---------------------------------------------------------------------------

def about(cfg: dict) -> Page:
    body = page_hero("Here to help you grow", "ASKODOX exists to help people move forward: to solve everyday needs, make better decisions, find opportunities and grow.", "About ASKODOX") + f"""
<section class="section zone-day"><div class="wrap prose">
  <p class="lead">Most days are full of small decisions and needs. Who can fix this? Is this a fair price? Where can I sell that? Who needs what I can offer? Today the answers are scattered across search engines, marketplaces, directories, social media and word of mouth.</p>
  <p>ASKODOX brings them into one conversation. You say what you need, in your own words and language. ASKODOX works out what matters, finds the right options nearby and online, helps you compare them and connects you with the right person, with your consent.</p>
  <h2>Not one more marketplace</h2>
  <p>ASKODOX isn't a shop, a directory or a chatbot. It's a gateway that works for everyone on both sides of a need: buyers and sellers, customers and service providers, people looking for work and people offering it, creators, businesses and anyone who just wants a clear answer.</p>
  <p>A person can be all of these on different days. ASKODOX follows what you want to do now, instead of locking you into one role.</p>
  <h2>What we believe</h2>
  <ul>
    <li><strong>Local matters.</strong> The best help is often close by. ASKODOX looks nearby first.</li>
    <li><strong>Consent comes first.</strong> Contact details are shared only when both sides agree.</li>
    <li><strong>Honesty over hype.</strong> We label what's live, what's in beta and what's coming. We don't invent numbers, reviews or partners.</li>
    <li><strong>Everyone, everywhere.</strong> Built for many countries, languages and currencies from day one.</li>
  </ul>
  <h2>Where we are today</h2>
  <p>ASKODOX is early. The Android app is in beta and being tested by real people. This website is live, and support is available by email. You can see exactly what's available on the <a href="/status/">What's live</a> page.</p>
  <h2>Who runs ASKODOX</h2>
  <p>ASKODOX is run by {legal_entity(cfg)}, a GST-registered business in India.</p>
  <h2>What it costs</h2>
  <p>ASKODOX is free to use, and the everyday shop tools are free for ever. See <a href="/pricing/">Pricing</a>.</p>
  <h2>Talk to us</h2>
  <p>Questions, ideas or partnership interest: {mail(cfg, 'general_email')}.</p>
</div></section>
""" + cta_band("See ASKODOX in action", "Watch how one conversation goes from a need to a result.", '<a class="btn btn-primary" href="/how-it-works/">How it works</a><a class="btn btn-ghost" href="/join/">Get early access</a>')
    return Page("/about/", "About ASKODOX", "ASKODOX is an AI-powered everyday platform that helps people ask, discover, decide, connect and grow. Learn what we believe and where we are today.", body, crumb="About")


def how_it_works(cfg: dict) -> Page:
    steps = [
        ("Tell ASKODOX what you need", f"Type it, say it, show a photo or share a file. Use your own words and your own language. Nothing to fill in. {fbadge(cfg, 'text_ask')}"),
        ("ASKODOX understands", "It picks out what matters (what, where, when, budget, and whether you're buying, selling or offering something) and asks a short follow-up only when it needs to."),
        ("It discovers what fits", f"Sellers, service providers, professionals, products, information, videos and offers. Nearby first, online when that's better. {fbadge(cfg, 'nearby')}"),
        ("It helps you decide", "Options are compared on what you said matters. Trade-offs are explained. Unverified prices are labelled."),
        ("It connects you", f"Send a request to the seller or provider you choose. Your number is shared only after they accept. {fbadge(cfg, 'consent_connect')}"),
        ("You move forward", "Follow replies and updates in one place. If something goes wrong, ask for help from the same conversation."),
    ]
    items = "".join(f"<li><h3>{e(t)}</h3><p>{d}</p></li>" for t, d in steps)
    body = page_hero("How ASKODOX works", "One conversation, from a need to a result.", "How it works", '<a class="btn btn-primary" href="/join/">Get early access</a><a class="btn btn-ghost" href="/#journey">Watch an example</a>') + f"""
<section class="section zone-night"><div class="wrap">
  <h2 class="visually-hidden">Steps</h2>
  <ol class="flow" style="grid-template-columns:repeat(auto-fit,minmax(16rem,1fr))">{items}</ol>
</div></section>
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>The ASKODOX companion</h2><p>A calm, helpful presence in the app that listens, thinks and answers. It's there to advise, not to decorate. {fbadge(cfg, 'companion')}</p></div>
  {blocks([
      ("Listens", "Speak naturally. It understands everyday phrasing, not keywords.", fbadge(cfg, 'voice_ask')),
      ("Remembers the thread", "Answers a follow-up in the context of what you already said.", ""),
      ("Speaks back", "Replies can be read aloud, so you can keep your hands free.", ""),
  ])}
</div></section>
<section class="section zone-mist"><div class="wrap">
  <div class="section-head"><h2>What ASKODOX can help with</h2></div>
  {blocks([
      ("Products", "New, used, second-hand or surplus. Compare and find where to get them.", ""),
      ("Services", "Repairs, home services, tutors, events, transport and more.", ""),
      ("Selling and offering", "Turn what you sell or what you do into a listing or profile by chatting.", fbadge(cfg, 'listings')),
      ("Work and opportunities", "Find work that matches your skill, or people with the skill you need.", ""),
      ("Information and documents", "Plain explanations of documents, comparisons and how-tos.", fbadge(cfg, 'file_ask')),
      ("Support", "Get help with a request or a problem without leaving the conversation.", ""),
  ])}
</div></section>
""" + cta_band("Have a question?", "The FAQ covers the most common ones.", '<a class="btn btn-primary" href="/faq/">Read the FAQ</a><a class="btn btn-ghost" href="/contact/">Contact us</a>')
    return Page("/how-it-works/", "How it works", "See how ASKODOX turns a need into a result: ask in your own words, get understood, discover nearby and online options, decide and connect with consent.", body, crumb="How it works")


def discover(cfg: dict) -> Page:
    body = page_hero("Discover what you need", "Products, services, businesses, professionals, opportunities and information, nearby and online.", "Discover", '<a class="btn btn-primary" href="/join/">Get early access</a>') + f"""
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>Results, labelled</h2><p>Every result says what it is: nearby or online, new, used or surplus, an offer, a service, or a partner link.</p></div>
  {results_demo(cfg)}
  <details class="legend-box"><summary>What each label means</summary>{label_legend()}</details>
</div></section>
<section class="section zone-mist" id="products"><div class="wrap split">
  <div class="split-copy"><h2>Products</h2><p>Describe what you want and what matters: use, budget, brand, condition. ASKODOX checks nearby sellers and stores first, then online, and compares the options for you.</p>
  <ul class="ticks"><li><span>New, used, second-hand and surplus</span></li><li><span>Prices you can trust are shown as such; others are marked unverified</span></li><li><span>Videos and reviews alongside when they help</span></li></ul></div>
  <div class="note"><strong>Try asking:</strong> “A quiet washing machine for a small flat, under €400” or “Where can I buy fresh fish near me today?”</div>
</div></section>
<section class="section zone-day" id="services"><div class="wrap split">
  <div class="split-copy"><h2>Services and professionals</h2><p>Plumbers, electricians, tutors, caterers, photographers, mechanics, drivers, lawyers and more. ASKODOX asks what it needs to, then finds people nearby who do exactly that.</p>
  <ul class="ticks"><li><span>Send a request to the providers you choose</span></li><li><span>Your number stays private until they accept</span></li><li><span>Follow replies in one place</span></li></ul></div>
  <div class="note"><strong>Try asking:</strong> “Someone to fix a ceiling fan tomorrow morning” or “A wedding photographer for 2 March”</div>
</div></section>
<section class="section zone-mist" id="nearby"><div class="wrap split">
  <div class="split-copy"><h2>Nearby {fbadge(cfg, 'nearby')}</h2><p>{e(cfg['feature']['nearby']['note'])}</p></div>
  <div class="discover-visual" role="img" aria-label="Map showing options around you">{map_svg()}<div class="dv-card"><span class="dv-tag near">Nearby</span><b>Options around you</b><small>Closest first</small></div></div>
</div></section>
<section class="section zone-day" id="online"><div class="wrap"><div class="split">
  <div class="split-copy"><h2>Online {fbadge(cfg, 'online')}</h2><p>When the best option is online, ASKODOX shows relevant results from the web and explains why they fit. Partner links, if any, are always labelled.</p></div>
  <div class="note">Online results come from public web sources. Always check the final price and seller before you pay.</div>
</div>
  {fallback_flow(cfg)}
  <h3 class="sub-h">No suitable nearby result yet</h3>
  {no_match(cfg)}
</div></section>
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>Opportunities and information</h2></div>
  {blocks([
      ("Work", "Find work that matches your skill, or the right person for a job.", ""),
      ("Used and surplus", "Find second-hand items, or sell what you no longer need.", ""),
      ("Answers", "Plain explanations, comparisons and how-tos, with sources where it matters.", ""),
  ])}
</div></section>
""" + cta_band("Have something to offer?", "Sellers and service providers can reach people who are already asking.", '<a class="btn btn-primary" href="/sellers/">For sellers</a><a class="btn btn-ghost" href="/service-providers/">For service providers</a>')
    return Page("/discover/", "Discover products and services", "Discover products, services, businesses, professionals, opportunities and information with ASKODOX, nearby first and online when it's better.", body, crumb="Discover")


def sellers(cfg: dict) -> Page:
    body = page_hero("Sell to people who are already asking", "Whether you run a shop or want to sell one thing, ASKODOX puts you in front of people nearby who need what you have.", "For sellers", '<a class="btn btn-primary" href="/join/#seller">Start selling</a><a class="btn btn-ghost" href="/contact/">Talk to us</a>') + f"""
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>How selling works</h2></div>
  {blocks([
      ("List by chatting", "Tell ASKODOX what you sell, with a photo if you like. It drafts the listing for you.", fbadge(cfg, 'listings')),
      ("Get relevant requests", "When someone nearby asks for what you sell, their request reaches you.", fbadge(cfg, 'requests')),
      ("Accept and connect", "You choose which requests to accept. Contact is shared after you accept.", fbadge(cfg, 'consent_connect')),
      ("Shops and businesses", "List your range and be found when people nearby ask for it.", ""),
      ("Selling one thing", "Snap a photo, say the price, and nearby buyers can find it.", ""),
      ("Offers", "Run offers that are shown only when they're relevant to the request.", fbadge(cfg, 'offers')),
  ])}
</div></section>
<section class="section zone-mist"><div class="wrap prose">
  <h2>What sellers should know</h2>
  <ul>
    <li>Buyers pay you directly. Payments inside ASKODOX aren't available yet.</li>
    <li>You're responsible for your listings being accurate and lawful. See the <a href="/terms/">Terms</a>.</li>
    <li>Listing on ASKODOX is free during the beta. If that ever changes, we'll tell you clearly and in advance.</li>
  </ul>
</div></section>
""" + cta_band("Ready to sell?", "Ask for early access to the Android beta, or tell us about your business.", '<a class="btn btn-primary" href="/join/#seller">Start selling</a><a class="btn btn-ghost" href="/partners/">Partner with us</a>')
    return Page("/sellers/", "For sellers", "Sell on ASKODOX: list products by chatting, receive relevant requests from people nearby and connect directly with buyers once you accept.", body, crumb="For sellers")


def providers(cfg: dict) -> Page:
    body = page_hero("Get requests from people who need your skill", "Tradespeople, professionals, freelancers and small teams: tell ASKODOX what you do, and relevant requests come to you.", "For service providers", '<a class="btn btn-primary" href="/join/#provider">Offer your service</a>') + f"""
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>How it works for providers</h2></div>
  {blocks([
      ("Describe what you do", "Your service, area, availability and a few photos of past work.", fbadge(cfg, 'listings')),
      ("Receive requests", "When someone nearby needs exactly that, you see the request with the details.", fbadge(cfg, 'requests')),
      ("Accept the ones you want", "Contact details are shared only after you accept.", fbadge(cfg, 'consent_connect')),
      ("Freelancers and professionals", "Designers, tutors, photographers, consultants and more.", ""),
      ("Home and local services", "Repairs, cleaning, events, transport and more.", ""),
      ("Grow repeat business", "Direct connections help customers come back to you.", ""),
  ])}
</div></section>
<section class="section zone-mist"><div class="wrap prose">
  <h2>Good to know</h2>
  <ul>
    <li>Customers pay you directly for your work.</li>
    <li>Only accept requests you can deliver. Customers can report problems to us.</li>
    <li>Free during the beta. If that changes, we'll tell you clearly and in advance.</li>
  </ul>
</div></section>
""" + cta_band("Know a great provider?", "Refer them and we'll get in touch.", '<a class="btn btn-primary" href="/join/#refer">Refer a provider</a>')
    return Page("/service-providers/", "For service providers", "Offer your service on ASKODOX: describe what you do, receive relevant requests from people nearby and connect directly once you accept.", body, crumb="For service providers")


def deals(cfg: dict) -> Page:
    active = [l for l in cfg["links"] if l.get("status") == "active" and l.get("approved") and l.get("url")]
    partner_html = (("<ul>" + "".join(f'<li><a href="/go/{e(l["slug"])}" rel="sponsored nofollow noopener">{e(l["partner"])}</a> <span class="tag t-paid">Affiliate link</span> <span class="muted">{e(l["programme"])}</span></li>' for l in active) + "</ul>")
                    if active else "<p>Reference items with commission links appear in the app's answers and on ASKODOX product pages. See the <a href=\"/affiliate-disclosure/\">Affiliate disclosure</a>.</p>")
    body = page_hero("Deals and offers", "Offers that fit what you're actually looking for, shown beside the other options, with the conditions explained.", "Deals and offers") + f"""
<section class="section-tight zone-day"><div class="wrap"><p class="disclosure-strip">Some links on ASKODOX may be partner or affiliate links. They're always labelled and never decide which option we recommend. <a href="/affiliate-disclosure/">Affiliate disclosure</a></p></div></section>
<section class="section zone-mist"><div class="wrap">
  <div class="section-head"><h2>How offers appear</h2><p>You ask for something. If an offer applies to it, ASKODOX shows it in the results with what it means for you.</p></div>
  {deals_demo(cfg)}
</div></section>
<section class="section zone-day"><div class="wrap">
  <h2 class="visually-hidden">What is available</h2>
  {blocks([
      ("ASKODOX offers", "Offers set up by ASKODOX inside the app, shown only when relevant.", fbadge(cfg, 'offers')),
      ("Rewards on completion", "A reward recorded once you confirm a request is complete.", fbadge(cfg, 'rewards')),
      ("Partner deals", "Deals from approved partner programmes worldwide.", fbadge(cfg, 'partner_deals')),
      ("Affiliate results", "Online options through affiliate programmes, labelled Affiliate link.", fbadge(cfg, 'partner_deals')),
      ("Coupon codes", "Codes you can apply with participating sellers.", fbadge(cfg, 'coupons')),
      ("Sponsored results", "If ever used, always labelled Sponsored.", fbadge(cfg, 'sponsored')),
  ])}
</div></section>
<section class="section zone-mist"><div class="wrap prose">
  <h2>How we label money links</h2>
  <ul><li><span class="tag t-offer">Offer</span> a discount or deal that applies to your request.</li><li><span class="tag t-paid">Affiliate link</span> ASKODOX or the people who run it may earn a commission if you buy.</li><li><span class="tag t-paid">Sponsored</span> a paid placement. Not used today.</li></ul>
  <h2>Partner programmes</h2>
  {partner_html}
  <h2>For sellers and brands</h2>
  <p>Want to offer a deal to people asking for what you sell? Write to {mail(cfg, 'partners_email')}.</p>
</div></section>
"""
    return Page("/deals/", "Deals and offers", "Find deals and offers on ASKODOX that fit what you're looking for, with conditions explained and partner or affiliate links always labelled.", body, crumb="Deals and offers")


def videos(cfg: dict) -> Page:
    body = page_hero("Videos and reviews", "Watch something, ask about it, and go straight to options near you or online. Videos in ASKODOX are part of the conversation, not a separate feed.", "Videos and reviews") + f"""
<section class="section zone-deep"><div class="wrap">
  <div class="section-head"><h2>From a video to a decision</h2><p>ASKODOX understands what the video is about, answers your question, compares and shows what you can do next.</p></div>
  {video_flow(cfg)}
  {video_demo(cfg)}
</div></section>
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>Kinds of video ASKODOX works with</h2></div>
  {blocks([
      ("Product reviews", "Independent reviews that help you judge quality and value.", ""),
      ("Owner experiences", "What it's really like after weeks or months of use.", ""),
      ("How-to videos", "Fix, set up or use something yourself, and know when to call someone.", ""),
      ("Comparisons", "Two or more options side by side.", ""),
      ("Seller videos", "Sellers showing their products, workshop or stock.", fbadge(cfg, 'seller_videos')),
      ("Service-provider videos", "Providers showing their work and how they do it.", fbadge(cfg, 'seller_videos')),
      ("Creator and influencer content", "Useful, honest content from creators.", fbadge(cfg, 'creators')),
  ])}
</div></section>
<section class="section zone-mist"><div class="wrap">
  <div class="section-head"><h2>What's available today</h2></div>
  {blocks([
      ("Helpful videos in answers", "Relevant explainers, how-tos and reviews, linked from the answer.", fbadge(cfg, 'video_results')),
      ("Ask about a video you share", "Share a video in the app and ask about it.", fbadge(cfg, 'video_questions')),
      ("Watch and ask inside ASKODOX", "Videos playing in ASKODOX with related options alongside.", fbadge(cfg, 'watch_and_ask')),
  ])}
  <p class="disclosure-strip" style="margin-top:2rem">If a video links to a product through a partner or affiliate programme, the link is labelled. Creators' views are their own. <a href="/affiliate-disclosure/">Affiliate disclosure</a></p>
</div></section>
<section class="section zone-day" id="creators"><div class="wrap split">
  <div class="split-copy"><h2>For creators and influencers {fbadge(cfg, 'creators')}</h2><p>If you make honest, useful videos about products, services or skills, ASKODOX can put them in front of people at the moment they're deciding, next to options they can act on. A creator programme is being prepared.</p>
  <ul class="ticks"><li><span>Reach people with a real need, not just scrollers</span></li><li><span>Your content shown with clear credit</span></li><li><span>Partner links always labelled, never hidden</span></li></ul>
  <div class="btn-row" style="margin-top:1.5rem"><a class="btn btn-primary" href="/join/#more">Register your interest</a></div></div>
  <div class="note">We won't list creators, channels or partnerships here until they've actually joined.</div>
</div></section>
"""
    return Page("/videos/", "Videos and reviews", "On ASKODOX, videos are part of the conversation: watch a review or how-to, ask about it, compare, and see related options nearby and online.", body, crumb="Videos and reviews")


def support(cfg: dict) -> Page:
    wa = cfg["contact"]["whatsapp_digits"]
    wa_html = (f'<a href="https://wa.me/{e(wa)}" rel="noopener">Message us on WhatsApp</a>' if wa else "Coming soon. We'll add the official number here.")
    body = page_hero("Help center", "Find answers, contact the team or report a problem.", "Help center") + f"""
<section class="section zone-day"><div class="wrap contact-grid">
  <div>
    <h2 style="font-size:var(--ax-step-3);margin-bottom:1rem">How can we help?</h2>
    <div class="channels">
      <div class="channel">{icon('help')}<div><h3>FAQ</h3><p>Quick answers about using ASKODOX, selling, privacy and the app.</p><p><a href="/faq/">Read the FAQ</a></p></div></div>
      <div class="channel">{icon('mail')}<div><h3>Email support {fbadge(cfg, 'email_support')}</h3><p>Write to us about anything. A person reads every message.</p><p>{mail(cfg)}</p></div></div>
      <div class="channel">{icon('chat')}<div><h3>WhatsApp support {fbadge(cfg, 'whatsapp_support')}</h3><p>{wa_html}</p></div></div>
      <div class="channel">{icon('flag')}<div><h3>Report a problem</h3><p>Something not working, or someone not behaving well? Tell us.</p><p><a href="/report-a-problem/">Report a problem</a></p></div></div>
      <div class="channel">{icon('shield')}<div><h3>Privacy and your data</h3><p>Download or delete your data, or ask a privacy question.</p><p><a href="/privacy/#your-rights">Your rights</a></p></div></div>
    </div>
  </div>
  <div>
    <h2 style="font-size:var(--ax-step-3);margin-bottom:1rem">Popular topics</h2>
    <div class="faq">{faq_html(FAQ[:1] + FAQ[1:2], limit=6)}</div>
    <p style="margin-top:1.5rem"><a href="/faq/">All questions</a></p>
  </div>
</div></section>
<section class="section-tight zone-mist"><div class="wrap prose"><p><strong>In the app:</strong> you can also ask ASKODOX for help in the conversation. If it can't solve the problem, it passes your case to our team with the context, so you don't have to repeat yourself.</p></div></section>
"""
    return Page("/support/", "Help center", "Get help with ASKODOX: FAQ, email support, WhatsApp support, reporting a problem and privacy requests.", body, crumb="Help center")


FAQ = [
    ("Using ASKODOX", [
        ("What is ASKODOX?", "<p>ASKODOX is an AI-powered everyday platform. You say what you need and it helps you understand your options, discover nearby and online choices, decide and connect with the right person.</p>"),
        ("Is ASKODOX only for shopping?", "<p>No. You can find services and professionals, sell something, offer your skills, find work, understand a document, compare options or simply ask a question.</p>"),
        ("How do I start?", "<p>The ASKODOX Android app is in beta. <a href='/join/'>Ask for early access</a>. Asking from this website is coming soon.</p>"),
        ("Which languages does it support?", "<p>The app works in English and Telugu today. More languages are planned. This website is in English for now.</p>"),
        ("Which countries does it work in?", "<p>ASKODOX is designed for any country. Nearby discovery is currently tuned for India first, and more countries are planned. Online answers work anywhere.</p>"),
        ("Does it cost anything?", "<p>Using ASKODOX is free, and the everyday shop tools are free for ever. Heavier AI features can use optional prepaid AI Credits. You pay sellers and providers directly for what you buy or book. See <a href='/pricing/'>Pricing</a>.</p>"),
    ]),
    ("Selling and offering services", [
        ("How do I list something?", "<p>In the app, tell ASKODOX what you're selling or offering. It drafts the listing or profile, and you confirm it.</p>"),
        ("Who sees my phone number?", "<p>Only the person whose request you accept, or the seller who accepts yours. Before that, they see the request and your general area only.</p>"),
        ("How do I get paid?", "<p>Customers pay you directly, to your own UPI ID, QR code or bank account. ASKODOX never holds your money and takes no commission.</p>"),
    ]),
    ("Privacy and safety", [
        ("Does ASKODOX track my location?", "<p>Only when you allow it, and only while you're using the app. Others see your area, never your exact location. If you run a shop, its place is shown to customers, and you can take it off the map any time.</p>"),
        ("How do I delete my account or data?", "<p>In the Android app, open Your privacy (under Settings) to download or delete your data. You can also email <a href='mailto:{privacy}'>{privacy}</a>.</p>"),
        ("Are recommendations paid for?", "<p>No. Commission never decides what ASKODOX recommends. Some items carry a commission link; these are shown as reference items. See the <a href='/affiliate-disclosure/'>affiliate disclosure</a>.</p>"),
        ("How do I report someone?", "<p>Use <a href='/report-a-problem/'>Report a problem</a> or email us. Include what happened and when.</p>"),
    ]),
]


def faq_html(groups, limit: int | None = None, cfg: dict | None = None) -> str:
    out, n = [], 0
    for _, items in groups:
        for q, a in items:
            if limit is not None and n >= limit:
                break
            out.append(f"<details><summary>{e(q)}</summary><div>{a}</div></details>")
            n += 1
    return "".join(out)


def faq(cfg: dict) -> Page:
    privacy = cfg["contact"]["privacy_email"]
    groups = [(g, [(q, a.replace("{privacy}", e(privacy))) for q, a in items]) for g, items in FAQ]
    html_groups = "".join(f'<div class="faq-group"><h2>{e(g)}</h2>{faq_html([(g, items)])}</div>' for g, items in groups)
    import re as _re
    ld = {"@context": "https://schema.org", "@type": "FAQPage", "mainEntity": [
        {"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": _re.sub(r"<[^>]+>", "", a)}} for _, items in groups for q, a in items]}
    body = page_hero("Frequently asked questions", "Quick answers about using ASKODOX.", "FAQ") + f"""
<section class="section zone-day"><div class="wrap faq">{html_groups}
<p style="margin-top:3rem">Didn't find your answer? Write to {mail(cfg)}.</p></div></section>"""
    return Page("/faq/", "FAQ", "Answers to common questions about ASKODOX: how it works, languages and countries, selling, privacy, safety and cost.", body, crumb="FAQ", jsonld=[ld])


def contact(cfg: dict) -> Page:
    c = cfg["contact"]
    wa = c["whatsapp_digits"]
    body = page_hero("Contact us", "We read every message.", "Contact us") + f"""
<section class="section zone-day"><div class="wrap contact-grid">
  <div class="channels"><h2 class="visually-hidden">Ways to reach us</h2>
    <div class="channel">{icon('mail')}<div><h3>General</h3><p>{mail(cfg, 'general_email')}</p></div></div>
    <div class="channel">{icon('help')}<div><h3>Support</h3><p>{mail(cfg, 'support_email')}</p></div></div>
    <div class="channel">{icon('store')}<div><h3>Partners and business</h3><p>{mail(cfg, 'partners_email')}</p></div></div>
    <div class="channel">{icon('shield')}<div><h3>Privacy</h3><p>{mail(cfg, 'privacy_email')}</p></div></div>
    <div class="channel">{icon('chat')}<div><h3>WhatsApp {fbadge(cfg, 'whatsapp_support')}</h3><p>{f'<a href="https://wa.me/{e(wa)}" rel="noopener">Message us</a>' if wa else 'Coming soon.'}</p></div></div>
  </div>
  <div>
    <h2 style="font-size:var(--ax-step-3);margin-bottom:.5rem">Send a message</h2>
    <form class="form" data-compose="contact" data-subject="ASKODOX contact" data-to="{e(c['general_email'])}" novalidate>
      <div class="row"><label>Your name<input name="name" autocomplete="name" required></label><label>Your email<input name="email" type="email" autocomplete="email" required></label></div>
      <label>Topic<select name="topic"><option>General question</option><option>Support</option><option>Selling or offering a service</option><option>Partnership</option><option>Creator programme</option><option>Press</option><option>Privacy</option></select></label>
      <label>Country <span class="opt">(optional)</span><input name="country" autocomplete="country-name"></label>
      <label>Message<textarea name="message" required></textarea></label>
      {form_tail(cfg, "Send message", c['general_email'])}
    </form>
  </div>
</div></section>"""
    return Page("/contact/", "Contact us", f"Contact ASKODOX by email at {c['general_email']} for questions, support, partnerships and privacy requests.", body, crumb="Contact us")


def report(cfg: dict) -> Page:
    body = page_hero("Report a problem", "Something broken, wrong or unsafe? Tell us and we'll look into it.", "Report a problem") + f"""
<section class="section zone-day"><div class="wrap contact-grid">
  <div class="prose">
    <h2 style="margin-top:0">What to include</h2>
    <ul><li>What happened and when</li><li>The phone number or email on your ASKODOX account, if you have one</li><li>Screenshots, if you can (attach them in your email app)</li></ul>
    <div class="note"><strong>If anyone is in danger, contact your local emergency services first.</strong> ASKODOX can't respond to emergencies.</div>
  </div>
  <form class="form" data-compose="report" data-subject="ASKODOX problem report" data-to="{e(cfg['contact']['support_email'])}" novalidate>
    <label>What kind of problem?<select name="topic"><option>Something isn't working</option><option>Wrong or misleading information</option><option>A seller or provider</option><option>A buyer or customer</option><option>Safety concern</option><option>Privacy concern</option><option>Something else</option></select></label>
    <div class="row"><label>Your email<input name="email" type="email" autocomplete="email" required></label><label>When did it happen?<input name="when" placeholder="Date and time"></label></div>
    <label>Device <span class="opt">(optional)</span><input name="device" placeholder="e.g. Android phone, website"></label>
    <label>What happened?<textarea name="details" required></textarea></label>
    {form_tail(cfg, "Send report", cfg['contact']['support_email'])}
  </form>
</div></section>"""
    return Page("/report-a-problem/", "Report a problem", "Report a bug, misleading information, a safety concern or a problem with a seller, provider or customer on ASKODOX.", body, crumb="Report a problem")


def form_tail(cfg: dict, send_label: str, to: str) -> str:
    """Submit area shared by every form. Honest about what happens."""
    if cfg["contact"].get("forms_endpoint"):
        label, note = send_label, f"We'll reply by email. If sending fails, you can email {e(to)} instead."
    else:
        label, note = "Continue in your email app", f"This opens your email app with everything filled in, addressed to {e(to)}. Nothing is sent until you press send there."
    privacy = cfg["contact"]["privacy_email"]
    return f"""<label class="hp" aria-hidden="true">Leave empty<input name="website" tabindex="-1" autocomplete="off"></label>
      <label class="consent-line"><input type="checkbox" name="privacy_ok" required> <span>I agree ASKODOX can use these details to reply to me, as described in the <a href="/privacy/">Privacy policy</a>. Questions: {e(privacy)}</span></label>
      <button class="btn btn-primary" type="submit">{e(label)}</button>
      <p class="form-note">{note}</p>
      <div class="form-result" role="status" aria-live="polite"></div>"""


JOIN_ROLES = [("buyer", "Buyer"), ("seller", "Seller"), ("provider", "Service provider"), ("freelancer", "Freelancer or professional"), ("creator", "Creator or influencer"),
              ("business", "Business"), ("oneoff", "Selling one thing"), ("survey", "Survey participant"), ("curious", "Just looking for help")]


def join(cfg: dict) -> Page:
    gen = cfg["contact"]["general_email"]
    primary = [
        ("buyer", "Join as a buyer", "Ask for anything, compare options and connect with the right people."),
        ("seller", "Join as a seller", "Shops, businesses and people selling one thing, new, used or surplus."),
        ("provider", "Join as a service provider", "Tradespeople, professionals and freelancers."),
    ]
    cards = "".join(f'<div class="channel" id="{k}"><div><h3>{e(ti)}</h3><p>{e(d)}</p></div></div>' for k, ti, d in primary)
    more = "".join(f'<li><a href="{href}"><b>{e(title)}</b><span>{e(desc)}</span></a></li>' for _, title, desc, href in MORE_ROLES)
    checks = "".join(f'<label><input type="checkbox" name="roles" value="{e(lbl)}" data-multi{" checked" if k == "buyer" else ""}> {e(lbl)}</label>' for k, lbl in JOIN_ROLES)
    body = page_hero("Join ASKODOX", "The Android app is in early access. Tell us who you are and we'll invite you as places open up.", "Join") + f"""
<section class="section zone-day"><div class="wrap contact-grid">
  <div>
    <h2 class="visually-hidden">Ways to join</h2>
    <div class="channels">{cards}<div class="channel" id="refer-link"><div><h3>Refer a business</h3><p>Know a great seller or provider? <a href="#refer">Tell us about them</a>.</p></div></div></div>
    <details class="more-ways" id="more" style="margin-top:1rem"><summary>More ways to join</summary><ul style="grid-template-columns:minmax(0,1fr)">{more}</ul><p class="muted">One account can hold several roles. ASKODOX follows what you want to do each time.</p></details>
  </div>
  <div>
    <h2 style="font-size:var(--ax-step-3);margin-bottom:.5rem">Request early access</h2>
    <p class="muted" style="margin-bottom:1.5rem">Choose every role that fits. You can change them later.</p>
    <form class="form" data-compose="join" data-subject="ASKODOX early access" data-to="{e(gen)}" novalidate>
      <div class="row"><label>Your name<input name="name" autocomplete="name" required></label><label>Your email<input name="email" type="email" autocomplete="email" required></label></div>
      <fieldset><legend>I'd like to join as</legend><div class="checks">{checks}</div></fieldset>
      <div class="row"><label>City<input name="city" autocomplete="address-level2"></label><label>Country<input name="country" autocomplete="country-name"></label></div>
      <div class="row"><label>Phone type <span class="opt">(optional)</span><select name="phone"><option>Android</option><option>iPhone</option><option>Other</option></select></label>
      <label>Preferred language <span class="opt">(optional)</span><input name="language" placeholder="e.g. English, Telugu"></label></div>
      <label>Anything else? <span class="opt">(optional)</span><textarea name="notes" placeholder="What you sell, what service you offer, or what you'd use ASKODOX for"></textarea></label>
      {form_tail(cfg, "Request early access", gen)}
    </form>
  </div>
</div></section>
<section class="section zone-mist" id="refer"><div class="wrap contact-grid">
  <div class="prose"><h2 style="margin-top:0">Refer a business or provider {fbadge(cfg, 'referrals')}</h2><p>Know a great shop, tradesperson or professional who should be on ASKODOX? Tell us about them. We'll only contact them about joining, and we'll mention that you referred them if you'd like.</p>
  <p>Inside the app, signed-in users can also create a referral code to share.</p></div>
  <form class="form" data-compose="refer" data-subject="ASKODOX referral" data-to="{e(cfg['contact']['partners_email'])}" novalidate>
    <div class="row"><label>Business or person<input name="business" required></label><label>What they offer<input name="offer" required></label></div>
    <div class="row"><label>City and country<input name="location"></label><label>Their phone or email <span class="opt">(optional)</span><input name="their_contact"></label></div>
    <label>Your email<input name="your_email" type="email" autocomplete="email" required></label>
    <label class="consent-line"><input type="checkbox" name="they_agreed"> <span>They're happy for me to share their details</span></label>
    {form_tail(cfg, "Send referral", cfg['contact']['partners_email'])}
  </form>
</div></section>"""
    return Page("/join/", "Join ASKODOX", "Join ASKODOX as a buyer, seller, service provider, creator, freelancer or business, request early access to the Android app, or refer a business.", body, crumb="Join")


def app_page(cfg: dict) -> Page:
    body = page_hero("The ASKODOX app", "The full ASKODOX experience: the companion, voice, photos, nearby discovery, requests and updates.", "The app") + f"""
<section class="section zone-night"><div class="wrap app-band">
  <div>
    <div class="section-head" style="margin-bottom:1.5rem"><h2>Get the app</h2><p>Android {fbadge(cfg, 'android_app')} &nbsp; iPhone {fbadge(cfg, 'ios_app')}</p></div>
    {store_buttons(cfg)}
    <p class="muted" style="margin-top:1rem">The Android app is in beta and not yet on Google Play. <a href="/join/">Ask for early access</a>.</p>
  </div>
  {phone_static()}
</div></section>
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>In the app</h2></div>
  {blocks([
      ("Ask by text, voice, photo or file", "In one conversation.", fbadge(cfg, 'voice_ask')),
      ("The ASKODOX companion", "Listens, thinks and answers.", fbadge(cfg, 'companion')),
      ("Nearby and online discovery", "Closest options first.", fbadge(cfg, 'nearby')),
      ("Requests and updates", "Follow replies in one place.", fbadge(cfg, 'requests')),
      ("Privacy controls", "Download or delete your data.", fbadge(cfg, 'privacy_tools')),
      ("Ask from the web", "Ask ASKODOX in your browser.", fbadge(cfg, 'web_chat')),
  ])}
</div></section>"""
    return Page("/app/", "The ASKODOX app", "The ASKODOX app for Android (beta) and iPhone (coming soon): ask by voice, text, photo or file, discover nearby and connect.", body, crumb="The app")


def partners(cfg: dict) -> Page:
    body = page_hero("Partner with ASKODOX", "For brands, businesses, affiliate networks, platforms and service companies who want to reach people at the moment they're deciding.", "Partners", f'<a class="btn btn-primary" href="mailto:{e(cfg["contact"]["partners_email"])}?subject=ASKODOX%20partnership">Start a conversation</a>') + f"""
<section class="section zone-day"><div class="wrap">
  <div class="section-head"><h2>Ways to work together</h2><p>ASKODOX is designed to connect with partners worldwide. Nothing below is presented as active until an agreement is in place.</p></div>
  {blocks([
      ("Affiliate and commerce programmes", "Approved programmes can be shown in answers, always disclosed.", fbadge(cfg, 'partner_deals')),
      ("Business onboarding", "Bring your catalogue or service network onto ASKODOX.", ""),
      ("Offers and rewards", "Run relevant offers for people asking for what you sell.", fbadge(cfg, 'offers')),
      ("Video and creator platforms", "Help people decide with useful video content.", fbadge(cfg, 'creators')),
      ("Maps, messaging and payments", "Integrations that help people act on a decision.", badge('soon')),
      ("Partner APIs", "Structured integrations for larger partners.", badge('soon')),
  ])}
</div></section>
<section class="section zone-mist"><div class="wrap prose">
  <h2>Our commitments to users come first</h2>
  <ul><li>Partner relationships never decide what we recommend.</li><li>Every partner or affiliate link is labelled.</li><li>We never share users' contact details without their consent.</li></ul>
  <p>Write to {mail(cfg, 'partners_email')}.</p>
</div></section>"""
    return Page("/partners/", "Partners", "Partner with ASKODOX: affiliate and commerce programmes, business onboarding, offers, creator platforms and integrations, with users' trust first.", body, crumb="Partners")


def trust(cfg: dict) -> Page:
    body = page_hero("Trust and safety", "How ASKODOX protects your privacy, keeps connections consensual and stays honest with you.", "Trust and safety") + f"""
<section class="section zone-day"><div class="wrap">
  <h2 class="visually-hidden">Our commitments</h2>
  <ul class="trust">
    <li><h3>Consent before contact</h3><p>Phone numbers are shared only after a request is accepted. Until then, others see the request and your general area. {fbadge(cfg, 'consent_connect')}</p></li>
    <li><h3>Location on your terms</h3><p>Location is used only when you allow it, and others never see your exact location, except the place of your own shop.</p></li>
    <li><h3>Sign-in you can trust</h3><p>Accounts are verified with a one-time code sent to your phone.</p></li>
    <li><h3>Your data, your choice</h3><p>Download or delete your data in the app's Privacy screen. {fbadge(cfg, 'privacy_tools')}</p></li>
    <li><h3>Honest labels</h3><p>Unverified prices are labelled, partner links are disclosed and features show Live, Beta or Coming soon.</p></li>
    <li><h3>A person to talk to</h3><p>Report a problem and our team will look into it.</p></li>
  </ul>
</div></section>
<section class="section-tight zone-day"><div class="wrap">
  <div class="signals" style="margin-top:0">
    <h3>Trust signals you'll see on results</h3>
    <ul>
      <li>{icon('check')}<span>Phone-verified account: signed in with a one-time code</span>{fbadge(cfg, 'phone_verified')}</li>
      <li>{icon('star')}<span>Reviews only from people who completed a request</span>{fbadge(cfg, 'reviews')}</li>
      <li>{icon('shield')}<span>Business verification</span>{fbadge(cfg, 'business_verification')}</li>
    </ul>
    <p class="muted" style="margin-top:.75rem">A signal is shown only when it's true for that seller or provider. Nothing is displayed as verified until it has been checked.</p>
  </div>
</div></section>
<section class="section zone-mist"><div class="wrap prose">
  <h2>Staying safe when you meet or pay someone</h2>
  <ul><li>Meet in a public place when buying or selling in person.</li><li>Check an item or the work before you pay.</li><li>Never share one-time codes or passwords with anyone, including people claiming to be from ASKODOX.</li><li>If something feels wrong, stop and <a href="/report-a-problem/">report it</a>.</li></ul>
  <h2>Security issues</h2>
  <p>If you've found a security vulnerability, please email {mail(cfg, 'general_email')} with the details. Please don't access other people's data while testing.</p>
</div></section>"""
    return Page("/trust/", "Trust and safety", "How ASKODOX protects privacy, keeps connections consent-based, labels partner links and helps you stay safe.", body, crumb="Trust and safety")


def status(cfg: dict) -> Page:
    groups: dict[str, list] = {}
    for f in cfg["features"]:
        groups.setdefault(f["group"], []).append(f)
    tables = "".join(
        f'<table class="status-table"><caption>{e(g)}</caption><thead><tr><th scope="col">Feature</th><th scope="col">Status</th><th scope="col">Notes</th></tr></thead><tbody>'
        + "".join(f'<tr><th scope="row">{e(f["name"])}</th><td>{badge(f["status"])}</td><td class="n">{e(f["note"])}</td></tr>' for f in items)
        + "</tbody></table>"
        for g, items in groups.items()
    )
    body = page_hero("What's live", "Exactly what you can use today, what's in testing and what's coming.", "What's live") + f"""
<section class="section zone-day"><div class="wrap">
  <h2 class="visually-hidden">What the labels mean</h2>
  <div class="blocks" style="margin-bottom:2rem">
    <div><h3>{badge('live')}</h3><p>Available to everyone now.</p></div>
    <div><h3>{badge('beta')}</h3><p>Working, and being tested with early users. May change.</p></div>
    <div><h3>{badge('soon')}</h3><p>Planned. Not available yet.</p></div>
  </div>
  {tables}
</div></section>"""
    return Page("/status/", "What's live", "See which ASKODOX features are live, in beta or coming soon.", body, crumb="What's live")


def legal_entity(cfg: dict) -> str:
    """Verified legal details only. Until they're configured, say so plainly."""
    site = cfg["site"]
    if site.get("legal_name"):
        out = e(site["legal_name"])
        if site.get("legal_company_number"):
            out += f" (registration number {e(site['legal_company_number'])})"
        if site.get("legal_address"):
            out += f", {e(site['legal_address'])}"
        return out
    return '<span class="placeholder">the operator of ASKODOX (registered company name, number and address will be published here once confirmed)</span>'


def legal_page(path: str, title: str, desc: str, inner: str, cfg: dict) -> Page:
    body = page_hero(title, f"Effective {cfg['site']['policies_effective_date']}.", title) + f'<section class="section zone-day"><div class="wrap prose">{inner}</div></section>'
    return Page(path, title, desc, body, crumb=title, priority="0.3")


def grievance(cfg: dict) -> str:
    """Grievance Officer (IT Rules 2021, rule 3(2); DPDP Act 2023) -- same block on every legal page."""
    officer = e(cfg["site"].get("grievance_officer") or "")
    address = e(cfg["site"].get("legal_address") or "")
    mail_to = cfg["contact"]["privacy_email"]
    who = f"<strong>{officer}</strong>, " if officer else ""
    return (f'<h2 id="grievance">Grievance Officer</h2><p>For any complaint about ASKODOX, its content, your data or a '
            f'payment, contact our Grievance Officer: {who}<a href="mailto:{e(mail_to)}">{e(mail_to)}</a>'
            f'{", " + address if address else ""}. We acknowledge complaints within 24 hours and resolve them within '
            f'15 days. If you are not satisfied with our answer about your personal data, you may approach the Data '
            f'Protection Board of India.</p>')


def privacy(cfg: dict) -> Page:
    p = cfg["contact"]["privacy_email"]
    inner = f"""
<p class="lead">This policy explains what information ASKODOX collects, why, who it's shared with and the choices you have. It covers the askodox.com website, shop pages on askodox.com and the ASKODOX app.</p>
<h2 id="in-short">In short</h2>
<p>In the app we show one short line where we ask for each of these; the full details are below and in the app's <strong>Your privacy</strong> screen.</p>
<ul>
<li><strong>Mobile number:</strong> only for sign-in; never shown to others without your OK.</li>
<li><strong>Location:</strong> to find shops near you, and where your own shop stands; your exact spot is never shown, except the place of your shop. We also count, without names, how many people use ASKODOX in each town.</li>
<li><strong>Voice:</strong> only turned into text; ASKODOX does not keep the audio.</li>
<li><strong>Chats:</strong> used to answer you; download or delete them any time.</li>
<li><strong>Payment messages:</strong> read on your phone. Only what is needed to speak, and for the shop's count, leaves it.</li>
<li><strong>Photos and papers:</strong> read only for the job you asked; bills and warranty papers stay on your phone.</li>
</ul>
<h2>Who we are</h2>
<p>ASKODOX is operated by {legal_entity(cfg)}. For any privacy question or request, email <a href="mailto:{e(p)}">{e(p)}</a>.</p>
<h2>Information we collect</h2>
<h3>On this website</h3>
<ul>
<li><strong>How much you use ASKODOX.</strong> Counts only, with your account: how many times you used chat, bills, orders and other parts, and on which day. Never what you typed, said or paid. We use them to see what helps people and what to improve. Kept for 400 days, or until you delete your account.</li>
<li><strong>Server logs.</strong> Like most websites, our hosting provider records technical information such as IP address, browser type, pages requested and time, to keep the site secure and working.</li>
<li><strong>What you send us.</strong> If you email us, including through the forms on this site (which open your own email app), we receive what you write and your email address.</li>
<li><strong>Shop pages and product pages.</strong> When you open a shop's page or a product page on askodox.com we count views and taps per day, never who you are. If you place an order from a shop's page, the name, phone number and order you enter are checked with a one-time code and given to that shop.</li>
<li>This website does not use advertising cookies or third-party analytics. See the <a href="/cookies/">Cookie policy</a>.</li>
</ul>
<h3>In the ASKODOX app</h3>
<ul>
<li><strong>Account.</strong> Your phone number, used to sign in with a one-time code sent by SMS, and any name or profile details you add. To fill the code in for you, Android shows that one message to the app only after you tap Allow; the app has no permission to read your SMS inbox.</li>
<li><strong>Your conversations.</strong> What you type or say to ASKODOX, and photos or files you choose to share, so it can understand and answer your request.</li>
<li><strong>Location.</strong> Your device location only when you allow it, used to find nearby options. Others see your general area, never your exact location. If you run a shop: when you make its bills in the app, the phone notes where, and that place becomes the place of your shop, shown to customers. We tell you when that happens; for a business that may be run from a home we ask you first; and you can take it off the map any time in Business details.</li>
<li><strong>Town and how you got the app: counts only.</strong> To see where ASKODOX is used and how people find it, the app tells us once a month just the name of the town (or state) of the place it has for you, chosen by you or found when you allow location, and once after a new installation which way it was installed (Google Play, a shop's link, an advertisement). These are sent without your name, number, account or exact location; we keep only how many, for 400 days, and the internet address a request comes from is not kept with them. With no place in the app, no town is counted.</li>
<li><strong>Listings, requests and orders.</strong> What you list, the requests you send or receive, and their status.</li>
<li><strong>A complaint about an order.</strong> Where the app or a shop's page lets you tell us that an order went wrong, we keep your complaint with a ticket number: your own words, when you said them, any photos you add, and each step until it is settled. The shop and its staff see what went wrong so they can answer, and ASKODOX's support people see it when they have to help. If you tell it by talking or typing to ASKODOX's AI, an AI provider reads it to understand you; photos you add may also be checked by an AI provider. You get a link to a copy of your complaint; anyone who has that link can read the copy, so share it only with people you trust.</li>
<li><strong>Device and notifications.</strong> Basic device information and, if you allow notifications, a notification token.</li>
<li><strong>Voice.</strong> When you use the mic, your recording is sent to a speech-to-text provider to turn it into text. Replies are read aloud using a text-to-speech provider, which receives the words to be spoken.</li>
<li><strong>Camera, photos and pictures you make.</strong> The camera works only on a page where you turn it on: to take a photo, scan a code or a paper, use a live camera page, or mark attendance. Photos you share, small pictures from a live camera page you said yes to, and the words you use to create or edit a picture, are sent to an AI provider to read them or make that picture.</li>
<li><strong>Bluetooth.</strong> Used only to find and connect a device you choose, such as a bill printer, a speaker or a measuring device. The scan starts when you ask for it and is never used to find where you are.</li>
<li><strong>Health places.</strong> If you take a token at a clinic or hospital that uses ASKODOX, the name, phone number and problem you give, and the prescription written there, are kept for you and that place, to run its queue and your reminders. ASKODOX does not diagnose.</li>
<li><strong>Personalisation.</strong> Your earlier requests and profile are used to make answers fit you better. This is on by default. You can turn it off or clear it in the app's memory settings at any time.</li>
<li><strong>AI Credits purchases.</strong> What you bought, when, and the credits used. Payments are handled by our payment processor; we never see or store your card number or UPI PIN.</li>
</ul>
<h3>For shops and businesses</h3>
<ul>
<li><strong>Business details.</strong> What you enter about your business: name, category, description, address and map pin, opening hours, links, offers and delivery. These are shown to people using ASKODOX and on your shop page. Your shop page is public: while it is switched on, search engines such as Google may find and show it, with your shop's name, address, items, prices, photos and customer rating, and the phone number and map place if you show them there. Only an open shop with an address and at least three items is offered to search engines. You can switch off "Show on Google" on the shop link page in the app, or ask us to do it; a search engine may take some time to drop a page it already has. A GST or Udyam number, if you add one, is used only for ASKODOX's checks and is never shown to others.</li>
<li><strong>Your ways to be paid.</strong> UPI IDs and QR codes you add, and bank details if you add them (stored encrypted), so customers can pay you directly. ASKODOX never holds your money.</li>
<li><strong>Shop records.</strong> Items and prices, bills, orders, dues (money customers owe you), advances, sales reports, and the customer names and phone numbers you enter for them. These are stored in your shop's account so you and the staff you allow can see them. You are responsible for having your customers' agreement to keep their details and to send them bills or reminders.</li>
<li><strong>Staff.</strong> The names, phone numbers and roles of staff you add, and attendance, salary and task records you keep for them. If the shop uses the attendance face check, the phone itself checks that a live person is there; it does not recognise who it is. One photo is kept for the shop's owner for 90 days. Tell your staff before you add them.</li>
<li><strong>Shop cameras (optional).</strong> Only if the shop's owner or manager turns them on. Pictures go to an AI provider only to count or check what the owner asked, with faces blurred on the phone first, and our server does not keep them, except for a few small blurred pictures during a camera trial the owner agreed to (deleted 30 days after the trial, or at once on no). ASKODOX never identifies a person by face. The shop must tell its staff and customers about its cameras.</li>
<li><strong>Follows and posts.</strong> The shops you follow are private to you; a shop sees only how many people follow it, never who. Pictures a shop posts are shown to its followers.</li>
<li><strong>If you are a shop's customer.</strong> A shop using ASKODOX may record your name, phone number, bills, dues or an advance. Ask that shop first to see or correct them; you can also write to us.</li>
</ul>
<h3 id="payment-alerts">Payment alerts and phone payments (optional)</h3>
<p>If you switch on payment alerts and give the app <strong>notification access</strong> on your Android phone, ASKODOX reads notifications <strong>only from the apps you switch on in the app's list</strong>: payment apps (for example PhonePe, Google Pay, Paytm, BHIM and the banking apps shown there) and, if you switch it on, your messages app for bank payment messages. It reads them only to find money received or paid. It does not read notifications from any other app, and it has no permission to read your SMS inbox.</p>
<ul>
<li><strong>For a shop:</strong> the app sends the <strong>amount, time, the payment app and a short reference</strong> to your shop's ASKODOX account. These are saved in the shop's payment history and shared with the people you choose (for example your staff) so their phones can announce the payment.</li>
<li><strong>Kept on your phone only:</strong> the payer's name and UPI ID, a bank balance if the message shows one, and the text of the message, so the app can show the row and avoid announcing the same payment twice. The phone keeps a limited recent list. These are not uploaded with the payment.</li>
<li><strong>Your own phone's payments</strong> (money you received or paid personally) stay on your phone and are not sent to ASKODOX.</li>
<li><strong>Saying a name aloud:</strong> to speak "received from" a name in the ASKODOX voice, the words to be spoken (which can include the payer's name and the amount) are sent to our voice provider to be turned into sound. They are not stored with the payment on our servers. You can switch off saying the name.</li>
<li>If you connect your own payment provider account (such as Razorpay) for bank-confirmed alerts, that provider sends payment events for your shop to ASKODOX.</li>
<li>You can turn this off at any time in the app, or by removing ASKODOX from <em>Settings › Notification access</em> on your phone. Alerts are a convenience only; always check important payments in your bank or payment app.</li>
</ul>
<h3 id="page-advice">Page advice and early testers (optional)</h3>
<p>After you finish a task on a page, the app may ask once whether the page was easy to understand. You can answer yes or no, or say "don't ask again". If you choose to give advice, you can type or speak it (speech is turned into words; the sound is not kept) and attach up to three photos or short videos. Advice is sent only after you agree to the line shown with it. Our staff see the page, your advice, the app version and only the last 4 digits of your number. Photos and videos are deleted after 90 days and the words after 1 year, or earlier when you delete your account. When we fix what you told us, we may send you one notification.</p>
<p>If you join our early test, the number you gave us is kept on a tester list with the kind of work you said you do (for example shop owner, delivery or buyer), so the app can show your work pages first. Testers may also choose to talk about their work in a guided chat: the working day, rough costs as ranges, waste, the kinds of cheating they have seen (we ask you not to name other people) and apps or videos they like. This is kept only with your permission and can be deleted any time. A "Founding Member" badge is given for taking part only; it is never given for ratings or reviews in any app store.</p>
<h3 id="screen-guide">Screen guide (optional)</h3>
<p>In versions of the app that offer the screen guide, it works only if you switch it on and give Android's Accessibility permission yourself. It reads the labels on the screen you ask for help with, to point at what to tap next. It never taps, types or pays for you. It stops on payment and banking apps, password fields and screens that show codes, PINs, card or identity numbers, and nothing from those screens is kept or sent. You can switch it off at any time in the app or in your phone's Accessibility settings.</p>
<h2>How we use it</h2>
<ul>
<li>To understand your requests and find relevant options, people and information.</li>
<li>To send requests to sellers or providers you choose, and share contact details only after a request is accepted.</li>
<li>To run the shop tools you use: bills, orders, dues, payment alerts, staff and reports.</li>
<li>To make answers fit you better (personalisation), unless you turn it off.</li>
<li>To keep ASKODOX secure, prevent abuse and fix problems.</li>
<li>To provide support and respond to you.</li>
<li>To improve ASKODOX.</li>
</ul>
<p>We don't sell your personal information, and we don't use it for third-party advertising.</p>
<h2>Who we share it with</h2>
<ul>
<li><strong>Other users</strong>, only as described above: a request and your general area before acceptance, and contact details after acceptance; an order you place with a shop goes to that shop.</li>
<li><strong>Service providers</strong> that run parts of ASKODOX for us. Today these include cloud hosting (Railway), AI models (Anthropic, OpenAI, Google), speech (ElevenLabs, Sarvam), web search (Serper, Brave), maps, places, sign-in codes and notifications (Google and Firebase), street maps (OpenFreeMap and OpenStreetMap; they receive your internet address and the part of the map you look at, not your name or order), app updates (Shorebird; it receives the app's version and your internet address), barcode details (Open Food Facts; it receives only the barcode), messages you or a shop choose to send on WhatsApp (Meta) and payments (Razorpay). They process information only to provide their service to us.</li>
<li><strong>Stores you choose to visit.</strong> If you tap a link to an online store, that store's own privacy policy applies there. We don't send the store who you are. We count the tap for ourselves: the site's name, the kind of item, your search (never one with numbers, ids or health or money-trouble words), a coded app id (never your name or number) and your town, kept 90 days; after that only day totals. Stores we talk to may see totals such as how many taps a site got, never who tapped.</li>
<li><strong>Authorities</strong>, when the law requires it.</li>
</ul>
<p>Some of these providers process information outside India. We use providers that protect information appropriately.</p>
<h2>Why we may use it</h2>
<p>We use your information on the basis of your consent, which you give when you sign in and when you switch on optional features (location, camera, notifications, payment alerts, the screen guide), and for the legitimate uses the law allows, such as keeping ASKODOX safe and meeting legal duties. You can withdraw consent at any time; features that depend on it will then stop.</p>
<h2 id="your-rights">Your choices and rights</h2>
<ul>
<li><strong>Access and download</strong> your data from the Your privacy screen in the app, or by email.</li>
<li><strong>Delete</strong> your account and data from the app, or by email. Records of orders you made with another person may remain on their side.</li>
<li><strong>Location, notifications, microphone, camera and Bluetooth</strong> can be turned off at any time in your phone's settings.</li>
<li><strong>Personalisation</strong> can be turned off or cleared in the app's memory settings.</li>
<li><strong>Correct</strong> your details in the app, or ask us by email.</li>
<li><strong>Nominate</strong> someone to exercise these rights for you if you die or cannot act, by emailing us.</li>
<li>You can also <strong>complain</strong> to our Grievance Officer (below). Depending on where you live, you may have further rights. Email <a href="mailto:{e(p)}">{e(p)}</a> and we'll respond.</li>
</ul>
<h2 id="delete-account">Deleting your account</h2>
<ol>
<li>In the ASKODOX app open <strong>Your privacy</strong> (under Settings), tap <strong>Delete my account</strong> and confirm. Your account, profile, business details, conversations, memory, follows and payment-alert settings are deleted.</li>
<li>Without the app, email <a href="mailto:{e(p)}">{e(p)}</a> from your registered number's account or include that number, with the subject "Delete my ASKODOX account". We confirm within 7 days.</li>
</ol>
<p>Some records may be kept for as long as the law requires, such as purchase and tax records for AI Credits, and records of requests, bills or orders you made with another person or shop may remain on their side.</p>
<h2 id="youtube-and-social">YouTube, Facebook and Instagram</h2>
<ul>
<li><strong>YouTube.</strong> ASKODOX uses YouTube API Services to show YouTube videos in answers when you ask for videos, and to post ASKODOX's own videos to ASKODOX's own YouTube channel. By using these parts of ASKODOX you also agree to the <a href="https://www.youtube.com/t/terms" rel="noopener">YouTube Terms of Service</a>, and Google handles its side under the <a href="https://policies.google.com/privacy" rel="noopener">Google Privacy Policy</a>. ASKODOX does not ask for access to your own YouTube account and does not read or store your YouTube data.</li>
<li><strong>ASKODOX's own channel.</strong> Only an authorised ASKODOX team member connects the ASKODOX channel. The permission is kept encrypted, is used only to upload ASKODOX's videos and read that channel's own video list, and can be removed at any time in ASKODOX or at <a href="https://myaccount.google.com/permissions" rel="noopener">Google's security settings</a>, after which we delete it.</li>
<li><strong>Facebook Pages and Instagram.</strong> If a business chooses to connect its own Facebook Page or Instagram professional account, ASKODOX uses that connection only for what the business switches on (for example replying to messages about its own ASKODOX videos with answers the business approved). The business can disconnect at any time, and we then delete what that connection gave us. To have this data deleted, follow <a href="#delete-account">Deleting your account</a> or email <a href="mailto:{e(p)}">{e(p)}</a>.</li>
</ul>
<h2>How long we keep it</h2>
<p>Page advice photos and videos are kept for 90 days and advice words for 1 year. A complaint about an order and its copy are kept until 180 days after it is settled, and its photos for 90 days. What you wrote when you reported goods as late, damaged, missing or wrong, and the place of that order, are kept with the order for up to 400 days. If you delete your account earlier, your words, photos and the copy are deleted then, and only the ticket number, the kind of trouble, its dates and how it ended stay until the 180 days are over. The delivery address is taken off your finished orders then too, also off orders you placed with the same number on a shop's page without the app; an order still on its way keeps it until it is over, or for about two days. We keep information while your account is active and as long as needed for the purposes above. When you delete your account, we delete or anonymise your information unless we need to keep some of it to meet legal obligations or resolve disputes.</p>
<h2>Age</h2>
<p>ASKODOX is meant for people aged 18 and over. We do not knowingly collect information from children. If you believe a child has given us information, contact us and we will delete it.</p>
<h2>Security</h2>
<p>We use reasonable technical and organisational measures to protect your information, including encryption of bank details and signed sign-in sessions. No system is perfectly secure, so please keep your phone and one-time codes safe. If a personal data breach affects you, we will inform you and the authorities as the law requires.</p>
<h2>Changes</h2>
<p>We'll update this page when our practices change and show the new effective date. For significant changes, we'll let you know in the app.</p>
{grievance(cfg)}
"""
    return legal_page("/privacy/", "Privacy policy", "How ASKODOX collects, uses and protects your information, and the choices and rights you have.", inner, cfg)


def terms(cfg: dict) -> Page:
    name = legal_entity(cfg)
    juris = e(cfg["site"].get("legal_jurisdiction") or "")
    law = (f"<p>These terms are governed by the laws of {juris}.</p>" if juris else
           '<p><span class="placeholder">The governing law and courts will be stated here once confirmed.</span> Nothing here limits consumer rights that apply where you live.</p>')
    inner = f"""
<p class="lead">These terms apply when you use the askodox.com website, shop pages on askodox.com or the ASKODOX app. By using ASKODOX you agree to them and to the <a href="/privacy/">Privacy policy</a>.</p>
<h2>What ASKODOX is</h2>
<p>ASKODOX helps people discover products, services, people and information, connect with each other, and run everyday shop work such as bills and payment alerts. Unless we clearly say otherwise, ASKODOX is not the seller or provider of the products and services you find, and is not a party to agreements between users.</p>
<p>For content that users post (listings, business details, posts, messages), ASKODOX acts as an intermediary under the Information Technology Act, 2000 and follows the Information Technology (Intermediary Guidelines and Digital Media Ethics Code) Rules, 2021. We act on valid complaints and on lawful orders.</p>
<h2>Beta features</h2>
<p>Features marked Beta are still being tested and may change, be interrupted or be removed. Features marked Coming soon are not available yet.</p>
<h2>Your account</h2>
<ul><li>Give accurate information and keep your phone and one-time codes secure.</li><li>One person, one account. You're responsible for activity on your account.</li><li>You must be 18 or older to use ASKODOX.</li></ul>
<h2>Using ASKODOX responsibly</h2>
<p>You agree not to:</p>
<ul><li>List or request anything illegal, dangerous, counterfeit or prohibited where you are.</li><li>Mislead, harass, threaten or defraud anyone.</li><li>Misuse other people's contact details or use them for spam.</li><li>Interfere with, scrape or try to break ASKODOX or its security.</li></ul>
<p>We may remove content, or suspend or close accounts that break these terms. You can stop using ASKODOX and delete your account at any time.</p>
<h2>What it costs</h2>
<p>Asking ASKODOX and the everyday shop tools are free. Some heavier AI features can use prepaid AI Credits. Current prices are on the <a href="/pricing/">Pricing</a> page and in the app. ASKODOX takes no commission on what users sell to each other.</p>
<h2>Sellers and service providers</h2>
<p>If you list products or services, you're responsible for accurate descriptions, fair pricing, having the right to sell and delivering what you promise, and for complying with laws that apply to you, including tax, licence and consumer law.</p>
<h2>Buyers and customers</h2>
<p>Check items and providers before you pay. Payment is made directly to the seller or provider unless ASKODOX clearly offers otherwise.</p>
<h2>AI answers</h2>
<p>ASKODOX uses AI to understand requests and suggest options, in text and in voice. Answers can be incomplete or wrong. Prices from the web are marked unverified. ASKODOX does not give professional legal, medical, tax or financial advice; consult a qualified professional for those.</p>
<h2>Personalisation</h2>
<p>ASKODOX uses your earlier requests and profile to make answers fit you better. It is on by default and you can turn it off or clear it in the app. Details are in the <a href="/privacy/">Privacy policy</a>.</p>
<h2>Payments between users</h2>
<p>ASKODOX never holds money for buyers or sellers. When you pay a shop or provider, you pay them directly, for example to their own UPI ID, QR code or bank account. Disputes about goods, services or payments are between you and that shop or provider, though you can report problems to us.</p>
<h2>AI Credits</h2>
<ul>
<li>Some AI features, such as creating pictures and heavier tasks, can use prepaid AI Credits. Packs are sold only when the app shows them as on sale. Prices are shown in the app before you pay and include applicable taxes unless stated otherwise.</li>
<li>Credits are used up as you use those features. They have no cash value and can't be transferred or exchanged for money.</li>
<li>If a task fails, the credits held for it are returned automatically.</li>
<li>If you were charged by mistake, contact us and we'll review it. Credits you have used are not refundable, except where the law requires. See <a href="/refunds/">Refunds and cancellations</a>.</li>
</ul>
<h2>Payment alerts</h2>
<p>Payment alerts announce money based on the notification or bank message your phone receives, or on events from a payment provider you connect. They are a convenience, not proof of payment. Always confirm important payments in your bank or payment app. ASKODOX is not responsible for an alert that is missed, late, repeated or wrong, for example because your phone was off, the payment app or bank changed its message, a message was fake, or notification access was turned off.</p>
<h2>Shop tools: bills, dues, orders, advances and staff</h2>
<ul>
<li>If you add a business, the details must be true and you must have the right to run it. A "verified" mark means ASKODOX checked the documents you gave at that time; it is not a guarantee of the business.</li>
<li>Bills, dues, advances, orders and reports in ASKODOX are your shop's own records. You are responsible for their accuracy, for proper tax invoices and for the taxes you owe. ASKODOX is not your accountant or tax adviser.</li>
<li>An advance or a due is money between the shop and its customer. ASKODOX only keeps the record; it does not hold, collect or guarantee that money.</li>
<li>You must have your customers' agreement before you store their details or send them bills, reminders or messages, and you must tell staff before you add them. Don't send unwanted messages.</li>
<li>Staff you add act for your shop within the role you give them. You are responsible for who you add and what they do.</li>
<li>You are responsible for what you post to followers. Posts must not be misleading, unlawful or infringe anyone's rights. We may remove posts or profiles that break these terms.</li>
</ul>
<h2>Shop pages and orders</h2>
<p>A shop can have a free page on askodox.com that shows its menu or items and lets customers order, call or pay the shop. The page is public and search engines may show it, unless the shop switches that off. The shop decides the items, prices and whether to accept an order. An order is an agreement between the customer and the shop. ASKODOX only passes it on.</p>
<h2>Pictures you create</h2>
<p>Don't use ASKODOX to create or edit pictures that are illegal, sexual, hateful, violent, deceptive, or that use another person's likeness or work without permission. We may refuse a request or remove content that breaks these rules.</p>
<h2>Third-party links and reference items</h2>
<p>ASKODOX shows links to other websites and stores. Some items, marked "Affiliate", carry a commission link: if you buy, the store may pay a commission, at no extra cost to you. The purchase, delivery, returns and refunds are with that store, under its terms. We're not responsible for third-party sites. See the <a href="/affiliate-disclosure/">Affiliate disclosure</a>.</p>
<h2>Our content</h2>
<p>The ASKODOX name, logo, design and software belong to the provider named below. You keep ownership of what you post, and give us permission to use it to run and improve ASKODOX.</p>
<h2>Liability</h2>
<p>ASKODOX is provided "as is". To the extent the law allows, we're not liable for losses arising from dealings between users, from relying on AI answers or payment alerts, or from third-party stores and services. If you misuse ASKODOX and that causes a claim against us, you agree to bear the cost of that claim. Nothing in these terms limits rights you have under consumer laws that can't be excluded.</p>
<h2>Who provides ASKODOX</h2>
<p>ASKODOX is provided by {name}.</p>
<h2>Governing law</h2>
{law}
<h2>Changes and contact</h2>
<p>We may update these terms and will show the new effective date here. For significant changes we'll tell you in the app. Questions: {mail(cfg, 'general_email')}.</p>
{grievance(cfg)}
"""
    return legal_page("/terms/", "Terms and conditions", "The terms for using the ASKODOX website and app.", inner, cfg)


def cookies(cfg: dict) -> Page:
    inner = f"""
<p class="lead">This website does not use advertising cookies, tracking pixels or third-party analytics.</p>
<h2>What we store on your device</h2>
<p>The information pages of askodox.com store nothing on your device. Fonts and code are served from our own domain. Three parts store only what they need to work:</p>
<ul>
<li><strong>Web chat (askodox.com/chat):</strong> the place and language you choose stay in your browser until you clear them; the talk stays only until you close the tab.</li>
<li><strong>A print shop's own computer page (askodox.com/print):</strong> one sign-in cookie that keeps the shop's computer connected.</li>
<li><strong>Connecting a Facebook or Instagram page:</strong> one security cookie, for 10 minutes.</li>
</ul>
<h2>Server logs</h2>
<p>Our hosting provider keeps standard server logs for security and reliability. These aren't cookies. See the <a href="/privacy/">Privacy policy</a>.</p>
<h2>If this changes</h2>
<p>If we ever add analytics or other non-essential cookies, we'll update this page first and, where required, ask for your consent before setting them.</p>
<p>Questions: {mail(cfg, 'privacy_email')}.</p>
"""
    return legal_page("/cookies/", "Cookie policy", "askodox.com does not use advertising cookies or third-party analytics. Learn what is stored and how that could change.", inner, cfg)


def refunds(cfg: dict) -> Page:
    inner = f"""
<p class="lead">ASKODOX sells one thing itself: <strong>AI Credits</strong>, a prepaid balance for heavier AI features such as creating pictures. Everything else in ASKODOX is free, so there is nothing to refund for it. This page explains delivery, cancellation and refunds for AI Credits.</p>
<h2>Delivery</h2>
<p>AI Credits are digital. They are added to your account as soon as the payment is confirmed, usually within a minute. Nothing is shipped. If credits are not added within 24 hours of a successful payment, email {mail(cfg, 'support_email')} with your payment reference and we will add them or refund you.</p>
<h2>Cancellation</h2>
<p>A purchase can't be cancelled once the credits are added, because they are available to use straight away. Unused credits stay in your account; they have no cash value and can't be transferred. There is no subscription, so nothing renews by itself.</p>
<h2>Refunds</h2>
<ul>
<li><strong>Failed tasks:</strong> if a feature fails, the credits held for it are returned to your balance automatically.</li>
<li><strong>Charged twice or charged without credits:</strong> we refund the extra amount in full.</li>
<li><strong>Other cases:</strong> credits you have used are not refundable, except where the law requires. Write to us within 7 days of the purchase and we'll look at it fairly.</li>
<li>When a pack is refunded, the credits from that pack are taken back from your balance.</li>
<li>Approved refunds go back to the original payment method, normally within 5 to 7 working days of approval, depending on your bank.</li>
</ul>
<h2>Payments to shops and other people</h2>
<p>ASKODOX does not take or hold payments between buyers and sellers. Money you pay a shop or provider, including an advance or an order from a shop's page, goes directly to them, so cancellations and refunds for those are between you and them. You can still report a problem to us.</p>
<h2>Things you buy from online stores</h2>
<p>If you follow a link from ASKODOX and buy from an online store, that store delivers the item and handles returns and refunds under its own policy.</p>
<h2>How to ask</h2>
<p>Email {mail(cfg, 'support_email')} with your registered phone number, the payment reference and what happened.</p>
{grievance(cfg)}
"""
    return legal_page("/refunds/", "Refunds and cancellations", "Delivery, cancellation and refund terms for ASKODOX AI Credits, and how payments to shops work.", inner, cfg)


def pricing(cfg: dict) -> Page:
    inner = f"""
<p class="lead">ASKODOX is free to use. There is no subscription and no commission on what people sell to each other.</p>
<h2>Free</h2>
<ul>
<li>Asking ASKODOX by typing, voice or photo, and seeing nearby and online options.</li>
<li>Listing what you sell or offer, and receiving requests.</li>
<li>A shop page on askodox.com for your business.</li>
</ul>
<h2>Free for ever for shops</h2>
<p>The tools a shop runs on every day stay free, however ASKODOX earns later:</p>
<ul>
<li>Payment voice alerts</li>
<li>Quick bill</li>
<li>Dues book</li>
<li>Day and month sales reports</li>
</ul>
<h2>AI Credits (optional)</h2>
<ul>
<li>Heavier AI features, such as creating or editing pictures, can use prepaid AI Credits. A number of uses each day are free.</li>
<li>Packs are sold only when the app shows them as on sale. The price of each pack is shown in the app before you pay, in rupees, including applicable taxes unless stated otherwise.</li>
<li>Pay as you go: you recharge when you want. Nothing renews by itself.</li>
<li>Delivery, cancellation and refunds are explained in <a href="/refunds/">Refunds and cancellations</a>.</li>
</ul>
<h2>What ASKODOX does not charge</h2>
<ul>
<li>No fee or commission on payments between a customer and a shop. That money goes directly to the shop; ASKODOX never holds it.</li>
<li>No extra cost when you buy through a reference link. See the <a href="/affiliate-disclosure/">Affiliate disclosure</a>.</li>
</ul>
<h2>Costs from others</h2>
<p>Your mobile data, and any charges from your bank, payment app or payment provider, are yours and are not set by ASKODOX.</p>
<h2>If prices change</h2>
<p>New prices are shown in the app and on this page before they apply. Credits you already bought keep their value. Questions: {mail(cfg, 'support_email')}.</p>
"""
    return legal_page("/pricing/", "Pricing", "ASKODOX is free to use, the everyday shop tools are free for ever, and AI Credits are an optional pay-as-you-go recharge.", inner, cfg)


def affiliate(cfg: dict) -> Page:
    active = [l for l in cfg["links"] if l.get("status") == "active" and l.get("approved") and l.get("url") and l.get("affiliate")]
    listed = ("<p>Programmes linked directly from this website:</p><ul>" + "".join(f"<li>{e(l['partner'])}: {e(l['programme'])}</li>" for l in active) + "</ul>") if active else ""
    inner = f"""
<p class="lead">Some items and links in ASKODOX are commission links. If you buy through one, the store may pay a commission to ASKODOX or the people who run it. You don't pay more because of it.</p>
<h2>Where you'll see them</h2>
<ul>
<li>In the app's result cards, as items marked "Affiliate".</li>
<li>On ASKODOX product pages (askodox.com/shop and the pages it links to) and in ASKODOX videos and posts on social media that point to them.</li>
</ul>
<p>These links lead to online stores and affiliate networks. A store's name or product appearing in ASKODOX does not mean that store sponsors or endorses ASKODOX.</p>
{listed}
<h2>How commission links work</h2>
<p>A commission link tells a store that you came from ASKODOX. If you buy something, the store may pay a commission. The price you pay is the store's own price. The purchase, delivery, returns and refunds are with that store.</p>
<h2>Our rules</h2>
<ul>
<li>Commission never decides which option ASKODOX recommends. Recommendations are based on what fits your request.</li>
<li>Nearby shops and shops registered on ASKODOX are shown first; reference items come after them.</li>
<li>We show options without a commission link alongside whenever they fit.</li>
<li>Paid placements, if ever shown, are labelled Sponsored.</li>
<li>We never say we're a partner of a company unless we have an approved agreement.</li>
</ul>
<p>Questions: {mail(cfg, 'partners_email')}.</p>
"""
    return legal_page("/affiliate-disclosure/", "Affiliate disclosure", "How affiliate and partner links work on ASKODOX, which programmes are active and how recommendations stay independent.", inner, cfg)


def accessibility(cfg: dict) -> Page:
    inner = f"""
<p class="lead">We want everyone to be able to use ASKODOX, whatever their abilities, device or connection.</p>
<h2>What we do</h2>
<ul><li>We aim to meet WCAG 2.2 level AA on this website.</li><li>A highly legible typeface, strong colour contrast and visible keyboard focus.</li><li>Everything works with a keyboard and screen reader, and without animation if you've asked your device to reduce motion.</li><li>Pages work on slow connections and small screens.</li><li>In the app, you can ask by voice and hear answers read aloud.</li></ul>
<h2>Known limitations</h2>
<p>The website is in English only for now. Translations are planned.</p>
<h2>Tell us</h2>
<p>If something is hard to use, email {mail(cfg, 'support_email')} and we'll fix it.</p>
"""
    return legal_page("/accessibility/", "Accessibility", "ASKODOX's commitment to accessibility and how to report a barrier.", inner, cfg)


def not_found(cfg: dict) -> Page:
    body = """<section class="not-found zone-deep"><div>
<askodox-companion state="thinking" aria-hidden="true"></askodox-companion>
<h1 style="font-size:var(--ax-step-4)">That page isn't here</h1>
<p class="muted" style="margin:1rem auto 2rem;max-width:30rem">The link may be old or mistyped. Try the home page, or ask us for help.</p>
<div class="btn-row" style="justify-content:center"><a class="btn btn-primary" href="/">Go to home</a><a class="btn btn-ghost" href="/support/">Help center</a></div>
</div></section>"""
    return Page("/404/", "Page not found", "This page could not be found.", body, in_sitemap=False)


def all_pages(cfg: dict) -> list[Page]:
    return [home(cfg), about(cfg), how_it_works(cfg), discover(cfg), sellers(cfg), providers(cfg), deals(cfg), videos(cfg),
            app_page(cfg), join(cfg), partners(cfg), support(cfg), faq(cfg), contact(cfg), report(cfg), trust(cfg), status(cfg),
            privacy(cfg), terms(cfg), cookies(cfg), refunds(cfg), pricing(cfg), affiliate(cfg), accessibility(cfg), not_found(cfg)]

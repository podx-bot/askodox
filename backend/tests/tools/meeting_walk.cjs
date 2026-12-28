// The whole AI team meeting as the owner walks it: the REAL server (meeting_server.py: pretend voice company, speech reader and AI company, a
// temp database) and a real Chromium with a microphone. Called by tests/test_meeting_whole_walk.py:
//     node meeting_walk.cjs <empty folder> <python> [folder for pictures]        ONLY=phone,limit = only these walks
// Writes <folder>/walk.json: what each walk saw. Exit 3 = there is no browser here (the test is skipped).
const fs = require("fs"), net = require("net"), path = require("path"), { spawn } = require("child_process");
const { chromium, AT_HOME, sleep, talking, phoneLetters, CUT } = require("./browser_kit.cjs");
const [dir, python, shots] = process.argv.slice(2);
const KEY = "owner-key-of-the-walk", ALL = "అందరూ చెప్పారు", TALKS = "మాట్లాడుతున్నారు", PHONE = { width: 360, height: 740 }, WIDE = { width: 1200, height: 860 };
const wanted = name => !process.env.ONLY || process.env.ONLY.split(",").includes(name);

// ---- the real server, on a free port; `kill` + `up` again = a new version came up in the middle
async function server(kind) {
  const here = path.join(dir, kind), hole = net.createServer();
  const port = await new Promise(r => hole.listen(0, "127.0.0.1", () => { const p = hole.address().port; hole.close(() => r(p)); }));
  fs.mkdirSync(here, { recursive: true });
  const S = { base: "http://127.0.0.1:" + port, child: null,
    asked: () => { try { return fs.readFileSync(path.join(here, "asked.jsonl"), "utf8").trim().split("\n").map(x => JSON.parse(x)); } catch (e) { return []; } },
    put: (at, body) => fetch(S.base + "/admin/cc/" + at,
      { method: "PUT", headers: { "X-ASKODOX-Admin-Key": KEY, "Content-Type": "application/json" }, body: JSON.stringify(body) }),
    up: async () => {
      const log = fs.openSync(path.join(here, "server.log"), "a"); // no key of this machine goes in:
      const env = { PATH: process.env.PATH, HOME: process.env.HOME || here, LANG: "C.UTF-8", PYTHONDONTWRITEBYTECODE: "1" };
      S.child = spawn(python, [path.join(__dirname, "meeting_server.py"), here, String(port), kind], { env, stdio: ["ignore", log, log] });
      for (let i = 0; i < 240; i++) { // a busy machine may need a minute
        if (S.child.exitCode !== null) throw new Error("the server ended: " + fs.readFileSync(path.join(here, "server.log"), "utf8").slice(-1500));
        try { if ((await fetch(S.base + "/health")).ok) return S; } catch (e) { /* not yet */ }
        await sleep(500);
      }
      throw new Error("the server did not start");
    },
    kill: () => new Promise(r => { if (!S.child || S.child.exitCode !== null) return r(); S.child.once("exit", r); S.child.kill("SIGKILL"); }) };
  process.on("exit", () => S.child && S.child.kill("SIGKILL")); // also when the walk itself breaks
  return S.up();
}

async function main() {
  const talk = path.join(dir, "talk.wav"); fs.writeFileSync(talk, talking(1.8, 20));
  let browser;
  try {
    browser = await chromium.launch({ env: phoneLetters(dir), args: [...AT_HOME, "--use-fake-ui-for-media-stream",
      "--use-fake-device-for-media-stream", "--use-file-for-fake-audio-capture=" + talk + "%noloop"] });
  } catch (e) { console.error(String(e).slice(0, 400)); process.exit(3); }
  const out = {}, open = [];

  async function walk(name, S, size, act, hash = "") {
    if (!wanted(name)) return;
    const small = size.width < 700, errors = [], bad = [], cut = {}, from = S.asked().length;
    const ctx = await browser.newContext({ viewport: size, deviceScaleFactor: small ? 2 : 1, hasTouch: small, isMobile: small, permissions: ["microphone"] });
    await ctx.route("**", r => {
      const url = r.request().url();
      if (url.startsWith(S.base) || !url.startsWith("http")) return r.continue();
      bad.push("outside " + url); return r.abort();
    });
    await ctx.addInitScript(() => {
      window.LIT = []; window.WAITED = 0; window.STREAMS = [];
      new MutationObserver(() => { const f = document.querySelector(".mtf.on"), k = f && f.dataset.seat; if (k && LIT[LIT.length - 1] !== k) LIT.push(k); })
        .observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ["class"] });
      setInterval(() => { const s = document.querySelector("#mt_state"); if (s && !s.textContent.trim()) WAITED++; }, 50);
      const ask = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia = async c => { const s = await ask(c); STREAMS.push(s); return s; };
    });
    const page = await ctx.newPage();
    page.on("pageerror", e => errors.push(String(e)));
    page.on("dialog", d => { errors.push("a box of the browser: " + d.message()); d.dismiss(); });
    page.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errors.push(m.text()); });
    page.on("response", r => { if (r.status() >= 400) bad.push(r.status() + " " + new URL(r.url()).pathname); });
    const T = { page, S, small, text: sel => page.locator(sel).first().innerText(), hash: () => page.evaluate(() => location.hash),
      state: (t, ms = 60000) => page.waitForFunction(x => (document.querySelector("#mt_state") || {}).textContent?.includes(x), t, { timeout: ms }),
      look: async n => { await page.waitForTimeout(450); cut[n] = await page.evaluate(CUT); if (shots) await page.screenshot({ path: path.join(shots, name + "_" + n + ".png") }); } };
    let got = {};
    try {
      await page.goto(S.base + "/admin/console" + hash); // as he does: the page asks for his key
      await page.fill("#cred", KEY); await page.locator("#login button.p").first().click(); await page.locator("#app").waitFor({ state: "visible" });
      got = await act(T) || {};
    } catch (e) {
      errors.push("WALK: " + String(e).slice(0, 900));
      if (shots) await page.screenshot({ path: path.join(shots, name + "_FAILED.png") }).catch(() => {});
    }
    const [lit, waited] = await page.evaluate(() => [LIT, WAITED]).catch(() => [[], -1]);
    out[name] = { ...got, errors, bad, cut, lit, waited, asked: S.asked().slice(from) }; await ctx.close();
  }
  const ask = async (T, words) => { await T.page.fill("#mt_in", words); await T.page.press("#mt_in", "Enter"); await T.state("చూస్తున్నాం"); };
  const answered = T => T.page.waitForFunction(() => { const b = document.querySelector("#mt_now .mtqa"); return b && !b.textContent.includes("చూస్తున్నాం") && !MT.asking; });
  const seen = (T, sel) => T.page.evaluate(x => { const e = document.querySelector(x), r = e.getBoundingClientRect(); return e.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)); }, sel);

  // from the console's home to the end: the card, all six, a typed question with its chart, one with the microphone, a shop with a common name,
  // the decision said another way and then yes, the page behind it, the end
  const whole = async T => {
    const { page } = T, got = {};
    await page.locator("#mt_home").waitFor(); await T.look("home"); got.card = await T.text("#mt_home");
    await page.evaluate(() => go("meeting")); await page.locator("#mt_start").waitFor(); await T.look("start"); got.before = await T.text("#mt");
    await page.evaluate(() => go("home")); await page.locator("#mt_home").waitFor(); await page.waitForTimeout(600);
    const tapped = Date.now(); await page.click("#mt_home"); await T.state("విక్రమ్ " + TALKS); got.first_voice_ms = Date.now() - tapped;
    got.title = await T.text("#mt h2"); await T.state("మాధవి " + TALKS); await T.look("speaking"); got.speaking = await T.text("#mt_now");
    await ask(T, "ఎందుకు పెరిగింది?"); const sent = Date.now(); await T.state("జయ్ " + TALKS); got.answer_ms = Date.now() - sent;
    await T.look("chart"); got.answer = await T.text("#mt_now"); got.bars = await page.locator(".mtbar i").count();
    got.basis = await T.text(".mtbasis");
    await T.state("విజయ " + TALKS); await page.click("#mt_mic"); await T.state("వింటున్నాం"); await page.waitForTimeout(300);
    await T.look("listening");
    await T.state("చూస్తున్నాం"); await T.state("జయ్ " + TALKS); got.heard = await T.text("#mt_now .mtyou");
    got.tracks = await page.evaluate(() => STREAMS.flatMap(s => s.getTracks()).filter(t => t.readyState === "live").length);
    await T.state("రవి " + TALKS); await ask(T, "లక్ష్మి షాపు ఎలా ఉంది?"); await page.locator(".mtwhich button").first().waitFor();
    await T.look("which");
    got.which = await page.locator(".mtwhich button").allInnerTexts(); await page.click(".mtwhich >> text=టిఫిన్స్"); await answered(T);
    await T.state("మాధవి " + TALKS); got.shop = await T.text("#mt_now");
    await T.state(ALL); await page.locator("#mt_dcard").scrollIntoViewIfNeeded(); await T.look("decision"); got.decision = await T.text("#mt_decide");
    await page.click("#mt_dcard >> text=సరిచెయ్యి"); await page.waitForTimeout(800);
    got.in_sight = [await seen(T, "#mt_dmic"), await seen(T, "#mt_dw")]; // not behind the big buttons
    await page.fill("#mt_dw", "రేపు ఉదయం మాట్లాడదాం"); await T.look("change"); got.in_sight.push(await seen(T, "#mt_dw"));
    await page.locator("#mt_dcard >> text=పంపు").click();
    await page.waitForFunction(() => document.querySelector("#mt_dmsg")?.textContent.includes("మార్చాం")); got.changed = await T.text("#mt_dcard");
    await page.locator("#mt_dcard >> text=అవును").first().click(); await page.locator("text=దాని పేజీ తెరవండి").waitFor();
    got.yes = await T.text("#mt_dcard"); got.stays = await T.hash();
    await page.click("text=దాని పేజీ తెరవండి"); await page.waitForTimeout(700); got.opened = await T.hash();
    await page.evaluate(() => go("meeting")); await page.click("#mt_end"); await T.state("మీటింగ్ అయిపోయింది"); await page.waitForTimeout(500);
    await page.evaluate(() => scrollTo(0, 0)); await T.look("end"); got.cost = await T.text("#mt_cost"); got.end = await T.text("#mt"); return got;
  };

  // today's reports: his yes beside the running meeting; they come, and the next meeting reads them out
  const reports = async T => {
    const { page } = T, got = {}; await page.locator("#mt_start").waitFor(); await page.click("#mt_start"); await T.state(TALKS);
    got.offer = await T.text("#mt_offer");
    await page.locator("#mt_offer").scrollIntoViewIfNeeded(); await T.look("offer"); await page.click("#mt_offer >> text=అవును");
    await page.waitForFunction(() => document.querySelector("#mt_offer").textContent.includes("తయారవుతున్నాయి"));
    got.still = await page.evaluate(() => MT.phase);
    await page.waitForFunction(() => document.querySelector("#mt_offer").textContent.includes("రిపోర్టులు వచ్చాయి"), null, { timeout: 90000 });
    await T.look("came");
    await page.click("#mt_offer >> text=అవును"); await T.state("విక్రమ్ " + TALKS);
    got.after = await page.evaluate(() => ({ lines: MT.m.lines, reports: MT.m.reports, decision: MT.m.decision })); return got;
  };

  // the day's money is used up in the middle: the words go on, one line says why, a question says so too
  const limit = async T => {
    const { page, S } = T, got = {}; await page.locator("#mt_start").waitFor(); await page.click("#mt_start"); await T.state("జయ్ " + TALKS);
    await S.put("today", { settings: { "company.meeting_rupees_a_day": 0 } }); await T.state("ఖర్చు హద్దు");
    got.why = await T.text("#mt_state"); await T.look("over");
    await page.waitForFunction(() => MT.next >= 6); await ask(T, "ఎందుకు పెరిగింది?"); await T.state("హద్దు");
    await page.waitForFunction(() => !MT.asking); got.question = await T.text("#mt_state"); got.kept = await page.inputValue("#mt_in");
    await T.look("no_answer");
    await S.put("today", { settings: { "company.meeting_rupees_a_day": 25 } }); await page.click("#mt_state button");
    await T.state(ALL, 120000); await page.click("#mt_end"); await T.state("మీటింగ్ అయిపోయింది"); await page.waitForTimeout(400);
    got.cost = await T.text("#mt_cost"); return got;
  };

  // a new version of the server comes up in the middle: some lines are only written, then the voices and the answers are back
  const restart = async T => {
    const { page, S } = T, got = {}; await page.locator("#mt_start").waitFor(); await page.click("#mt_start"); await T.state("జయ్ " + TALKS);
    await ask(T, "ఎందుకు పెరిగింది?"); await T.state("జయ్ " + TALKS); await T.state("మాధవి");
    const before = await page.evaluate(() => MT.next); await S.kill(); await T.state("చెప్పింది కింద చదవండి"); got.written = await T.text("#mt_state"); await S.up();
    got.on = await page.evaluate(b => MT.next >= b && MT.phase, before); await T.state(TALKS, 60000); got.voice_back = true;
    const from = S.asked().length;
    await ask(T, "ఎందుకు పెరిగింది?"); await answered(T); got.answer = await T.text("#mt_now");
    got.remembers = (S.asked().slice(from).find(a => a.to === "model") || {}).prompt?.split("HIS QUESTION:")[0].includes("ఓనర్: ఎందుకు పెరిగింది?");
    await page.click("#mt_end"); await T.state("మీటింగ్ అయిపోయింది"); await page.waitForTimeout(400); got.cost = await T.text("#mt_cost"); return got;
  };

  // he ends it in the middle, with the microphone open: silence at once, nothing is sent
  const ended = async T => {
    const { page } = T, got = {}; await page.locator("#mt_start").waitFor(); await page.click("#mt_start"); await T.state("విక్రమ్ " + TALKS);
    await page.click("#mt_mic"); await T.state("వింటున్నాం"); await page.click("#mt_end");
    await T.state("మీటింగ్ అయిపోయింది"); await page.waitForTimeout(600);
    got.quiet = await page.evaluate(() => [MT.audio.paused, STREAMS.flatMap(s => s.getTracks()).filter(t => t.readyState === "live").length]);
    got.end = await T.text("#mt"); await T.look("end"); await page.click("#mt_state button"); await T.state(TALKS); return got;
  };

  try {
    const day = async (kind, walks) => { // the walks of one server, one after the other; the two servers stand side by side
      if (!walks.some(([name]) => wanted(name))) return;
      const S = await server(kind); open.push(S);
      for (const [name, size, act, hash] of walks) await walk(name, S, size, act, hash);
    };
    await Promise.all([day("facts", [["phone", PHONE, whole], ["wide", WIDE, whole], ["reports", PHONE, reports, "#meeting"]]),
      day("fresh", [["limit", PHONE, limit, "#meeting"], ["restart", PHONE, restart, "#meeting"], ["ended", PHONE, ended, "#meeting"]])]);
  } finally { await Promise.all(open.map(S => S.kill())); await browser.close(); }
  fs.writeFileSync(path.join(dir, "walk.json"), JSON.stringify(out)); // a file: a long answer through a pipe is cut when the program ends
}
main().then(() => process.exit(0), e => { console.error(e); process.exit(1); });

// Drives the Command Center's AI team meeting in a real Chromium, against a small stub server (no real server, no paid call).
// Called by tests/test_admin_meeting_page.py: node meeting_browser.cjs <folder with page.html, headers.json, faces> [folder for pictures]
// Writes <folder>/result.json: what each run saw (a long result on the output is cut off when the process ends). Exit 3 = there is no browser here (the test is skipped).
const fs = require("fs"), http = require("http"), path = require("path");
const { chromium, AT_HOME, sleep, wav, talking, phoneLetters, CUT } = require("./browser_kit.cjs");
const [dir, shots] = process.argv.slice(2);
const PAGE = fs.readFileSync(path.join(dir, "page.html")), HEADERS = JSON.parse(fs.readFileSync(path.join(dir, "headers.json"), "utf8")); delete HEADERS["content-length"];
const SEATS = [["ceo", "విక్రమ్", "CEO"], ["cfo", "జయ్", "CFO"], ["shops", "మాధవి", "షాపులు"], ["marketing", "విజయ", "మార్కెటింగ్"], ["quality", "రవి", "క్వాలిటీ"], ["care", "చైత్ర", "కేర్"]];
const LINES = [["ceo", "నమస్తే. ఈ రోజు ఐదుగురు చెప్తారు. ఏదైనా అడగాలంటే మైక్ నొక్కండి. ఉదాహరణకి: ఖర్చు ఎందుకు పెరిగింది?"], ["cfo", "నిన్న AI ఖర్చు ₹312. అందులో సగం వాయిస్‌కే అయింది."],
  ["shops", "3 షాపుల్లో వారం నుంచి బిల్లు వేయలేదు."], ["marketing", "నిన్న 18 మంది ఇంటి దగ్గర టిఫిన్ అడిగారు."], ["quality", "నిన్న 2 సార్లు ఫోటో చదవడం ఆగింది."],
  ["care", "ఒక కస్టమర్ నిన్నటి నుంచి ఎదురుచూస్తున్నారు."], ["ceo", "ఈ రోజు ఒకే నిర్ణయం కావాలి."]].map(([seat, text], i) => ({ id: "l" + i, seat, text, spoken: true }));
const DAYS = [["2026-12-21", 180], ["2026-12-22", 210], ["2026-12-23", null], ["2026-12-24", 195], ["2026-12-25", 240], ["2026-12-26", 264.5], ["2026-12-27", 1312]].map(([day, value]) => ({ day, label: day.slice(8), value }));

function stub(how) {
  const seen = { voice: [], ask: [], hear: [], answers: [], opens: 0, reports: 0, states: 0, other: [] };
  const server = http.createServer((req, res) => {
    const bits = []; req.on("data", d => bits.push(d)); req.on("end", async () => {
      const body = Buffer.concat(bits), url = new URL(req.url, "http://x"), p = url.pathname, json = (d, status = 200) => { res.writeHead(status, { "Content-Type": "application/json" }); res.end(JSON.stringify(d)); };
      const data = () => { try { return JSON.parse(body.toString() || "{}"); } catch (e) { return {}; } };
      if (p === "/admin/console") { res.writeHead(200, HEADERS); return res.end(PAGE); }
      if (p.startsWith("/admin/console/face/")) { const f = path.join(dir, "faces", path.basename(p)); if (!fs.existsSync(f) || how.noFaces) return json({}, 404); res.writeHead(200, { "Content-Type": "image/webp" }); return res.end(fs.readFileSync(f)); }
      const at = p.replace("/admin/cc/", "");
      if (at === "me") return json({ id: "owner", name: "Owner", role: "super_admin", permissions: ["staff:manage", "finance:view", "analytics:view"] });
      if (at === "platform/schema") return json({ resources: [] });
      if (at === "platform/dashboard") return json({ resources: {}, integrations: {}, alerts: [] });
      if (at === "today") return json({ detail: "not here" }, 500);
      if (at === "company-meeting/open") { seen.opens++; if (how.openStatus) return json({ detail: how.openText || "" }, how.openStatus); await sleep(how.openMs || 50);
        return json({ id: "m" + seen.opens, day: "2026-12-28", title: "ఉదయం మీటింగ్", ai_note: "వీళ్ళు AI టీమ్, నిజమైన మనుషులు కాదు. లెక్కలు మాత్రం మన యాప్‌వే.", seats: SEATS.map(([key, name, title]) => ({ key, name, title, face: "/admin/console/face/" + key + ".webp", state: how.quiet === key ? "quiet" : "speaks" })),
          lines: (how.lines ? LINES.filter((_, i) => how.lines.includes(i)) : LINES).map(l => ({ ...l, text: how.last && l.id === "l6" ? how.last : how.longLine && l.id === "l1" ? (l.text + " ").repeat(4).trim() : l.text, spoken: l.id !== "l" + how.unspoken })), questions: how.last ? [] : ["ఖర్చు ఎందుకు పెరిగింది?", "ఏ షాపులు ఆగాయి?", "ఎవరు ఎదురుచూస్తున్నారు?"],
          decision: how.noDecision ? null : { id: "p1", role: "sellers", text: "బిల్లు ఆగిపోయిన 3 షాపులకి ఈ రోజు ఫోన్ చేద్దామా?", words: "నమస్తే, మీ షాపులో బిల్లు వేయడంలో ఏమైనా ఇబ్బంది ఉందా?", state: "waiting" },
          reports: how.reports ? { state: "offer", offer_text: "ఈ రోజు రిపోర్టులు ఇంకా రాలేదు. ఇప్పుడు తయారు చేయించమంటారా? సుమారు ₹1, ఒక నిమిషం పడుతుంది." } : { state: "fresh", offer_text: "" },
          voice: how.voiceOff ? { on: false, why: "వాయిస్ ఇప్పుడు ఆఫ్ లో ఉంది. రాతలో చూపిస్తాం." } : { on: true, why: "" }, cost: { rupees: 4.2, text: "ఈ మీటింగ్ ఖర్చు సుమారు ₹4.20" } }); }
      if (at === "company-meeting/voice") { const line = data().line; seen.voice.push(line); if (how.refuse) return json({ detail: "ఈ రోజు పరిమితి అయిపోయింది. ఇక రాతలో చూపిస్తాం.", code: how.refuse }, 409);
        if (how.voiceHang) return; await sleep(80); res.writeHead(200, { "Content-Type": "audio/wav" }); return res.end(wav(how.voiceSeconds || 0.5, 0.05)); }
      if (at === "company-meeting/hear") { const text = body.toString("latin1"); seen.hear.push({ type: (text.match(/filename="([^"]+)"\r\nContent-Type: ([^\r]+)/) || []).slice(1), meeting: /name="meeting"\r\n\r\nm\d/.test(text), bytes: body.length, open: how.liveTracks ? await how.liveTracks() : null });
        return how.hearNothing ? json({ detail: "వినిపించలేదు. ఇంకోసారి చెప్పండి." }, 422) : json({ words: "ఎందుకు పెరిగింది?" }); }
      if (at === "company-meeting/ask") { const d = data(); seen.ask.push(d); await sleep(how.askMs || 200); if (how.askStatus) return json({ detail: how.askText || "" }, how.askStatus);
        if (how.which && !d.shop) return json({ question: d.question, seat: "shops", lines: [], chart: null, which: [{ key: "a", name: "శ్రీ లక్ష్మి టిఫిన్స్" }, { key: "b", name: "లక్ష్మి చికెన్" }], cost: { rupees: 5, text: "ఈ మీటింగ్ ఖర్చు సుమారు ₹5" } });
        return json({ question: d.question, seat: d.seat || "cfo", lines: [{ id: "a" + seen.ask.length, seat: d.seat || "cfo", text: "ఒకే మాటని రెండు సార్లు కొత్తగా చదివించాం. దాచుకుంటే తగ్గుతుంది." }],
          chart: { key: "ai_cost", title: "AI ఖర్చు, ఈ వారం", basis: "estimate", unit: "₹", days: DAYS }, which: [], cost: { rupees: 5.1, text: "ఈ మీటింగ్ ఖర్చు సుమారు ₹5.10" } }); }
      if (at === "company-meeting/reports") { seen.reports++; return json({ state: "making" }); }
      if (at === "company-meeting/state") { seen.states++; if (how.stateAs && seen.reports < 2) return json({ reports: { done: [], text: "", offer_text: "", ...how.stateAs }, cost: { rupees: 0, text: "ఈ మీటింగ్‌కి ఖర్చు ఏమీ కాలేదు." } }); const n = seen.reports ? seen.states : 0; return json({ reports: { state: n >= 3 ? "fresh" : n ? "making" : "offer", done: n >= 2 ? ["cfo", "shops"] : n ? ["cfo"] : [] }, cost: { rupees: 6, text: "ఈ మీటింగ్ ఖర్చు సుమారు ₹6" } }); }
      if (at.startsWith("company-agents/proposals/")) { const d = data(); seen.answers.push(d); const changed = d.answer === "change";
        return json({ proposal: { id: "p1", role: "sellers", what: "బిల్లు ఆగిపోయిన 3 షాపులకి ఈ రోజు ఫోన్ చేద్దామా?", why: "", text: changed ? "నమస్తే, రేపు ఉదయం మాట్లాడదామా?" : "నమస్తే, రేపు ఉదయం మాట్లాడదామా?", state: changed ? "waiting" : d.answer }, open: d.answer === "yes" ? { view: how.view || "today", text: "నమస్తే, రేపు ఉదయం మాట్లాడదామా?" } : { view: "", text: "" } }); }
      if (at === "company-agents") return json({ proposals: [], agreed: seen.answers.some(a => a.answer === "yes") ? [{ id: "p1", what: "బిల్లు ఆగిపోయిన 3 షాపులకి ఈ రోజు ఫోన్ చేద్దామా?", text: "నమస్తే, రేపు ఉదయం మాట్లాడదామా?", view: "supportdesk", state: "yes" }] : [] });
      seen.other.push(at); json({});
    });
  });
  return new Promise(r => server.listen(0, "127.0.0.1", () => r({ server, seen, base: "http://127.0.0.1:" + server.address().port + "/admin/console" })));
}

async function main() {
  const talk = path.join(dir, "talk.wav"); fs.writeFileSync(talk, talking(1.8, 20));
  let browser;
  try { browser = await chromium.launch({ env: phoneLetters(dir), args: [...AT_HOME, "--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream", "--use-file-for-fake-audio-capture=" + talk + "%noloop"] }); }
  catch (e) { console.error(String(e).slice(0, 400)); process.exit(3); }
  const out = {}, todo = [];
  const run = (...one) => { if (!process.env.ONLY || process.env.ONLY.split(",").includes(one[0])) todo.push(one); }; // four at a time: they mostly wait
  async function play(name, how, act, size = { width: 360, height: 740 }) {
    const { server, seen, base } = await stub(how), errors = [], cut = {};
    const ctx = await browser.newContext({ viewport: size, deviceScaleFactor: size.width < 700 ? 2 : 1, hasTouch: size.width < 700, isMobile: size.width < 700, permissions: how.noMic ? [] : ["microphone"] });
    await ctx.addInitScript(() => { try { sessionStorage.setItem("askodox_console", "stf_test"); } catch (e) {}
      window.LIT = []; new MutationObserver(() => { const f = document.querySelector(".mtf.on"), k = f && f.dataset.seat; if (k && LIT[LIT.length - 1] !== k) LIT.push(k); }).observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ["class"] });
      window.WAITED = []; setInterval(() => { const s = document.querySelector("#mt_state"); if (s && !s.textContent.trim()) WAITED.push(document.querySelector("#mt").className); }, 50);
      if (navigator.mediaDevices) { const ask = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices); window.STREAMS = []; navigator.mediaDevices.getUserMedia = async c => { const s = await ask(c); STREAMS.push(s); return s; }; }
      const R = window.MediaRecorder; if (R) window.MediaRecorder = class extends R { constructor(s, o) { super(s, o); window.RECORDER = o; } }; });
    const page = await ctx.newPage(); const watch = p => { p.on("pageerror", e => errors.push(String(e))); p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errors.push(m.text()); }); }; watch(page);
    how.liveTracks = () => page.evaluate(() => (window.STREAMS || []).flatMap(s => s.getTracks()).filter(t => t.readyState === "live").length);
    const T = { page, seen, ctx, watch, base, text: sel => page.locator(sel).innerText(), state: t => page.waitForFunction(x => (document.querySelector("#mt_state") || {}).textContent?.includes(x), t, { timeout: 25000 }), look: async n => { cut[n] = await page.evaluate(CUT); if (shots) await page.screenshot({ path: path.join(shots, name + "_" + n + ".png") }); } };
    let got = {}; try { await page.goto(base + (how.hash || "#meeting")); got = await act(T) || {}; } catch (e) { errors.push("RUN: " + String(e).slice(0, 700)); if (shots) await page.screenshot({ path: path.join(shots, name + "_FAILED.png") }).catch(() => {}); }
    const lit = await page.evaluate(() => window.LIT).catch(() => []), silent = await page.evaluate(() => window.WAITED.length).catch(() => -1);
    out[name] = { ...got, errors, cut, lit, silent, seen }; await ctx.close(); server.closeAllConnections(); server.close();
  }
  const START = "#mt_start", ALL = "అందరూ చెప్పారు";

  // the whole meeting, a typed question in the middle, the chart, the decision (first another way, then yes), the end
  const whole = async T => { const { page } = T, got = {}; await page.locator(START).waitFor(); await T.look("before"); got.before = await T.text("#mt"); got.guide = await page.locator("#page_guide").isVisible(); await page.click(START);
    await T.state("జయ్ మాట్లాడుతున్నారు"); await T.look("speaking"); got.now = await T.text("#mt_now"); got.above = await page.evaluate(() => { const w = document.querySelector("#mt_now .mtw").getBoundingClientRect(), d = document.querySelector(".mtdock").getBoundingClientRect(); return [Math.round(w.bottom), Math.round(innerWidth < 900 ? d.top : innerHeight)]; }); await T.state("మాధవి మాట్లాడుతున్నారు"); await page.fill("#mt_in", "ఎందుకు పెరిగింది?"); got.typing = await T.text("#mt_state"); await page.press("#mt_in", "Enter");
    await T.state("జయ్ మాట్లాడుతున్నారు"); await page.waitForTimeout(150); await T.look("chart"); got.answer = await T.text("#mt_now"); got.bars = await page.locator(".mtbar i").count(); await T.state(ALL); await page.locator("#mt_dcard").scrollIntoViewIfNeeded(); await T.look("decision");
    got.decision = await T.text("#mt_decide"); got.after = await T.text("#mt_after"); got.list = await T.text("#mt_list"); await page.click("text=సరిచెయ్యి"); await page.locator("#mt_dw").waitFor(); await T.look("change"); await page.fill("#mt_dw", "రేపు ఉదయం మాట్లాడదాం"); await page.locator("#mt_dcard >> text=పంపు").click();
    await page.waitForFunction(() => document.querySelector("#mt_dmsg")?.textContent.includes("మార్చాం")); got.changed = await T.text("#mt_dcard"); await page.locator("#mt_dcard >> text=అవును").first().click(); await page.locator("#mt_dcard >> text=దాని పేజీ తెరవండి").waitFor(); got.yes = await T.text("#mt_dcard"); await page.click("#mt_yes"); await page.locator("#mt_after .mtready").waitFor(); got.agreed = await T.text("#mt_after"); await T.look("agreed"); got.stays = await page.evaluate(() => location.hash);
    await page.click("#mt_end"); await T.state("మీటింగ్ అయిపోయింది"); await page.waitForFunction(() => document.querySelector("#mt_cost")?.textContent.includes("₹6")); got.cost = await T.text("#mt_cost"); await T.look("end"); await page.locator("#mt_after >> text=దాని పేజీ తెరవండి").click(); await page.waitForTimeout(100); got.opened = await page.evaluate(() => location.hash); return got; };
  run("phone", {}, whole); run("small", {}, whole, { width: 360, height: 620 }); run("wide", {}, whole, { width: 1200, height: 860 });

  // no voice today: the words stand long enough to read and it goes to its end
  run("refused", { refuse: "day_limit", lines: [0, 1, 6] }, async T => { const { page } = T, t0 = Date.now(); await page.click(START); await T.state("పరిమితి"); const why = await T.text("#mt_state"); await T.state(ALL); return { why, ms: Date.now() - t0 }; });
  run("one_voice_missing", { refuse: "no_voice", lines: [1, 2] }, async T => { await T.page.click(START); await T.state("జయ్ చెప్పింది కింద చదవండి"); await T.state(ALL); });
  run("voice_off", { voiceOff: true, lines: [1], noDecision: true, noFaces: true }, async T => { await T.page.click(START); await T.state("వాయిస్ ఇప్పుడు ఆఫ్"); await T.state(ALL); return { decision: await T.text("#mt_decide"), letter: await T.page.locator(".mtpic").first().innerText() }; });

  // the microphone: he speaks, is quiet for two seconds, it goes by itself; the tracks are closed before anything is sent
  run("mic", { voiceSeconds: 3 }, async T => { const { page } = T; await page.click(START); await T.state("విక్రమ్ మాట్లాడుతున్నారు"); await page.click("#mt_mic"); await T.state("వింటున్నాం"); await page.waitForTimeout(300); await T.look("listening");
    const label = await T.text("#mt_mic"), quiet = await page.evaluate(() => MT.audio.paused); await T.state("జయ్ మాట్లాడుతున్నారు"); const recorder = await page.evaluate(() => RECORDER); return { label, quiet, recorder, answer: await T.text("#mt_now"), tracks: await page.evaluate(() => STREAMS.flatMap(s => s.getTracks()).filter(t => t.readyState === "live").length) }; });
  run("mic_short", {}, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_mic"); await T.state("వింటున్నాం"); await page.click("#mt_mic"); await T.state("వినిపించలేదు"); const said = await T.text("#mt_state"); await page.click("text=మీటింగ్ కొనసాగించు"); await T.state("మాట్లాడుతున్నారు"); return { said }; });
  run("mic_hold", {}, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); const b = await page.locator("#mt_mic").boundingBox(); await page.mouse.move(b.x + 40, b.y + 20); await page.mouse.down(); await T.state("వింటున్నాం"); await page.waitForTimeout(900); await page.mouse.up(); await T.state("జయ్"); await page.waitForTimeout(100); });
  run("mic_nothing", { hearNothing: true }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_mic"); await T.state("వింటున్నాం"); await page.waitForTimeout(700); await page.click("#mt_mic"); await T.state("వినిపించలేదు"); });
  run("mic_refused", {}, async T => { const { page } = T; await page.evaluate(() => { navigator.permissions.query = async () => ({ state: "prompt" }); navigator.mediaDevices.getUserMedia = async () => { throw new DOMException("no", "NotAllowedError"); }; }); await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_mic"); await T.state("Allow నొక్కండి"); await T.state("అనుమతి రాలేదు"); });
  run("mic_decision", { lines: [1, 6] }, async T => { const { page } = T; await page.click(START); await T.state(ALL); await page.click("text=సరిచెయ్యి"); await page.click("#mt_dmic"); await page.waitForFunction(() => document.querySelector("#mt_dw")?.value); return { box: await page.inputValue("#mt_dw") }; });

  // away = it waits in the middle of the word; back = it goes on from there
  const hide = on => T => T.page.evaluate(h => { Object.defineProperty(document, "hidden", { value: h, configurable: true }); document.dispatchEvent(new Event("visibilitychange")); }, on);
  run("away", { voiceSeconds: 1.5, lines: [1, 2] }, async T => { const { page } = T; await page.click(START); await T.state("జయ్ మాట్లాడుతున్నారు"); await page.waitForTimeout(500); await hide(true)(T); await T.state("ఆగింది"); const at = await page.evaluate(() => [MT.audio.paused, MT.audio.currentTime]); await page.waitForTimeout(400); await hide(false)(T); await T.look("paused");
    await page.click("text=కొనసాగించు"); await page.waitForTimeout(200); const then = await page.evaluate(() => [MT.audio.paused, MT.audio.currentTime]); await T.state(ALL); return { at, then }; });
  run("other_page", { voiceSeconds: 1.5, lines: [1, 2] }, async T => { const { page } = T; await page.click(START); await T.state("జయ్ మాట్లాడుతున్నారు"); await page.evaluate(() => go("today")); await page.waitForTimeout(200); const quiet = await page.evaluate(() => [MT.audio.paused, document.body.className]); await page.evaluate(() => go("meeting")); await T.state("ఆగింది"); await page.click("text=కొనసాగించు"); await T.state(ALL); return { quiet }; });
  run("second_tab", { voiceSeconds: 2, lines: [1, 2] }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); const two = await T.ctx.newPage(); T.watch(two); await two.goto(T.base + "#meeting"); await two.click(START); await T.state("ఇంకో tab"); await two.waitForFunction(() => document.querySelector("#mt_state").textContent.includes("మాట్లాడుతున్నారు")); return { first: await page.evaluate(() => MT.audio.paused) }; });

  // his tap on the home card is the start itself
  run("home", { hash: "#home", lines: [0, 6] }, async T => { const { page } = T; await page.locator("#mt_home").waitFor(); const card = await T.text("#mt_home"); await page.waitForTimeout(300); await T.look("card"); await page.click("#mt_home"); await T.state("మాట్లాడుతున్నారు"); return { card }; });
  run("face", { quiet: "care" }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click('[data-seat="shops"]'); const label = await T.text("#mt_mic"); await page.fill("#mt_in", "ఎవరు ఆగారు?"); await page.click("text=పంపు"); await T.state("మాధవి మాట్లాడుతున్నారు"); return { label, dim: await page.locator('[data-seat="care"]').getAttribute("class") }; });
  run("ready", {}, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_q >> text=ఏ షాపులు ఆగాయి?"); await T.state("చూస్తున్నాం"); await T.state("జయ్ మాట్లాడుతున్నారు"); return { left: await page.locator("#mt_q button").count() }; });
  run("which", { which: true, lines: [1, 6] }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.fill("#mt_in", "లక్ష్మి ఎలా ఉంది?"); await page.press("#mt_in", "Enter"); await page.locator(".mtwhich button").first().waitFor(); await T.look("which"); await page.click("text=లక్ష్మి చికెన్"); await T.state("మాట్లాడుతున్నారు"); await T.state(ALL); });
  run("reports", { reports: true, voiceSeconds: 1.5 }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); const offer = await T.text("#mt_offer"); await page.locator("#mt_offer").scrollIntoViewIfNeeded(); await T.look("offer"); await page.click("#mt_offer >> text=అవును"); await page.waitForFunction(() => document.querySelector("#mt_offer").textContent.includes("తయారవుతున్నాయి"));
    await page.waitForFunction(() => document.querySelector("#mt_offer").textContent.includes("రిపోర్టులు వచ్చాయి"), null, { timeout: 15000 }); await page.click("#mt_offer >> text=అవును"); await page.waitForTimeout(400); return { offer }; });

  // the reports did not come, or there is nothing new: he is told so, and never "start again"
  run("reports_failed", { reports: true, lines: [0, 1, 6], stateAs: { state: "offer", offer_text: "AI ఇప్పుడు జవాబు ఇవ్వలేదు. మళ్ళీ ప్రయత్నిద్దామా?" } }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_offer >> text=అవును"); await page.waitForFunction(() => document.querySelector("#mt_offer").textContent.includes("మళ్ళీ ప్రయత్నిద్దామా"), null, { timeout: 9000 }); const offer = await T.text("#mt_offer");
    await page.click("#mt_offer >> text=అవును"); await page.waitForFunction(() => document.querySelector("#mt_offer").textContent.includes("రిపోర్టులు వచ్చాయి"), null, { timeout: 15000 }); return { offer }; });
  run("reports_nothing", { reports: true, lines: [0, 1, 6], stateAs: { state: "nothing", text: "కొత్తగా చెప్పేది ఏమీ లేదు. డబ్బు ఏమీ ఖర్చు కాలేదు." } }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_offer >> text=అవును"); await page.waitForFunction(() => document.querySelector("#mt_offer").textContent.includes("ఏమీ లేదు"), null, { timeout: 9000 }); return { offer: await T.text("#mt_offer"), buttons: await page.locator("#mt_offer button").count() }; });
  run("offer_last", { reports: true, noDecision: true, lines: [0, 1, 6], last: "ఇంకా నిర్ణయం ఏమీ లేదు. రిపోర్టులు తయారు చేస్తే చెప్పగలను." }, async T => { const { page } = T; await page.click(START); await T.state(ALL); await page.waitForTimeout(700); await T.look("end"); return { decision: await T.text("#mt_decide"), at: await page.evaluate(() => ["#mt_now", "#mt_offer", "#mt_after"].map(s => Math.round(document.querySelector(s).getBoundingClientRect().top)).concat(innerHeight)) }; });
  run("quiet_day", { noDecision: true, lines: [0, 6], last: "ఈ రోజు నిర్ణయం ఏమీ లేదు." }, async T => { const { page } = T; await page.click(START); await T.state("ఈ రోజు ఇంతే. ఏదైనా అడగండి."); await T.look("end"); return { whole: await T.text("#mt"), pill: await page.locator(".mtpill").count(), ready: await page.locator("#mt_q button").count() }; });
  run("mic_then_ready", {}, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_mic"); await T.state("వింటున్నాం"); await page.waitForTimeout(700); await page.click("#mt_q >> text=ఏ షాపులు ఆగాయి?"); await T.state("జయ్ మాట్లాడుతున్నారు"); await page.waitForTimeout(2600); return { rec: await page.evaluate(() => [!!MT.rec, STREAMS.flatMap(s => s.getTracks()).filter(t => t.readyState === "live").length]) }; });
  run("two_questions", { askMs: 1500, lines: [1, 6] }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.fill("#mt_in", "మొదటిది?"); await page.press("#mt_in", "Enter"); await T.state("చూస్తున్నాం"); const off = await page.locator("#mt_q button:disabled").count(), all = await page.locator("#mt_q button").count(); await page.fill("#mt_in", "రెండోది?"); await page.press("#mt_in", "Enter"); await page.waitForTimeout(300); const said = await T.text("#mt_state");
    await T.state("జయ్ మాట్లాడుతున్నారు"); await T.state("చూస్తున్నాం"); await T.state(ALL); return { off, all, said }; });
  run("face_after_the_end", { lines: [1, 6] }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.click("#mt_end"); await T.state("మీటింగ్ అయిపోయింది"); await page.click('[data-seat="shops"]'); const said = await T.text("#mt_state"); await page.locator("#mt_state button").click(); await T.state("మాట్లాడుతున్నారు"); return { said }; });

  run("long", { longLine: true, voiceSeconds: 2, lines: [0, 1, 6] }, async T => { const { page } = T; await page.click(START); await T.state("జయ్ మాట్లాడుతున్నారు"); await page.waitForTimeout(700); await T.look("speaking");
    return { above: await page.evaluate(() => { const w = document.querySelector("#mt_now .mtw").getBoundingClientRect(); return [Math.round(w.top), Math.round(w.bottom), Math.round(document.querySelector(".mtdock").getBoundingClientRect().top)]; }) }; }, { width: 360, height: 620 });
  run("read_only", { lines: [1, 2], unspoken: 1 }, async T => { await T.page.click(START); await T.state("జయ్ చెప్పింది కింద చదవండి"); await T.state("మాధవి మాట్లాడుతున్నారు"); await T.state(ALL); });

  // the today page answers the same way: its yes opens the page the server names
  run("today_yes", { view: "supportdesk" }, async T => { const { page } = T; await page.locator(START).waitFor(); await page.evaluate(() => { STATE.tdProposals = [{ id: "p1" }]; return tdAnswer(0, "yes"); }); return { opened: await page.evaluate(() => location.hash) }; });

  // the honest ends
  run("not_owner", { openStatus: 403, openText: "ఇది ఓనర్ మాత్రమే చెప్పగలరు." }, async T => { await T.page.click(START); await T.state("ఓనర్ మాత్రమే"); return { again: await T.text(START) }; });
  run("over", { askStatus: 404, askText: "ఈ మీటింగ్ అయిపోయింది. మళ్ళీ మొదలుపెట్టండి.", lines: [1, 2] }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.fill("#mt_in", "ఎందుకు?"); await page.press("#mt_in", "Enter"); await T.state("ఈ మీటింగ్ అయిపోయింది"); await page.locator("#mt_state button").click(); await T.state("మాట్లాడుతున్నారు"); });
  run("no_answer", { askStatus: 502, lines: [1, 2] }, async T => { const { page } = T; await page.click(START); await T.state("మాట్లాడుతున్నారు"); await page.fill("#mt_in", "ఎందుకు?"); await page.press("#mt_in", "Enter"); await T.state("ఇప్పుడు జవాబు రాలేదు"); const kept = await page.inputValue("#mt_in"); await page.click("text=మీటింగ్ కొనసాగించు"); await T.state(ALL); return { kept }; });
  await Promise.all([0, 1, 2, 3].map(async () => { while (todo.length) await play(...todo.shift()); }));
  await browser.close(); fs.writeFileSync(path.join(dir, "result.json"), JSON.stringify(out));
}
main().then(() => process.exit(0), e => { console.error(e); process.exit(1); });

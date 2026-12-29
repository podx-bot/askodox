const fs = require("fs"), http = require("http"), path = require("path");
const { chromium, AT_HOME, phoneLetters } = require("../../backend/tests/tools/browser_kit.cjs");
const dir = path.resolve(process.argv[2]), data = JSON.parse(fs.readFileSync(dir + "/data.json", "utf8")), log = [];
const server = http.createServer((q, s) => { const u = new URL(q.url, "http://x"), p = u.pathname, j = d => { s.writeHead(200, { "Content-Type": "application/json" }); s.end(JSON.stringify(d)); };
  if (p === "/admin/console") { s.writeHead(200, { "Content-Type": "text/html; charset=utf-8" }); return s.end(fs.readFileSync(dir + "/page.html")); }
  const at = p.replace("/admin/cc/", "");
  if (at === "me") return j({ id: "o", name: "Owner", role: "super_admin", permissions: ["finance:view", "finance:manage", "analytics:view", "overview:view"] });
  if (at === "platform/schema") return j({ resources: [] });
  if (at === "cost-report") return j(u.searchParams.get("month") ? data.month : u.searchParams.get("day") ? data.empty : data.day);
  if (at === "join-report") return j(data.join);
  j({}); });
server.listen(0, "127.0.0.1", async () => { const base = "http://127.0.0.1:" + server.address().port + "/admin/console";
  const b = await chromium.launch({ env: phoneLetters(dir), args: AT_HOME });
  for (const [dev, w, h, dark] of [["phone", 390, 800, 0], ["desk", 1280, 860, 0], ["dark", 390, 800, 1]]) for (const [name, hash, act] of [["cost_day", "#costbook"], ["cost_month", "#costbook", "costPick('month','2027-02')"], ["cost_before", "#costbook", "costPick('day','2026-12-20')"], ["joined", "#joined"]]) {
    const c = await b.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: w < 700 ? 2 : 1, colorScheme: dark ? "dark" : "light" }); await c.addInitScript(() => { try { sessionStorage.setItem("askodox_console", "stf_test"); } catch (e) {} });
    const p = await c.newPage(); p.on("pageerror", e => log.push(dev + " " + name + " " + e)); p.on("console", m => m.type() === "error" && log.push(dev + " " + name + " " + m.text()));
    await p.goto(base + hash); await p.waitForTimeout(700); if (act) { await p.evaluate(act); await p.waitForTimeout(400); } await p.evaluate(() => { const u = document.querySelectorAll('.uc')[19]; if (u) u.click(); });
    await p.evaluate(() => { const b = document.createElement("div"); b.textContent = "ఉదాహరణ అంకెలు, నిజమైనవి కావు"; b.style.cssText = "background:#C77700;color:#fff;text-align:center;font-weight:800;font-size:17px;padding:8px;border-radius:12px;margin:0 0 12px"; document.querySelector("#page").prepend(b); }); const wide = await p.evaluate(() => [document.documentElement.scrollWidth, innerWidth]); if (wide[0] > wide[1] + 1) log.push(dev + " " + name + " page is " + wide);
    await p.screenshot({ path: `${dir}/${dev}_${name}.png`, fullPage: true }); await c.close(); }
  await b.close(); fs.writeFileSync(dir + "/log.txt", log.join("\n") || "no errors"); server.close(); });

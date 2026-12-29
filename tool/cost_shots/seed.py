"""Demo numbers for the pictures of the two pages. Nothing real in it."""
import json, os, random, sqlite3, sys
from datetime import datetime, timedelta, timezone
sys.path.insert(0, "backend")
from app.services import ai_usage_meter as meter, company_today, cost_report, join_report, online_plans
from app.services.usage_report import UsageReport
from app.services.ai_credits import DEFAULT_SETTINGS
from app.api.routes import admin_console

random.seed(4)
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
db = os.path.join(out, "demo.db")
NOW = datetime(2027, 2, 24, 15, 40, tzinfo=timezone.utc)
UsageReport(db)
c = sqlite3.connect(db); online_plans.ensure_schema(c); meter._schema(c); c.execute(company_today.SCHEMA)
for t in ("pos_businesses (id TEXT, owner_user_id TEXT, name TEXT, address TEXT, created_at TEXT)", "auth_accounts (phone_key TEXT, user_id TEXT, created_at TEXT, last_sign_in_at TEXT, sign_ins INTEGER DEFAULT 1)",
          "account_deletions (user_id TEXT, deleted_at INTEGER)", "pf_events (event TEXT, at TEXT, detail_json TEXT)", "shop_link_counts (business_id TEXT, day TEXT, kind TEXT, n INTEGER)",
          "growth_referrals (status TEXT, registered_user_id TEXT, updated_at TEXT)", "staff_call_shops (outcome TEXT, outcome_at TEXT)", "growth_api_usage (day TEXT, provider TEXT, calls INTEGER)",
          "pos_products (business_id TEXT)", "pos_invoices (business_id TEXT)", "pos_desk_orders (business_id TEXT, customer_user TEXT, stage TEXT)", "shop_activity_days (business_id TEXT, day TEXT)"):
    c.execute("CREATE TABLE IF NOT EXISTS " + t)
shape = [1, 0, 0, 0, 1, 3, 6, 9, 11, 13, 14, 12, 9, 7, 6, 7, 9, 13, 17, 19, 16, 11, 7, 3]
unit = {"chat": 9, "reasoning": 60, "voice_out": 26, "voice_in": 3, "photo": 14, "picture": 420, "web_search": 10}
often = {"chat": 10, "reasoning": 1, "voice_out": 8, "voice_in": 6, "photo": 3, "picture": .25, "web_search": 1.5}
towns = ["ఉయ్యూరు"] * 9 + ["విజయవాడ"] * 14 + ["గుడివాడ"] * 5 + ["గుంటూరు"] * 2 + [""] * 2
start = datetime(2026, 12, 29, tzinfo=timezone.utc)
for i, town in enumerate(towns):
    at = (start + timedelta(days=random.randint(0, 56), hours=5)).isoformat()
    c.execute("INSERT INTO pos_businesses VALUES(?,?,?,?,?)", (f"b{i}", f"app-phone-90000000{i:02d}", "demo", town, at))
    if random.random() < .8:
        c.execute("INSERT INTO pos_products VALUES(?)", (f"b{i}",))
        if random.random() < .75:
            c.execute("INSERT INTO pos_invoices VALUES(?)", (f"b{i}",))
            for n in range(random.choice([0, 0, 3, 12, 40, 130, 320])):
                c.execute("INSERT INTO online_orders(order_id, business_id, kind, counted_at, day) VALUES(?,?,?,?,?)", (f"o{i}-{n}", f"b{i}", "pickup", "x", "2027-02-1" + str(n % 10)))
            for n in range(random.randint(1, 6)): c.execute("INSERT INTO shop_activity_days VALUES(?,?)", (f"b{i}", str(n)))
for i in range(len(towns)):
    at = c.execute("SELECT created_at FROM pos_businesses WHERE id = ?", (f"b{i}",)).fetchone()[0][:10]
    for k in range(random.choice([0, 1, 3, 10])):
        day = (datetime.fromisoformat(at) + timedelta(days=random.randint(1, 25))).date().isoformat()
        for area in ("bills", "items", "orders"): c.execute("INSERT OR IGNORE INTO usage_days VALUES(?,?,?,?,?,?)", (day, f"app-phone-90000000{i:02d}", f"b{i}", "business", area, random.randint(1, 9)))
people = []
for i in range(260):
    d = random.triangular(0, 57, 50); at = start + timedelta(days=d)
    if at > NOW: continue
    u = f"app-phone-80000{i:05d}"; people.append(u)
    c.execute("INSERT INTO auth_accounts(phone_key, user_id, created_at, last_sign_in_at) VALUES(?,?,?,?)", (u[-10:], u, at.isoformat(), at.isoformat()))
    for k in range(random.choice([1, 1, 2, 4, 9])):
        day = (at + timedelta(days=random.randint(0, 25) if k else 0))
        if day > NOW: continue
        for area in random.sample(["chat", "shopping", "mic", "rides", "photos", "shop_talk", "recharge", "home", "works"], 3):
            c.execute("INSERT OR IGNORE INTO usage_days VALUES(?,?,?,?,?,?)", (day.date().isoformat(), u, "", "own", area, random.randint(1, 6)))
    if random.random() < .3: c.execute("INSERT INTO pos_desk_orders VALUES('b1',?,?)", (u, random.choice(["done", "new"])))
    if random.random() < .15: c.execute("INSERT INTO growth_referrals VALUES('REGISTERED',?,?)", (u, at.isoformat()))
    for o in ["code_sent"] + (["signed_in"] if random.random() < .85 else [random.choice(["failed"])]):
        c.execute("INSERT INTO pf_events VALUES('signin_trace',?,?)", (at.isoformat(), json.dumps({"outcome": o})))
for d in range(58):
    day = (start + timedelta(days=d)).date().isoformat(); grow = .4 + d / 60
    for place, share in (("own", 1), ("shopchat", .3), ("shop", .5), ("customer", .7), ("join", .08), ("none", .12)):
        for work, n in often.items():
            for h, s in enumerate(shape):
                uses = int(n * s * grow * share * random.uniform(.2, .5))
                if not uses or day == NOW.date().isoformat() and h > 21: continue
                paise = uses * unit[work] * random.uniform(.8, 1.2)
                c.execute("INSERT INTO ai_cost_hours VALUES(?,?,?,?,?,?,?)", (day, h, place, work, uses, uses, paise))
                who = "" if place == "none" else random.choice([f"b{i}" for i in range(len(towns))] if place in ("shop", "customer") else people)
                c.execute("INSERT INTO ai_cost_days VALUES(?,?,?,?,?,?,?) ON CONFLICT DO UPDATE SET uses = uses + excluded.uses, cost_paise = cost_paise + excluded.cost_paise", (day, place, who, work, uses, uses, paise))
    c.execute("INSERT INTO shop_link_counts VALUES('b1',?,'install',?)", (day, random.randint(0, 4))); c.execute("INSERT INTO growth_api_usage VALUES(?,'google_places',?)", (day, random.randint(20, 90)))
    for n in range(6):
        c.execute("INSERT INTO ai_talk_costs(talk_id, kind, business_id, order_id, day, turns, chat_paise, voice_out_paise) VALUES(?,?,?,?,?,?,?,?)", (f"t{d}-{n}", "counter", "b1", f"o{d}-{n}" if n < 3 else "", day, 5, 90, 210))
for _ in range(7): c.execute("INSERT INTO staff_call_shops VALUES('joined','2027-02-20T05:00:00+00:00')")
c.execute("INSERT INTO company_month_bills VALUES('2027-02','server',180000,'x','x')"); c.commit(); c.close()
from app.services.app_counts import AppCounts
counts = AppCounts(db)
for name, n in (("vuyyuru", 46), ("vijayawada", 38), ("gudivada", 21), ("guntur", 14), ("hyderabad", 11), ("machilipatnam", 9), ("andhra pradesh", 12), ("telangana", 4), ("tenali", 2), ("other", 5)):
    for _ in range(n): counts.town(name, now=NOW)
    for _ in range(n // 2): counts.town(name, now=NOW - timedelta(days=30))
for way, n in (("play", 61), ("shop_link", 34), ("ad", 12), ("product_page", 6), ("partner_invite", 3), ("unknown", 4)):
    for _ in range(n): counts.installed(way, now=NOW - timedelta(days=random.randint(0, 25)))
rates = DEFAULT_SETTINGS["rates_paise"]
data = {"day": cost_report.report(db, rates, now=NOW), "month": cost_report.report(db, rates, month="2027-02", now=NOW), "join": join_report.report(db, days=30, now=NOW),
        "empty": cost_report.report(db, rates, day="2026-12-20", now=NOW)}
json.dump(data, open(os.path.join(out, "data.json"), "w"), ensure_ascii=False)
open(os.path.join(out, "page.html"), "w").write(admin_console.PAGE)

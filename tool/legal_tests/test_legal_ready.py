"""The law and Play Store check must SEE each fault, not only be green today (owner 2027-01-01).

    python3 -m unittest discover -s tool/legal_tests
"""
import copy
import json
import sys
import unittest
import zipfile
from datetime import date, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tool"))
import legal_ready as law  # noqa: E402

DAY = date(2027, 1, 2)


class LegalReady(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pages = law.site(ROOT)
        cls.reg = json.loads((ROOT / "docs/legal/register.json").read_text(encoding="utf-8"))

    def red(self, pages=None, reg=None, **more):
        more.setdefault("today", max(DAY, date.today()))
        return [(r["check"], r["text"]) for r in law.check(ROOT, register=reg or self.reg, built=pages or self.pages, **more).red]

    def with_page(self, name, old, new):
        self.assertIn(old, self.pages[name])
        return {**self.pages, name: self.pages[name].replace(old, new, 1)}

    def without(self, *path):
        reg = copy.deepcopy(self.reg)
        at = reg
        for step in path[:-1]:
            at = at[step]
        at.remove(path[-1]) if isinstance(at, list) else at.pop(path[-1])
        return reg

    def saw(self, number, found):
        self.assertIn(number, [n for n, _ in found], found)

    def test_today_nothing_is_wrong(self):
        self.assertEqual(self.red(), [])

    def test_changed_policy_words_ask_for_a_new_date(self):
        found = self.red(self.with_page("/privacy", "We don't sell your personal information", "We may sell your personal information"))
        self.assertTrue(any("policies_effective_date" in t for _, t in found), found)

    def test_a_page_that_went_away(self):
        self.saw(5, self.red({k: v for k, v in self.pages.items() if k != "/refunds"}))

    def test_trackers_outside_files_pictures_boxes_buttons_and_forms(self):
        for number, extra in ((8, "<script>gtag('config')</script>"), (9, '<iframe src="https://x.example/a"></iframe>'), (11, '<img src="/a.png">'),
                              (13, '<input name="age">'), (14, "<button>Click here</button>"), (6, "<form><button>Send it now</button></form>"),
                              (15, "<p>Trusted by 10,000 shops</p>"), (16, "<p>The world's first AI shop</p>")):
            with self.subTest(number=number):
                self.saw(number, self.red(self.with_page("/about", "</main>", extra + "</main>")))

    def test_what_the_app_takes_must_be_in_the_policy(self):
        self.saw(7, self.red(self.with_page("/privacy", "never used to find where you are", "")))
        self.saw(9, self.red({**self.pages, "/privacy": self.pages["/privacy"].replace("Sarvam", "")}))

    def test_anything_new_is_seen(self):
        self.saw(7, self.red(reg=self.without("permissions", "CAMERA")))
        self.saw(9, self.red(reg=self.without("services", "api.openai.com")))
        self.saw(20, self.red(reg=self.without("packages", "policy", "geolocator")))
        self.saw(4, self.red(reg=self.without("cookies", "pos_print.py")))
        self.saw(18, self.red(reg=self.without("pictures", "assets/brand")))

    def test_an_opened_door_stops_the_file_for_play(self):
        reg = copy.deepcopy(self.reg)
        reg["doors"][0]["today"] = "^SHOWN = True"
        self.assertTrue(any("no subscription" in t for _, t in self.red(reg=reg)))

    def test_the_finished_file_is_read(self):
        with TemporaryDirectory() as box:
            for inside, number in ((b"\n(android.permission.CAMERA(", None), (b"\n(android.permission.SYSTEM_ALERT_WINDOW(", 20), (b"\n(android.permission.READ_CONTACTS(", 7)):
                path = Path(box) / "x.aab"
                with zipfile.ZipFile(path, "w") as out:
                    out.writestr("base/manifest/AndroidManifest.xml", inside)
                found = self.red(bundle=path)
                self.saw(number, found) if number else self.assertEqual(found, [])

    def test_the_laws_are_read_again_but_never_stop_a_build(self):
        late = date.fromisoformat(self.reg["laws_read_on"]) + timedelta(days=self.reg["laws_every_days"] + 1)
        found = law.check(ROOT, register=self.reg, built=self.pages, nightly=True, today=late)
        self.assertTrue(any(r["level"] == "look" and "last read" in r["text"] for r in found.rows))
        self.assertEqual(found.red, [])


if __name__ == "__main__":
    unittest.main()

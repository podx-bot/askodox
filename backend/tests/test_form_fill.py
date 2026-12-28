from app.services.form_fill import fill

FIELDS = [
    {"key": "name", "label": "Customer name", "kind": "text"},
    {"key": "phone", "label": "Phone", "kind": "phone"},
    {"key": "advance", "label": "Advance", "kind": "number"},
    {"key": "method", "label": "Method", "kind": "choice", "options": ["cash", "upi", "card"]},
]


def test_model_answer_is_checked_against_each_box():
    answer = '{"name": "Rama", "phone": "81256 56812", "advance": "₹9,000", "method": "UPI", "ghost": "x"}'
    out = fill(FIELDS, "Rama 8125656812 advance 9000 upi", phrase=lambda p: "Sure: " + answer)
    assert out["values"] == {"name": "Rama", "phone": "8125656812", "advance": "9000", "method": "upi"} and out["used_ai"]


def test_bad_values_are_dropped_and_nothing_is_invented():
    out = fill(FIELDS, "hello", phrase=lambda p: '{"phone": "12345", "method": "bitcoin", "advance": "lots"}')
    assert out["values"] == {}


def test_rules_work_without_a_model():
    out = fill(FIELDS, "ఫోన్ 8125656812 అడ్వాన్స్ 9000")
    assert out["values"] == {"phone": "8125656812", "advance": "9000"} and not out["used_ai"]
    assert fill([FIELDS[0]], "Rama Krishna")["values"] == {"name": "Rama Krishna"}


def test_model_failure_falls_back_to_rules():
    def boom(prompt):
        raise RuntimeError("down")
    assert fill(FIELDS, "9000", phrase=boom)["values"] == {"advance": "9000"}


def test_a_question_is_never_put_into_a_box():
    """Owner 2026-12-07 phone video: the page question went into the page's search box."""
    from app.services import form_fill

    said = "ఈ పేజీ దేనికి సంబంధించింది? నా బుకింగ్స్ అంటే ఏంటి?"
    prompts = []

    def copier(prompt):
        prompts.append(prompt)
        return '{"search": "ఈ పేజీ దేనికి సంబంధించింది? నా బుకింగ్స్ అంటే ఏంటి?"}'

    out = form_fill.fill([{"key": "search", "label": "ఏ పేజీ కావాలి? ఇక్కడ వెతకండి", "kind": "text"}], said, phrase=copier)
    assert out["values"] == {}
    assert "question is never a value" in prompts[0]
    ok = form_fill.fill([{"key": "name", "label": "Name", "kind": "text"}], "name Sujatha",
                        phrase=lambda p: '{"name": "Sujatha"}')
    assert ok["values"] == {"name": "Sujatha"}


def test_route_accepts_every_box_kind_the_app_sends():
    """Owner phone 2026-12-09: a 'place' box got a raw 422 pattern error in the eye line."""
    from app.api.routes.pos_frontdesk import FillFieldIn

    for kind in ("place", "time", "money", "count", "search", "text", "phone"):
        assert FillFieldIn(key="k", label="ఎక్కడ", kind=kind).kind == kind
    from app.services import form_fill
    cleaned = form_fill._clean_fields([{"key": "k", "label": "ఎక్కడ", "kind": "place"}])
    assert cleaned[0]["kind"] == "text"


def test_a_plain_address_box_is_never_explained_as_the_shops():
    """Owner phone 2026-12-24: he has a shop, and a buyer's delivery box said "tell your shop's address"."""
    boxes = [{"key": "a", "label": "అడ్రస్", "kind": "text"}, {"key": "s", "label": "షాప్ అడ్రస్", "kind": "text"}]
    said = '{"intent": "fill_for_me", "values": {}, "hints": {"a": "మీ షాప్ అడ్రస్ రాయండి", "s": "మీ షాప్ అడ్రస్ రాయండి"}}'
    assert fill(boxes, "", want="fill", phrase=lambda p: said)["hints"] == {"s": "మీ షాప్ అడ్రస్ రాయండి"}

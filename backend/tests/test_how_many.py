from app.services.how_many import how_many


def test_one_is_one():
    assert how_many(1, "బిల్లు", "బిల్లులు") == "1 బిల్లు"
    assert how_many("1", "బిల్లు", "బిల్లులు") == "1 బిల్లు"
    assert how_many(0, "బిల్లు", "బిల్లులు") == "0 బిల్లులు"
    assert how_many(3, "బిల్లు", "బిల్లులు") == "3 బిల్లులు"

"""A number with its word, the way people say it in Telugu: "1 బిల్లు", "2 బిల్లులు" (never "1 బిల్లులు")."""


def how_many(n, one: str, many: str) -> str:
    return f"1 {one}" if str(n) == "1" else f"{n} {many}"

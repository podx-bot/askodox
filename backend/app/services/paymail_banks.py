"""Indian banks and payment apps whose alert e-mails ASKODOX payment mail may count as money (owner 2026-12-08).

DATA, not code: one row per bank / app. ``domains`` = the organisational mail domains the bank signs its alert
mail with (DKIM ``d=``); ``sms`` = the 6-letter sender codes of its SMS (``AX-HDFCBK-S`` -> ``HDFCBK``), used by the
app to find the person's banks from their own payment history. Owner rule "etc. = all": every bank, not only ICICI /
HDFC. On top of the list, every ``*.bank.in`` domain (the RBI-only registry run by IDRBT, banks move there from
Oct 2025) counts as a bank. ``*.fin.in`` (NBFCs, loan apps) and UPI apps are NOT money sources: a "loan credited" or
an app's receipt is not the bank's word (rule 18: receipts read the wrong way round). Staff can add more
domains without an app build (setting ``paymail.extra_domains``, comma separated).

"""
from __future__ import annotations

from typing import Dict, Iterable, List, Optional

BANKS: List[Dict[str, object]] = [
    # Public sector
    {"id": "sbi", "name": "SBI", "domains": ["sbi.co.in", "onlinesbi.sbi", "sbi.bank.in", "alerts.sbi.co.in"],
     "sms": ["SBIINB", "SBIBNK", "ATMSBI", "SBIUPI", "CBSSBI", "SBIPSG", "SBMSMS"]},
    {"id": "pnb", "name": "Punjab National Bank", "domains": ["pnb.co.in", "pnbindia.in", "pnb.bank.in"], "sms": ["PNBSMS", "PUNBNK"]},
    {"id": "bob", "name": "Bank of Baroda", "domains": ["bankofbaroda.com", "bankofbaroda.co.in", "bankofbaroda.in", "bankofbaroda.bank.in"],
     "sms": ["BOBTXN", "BOBSMS", "BARODA"]},
    {"id": "canara", "name": "Canara Bank", "domains": ["canarabank.com", "canarabank.in", "canarabank.bank.in"], "sms": ["CANBNK", "CNRBNK"]},
    {"id": "union", "name": "Union Bank of India", "domains": ["unionbankofindia.co.in", "unionbankofindia.bank.in"], "sms": ["UBOIIN", "UNIONB"]},
    {"id": "boi", "name": "Bank of India", "domains": ["bankofindia.co.in", "bankofindia.bank.in"], "sms": ["BOIIND", "BOISMS"]},
    {"id": "indian", "name": "Indian Bank", "domains": ["indianbank.in", "indianbank.co.in", "indianbank.bank.in"], "sms": ["INDBNK", "INDIAN"]},
    {"id": "central", "name": "Central Bank of India", "domains": ["centralbankofindia.co.in", "centralbank.bank.in"], "sms": ["CBOI", "CENTBK"]},
    {"id": "iob", "name": "Indian Overseas Bank", "domains": ["iob.in", "iob.bank.in"], "sms": ["IOBCHN", "IOBBNK"]},
    {"id": "uco", "name": "UCO Bank", "domains": ["ucobank.com", "ucobank.co.in", "uco.bank.in"], "sms": ["UCOBNK"]},
    {"id": "mahabank", "name": "Bank of Maharashtra", "domains": ["bankofmaharashtra.in", "mahabank.co.in", "mahabank.bank.in"], "sms": ["MAHABK"]},
    {"id": "psb", "name": "Punjab & Sind Bank", "domains": ["psbindia.com", "psb.co.in", "psb.bank.in"], "sms": ["PSBANK"]},
    # Private sector
    {"id": "hdfc", "name": "HDFC Bank", "domains": ["hdfcbank.net", "hdfcbank.com", "hdfcbank.bank.in"], "sms": ["HDFCBK", "HDFCBN"]},
    {"id": "icici", "name": "ICICI Bank", "domains": ["icicibank.com", "icicibank.co.in", "icici.bank.in"], "sms": ["ICICIB", "ICICIT"]},
    {"id": "axis", "name": "Axis Bank", "domains": ["axisbank.com", "axisbank.co.in", "axis.bank.in"], "sms": ["AXISBK", "AXISMR"]},
    {"id": "kotak", "name": "Kotak Mahindra Bank", "domains": ["kotak.com", "kotakbank.com", "kotak.bank.in"], "sms": ["KOTAKB", "KMBLNK"]},
    {"id": "yes", "name": "Yes Bank", "domains": ["yesbank.in", "yes.bank.in"], "sms": ["YESBNK", "YESBKL"]},
    {"id": "indusind", "name": "IndusInd Bank", "domains": ["indusind.com", "indusind.bank.in"], "sms": ["INDUSB", "INDUSL"]},
    {"id": "idfc", "name": "IDFC FIRST Bank", "domains": ["idfcfirstbank.com", "idfcbank.com", "idfcfirst.bank.in"], "sms": ["IDFCFB", "IDFCBK"]},
    {"id": "idbi", "name": "IDBI Bank", "domains": ["idbibank.com", "idbibank.co.in", "idbi.bank.in"], "sms": ["IDBIBK"]},
    {"id": "rbl", "name": "RBL Bank", "domains": ["rblbank.com", "rbl.bank.in"], "sms": ["RBLBNK"]},
    {"id": "federal", "name": "Federal Bank", "domains": ["federalbank.co.in", "federal.bank.in"], "sms": ["FEDBNK", "FEDFIB"]},
    {"id": "southindian", "name": "South Indian Bank", "domains": ["southindianbank.com", "sib.bank.in"], "sms": ["SIBSMS", "SIBANK"]},
    {"id": "kvb", "name": "Karur Vysya Bank", "domains": ["kvb.co.in", "kvbmail.com", "kvb.bank.in"], "sms": ["KVBANK", "KARURV"]},
    {"id": "tmb", "name": "Tamilnad Mercantile Bank", "domains": ["tmb.in", "tmbank.in", "tmb.bank.in"], "sms": ["TMBANK"]},
    {"id": "cub", "name": "City Union Bank", "domains": ["cityunionbank.com", "cityunionbank.in", "cub.bank.in"], "sms": ["CUBANK"]},
    {"id": "karnataka", "name": "Karnataka Bank", "domains": ["ktkbank.com", "karnatakabank.com", "karnatakabank.bank.in"], "sms": ["KBLBNK"]},
    {"id": "dcb", "name": "DCB Bank", "domains": ["dcbbank.com", "dcb.bank.in"], "sms": ["DCBBNK"]},
    {"id": "csb", "name": "CSB Bank", "domains": ["csb.co.in", "csb.bank.in"], "sms": ["CSBBNK"]},
    {"id": "dhanlaxmi", "name": "Dhanlaxmi Bank", "domains": ["dhanbank.com", "dhanbank.co.in", "dhanlaxmi.bank.in"], "sms": ["DHANBK"]},
    {"id": "jk", "name": "J&K Bank", "domains": ["jkbank.com", "jkbank.net", "jkbank.bank.in"], "sms": ["JKBANK"]},
    {"id": "bandhan", "name": "Bandhan Bank", "domains": ["bandhanbank.com", "bandhan.bank.in"], "sms": ["BDNSMS", "BANDHN"]},
    {"id": "nainital", "name": "Nainital Bank", "domains": ["nainitalbank.co.in", "nainitalbank.bank.in"], "sms": ["NTLBNK"]},
    # Small finance banks
    {"id": "au", "name": "AU Small Finance Bank", "domains": ["aubank.in", "au.bank.in"], "sms": ["AUBANK"]},
    {"id": "equitas", "name": "Equitas Small Finance Bank", "domains": ["equitasbank.com", "equitas.bank.in"], "sms": ["EQUTAS"]},
    {"id": "ujjivan", "name": "Ujjivan Small Finance Bank", "domains": ["ujjivansfb.in", "ujjivan.bank.in"], "sms": ["UJJIVN"]},
    {"id": "jana", "name": "Jana Small Finance Bank", "domains": ["janabank.com", "jana.bank.in"], "sms": ["JANABK"]},
    {"id": "esaf", "name": "ESAF Small Finance Bank", "domains": ["esafbank.com", "esaf.bank.in"], "sms": ["ESAFBK"]},
    {"id": "suryoday", "name": "Suryoday Small Finance Bank", "domains": ["suryodaybank.com", "suryoday.bank.in"], "sms": ["SURYOD"]},
    {"id": "utkarsh", "name": "Utkarsh Small Finance Bank", "domains": ["utkarsh.bank", "utkarsh.bank.in"], "sms": ["UTKSFB"]},
    {"id": "capital", "name": "Capital Small Finance Bank", "domains": ["capitalbank.co.in", "capital.bank.in"], "sms": ["CAPBNK"]},
    {"id": "shivalik", "name": "Shivalik Small Finance Bank", "domains": ["shivalikbank.com", "shivalik.bank.in"], "sms": ["SHIVLK"]},
    {"id": "unity", "name": "Unity Small Finance Bank", "domains": ["theunitybank.com", "unitybank.co.in", "unity.bank.in"], "sms": ["UNITYB"]},
    {"id": "nesfb", "name": "North East Small Finance Bank", "domains": ["nesfb.com", "nesfb.bank.in"], "sms": ["NESFBL"]},
    # Payments banks
    {"id": "airtel", "name": "Airtel Payments Bank", "domains": ["airtelbank.com", "airtel.bank.in"], "sms": ["AIRBNK", "AIRTLB"]},
    {"id": "ippb", "name": "India Post Payments Bank", "domains": ["ippbonline.com", "ippbonline.in", "ippb.bank.in"], "sms": ["IPBMSG", "IPPBNK"]},
    {"id": "jiopay", "name": "Jio Payments Bank", "domains": ["jiopaymentsbank.com", "jiopayments.bank.in"], "sms": ["JIOPBS", "JIOPAY"]},
    {"id": "fino", "name": "Fino Payments Bank", "domains": ["finobank.com", "fino.bank.in"], "sms": ["FINOBK"]},
    {"id": "nsdl", "name": "NSDL Payments Bank", "domains": ["nsdlbank.com", "nsdl.bank.in"], "sms": ["NSDLPB"]},
    {"id": "paytmbank", "name": "Paytm Payments Bank", "domains": ["paytmbank.com"], "sms": ["PAYTMB"]},
    # Foreign banks in India
    {"id": "sc", "name": "Standard Chartered Bank", "domains": ["sc.com", "standardchartered.com"], "sms": ["SCBANK", "STANCB"]},
    {"id": "hsbc", "name": "HSBC Bank", "domains": ["hsbc.co.in", "hsbc.com", "mail.hsbc.co.in"], "sms": ["HSBCIN", "HSBCBK"]},
    {"id": "dbs", "name": "DBS Bank", "domains": ["dbs.com", "digibank.in"], "sms": ["DBSBNK"]},
    {"id": "citi", "name": "Citibank", "domains": ["citi.com", "citibank.com", "citibank.co.in"], "sms": ["CITIBK"]},
    {"id": "deutsche", "name": "Deutsche Bank", "domains": ["db.com"], "sms": ["DBANK"]},
    # Regional rural / co-operative banks named often by ASKODOX users (Telugu states first)
    {"id": "apgvb", "name": "Andhra Pradesh Grameena Vikas Bank", "domains": ["apgvbank.in", "apgvb.bank.in"], "sms": ["APGVBK", "APGVBN"]},
    {"id": "apgb", "name": "Andhra Pragathi Grameena Bank", "domains": ["apgb.in", "apgb.bank.in"], "sms": ["APGBNK"]},
    {"id": "tgb", "name": "Telangana Grameena Bank", "domains": ["tgbhyd.in", "tgb.bank.in"], "sms": ["TGBANK", "TSGBNK"]},
    {"id": "saraswat", "name": "Saraswat Bank", "domains": ["saraswatbank.com", "saraswat.bank.in"], "sms": ["SARBNK"]},
    {"id": "cosmos", "name": "Cosmos Bank", "domains": ["cosmosbank.com", "cosmos.bank.in"], "sms": ["COSMOS"]},
    # Card issuers that send spend alerts (bank-owned)
    {"id": "sbicard", "name": "SBI Card", "domains": ["sbicard.com"], "sms": ["SBICRD", "SBMCRD"]},
]

# Second-level labels under which the organisational domain is three labels long.
_TWO_PART_TLDS = {"co.in", "bank.in", "fin.in", "org.in", "net.in", "gov.in", "ac.in", "firm.in", "gen.in", "ind.in",
                  "co.uk", "com.au", "com.sg"}


def org_domain(domain: str) -> str:
    """alerts.icicibank.com -> icicibank.com; x.hdfcbank.bank.in -> hdfcbank.bank.in (relaxed DMARC alignment)."""
    parts = [p for p in (domain or "").strip().strip(".").lower().split(".") if p]
    if len(parts) <= 2:
        return ".".join(parts)
    if ".".join(parts[-2:]) in _TWO_PART_TLDS:
        return ".".join(parts[-3:])
    return ".".join(parts[-2:])


def _index(extra: Iterable[str] = ()) -> Dict[str, Dict[str, object]]:
    out: Dict[str, Dict[str, object]] = {}
    for bank in BANKS:
        for d in bank["domains"]:  # type: ignore[union-attr]
            out[org_domain(str(d))] = bank
    for d in extra:
        d = d.strip().lower()
        if d and org_domain(d) not in out:
            out[org_domain(d)] = {"id": "extra:" + org_domain(d), "name": _name_from_domain(d), "domains": [d], "sms": []}
    return out


def _name_from_domain(domain: str) -> str:
    label = org_domain(domain).split(".")[0]
    return f"{label.upper()} Bank"


def bank_for(domain: str, extra: Iterable[str] = ()) -> Optional[Dict[str, object]]:
    """The bank that owns this mail domain, or None. Every *.bank.in counts (RBI-only registry)."""
    org = org_domain(domain)
    if not org:
        return None
    found = _index(extra).get(org)
    if found:
        return found
    if org.endswith(".bank.in"):
        return {"id": "bankin:" + org, "name": _name_from_domain(org), "domains": [org], "sms": []}
    return None


def is_bank(bank: Optional[Dict[str, object]]) -> bool:
    return bool(bank) and bank.get("kind", "bank") == "bank"  # type: ignore[union-attr]


def by_id(bank_id: str) -> Optional[Dict[str, object]]:
    for bank in BANKS:
        if bank["id"] == bank_id:
            return bank
    return None


def gmail_filter(bank_ids: Iterable[str]) -> str:
    """Gmail search words for a filter that forwards ONLY bank mail: from:(icicibank.com OR hdfcbank.net ... OR bank.in).
    Unknown ids are skipped; no id = every bank in the list. ``bank.in`` is always added: banks are moving their alert
    senders there, so the filter keeps working after a bank moves."""
    chosen = [b for b in (by_id(i) for i in bank_ids) if b] or [b for b in BANKS if b.get("kind", "bank") == "bank"]
    domains: List[str] = []
    for bank in chosen:
        for d in bank["domains"]:  # type: ignore[union-attr]
            org = org_domain(str(d))
            if org not in domains:
                domains.append(org)
    domains.append("bank.in")
    return "from:(" + " OR ".join(domains) + ")"


def public_list() -> List[Dict[str, object]]:
    """What the app needs: id, name, kind, SMS codes (to find the person's banks from their own history)."""
    return [{"id": b["id"], "name": b["name"], "kind": b.get("kind", "bank"), "sms": b["sms"]} for b in BANKS]

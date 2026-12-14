# Print box plan: consolidated review (2 fresh reviewers, 2026-12-14)

Reviewers read only `print_box_plan.md`, `design_draft.md` section 15, the mockups and the code. Merged findings
(B = blocker, M = major, m = minor). Every one is answered in `print_box_plan.md` section 9 (binding v2).

| # | Finding | Answer in section 9 |
|---|---|---|
| B1 | Nothing ties a confirmed payment to ONE job: the shop's Razorpay QR is `multiple_use`, no fixed amount; `record_verified` merges same-amount events and `_match_request` picks the oldest same-amount request -> a stranger's payment can print another person's Aadhaar; a typed ₹4 instead of ₹4.37 prints nothing | 9.4: one single-use fixed-amount Razorpay QR per job with notes `order_id`; webhook branch maps it to the job; box jobs never use amount matching or the paise trick |
| B2 | A failed / late confirmation is final: the webhook stores the event id before checking and answers 200 on `verify_failed` | 9.4: 5xx on `verify_failed`, id not stored; read-back poll of the job's QR while it is open; every payment ends printed or refund-asked |
| B3 | Refunds move money; the attended design says ASKODOX never refunds; balance may be 0 after settlement; `refund.*` events ignored; "refund after 30 min" reads automatic | 9.5: owner question (one tap from ASKODOX vs in the Razorpay app); until yes = owner refunds in Razorpay, ASKODOX shows id + amount and tracks `refund.processed / failed`; never automatic; customer words say the SHOP returns it; amount = the whole job |
| B4 | Not buildable: no data model, routes, app routes / keys, PR order, tests, flag, registry | 9.2, 9.3, 9.10, 9.11 |
| M5 | Test vs live: test money would print; shop's Razorpay sign-up steps missing | 9.4: test payments print only the setup test page; live needs `ASKODOX_POS_PROVIDER_LIVE_APPROVED`; setup checklist |
| M6 | Presence by scanning a live QR cannot work on a no-script web (new tab, no cookie); two QRs confuse | 9.4: the pay QR of THAT job appears only on the box screen; scanning it with a UPI app = present + pays; one start QR |
| M7 | Box phone identity / lock: no owner session on a public phone, eye bar would let customers chat as the owner, power cut leaves it dead | 9.6: device secret like camera eyes, no user session, private route, eye bar hidden, `deskLock` + PIN, boot start + keep service = native |
| M8 | Release split wrong: Path A needs native (boot, keep alive) -> new release 1.0.0+2013 from main; no new pub package for IPP | 9.10 |
| M9 | Contradictions with section 15 (e-Aadhaar password, Word files, auto print limits, payment voice, Downloads, bill actor / verification, deletion, 24 h vs shop closed, which flow) | 9.1 overrides list |
| M10 | Printing assumptions: formats (PCLm / PCL / PS), `print-color-mode` missing, `media-ready`, `print-scaling=none`, jam pages unknowable, marker levels are %, plain IPP sends Aadhaar in clear, IP changes, mDNS needs multicast | 9.7 |
| M11 | Path B (USB OTG) false as written: closed drivers, firmware upload printers, 3-bit status, server has no ghostscript | 9.8: Path B / D moved out of phase 2; later, tested models only |
| M12 | Abuse: banknotes / fake documents, no record of who printed, Razorpay object per quote, 300-page jobs | 9.9 |
| M13 | "App is easier" card misleads (sign-up, payment-voice-first, interview; referrer opens the shop not the print page) | 9.4: card after the print, referrer carries `print=1` |
| M14 | Web ID card cannot be true size without a crop | 9.7: server crops the card edges (image processing, no reading), shows the real page before paying |
| m15 | Mockups out of date (glass tile, Pi phase, layout chips, refund promise, ₹4.37) | pictures redrawn 2026-12-14 |
| m16 | Steps not yes / no / stop (card kind chips, setup) | 9.4 / 9.6 |
| m17 | Health age, heartbeat job, AI Credits, icons, privacy note for copier hard disks, password never logged, deletion wording | 9.6, 9.9 |

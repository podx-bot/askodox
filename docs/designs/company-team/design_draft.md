# The four who make the app (owner 2026-12-31)

Reel "7 AI ki company": CEO, PM, designer, developer, tester, marketer, support. We had CEO, CFO, shops, marketing, social, quality,
care. Missing: product manager, designer, developer, tester. Owner: "get these ready too."

- They are ROWS of `company_agents.ROLES` (one engine: counted facts -> one short call -> report + proposals -> yes / change / no).
- TESTER: which nightly check did not pass, which page looks broken (GitHub's public results, read every six hours by the watcher, kept in `app_checks`).
- DESIGNER: small buttons, faint letters, what the bar covers (page robot), shop items without a photo.
- PRODUCT MANAGER: what people asked us to build and how many times, which "being made" pages they described. Kind `build`.
- DEVELOPER: what the owner said yes to and is not done, what was finished this week.
- A yes on `fix` / `build` = the WORK LIST. An agent does not write code: a Claude session reads the list first and does it, then marks it
  done with a note; the owner sees both.
- In the meeting they have no chair of their own (faces and voices of their own = later, the owner's word): quality answers for tester and
  designer, the CEO for product manager and developer.
- An old result (8 days) says nothing. What was not read is said as not read, never as "all fine".

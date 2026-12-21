# Skill Engine (owner 2026-12-04)

- A missing tool is made by `skill_engine.py`, never by per-request code: recipe (ready blocks, data only) first, a
  server code tool only when blocks cannot do it, a Business Kit row for an unknown kind of business.
- The person only says yes / change / no (అవును / సరిచెయ్యి / కాదు). Nothing runs before yes. Preview lines come from `describe()` (the skill's own
  steps), never from the model's words.
- Code tools run ONLY through `skill_sandbox.run` (AST `check` + separate process + limits). Never `exec` model code
  anywhere else, never on the phone. Keep `SAFE_ATTRS` without `format` / `format_map`.
- A skill never pays, never asks for or uses an OTP / PIN, never sends a message by itself (drafts only), never has
  links or phone numbers in its texts (`_safe_text`).
- Building is free (ASKODOX pays); runs that read the web / use AI / run code take AI Credits `skill_run`.
- The judge agent publishes GENERIC copies to everyone by itself; staff can stop them in the console view `skills`.
- Browser agent (outside websites) is not built: owner said later.

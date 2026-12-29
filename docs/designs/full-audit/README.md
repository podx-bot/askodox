# Full audit (owner 2026-12-28)

"Everything has to be there, not some of it, not half of it": security, transfer, speed, space, and a server that is ready
to grow by itself when many people come. How it was done: eleven readers looked at one side each and wrote down what is wrong
with a proof; other eyes read every finding again; eight areas were repaired, each finding with a test that failed before;
a second person tried to break each area; three fresh readers then compared every finding with the code; what they still found
open was closed in a last round.

## What people feel
- **Money is right.** A due that was paid later goes down everywhere; the oldest dues are no longer left out; a cancelled bill
  leaves no wrong credit. Nothing is written twice when an answer is lost and the person taps again (`save_once.dart`,
  `said_once.py`: one id for one intention, the server answers a repeat with the first result).
- **Nobody sees what is not theirs.** Staff see what the owner ticked; a delivery person sees his own deliveries; the customer's
  code is not shown to people who only carry; a removed phone stays removed; a sign-out starts the app anew.
- **Pages come at once.** What was seen last stands there while the new one comes; an empty page says why and what to do;
  pictures come small and stay on the phone.
- **One slow thing stops nobody.** Chat, voice, photos and videos have lines of their own (`app/api/hands.py`), reading pages do not
  wait for somebody else's save, one website that does not answer holds up only its own lane of the background jobs.
- **A new version is watched.** The server looks at itself before people are let in (`start_check.py`), "After deploy" watches
  from outside and goes back, a patch goes out only from a commit with green tests and can be taken back in a minute.

## Rules that came out of it (for whoever writes the next feature)
1. A save that creates something takes `client_txn_id` and answers a repeat with the first result. In the app: `_once` /
   `AskodoxSaveOnce`, one id per intention, also after a lost answer.
2. A list never stops silently: `more: true` + a way to the older ones, and totals are of ALL rows, not of the page.
3. A page that only shows opens the database with `_connect()` / `read_conn`, never `_tx`. The guard asks every GET page while
   somebody else is saving.
4. `_require(...)` with the right the page needs. The owner's ticks count, not only the role.
5. Columns: `app/database/columns.py` `add_column`. One-time work: a few rows at a time in `tidy_up.py`, never at start-up.
6. Anything that costs money goes through `paid_guard`; a person without a sign-in has a small share.
7. Pictures, papers, files of strangers: opened only by the ways in `photo_safety.py` and the small process of
   `universal_document_service.py`.
8. Big things are files that `media_store` moves to the bucket, never rows of the main database.
9. What belongs to a person on the phone: a key in one of the lists of `sign_out.dart`; a test reads every key of the app.
10. Money, numbers and codes are never written into the server's log; the log has no message texts.
11. A new page: a still shape while it loads (`AskodoxPageLoading`), what was seen last if there is one (`AskodoxSeenBefore`, `AskodoxKeptLists`), an error with the way
    out, an empty state with the first thing to do.

## The server grows by itself
One process runs, as always; nothing costs more until people come. `backend/serve.py` is the start command: when every process was
at its limit for half a minute it opens one more beside it (same machine, same database, nobody is cut off), at most
`ASKODOX_PROCESSES_MAX` (3) and never more than the machine carries, and closes it after a calm quarter of an hour. What must be
the same for all lives in `shared_memory.py`; background jobs run in the first one only. The owner's alerts say "many people came,
the server opened a second one" and, in red, "it opened all it can" (`ops_alerts.check_crowd`): then a bigger machine on Railway is
the next step, one setting, his decision. `ASKODOX_PROCESSES_MAX=1` switches it off.

## Left on purpose
- Books of shops with a bill that was cancelled after a later payment (before this repair) are not changed by themselves: the
  shop may already have settled it by hand. The owner decides after a look at the real list.
- `/billing/pay` and `/safe-pay` keep the server's own address: the payment company's page comes back to it.
- The search cache and small counters stay separate in each process: at worst one search is bought twice.
- What needs Kotlin goes with the next Play file.

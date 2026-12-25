# The right thing for the right person (owner 2026-12-25)

Asked: "Does a patient have a bill printer? Keep printing as an option, use WhatsApp. Or we have our history: put the patient's papers there.
Which brain does what? It must know what to show, to whom, where."

## What was wrong
The talk, the shop, the bill's contents and the trade's words were the AI's. The print button, the label button, the steps after the yes and the
360 button were fixed in code, the same for everybody. So a patient got a printer's button and an OP slip "was made ready and taken away".

## Who decides now
| Thing | Decides | Code only |
|---|---|---|
| Is this paper needed later? | AI (`keep_paper`) | keeps it, sealed, for its own person |
| How does this person get it: show, WhatsApp, print, packet label | AI (`give_paper`), from the talk | stops print / label when nobody spoke of it |
| Which old paper is meant ("mother's slip from last week") | AI, from PAPERS | only that person's papers are ever listed |
| Hour or turn | AI | stops a promised hour once; the estimate is worked out from those before |
| Sums, bill number, order steps | code | - |

## Where a paper lives
`/me/bills`, "Papers to show": tap = big on the phone (OP number largest), one button WhatsApp (a picture), Print small on top. 180 days, deleted with
the account. Demo papers say demo. A real shop's papers use the same table later.

## Checked against the rules
No word list starts an action (`_PRINT_SAID`, `_PACKING_SAID` only stop one). One box, one mic: the app-wide bar is not drawn on a page that is itself a talk.
No new icon (Shorebird). Not reviewed by a fresh reader: it is a correction of a page built the same day.

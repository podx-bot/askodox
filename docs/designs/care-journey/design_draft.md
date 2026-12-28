# One patient, from the first word until well (owner 2026-12-25)

Owner: "From the hospital's registration until the patient goes out and the illness is gone: do the whole process A to Z. Show me that as a design, do the whole
flow and we test it." Pictures: `hospital-journey-1..3.png` (sent in the chat).

## What it is
`/shopkeeper-talk?mode=care`, third side of the demo page. The tester speaks as each person in turn: patient, OP desk, doctor, lab, medical shop, management.
ASKODOX's AI talks with each of them about ONE case. After a hospital joined by its talk (join-talk), "go in as a patient" opens this with that very hospital; without one a practice hospital
stands ready. Every place of way 9 of the Business Kit (clinic, dental, physio, vet, ayurveda ...) works the same.

The way: trouble at home -> right doctor -> OP slip (yes) -> "start now" -> desk (came, fee, BP) -> doctor -> test -> report -> prescription (doctor's yes) -> medical shop -> home, day by day ->
a trouble with the medicine goes to the doctor and his answer back -> the day to come back -> the doctor says well.

## How (`backend/app/services/care_talk.py`)
- THE CASE is one record; each person has their own talk. Code decides who may write what (`TOOLS` per side) and what each may see (`case_words(case, side)`, `papers(..., side)`): the shop no findings,
  the lab only its tests, the management no illness and no medicine.
- Only two papers wait for a yes: the OP slip (patient) and the prescription (doctor). Both yeses are fixed by code. Report and medicine bill are only papers.
- A medicine, dose, test, advice, day to come back: only from the doctor's own words. A name nobody said, a strength or a number of days nobody said is not written; the name stands in the doctor's own
  letters (`as_said`). A time or days left out = the prescription cannot go out and only that is asked. A medicine that matches a told allergy is refused until the doctor heard it.
- `wrong_words` keeps back: a medicine the doctor did not write, "stop it" / "go on with it" while the doctor has not answered, a fixed hour, a wrong OP number, rupees nobody named, "say yes" when no paper waits.
- Danger words (`danger_in`, from `hospital_kit.RED_FLAGS`): Emergency / 108 stands first even when the model fails; own life: Tele-MANAS 14416.
- `guide(case, side)` = the one button of the demo: who speaks next, or time passes (`pass_time`, the practice's own clock). It never decides anything in the case.
- Coming back to a person with nothing new costs no model call.

## Not in it (said to the owner)
- Nothing real: no real doctor, token, push, reminder at its hour, payment. The real engines exist beside it (`hospital_kit.py` tokens + prescriptions, `followup_plans.py` reminders); after his
  test the same talk writes into those.
- Admission, operation, beds, discharge, insurance claims, a real lab machine. An admitted patient = the next piece.
- Papers of this demo stay in this talk (30 days), not in My bills.
- No fresh-reviewer pass was run on this draft; checked with whole talks on the real model (`shopkeeper-check.yml`, talks `care`).

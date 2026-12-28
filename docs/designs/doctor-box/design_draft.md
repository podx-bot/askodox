# The doctor's box: one tap for a question from home (owner 2026-12-25, 22:23)

Owner after his first whole talk on the phone: "One question got 'not built yet': is there a solution for that too? The talk gets long. If the doctor has to answer everything himself: when it is sent to
him, a notification box with yes / no, or what he wants to say himself; or he forwards it to his assistants. Maybe we have to create that too."
Production log of that talk: 104 model calls, the doctor was called back 5 times for questions from home, the medical shop took 9 turns.

## Fewer questions reach the doctor
1. What the doctor already wrote or answered (THE CASE, a standing word) is told to the patient at once, nothing is sent.
2. Not about the body or a medicine (hours, bill, papers, leave letter): to the ASSISTANT, not to the doctor.
3. Only the rest comes to the doctor, as one row in his box: who, the question, how the days went, and an answer ready when one can be made.

## The box (doctor, and the same for the assistant)
- `draft` = an answer the doctor can just say yes to. Made in the same model call that sends the question (no extra cost), ONLY from what the doctor wrote or "come and show". Code drops a draft that names
  a medicine not in the case, stops / changes a dose, says to take a missed one, or holds a number nobody said: then the box asks for the doctor's own words.
- అవును = exactly the draft goes (code, no model call). సరిచెయ్యి = the draft lies in the box to change, or he says his own; it goes as he said it. కాదు = the draft is thrown away, the question stays, he is
  asked what to tell. "అసిస్టెంట్ చూస్తారు" = passed on (code, no model call). An urgent one (it got worse) cannot be passed on.
- "Tell them this every time" / "the assistant answers such things": `standing` word, used from then on for this patient.
- The ASSISTANT answers in own words; what stops, changes or names a new medicine is refused by code and goes back to the doctor. The patient is told who answered.
- The patient never hears the draft before the yes (code compares).

## Shorter talks besides
- Medical shop: "gave everything, 230 rupees, UPI" is enough (`gave` takes a total and no lines). Doctor: his shorthand (1-0-1, BD, SOS) is understood, one open thing asked at a time.

## "Not there yet" in the joining talk
Never the end of the answer: in the same breath what works today instead (from WHAT ASKODOX DOES, or how their own people do it till then), written beside the wish on the paper. With the yes on the paper the
wishes go to the team's list (`guide_feature_requests`, Command Center), without a name.

## Not in it
A real push with the three answers on a real doctor's phone, and the wait time after which the assistant or the hospital's phone takes over: with the real engine (`hospital_kit`), next.

## After the fresh review (2026-12-25)
Twelve findings, all taken in, each with a test in `test_care_talk.py`:
- The assistant fails closed: words about a medicine that are more than what the prescription says go to the doctor with the assistant's note, and stay with him.
- A ready answer that is not surely the doctor's own words becomes "come and show it once"; an urgent question gets none.
- Tapped question = exactly the doctor's words, by code. "Do not stop" can never become "stop". A yes to a question never signs a paper.
- A changed question gets a new id, so a tap on the older box does nothing. No answer is lost behind another.
- What nobody agreed to is remembered as such and never reaches the patient; it also leaves the app's text box with the doctor.
- Only a patient's question can be passed on.
From the real model: money said once at the medical shop is taken by code; "I wrote it" without writing is asked again; an OP number only inside the doctor's own hours; no question goes to a doctor who has not seen the patient.

# Side chips + auto side (owner 2026-12-30, "Yes" on the pictures)

Owner's words: the chat stays empty and neat; the chips a talk brings stand at a gold tab on the right edge, open by themselves
with every answer, a tap answers in the chat and new chips come; + and Auto stay as they are; Me / My Business is chosen by
what is said; history and settings stay under the three lines.

NEW LOOK ONLY (`AskodoxLook.fresh` = his phone) until he says everyone. Old look: nothing changes.

## 1. The tab (`lib/features/home/presentation/side_chips.dart`)
- One tab, right edge, just above the bar, always there on Home and in a chat. Arrow shows which way it goes.
- What stands in it: the last answer's own choices (clarification, suggestions, yes / change / no, relay). None = the side's
  ready questions, or the chosen work's pages; those never open by themselves.
- Choices of an answer open by themselves, once per answer. Tap = said in the chat, the tab closes, the next answer opens it.
- They never lie on the answer: the list keeps an empty foot as high as the open chips. Reading older words hides them, back at
  the end they come again. The tab closes them for this answer.
- They change only when an answer comes, never while the person looks at them. Hidden while an answer is
  on its way (with the keyboard up they stay: the choice may be all that is asked).
- Cards with their own buttons (bill, dues, poster ...) keep them: a card is one thing.
- Home: greeting + today's number stay; the chips, the staff button and the small "waiting" pills go into the tab (a dot on it when an order runs).
  Cards that ask something (unpaid bill, offer, checklist) stay above the bar.

## 2. The side by itself
- `askodoxSideFixedProvider` false = Auto. The side kept on the phone is the last one the talk was on.
- App sends `auto_side`. The brain returns `switch_mode` when the words are plainly for the other side and does the work in
  the same answer; the app then moves the side, writes a small line in the chat and shows the name in the header.
  A shop card chosen on the Me side moves it too.
- An item with a quantity and nothing that says buy or sell, for a person who has a shop = ONE question, two chips.
- The Auto button's list: Auto, Me, My Business, then the works of that side. A chosen side or work stays (gold button) until
  Auto is chosen; the brain then never moves it, the old one-tap offer comes instead.
- Nothing is saved because of a side: every write still asks its own yes.

- 2027-01-02 (owner, on his screenshot: "frize konali" answered, My Business stayed on top; "a tap on My Business should go to Me, a tap back to
  My Business, plus it changes by itself by the words"): (a) the name in the header is a button (`AskodoxHeaderSide`): tap = the other side, work
  chosen = Auto again, a side kept by hand stays kept (on the new one); (b) the brain gave `switch_mode` only "when it differs" and the field was not among the keys
  it must return: 1 of 6 buying lines moved the app on the live server. Now it returns `side` me / shop / same with EVERY answer and code works
  out the move (`side_of_words`). No word list: his "keywords" are read by meaning. Real-model check: `side-check.yml`.

## 3. Three lines
- The Me / My Business switch leaves the drawer (new look). The shop row shows for whoever has a shop. Old chats carry the side.
- History: All / Me / My Business, then the kinds. All reads both sides; the shop's parts only by the owner's ticks.
- "Where is it" answers: the side is chosen on the same button as the work, never on the three lines (`one_setup`, `auto_side`).

- `All` at the tab = the Auto button's list, every page of this person.

- Full pages (owner 2026-12-30, 18:38): the same tab over every page, slim, above the page's own button; see `docs/designs/page-says/`.

## Fresh review 2026-12-30
Taken: directions also when a side is kept by hand (`side_on_button`), the answer checker's layout, old page links, the foot measured
again at the end, orders always reachable, each side's misses apart, search per side, an old talk keeps its side, no blinking.

## Not done
- The C test tab stays for staff on every page (it takes a picture of the page, so it cannot sit inside a panel that hides it);
  on Home it stands higher than the gold tab.
- Free / paid by side is unchanged: the side of the moment decides, as before.

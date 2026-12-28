# What you can say on this page (owner 2026-12-28)

**Ask.** "On every page tell what to do there. Show those chips: say this or that, and it gets ready. Even just saying it is enough, the
work is done; telling them so is enough." And: "the chips must know what to ask on which page."

**Today.** Every page has the bar (`AskodoxAskLayer`), its hint says "ask anything about this page". A person does not know what to say.
Ready questions of a page exist (`page_questions.dart`) but show only while the eye is open, and there is no eye any more.

**Change.**
1. One row of chips directly above the bar, one line high, scrolls sideways, from ONE place (`_barLayout`), never per page. The page is
   laid out above it, so its own buttons are never covered.
2. The bar's hint becomes "మాట చెప్పినా చాలు, పని అయిపోతుంది" (no extra line of height).
3. `page_says.dart` is data: route pattern -> up to 4 chips. A chip is one of:
   - `say`: a sentence. A tap does the same as saying it on the bar (`_lineAsk`, the chat's brain), without trying to fill the page's boxes.
     Only sentences the shop talk really answers or does (its tools: today, orders, dues, bills, bought bills, salaries, GST, in-hand,
     attendance, stock, price, new item / worker / customer, close the day). A sentence that needs a name or an amount ends in "రాయాలి /
     మార్చాలి / చేర్చాలి": the brain asks back for the rest and nothing is written before the person's yes.
   - `open`: the id of a page (`s.dues`). Label and route come from the pages this person really has (`askodoxGuidePagesProvider`): no
     permission, not this kind of shop, or no net = the chip is not there.
   - the page's own ready questions, answered at once from the phone, no net and no cost. They come last, and are the only chips of a page
     with no line in the table (settings, tools, one-time pages).
4. Not shown: while typing, on private / live camera / talk pages, where the bar itself is away, while a guide or the person's own answer
   line is on the screen, on a screen less than 560 high.
5. New look only (`AskodoxLook.fresh`) + switch `askodoxPageSaysOn` (off in tests, on in `askodoxApplyOwnerUi`): his phone first.
6. Guard test: every pattern in the table is a real page with help, every `open` id exists, a chip never opens the page it is on, no
   sentence twice on one page.

**Every business, every language.** The words are neutral (item, customer, order), other languages come from `askodoxWords`.
**Cost.** A `say` tap is one ordinary chat turn. `open` and the ready questions cost nothing.

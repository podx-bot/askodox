# The full bill (owner 2026-12-25)

Owner's words, in short: the bill must be neat and clear with all details. Medical: doctor, patient, for what. Sarees:
seller's / shop's name and address, the buyer's name, the return address; print it, stick it on the packet, send it.
On the phone it may look another way.

## What it is
- ONE bill record (`shopkeeper_talk.work_out`), three looks: the phone (short, in the talk), the full bill (A5 PDF), the
  packet label (10 x 15 cm PDF: TO, FROM, RETURN TO, PIN code in big letters, number with a barcode).
- Fixed parts are code: shop, address, number, date, lines, totals, buyer, place, rules.
- `details` = label + value, up to 8, chosen by the AI for THIS trade by meaning (patient, age, doctor, for what; machine and
  trouble; passengers and date; fabric and care). No list per trade in code, so a trade nobody thought of works too.

## Truth
- A person's name or age that nobody said is emptied by code (`only_told`) and asked. A doctor's name may come from the shelf.
- The yes waits while something is empty (`missing_in`); the seller asks in one short sentence, or the person writes it in
  the bill's box. A tea at the counter asks for nobody's name.
- Name and phone come from the signed-in person; they see both before the yes. They go nowhere: a demo.

## Review questions answered here
- Patient details on a parcel label? No: the label has names, places, how many things and the number; what is inside stands only on the bill in the packet.
- Old app versions have no boxes: the seller's words ask, and what is said goes on the bill.
- Not a tax invoice, and says so. GST, a doctor's registration number and the like come only from a real shop's own records.

## Each trade's own words (owner, same day)
- "A hospital has no customer": the name's label (`person_called`), the paper's name (`paper_called`) and the seller's speech
  follow the trade: patient / OP slip, guest, passenger. The one who talks is not always that person: then the name is asked.
- `turn`: OP number and an ESTIMATED visiting time = the session's start + those before x minutes each, in code. The number
  given once stays. It is said and printed as an estimate.

## Any printer, any paper (owner, same day: "not one default size")
- `lib/features/print/askodox_paper.dart`: content is rows; the paper decides letters, columns and length.
- Small printer connected to ASKODOX (58 / 80 mm): printed straight, by its width. Any other: the phone's print window,
  where the printer names its paper and the content is laid out again. That window needs Kotlin = the next app release;
  until then the size is asked once, kept, and "another printer" asks again.

## Next
The same papers for real shops' orders (the shop's own address, phone, GSTIN, bill number), then the shop's own label printer.

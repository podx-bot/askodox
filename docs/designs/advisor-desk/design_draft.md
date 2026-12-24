# Advisor desk: insurance / credit card by talk, the lead to ONE seller (owner 2026-12-24)

Owner: "ASKODOX does not sell it. I join as a seller and sell insurance as I sell goods; when the customer agrees the lead comes to me and
I close it outside. Everything in my name, I upload my certificates. Not open to everybody: a hundred brokers with the same thing is no good."

1. In the talk (`shopkeeper_talk`): insurance / credit card / loan is not a shelf. Tool `open_desk` -> the seller is the AI helper of the
   advisor. It asks who, ages, budget (one at a time), tells how such things work in general, and `pass_lead` puts ONE fixed card:
   what goes to the advisor. Only అవును on THAT card sends it. Any other words = the card is void (a later "yes" sends nothing).
2. In code, never by the model: no premium / rate in rupees unless the advisor wrote it or the customer said it; no bargain, no offer, no bill.
3. The advisor joins on `/me/advisor-desk`: name, one line about the licence, what he offers; papers (PDF / photo) sealed, seen only by him;
   leads with a call button. Closing a lead wipes the number; everything 90 days.
4. Who may join: the owner's number, or numbers in env `ASKODOX_ADVISOR_SELLERS`. Listings of insurance / loans / cards by anybody else wait
   for staff (`listing_quality`), other shops are not touched.
5. Loans: explained, no lead. Google Play lets only RBI-listed apps do personal loan leads, and those apps may not read photos / contacts.
6. ASKODOX takes nothing for a lead (POSP code of conduct 32 u / v).
7. Now: staff + testers only, inside the demo shop. For everybody later: Play Console "Financial features -> Insurance" first.

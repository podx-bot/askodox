import com.askodox.askodox.PaymentAlertParser
import com.askodox.askodox.PaymentVoicePack
import com.askodox.askodox.PaymentAlertParser.Result

var fails = 0
fun check(name: String, title: String?, text: String, expect: String, mail: Boolean = false) {
    val r = if (mail) PaymentAlertParser.parseBankMail(title, text) else PaymentAlertParser.parse(title, text)
    val got = when (r) {
        is Result.Accepted -> "IN ${r.amountPaise} payer=${r.payer} acct=${r.account} ref=${r.reference}"
        is Result.Outgoing -> "OUT ${r.amountPaise} to=${r.party} acct=${r.account}"
        is Result.Unknown -> "UNKNOWN ${r.amountPaise}"
        is Result.Ambiguous -> "AMBIG"
        else -> "IGNORED"
    }
    val ok = got.startsWith(expect)
    if (!ok) fails++
    println((if (ok) "ok   " else "FAIL ") + name + " -> " + got + (if (ok) "" else "   (want $expect)"))
}

/**
 * The phone's history in miniature: every message goes through the SAME decision the app uses
 * (PaymentAlertParser.pickSamePayment); a new row = one voice, a join = silent.
 */
class Sim {
    val rows = ArrayList<PaymentAlertParser.Row>()
    var spoken = 0
    private val base = 1_795_000_000_000L
    fun get(pkg: String, kind: String, title: String?, text: String, atMin: Long): String {
        val r = PaymentAlertParser.parse(title, text) as Result.Accepted
        val msg = PaymentAlertParser.Msg(pkg, kind, "in", r.amountPaise, base + atMin * 60_000L, r.account, r.reference,
            PaymentAlertParser.upiHandleTail("${title ?: ""} $text"), r.payer, bankSms = kind == "sms",
            textKey = PaymentAlertParser.messageKey(text))
        val hit = PaymentAlertParser.pickSamePayment(rows, msg)
        if (hit != null) {
            val o = rows[hit]
            rows[hit] = o.copy(kinds = o.kinds + kind, apps = o.apps + pkg, textKeys = o.textKeys + listOfNotNull(msg.textKey), reference = o.reference ?: msg.reference,
                handle = o.handle ?: msg.handle, payer = o.payer ?: msg.payer, account = o.account ?: msg.account)
            return "joined"
        }
        rows.add(PaymentAlertParser.Row(rows.size, msg.atMs, pkg, kind, listOf(kind), "in", msg.amountPaise,
            msg.account, msg.reference, msg.handle, msg.payer, apps = listOf(pkg), textKeys = listOfNotNull(msg.textKey)))
        spoken++
        return "spoken"
    }

    /** A message of either direction (a debit SMS, "Paid ₹X to Y"): the same decision as [get]. */
    fun any(pkg: String, kind: String, title: String?, text: String, atMin: Long): String =
        put(pkg, kind, title, text, atMin, false, HashSet())

    /**
     * A payment app's SUMMARY notification, as the phone handles it: every line alone, a row is taken by one line
     * only. Per line: "joined" (silent) or "late" (a payment the history did not have: written, never said as new).
     */
    fun summary(pkg: String, kind: String, title: String?, text: String, atMin: Long): List<String> {
        val taken = HashSet<Int>()
        return PaymentAlertParser.digestLines(title, text).map { put(pkg, kind, null, it, atMin, true, taken) }
    }

    private fun put(pkg: String, kind: String, title: String?, text: String, atMin: Long, summary: Boolean,
                    taken: MutableSet<Int>): String {
        val at = base + atMin * 60_000L
        val mail = kind == "email" || kind == "paymail" // the phone reads a bank's mail by its money sentence
        val msg = when (val r = if (mail) PaymentAlertParser.parseBankMail(title, text) else PaymentAlertParser.parse(title, text)) {
            is Result.Accepted -> PaymentAlertParser.Msg(pkg, kind, "in", r.amountPaise, at, r.account, r.reference,
                PaymentAlertParser.upiHandleTail("${title ?: ""} $text"), r.payer, bankSms = kind in PaymentAlertParser.BANK_KINDS,
                summary = summary, textKey = PaymentAlertParser.messageKey(text))
            is Result.Outgoing -> PaymentAlertParser.Msg(pkg, kind, "out", r.amountPaise, at, r.account,
                PaymentAlertParser.rrn(text), null, r.party, bankSms = kind in PaymentAlertParser.BANK_KINDS, summary = summary,
                textKey = PaymentAlertParser.messageKey(text))
            else -> return "ignored"
        }
        val hit = PaymentAlertParser.pickSamePayment(rows, msg, taken)
        if (hit != null) {
            val o = rows[hit]
            rows[hit] = o.copy(kinds = (o.kinds + kind).distinct(), apps = (o.apps + pkg).distinct(),
                textKeys = o.textKeys + listOfNotNull(msg.textKey), reference = o.reference ?: msg.reference,
                handle = o.handle ?: msg.handle, payer = o.payer ?: msg.payer, account = o.account ?: msg.account)
            taken.add(hit)
            return "joined"
        }
        rows.add(PaymentAlertParser.Row(rows.size, msg.atMs, pkg, kind, listOf(kind), msg.direction, msg.amountPaise,
            msg.account, msg.reference, msg.handle, msg.payer, apps = listOf(pkg), textKeys = listOfNotNull(msg.textKey)))
        taken.add(rows.size - 1)
        if (summary) return "late"
        spoken++
        return "spoken"
    }
}

const val SMS = "com.google.android.apps.messaging"
const val PHONEPE = "com.phonepe.app"
const val HDFC_APP = "com.snapwork.hdfc"
const val PAYTM = "net.one97.paytm"
const val TRUECALLER = "com.truecaller"
const val GMAIL = "com.google.android.gm"
const val OUTLOOK = "com.microsoft.office.outlook"

fun main() {
    // UPI apps
    check("phonepe in", "Received ₹1", "Bhagya sent ₹1 to you.", "IN 100 payer=Bhagya")
    check("gpay in", null, "Ramesh paid you ₹250", "IN 25000 payer=Ramesh")
    check("paytm in", null, "Received ₹50 from Suresh on Paytm", "IN 5000 payer=Suresh")
    check("phonepe out", null, "Paid ₹10 to Bhagya", "OUT 1000 to=Bhagya")
    check("cashback", null, "You won ₹10 cashback", "IGNORED")
    check("request", null, "Ramesh requested ₹200 from you", "IGNORED")
    // Bank SMS -- credits
    check("sbi upi in", null, "Dear SBI UPI User, ur A/cX1234 credited by Rs500 on 15Nov26 by (Ref no 532012345678)", "IN 50000 payer=null acct=1234 ref=532012345678")
    check("sbi trf in", null, "Dear Customer, Your A/C XXXXX1234 has a credit by Transfer of Rs 1,000.00 on 15/11/26 by KOVELAKARU. Avl Bal Rs 12,000.50-SBI", "IN 100000 payer=KOVELAKARU acct=1234")
    check("hdfc in", null, "Money Received - INR 500.00 in your HDFC Bank A/c xx1234 on 15-11-26 by A/c linked to VPA ramesh.k@okaxis (UPI Ref No. 532012345678).", "IN 50000 payer=ramesh k acct=1234 ref=532012345678")
    check("hdfc credit alert vpa", null, "Credit Alert!\nRs.5.00 credited to HDFC Bank A/c XX6911 on 15-11-26 from VPA *akar@ibl (UPI 335406702784)", "IN 500 payer=null acct=6911 ref=335406702784")
    check("hdfc neft", null, "Update! INR 2,000.00 deposited in HDFC Bank A/c XX1234 on 15-NOV-26 for NEFT Cr-HDFC0001-RAMESH. Avl bal INR 9,000.00. Cheque deposits in A/C are subject to clearing", "IN 200000")
    check("icici in", null, "Dear Customer, Acct XX123 is credited with Rs 500.00 on 15-Nov-26 from RAMESH. UPI:532012345678-ICICI Bank.", "IN 50000 payer=RAMESH acct=123 ref=532012345678")
    check("icici neft", null, "ICICI Bank Account XX123 credited:Rs. 500.00 on 15-Nov-26. Info NEFT-xxx. Available Balance is Rs. 10,000.00.", "IN 50000")
    check("axis in", null, "INR 500.00 credited to A/c no. XX1234 on 15-11-26 at 10:20:30 IST. Info- UPI/P2A/532012345678/RAMESH. Avl Bal- INR 5,000.00 - Axis Bank", "IN 50000 payer=RAMESH acct=1234")
    check("kotak in", null, "Received Rs.500.00 in your Kotak Bank a/c X1234 from ramesh@ybl on 15/11/26.UPI Ref:532012345678.", "IN 50000 payer=ramesh acct=1234 ref=532012345678")
    check("canara in", null, "An amount of INR 500.00 has been CREDITED to your account XXX1234 on 15/11/2026 towards UPI. Total Avail.bal INR 5,000.00 - Canara Bank", "IN 50000")
    check("union in", null, "A/c *1234 Credited for Rs:500.00 on 15-11-2026 10:20:30 by Mob Bk ref no 532012345678 Avl Bal Rs:5000.00.Never Share OTP/PIN/CVV-Union Bank", "IN 50000 payer=null acct=1234 ref=532012345678")
    check("bob in", null, "Rs.500.00 Credited to A/c ...1234 thru UPI/532012345678 by ramesh@ybl. Total Bal:Rs.5000.00CR. Avlbl Amt:Rs.5000.00(15-11-2026 10:20:30) - Bank of Baroda", "IN 50000 payer=ramesh acct=1234")
    check("pnb in", null, "Your A/c XX1234 credited INR 500.00 on 15-11-26 through UPI Ref 532012345678. Avl Bal INR 5000.00 CR - PNB", "IN 50000")
    check("indian in", null, "Your a/c no. XXXXX1234 is credited by Rs.500.00 on 15-11-2026 by a/c linked to mobile 9XXXXXX123 (IMPS Ref no 532012345678).", "IN 50000 payer=null acct=1234")
    check("te sms", null, "మీ ఖాతా XX1234 లో రూ. జమ Rs.500 అయ్యింది", "IN 50000")
    // Bank SMS -- debits
    check("sbi out", null, "Dear UPI user A/C X1234 debited by 20.0 on date 15Nov26 trf to RAMESH Refno 532012345678. If not u? call 1800111109. -SBI", "OUT 2000 to=RAMESH acct=1234")
    // Owner 2026-12-14 (super.money adverts on a staff phone asked "is this money you received?"): never money.
    for ((n, t) in listOf(
        "tv advert" to "📺 32\" led tvs at ₹1954/m. grab now!",
        "laptop advert" to "💻 macbook air at ₹24999/m. go!",
        "phone advert" to "📱 poco & vivo at just ₹2799/m",
        "watch advert" to "⌚ watches & headsets at just ₹9. hurry!",
        "referral" to "share your link & invite a friend. they get flat ₹21*",
    )) check("super.money $n = not money", "super.money", t, "IGNORED")
    // Owner 2026-12-13: Union Bank debit / credit with "Dr" / "Cr" after the account (staff phone asked "came or went?").
    check("union dr out", "JK-UNIONB-S", "Union Bank of India A/c*3776 Dr Rs1.00 on 13-12-26 21:05 by MB 071263717143 Fv.BHUKY, Bal Rs27.56 Not U?Call 18002333/SMS BLOCK 3776 to 8879635472", "OUT 100 to=BHUKY acct=3776")
    check("union cr in", "JK-UNIONB-S", "Union Bank of India A/c*3776 Cr Rs250.00 on 13-12-26 21:05 by UPI 634712345678 Bal Rs277.56", "IN 25000")
    check("hdfc out", null, "Sent Rs.100.00 From HDFC Bank A/C *1234 To RAMESH STORES On 15/11/26 Ref 532012345678 Not You? Call 18002586161/SMS BLOCK UPI to 7308080808", "OUT 10000 to=RAMESH STORES acct=1234")
    check("icici out", null, "ICICI Bank Acct XX123 debited for Rs 100.00 on 15-Nov-26; RAMESH credited. UPI:532012345678. Call 18002662 for dispute. SMS BLOCK 123 to 9215676766.", "OUT 10000 to=RAMESH acct=123")
    check("axis out", null, "INR 100.00 debited A/c no. XX1234 15-11-26 10:20:30 UPI/P2M/532012345678/SHOP NAME Not you? SMS BLOCKUPI Cust ID to 919951860002 Axis Bank", "OUT 10000 to=SHOP NAME acct=1234")
    check("kotak out", null, "Sent Rs.100.00 from Kotak Bank AC X1234 to shop@ybl on 15-11-26.UPI Ref 532012345678. Not you, https://kotak.com/KBANKT/Fraud", "OUT 10000 to=shop acct=1234")
    // Not payments (SMS app carries all of these)
    check("otp", null, "123456 is your OTP for txn of Rs 500 at AMAZON. Do not share.", "IGNORED")
    check("bill", null, "Your electricity bill of Rs 1,250 is generated. Pay by 20 Nov.", "IGNORED")
    check("offer", null, "Flat 50% off! Shop for Rs 499 only", "IGNORED")
    check("loan", null, "Get instant loan of Rs 5,00,000", "IGNORED")
    check("card due", null, "Your credit card statement: total due Rs 5,000, minimum Rs 250", "IGNORED")
    check("recharge", null, "Recharge of Rs 299 successful. Validity 28 days", "IGNORED")
    check("delivery", null, "Your order of Rs 799 has been delivered", "IGNORED")
    // "My phone" speaks credit / debit in the person's own language (owner 2026-11-16)
    fun said(name: String, lang: String, credit: Boolean, who: String?, mustHave: String, mustNot: String) {
        val t = PaymentAlertParser.personalParts(600, lang, credit, who).joinToString(" ")
        val ok = t.contains(mustHave) && (mustNot.isEmpty() || !t.contains(mustNot))
        if (!ok) fails++
        println((if (ok) "ok   " else "FAIL ") + name + " -> " + t)
    }
    said("te credit", "te", true, "Ramesh", "జమ అయ్యాయి", "క్రెడిట్")
    said("te debit", "te", false, "Ramesh", "వెళ్ళాయి", "డెబిట్")
    said("hi credit", "hi", true, null, "जमा हुए", "क्रेडिट")
    said("ta credit", "ta", true, "Ramesh", "வந்தது", "")
    said("en debit", "en", false, "Ramesh", "Spent", "Debited")
    // Owner 2026-11-17 phone: the exact messages of one morning
    check("hdfc sms 240", "JD-HDFCBK-S", "Credit Alert!\nRs.240.00 credited to HDFC Bank A/c XX6911 on 17-11-26 from VPA *2317@ibl (UPI 925142780111)", "IN 24000 payer=null acct=6911 ref=925142780111")
    check("hdfc app 240", "Money Received!", "MOHAMMAD HAFIZ (9502072317@ibl) sent you ₹240.00.", "IN 24000")
    check("phonepe 2000", "GH", "sent ₹2,000 to you.", "IN 200000")
    check("gpay due", "Due date for Andhra Pradesh electricity", "₹821.00 due on Nov 21, 2026.", "IGNORED")
    // Owner 2026-11-18: PhonePe UPI Circle -- a member paid a third person from the account. Never "received",
    // never "amount not clear".
    check("circle no amount", "Payment successful!", "Manohar Annayya has paid BHUKYA SUJATHA.", "IGNORED")
    check("circle with amount", "Payment of ₹2 successful by 2283", "Sujatha has paid BHUKYA SUJATHA.", "OUT 200 to=BHUKYA SUJATHA")
    check("circle words", null, "₹50 paid from your UPI Circle by Ravi to Kirana Store", "OUT 5000")
    check("has paid you stays in", null, "Ramesh has paid you ₹300", "IN 30000 payer=Ramesh")
    check("has paid to you stays in", null, "Ramesh has paid ₹300 to you", "IN 30000")
    fun yes(name: String, ok: Boolean) { if (!ok) fails++; println((if (ok) "ok   " else "FAIL ") + name) }
    yes("a kept advert shape is recognised too", PaymentAlertParser.looksAdvert("📺 32\" led tvs at ₹#/m. grab now!"))
    yes("a real credit is never an advert", !PaymentAlertParser.looksAdvert("₹500 received from RAMESH KUMAR") &&
        !PaymentAlertParser.looksAdvert("Rs.1,200 credited to A/c XX1234 by UPI ref 123456789012"))
    yes("bank sender JD-HDFCBK-S", PaymentAlertParser.isBankSender("JD-HDFCBK-S"))
    yes("bank sender old AD-HDFCBK", PaymentAlertParser.isBankSender("AD-HDFCBK"))
    yes("bank sender VM-ICICIT-T", PaymentAlertParser.isBankSender(" VM-ICICIT-T "))
    yes("promo sender is not a bank", !PaymentAlertParser.isBankSender("VK-OFFERS-P"))
    yes("phone number is not a bank", !PaymentAlertParser.isBankSender("+919876543210"))
    yes("contact name is not a bank", !PaymentAlertParser.isBankSender("HDFC Bank"))
    yes("fake: +91 mobile", PaymentAlertParser.looksLikePersonNumber("+91 98765 43210"))
    yes("fake: 10 digits", PaymentAlertParser.looksLikePersonNumber("9876543210"))
    yes("bank id is not a person", !PaymentAlertParser.looksLikePersonNumber("JD-HDFCBK-S"))
    yes("verified name is not a person", !PaymentAlertParser.looksLikePersonNumber("HDFC Bank"))
    yes("short code is not a person", !PaymentAlertParser.looksLikePersonNumber("56767"))
    yes("no title is not a person", !PaymentAlertParser.looksLikePersonNumber(null))
    yes("handle from sms", PaymentAlertParser.upiHandleTail("from VPA *2317@ibl (UPI 925142780111)") == "2317@ibl")
    yes("handle from app", PaymentAlertParser.upiHandleTail("MOHAMMAD HAFIZ (9502072317@ibl) sent you") == "2317@ibl")
    yes("no handle", PaymentAlertParser.upiHandleTail("GH sent ₹2,000 to you.") == null)
    // Owner 2026-11-22: a masked id still tells two people apart; an e-mail or the shop's own id is never the payer.
    yes("masked handle", PaymentAlertParser.upiHandleTail("Rs.300.00 credited to HDFC Bank A/c XX6911 from VPA *akar@ibl (UPI 532612349999)") == "akar@ibl")
    yes("named handle", PaymentAlertParser.upiHandleTail("by A/c linked to VPA ramesh.k@okaxis (UPI Ref No. 532012345678)") == "eshk@okaxis")
    yes("e-mail is not a handle", PaymentAlertParser.upiHandleTail("Rs 300 credited. Write to care@hdfcbank.com") == null)
    yes("shop's own id is not the payer", PaymentAlertParser.upiHandleTail("Rs 300 credited to VPA myshop@icici from RAMESH") == null)
    yes("payer after the shop's own id", PaymentAlertParser.upiHandleTail("credited to VPA myshop@icici from 9502072317@ybl") == "2317@ybl")
    yes("handles same", PaymentAlertParser.compareHandles("2317@ibl", "2317@IBL") == PaymentAlertParser.RefMatch.SAME)
    yes("handles differ", PaymentAlertParser.compareHandles("2317@ibl", "akar@ibl") == PaymentAlertParser.RefMatch.DIFFERENT)
    yes("handle missing", PaymentAlertParser.compareHandles(null, "akar@ibl") == PaymentAlertParser.RefMatch.UNKNOWN)
    yes("same payer exact", PaymentAlertParser.samePayer("MOHAMMAD HAFIZ", "Mohammad Hafiz"))
    yes("same payer other order", PaymentAlertParser.samePayer("KOVELAKARU MANOHAR", "Manohar Kovelakaru"))
    yes("same payer cut short by the bank", PaymentAlertParser.samePayer("MOHAMMAD HAF", "MOHAMMAD HAFIZ"))
    yes("one shared word is not the same payer", !PaymentAlertParser.samePayer("RAMESH KUMAR", "SURESH KUMAR"))
    yes("first name only is not enough", !PaymentAlertParser.samePayer("RAMESH", "RAMESH BABU"))
    yes("no name = no clue", !PaymentAlertParser.samePayer(null, "RAMESH"))
    // Owner 2026-11-22: the name WAS on the notification but never spoken.
    check("phonepe name with upi id in brackets", null, "MOHAMMAD HAFIZ (9502072317@ibl) sent you ₹300", "IN 30000 payer=MOHAMMAD HAFIZ")
    check("name sent you", "Money received", "Ramesh Kumar sent you ₹300", "IN 30000 payer=Ramesh Kumar")
    check("name + id has sent to you", "Received ₹300", "RAMESH KUMAR (9502072317@ybl) has sent ₹300 to you", "IN 30000 payer=RAMESH KUMAR")
    check("title amount, text from name", "₹300 received", "from RAMESH KUMAR", "IN 30000 payer=RAMESH KUMAR")
    check("title name, text sent you", "RAMESH KUMAR", "sent you ₹300", "IN 30000 payer=RAMESH KUMAR")
    check("app label in title is never the name", "PhonePe", "sent you ₹300", "IN 30000 payer=null")
    val min = 60_000L
    yes("late bank app 13 min after sms = same", PaymentAlertParser.samePaymentWindow("bank", listOf("sms"), 13 * min))
    yes("app 59 min after sms = same", PaymentAlertParser.samePaymentWindow("upi", listOf("sms"), 59 * min))
    // Owner 2026-11-22 ("however late the second message comes, one payment is spoken once"): any order, up to 2 h.
    yes("app 61 min after sms = same (owner 2026-11-22)", PaymentAlertParser.samePaymentWindow("upi", listOf("sms"), 61 * min))
    yes("app 2 h + 1 min after sms, no clue = new", !PaymentAlertParser.samePaymentWindow("upi", listOf("sms"), 121 * min))
    yes("sms 2 min after app = same", PaymentAlertParser.samePaymentWindow("sms", listOf("upi"), 2 * min))
    yes("bank sms 60 min after app = same (owner 2026-11-22, was spoken again)", PaymentAlertParser.samePaymentWindow("sms", listOf("upi"), 60 * min))
    yes("sms 2 h + 1 min after app, no clue = new", !PaymentAlertParser.samePaymentWindow("sms", listOf("upi"), 121 * min))
    yes("same payer: sms 5 h after app = same", PaymentAlertParser.samePaymentWindow("sms", listOf("upi"), 300 * min, sameClue = true))
    yes("same payer: 6 h + 1 min = new", !PaymentAlertParser.samePaymentWindow("sms", listOf("upi"), 361 * min, sameClue = true))
    yes("same payer never joins a kind the row has", !PaymentAlertParser.samePaymentWindow("sms", listOf("sms"), min, sameClue = true))
    yes("two sms never join", !PaymentAlertParser.samePaymentWindow("sms", listOf("sms"), 0))
    yes("sms + app already paired: third sms = new", !PaymentAlertParser.samePaymentWindow("sms", listOf("sms", "upi"), min))
    yes("bank app + upi app 5 min = same", PaymentAlertParser.samePaymentWindow("bank", listOf("upi"), 5 * min))
    val due = PaymentAlertParser.dueReminder("Due date for Andhra Pradesh Southern Power", "₹1,941.00 due on Nov 21, 2026.", 2026)
    yes("gpay due reminder", due?.amountPaise == 194100L && due.dueDate == "2026-11-21" && due.label.startsWith("Andhra"))
    val due2 = PaymentAlertParser.dueReminder("HDFC Bank", "EMI of Rs 2,500 for loan a/c XX12 is due on 05-12-2026", 2026)
    yes("emi due reminder", due2?.amountPaise == 250000L && due2.dueDate == "2026-12-05")
    // Owner 2026-12-30: a bill due on 1 January was called "already past" on 30 December.
    for ((text, y, m, day) in listOf(
        listOf("Bill of Rs 499 is due on 1 Jan", "2026", "12", "2027-01-01"),
        listOf("Bill of Rs 499 is due on Jan 1.", "2026", "12", "2027-01-01"),
        listOf("Bill of Rs 499 is due on 29 Dec", "2027", "1", "2026-12-29"),
        listOf("Bill of Rs 499 is due on 28 Dec", "2026", "12", "2026-12-28"),
        listOf("Bill of Rs 499 is due on 01-Jan-26", "2026", "12", "2026-01-01"),
    )) yes("owner 2026-12-30: year of '$text' read in month $m",
        PaymentAlertParser.dueReminder("AD-AIRTEL-S", text, y.toInt(), m.toInt())?.dueDate == day)
    yes("a payment is not a due", PaymentAlertParser.dueReminder("HDFC", "Rs.240 credited to HDFC Bank A/c XX6911", 2026) == null)
    // Owner 2026-12-09: a coupon / late-fee amount is never the bill (made-up account number).
    val coupon = "One Airtel Bill: Your bill for 10000000000001 dated 09-Dec-2026 is ready. Good news! You have Rs. 100 coupon waiting " +
        "for you. Pay your bill via Airtel app to redeem it. Bill Amount: Rs. 3142.03 (incl. tax) | Due By: 19-Dec-2026 If you pay after " +
        "the due date: Rs. 3614.03 (incl. late payment charges). Bill Breakdown: Charges for this month: Rs. 3142.03(incl. tax) " +
        "Plan Rental: Rs. 2662.73 Tax: Rs. 479.30"
    val due3 = PaymentAlertParser.dueReminder("AD-AIRBIL-S", coupon, 2026)
    yes("coupon is not the bill amount", due3?.amountPaise == 314203L && due3.dueDate == "2026-12-19")
    yes("bill notice takes the bill amount", PaymentAlertParser.notice("AD-AIRBIL-S", coupon)?.amountPaise == 314203L)
    yes("cashback first, bill after", PaymentAlertParser.billAmount("Get Rs 50 cashback! Your electricity bill of Rs 1,200 is due on 05-01-2027") == 120000L)
    yes("unlabelled single amount still read", PaymentAlertParser.billAmount("Rs 499 due on 05-01-2027 for your broadband") == 49900L)
    yes("minimum due is not the total", PaymentAlertParser.billAmount("Card statement: Total Amount Due Rs 12,400, Minimum Amount Due Rs 620") == 1240000L)
    yes("emi debit", PaymentAlertParser.isEmi("Rs 1,941 debited from A/c XX6911 towards EMI of loan"))
    yes("nach debit", PaymentAlertParser.isEmi("NACH DR of Rs.1941 by BAJAJFIN"))
    yes("normal debit not emi", !PaymentAlertParser.isEmi("Rs 50 debited to VPA shop@ybl"))
    yes("balance avl bal", PaymentAlertParser.availableBalance("Rs 240 credited. Avl Bal Rs 32,140.00") == 3214000L)
    yes("balance available", PaymentAlertParser.availableBalance("Available balance: INR 1,234.50") == 123450L)
    yes("no balance", PaymentAlertParser.availableBalance("Rs 240 credited to A/c XX6911") == null)
    // Owner 2026-11-17: one common key -- the UPI RRN -- for the SMS and the app's notification of the same money.
    val R = PaymentAlertParser.RefMatch.SAME
    yes("rrn from sms", PaymentAlertParser.rrn("from VPA *2317@ibl (UPI 925142780111)") == "925142780111")
    yes("rrn not a +91 phone", PaymentAlertParser.rrn("call 919876543210 now") == null)
    yes("same rrn = same", PaymentAlertParser.compareRefs("925142780111", "925142780111") == R)
    yes("tail = same", PaymentAlertParser.compareRefs("925142780111", "0111") == R)
    yes("two rrn = different", PaymentAlertParser.compareRefs("925142780111", "925142780999") == PaymentAlertParser.RefMatch.DIFFERENT)
    yes("rrn vs app txn id = unknown", PaymentAlertParser.compareRefs("925142780111", "T2511171845123456") == PaymentAlertParser.RefMatch.UNKNOWN)
    yes("missing = unknown", PaymentAlertParser.compareRefs(null, "925142780111") == PaymentAlertParser.RefMatch.UNKNOWN)
    yes("accounts 6911 vs 7571 differ", PaymentAlertParser.accountsDiffer("6911", "XX7571"))
    yes("accounts 6911 vs 06911 same", !PaymentAlertParser.accountsDiffer("6911", "06911"))
    yes("one account missing = not different", !PaymentAlertParser.accountsDiffer(null, "6911"))
    val app = PaymentAlertParser.parse("PhonePe", "Received ₹240 from MOHAMMAD HAFIZ. UPI Ref No. 925142780111. Transaction ID T2511171845123456")
    yes("app notification carries the RRN, not its own id", app is PaymentAlertParser.Result.Accepted && app.reference == "925142780111")
    // Owner 2026-11-21 (Rs 3,000 RECEIVED, shown as minus): money sent / paid / credited TO YOUR account is incoming.
    check("phonepe to your bank", "Received ₹3,000", "KOTA SRINIVAS sent ₹3,000 to your ICICI Bank account", "IN 300000 payer=KOTA SRINIVAS")
    check("received sent to your a/c", null, "Received ₹3,000 from KOTA SRINIVAS. Sent to your bank account XX4321", "IN 300000")
    check("paid to your account", null, "₹3,000 received! SRINIVAS paid to your account", "IN 300000")
    check("real debit still out", null, "Paid ₹3,000 to KOTA SRINIVAS", "OUT 300000 to=KOTA SRINIVAS")
    check("icici debit with credited still out", null, "ICICI Bank Acct XX123 debited for Rs 3000.00 on 20-Nov-26; SRINIVAS credited. UPI:532012345678", "OUT 300000")
    // Incoming + outgoing words, no strong debit word = a doubtful debit (❓ on the phone, never sure).
    val mixed = PaymentAlertParser.parse(null, "Received ₹3,000 from SRINIVAS, sent to Ramesh")
    yes("mixed wording is doubtful", mixed is Result.Outgoing && mixed.doubtful)
    val sure = PaymentAlertParser.parse(null, "ICICI Bank Acct XX123 debited for Rs 3000.00; SRINIVAS credited.")
    yes("strong debit not doubtful", sure is Result.Outgoing && !sure.doubtful)
    // Owner 2026-11-21 (Airtel bill paid, voice said "3081 received"): a company thanking you for YOUR payment = money out.
    check("airtel thanks for payment", "AD-AIRTEL-S", "Thank you for the payment of Rs.3081.00 for your Airtel Postpaid number 98XXXXXX21. Txn ID 1234567890", "OUT 308100 to=AIRTEL")
    check("biller received your payment", "VM-ACTFBR", "Dear Customer, we have received your payment of Rs 3,081 towards your account 1234.", "OUT 308100 to=ACTFBR")
    check("payment received towards your bill", null, "Payment of ₹3,081 received towards your Jio bill. Thank you", "OUT 308100")
    check("your payment successful", null, "Your payment of ₹499 is successful for Airtel Xstream", "OUT 49900")
    check("payment received from a person still in", null, "Payment of ₹500 received from Ramesh", "IN 50000")
    check("hdfc credit still in", "AD-HDFCBK-S", "Credit Alert! Rs.3081.00 credited to HDFC Bank A/c XX6911 from VPA ramesh@ybl (UPI 335406702784)", "IN 308100")
    // Owner 2026-11-21: refund / bill / initiated / failed messages are explained, never money; a landed refund is money in.
    check("refund landed = in", "AX-HDFCBK-S", "Refund of Rs.499.00 credited to your HDFC Bank A/c XX6911 from AMAZON", "IN 49900")
    check("refund initiated = not money", null, "Refund of ₹499 initiated. It will be credited to your account in 5-7 working days", "IGNORED")
    check("payment initiated = not money", "AD-AIRTEL-S", "Payment of Rs 3081 initiated for your Airtel number. Txn 123456", "IGNORED")
    check("bill generated = not money", "AD-AIRTEL-S", "Your Airtel bill of Rs 3081 has been generated. Pay by 25-Nov", "IGNORED")
    yes("notice refund", PaymentAlertParser.notice(null, "Refund of ₹499 initiated. It will be credited in 5-7 days")?.kind == "refund_started")
    yes("notice pending", PaymentAlertParser.notice("AD-AIRTEL-S", "Payment of Rs 3081 initiated for your Airtel number")?.kind == "pending")
    yes("notice bill", PaymentAlertParser.notice("AD-AIRTEL-S", "Your Airtel bill of Rs 3081 has been generated")?.let { it.kind == "bill" && it.amountPaise == 308100L } == true)
    yes("notice failed", PaymentAlertParser.notice(null, "Payment of ₹200 to Ramesh failed. Money will be refunded if debited")?.kind in setOf("failed", "refund_started"))
    yes("notice suspect link", PaymentAlertParser.notice("+919876543210", "Rs 5000 credited! Click http://bit.ly/x to claim")?.kind == "suspect")
    yes("bank safety lines are not suspect", PaymentAlertParser.notice("AX-HDFCBK-S", "Rs 50 debited from A/c XX6911. Not you? Call 18002586161") == null)
    check("fraud credited click = not money", null, "Rs 5000 credited to your account! Click here to claim", "IGNORED")
    check("insurance claim credited still in", "AX-HDFCBK-S", "Rs.12,000.00 credited to HDFC Bank A/c XX6911 towards claim settlement", "IN 1200000")
    // Owner 2026-12-30: a registered sender's plain KYC / balance message was called "suspicious".
    val kyc = "Hi, we have received your updated KYC details for Airtel Payments Bank A/c from CERSAI. We will download & update our records accordingly. Thank you."
    for (from in listOf("AX-AIRBNK-S", "VM-HDFCBK-T", "AD-CERSAI-G", "JD-SBIINB"))
        yes("owner 2026-12-30: KYC note of $from is nothing", PaymentAlertParser.notice(from, kyc) == null)
    yes("the same words from a person's number are warned about", PaymentAlertParser.notice("+919876543210", kyc)?.kind == "suspect")
    yes("a registered sender with a short link is still warned about",
        PaymentAlertParser.notice("JK-ABCDEF-S", "Your A/c is blocked. Rs 5000 received. Update KYC bit.ly/x1")?.kind == "suspect")
    yes("a prize from a registered sender is still warned about",
        PaymentAlertParser.notice("JK-ABCDEF-S", "You won Rs 25,000 cashback prize, claim now")?.kind == "suspect")
    for ((from, body) in listOf(
        "AX-AIRBNK-S" to "Dear Customer, balance in your Airtel Payments Bank A/c XX1234 is Rs 512.40. Click airtel.in/bank to update KYC.",
        "VM-HDFCBK-S" to "Available Bal in HDFC Bank A/c XX1234 as on 30-DEC-26 is INR 512.40. Never share OTP or card details with anyone.",
        "BZ-SBIINB-S" to "Your A/c XXXXX1234 Avl Bal is Rs.512.40. Missed call 9223700000 for loan offers.",
    )) yes("owner 2026-12-30: balance of $from", PaymentAlertParser.balanceOnly(from, body) == PaymentAlertParser.Notice("balance", 51240L))
    yes("balance that fell low is not only a balance", PaymentAlertParser.balanceOnly("VM-HDFCBK-S",
        "Bal in A/c XX1234 is Rs 90.00. Maintain minimum balance to avoid charges.") == null)
    yes("promo sender", PaymentAlertParser.isPromoSender("VM-AIRTEL-P") && !PaymentAlertParser.isPromoSender("AD-AIRTEL-S"))
    yes("promo is not a bank", !PaymentAlertParser.isBankSender("VM-HDFCBK-P"))
    // A person's correction on a row teaches every message of the same kind (any name, any amount).
    val sk = PaymentAlertParser.skeleton("Sent ₹3,000 to RAMESH via PhonePe")
    yes("skeleton drops names", sk == PaymentAlertParser.skeleton("Sent ₹45 to SURESH KUMAR via PhonePe") && !sk.contains("ramesh"))
    val taught = PaymentAlertParser.parse(null, "Sent ₹45 to SURESH via PhonePe", learnedKinds = mapOf(sk to "in"))
    yes("correction in = incoming", taught is Result.Accepted && taught.amountPaise == 4500L)
    val none = PaymentAlertParser.parse(null, "Sent ₹45 to SURESH via PhonePe", learnedKinds = mapOf(sk to "none"))
    yes("correction none = ignored", none is Result.Ignored)
    // Owner 2026-12-14: a wording one phone learned is shared with every phone -- shapes only, bank SMS only, own wins.
    val shareMsg = "Your A/c XX1234 is updated with Rs 500.00 by NEFT from KUMAR. Avl Bal Rs 9000"
    val shareSk = PaymentAlertParser.skeleton(shareMsg)
    yes("shared shape has no names or numbers", PaymentAlertParser.shareableShape(shareSk) && !shareSk.contains("kumar") && !shareSk.contains("1234"))
    yes("a name is never shareable", !PaymentAlertParser.shareableShape("received from ramesh ₹#"))
    yes("sender base", PaymentAlertParser.senderBase("AD-HDFCBK-S") == "HDFCBK" && PaymentAlertParser.senderBase("VM-HDFCBK-P") == null &&
        PaymentAlertParser.senderBase("com.phonepe.app") == null)
    val shared = mapOf("HDFCBK" to mapOf(shareSk to "in"))
    yes("shared in counts for the same bank", PaymentAlertParser.kindsFor(emptyMap(), shared, "JD-HDFCBK-S", shareMsg, false)[shareSk] == "in")
    yes("shared never for another sender", PaymentAlertParser.kindsFor(emptyMap(), shared, "AD-ICICIB-S", shareMsg, false).isEmpty())
    yes("shared never for an app notification", PaymentAlertParser.kindsFor(emptyMap(), shared, "PhonePe", shareMsg, false).isEmpty())
    yes("own answer wins", PaymentAlertParser.kindsFor(mapOf(shareSk to "out"), shared, "JD-HDFCBK-S", shareMsg, false)[shareSk] == "out")
    val sharedNone = mapOf("HDFCBK" to mapOf(shareSk to "none"))
    yes("shared none only stops the question", PaymentAlertParser.kindsFor(emptyMap(), sharedNone, "JD-HDFCBK-S", shareMsg, false).isEmpty() &&
        PaymentAlertParser.kindsFor(emptyMap(), sharedNone, "JD-HDFCBK-S", shareMsg, true)[shareSk] == "none")
    val shareFake = "Your A/c XX1234 is updated with Rs 500.00 by NEFT. Open bit.ly/abc"
    yes("shared never for a fake-looking text", PaymentAlertParser.kindsFor(emptyMap(),
        mapOf("HDFCBK" to mapOf(PaymentAlertParser.skeleton(shareFake) to "in")), "JD-HDFCBK-S", shareFake, false).isEmpty())
    // Owner 2026-11-22 (HDFC "Bill Paid!" SMS was kept only as a "bill generated" note): a bill that WAS paid is money
    // that went out -- every bank, UPI app and biller. (Numbers below are made up.)
    check("hdfc bill paid", "AD-HDFCBK-S", "Bill Paid!\nAPCPDC Ele Bill 1234567890123 of Rs. 962.00 paid on 22-Nov-2026 from HDFC Bank Account XXXXXXXXXX1234.\nBillPay Ref: HGANP0AAAA0012345678", "OUT 96200 to=APCPDC Ele Bill acct=1234")
    check("hdfc bill paid 1941", "JD-HDFCBK-S", "Bill Paid!\nAPCPDC Ele Bill 1234567890456 of Rs. 1941.00 paid on 22-Nov-2026 from HDFC Bank Account XXXXXXXXXX1234.\nBillPay Ref: HGANP0BBBB0012345679", "OUT 194100 to=APCPDC Ele Bill acct=1234")
    val hd = PaymentAlertParser.parse("AD-HDFCBK-S", "Bill Paid!\nAPCPDC Ele Bill 1234567890123 of Rs. 962.00 paid on 22-Nov-2026 from HDFC Bank Account XXXXXXXXXX1234.\nBillPay Ref: HGANP0AAAA0012345678")
    yes("bank bill paid = a paid bill from the person's own account", hd is Result.Outgoing && hd.bill && hd.ownAccount && !hd.biller && !hd.doubtful)
    check("icici bill payment made", "VM-ICICIT-S", "Dear Customer, bill payment of Rs 962.00 for APSPDCL has been made from your ICICI Bank Account XX123. Ref no 123456789.", "OUT 96200 to=APSPDCL acct=123")
    check("sbi bill payment successful", "AD-SBIINB-S", "Your bill payment of Rs.962.00 towards APCPDCL is successful. Ref No. SB123456. -SBI", "OUT 96200 to=APCPDCL")
    check("axis bill payment", null, "Bill payment for APSPDCL of INR 962.00 is successful from A/c no. XX1234 on 22-11-26. Axis Bank", "OUT 96200 to=APSPDCL acct=1234")
    check("kotak bill payment", null, "Bill Payment of Rs 962.00 to APCPDCL from Kotak Bank AC X1234 is successful. Ref 123456", "OUT 96200 to=APCPDCL acct=1234")
    check("phonepe bill app", "Bill Payment Successful", "₹962 paid for APCPDCL electricity bill", "OUT 96200 to=APCPDCL electricity")
    check("paytm bill app", null, "Electricity bill payment of ₹962 is successful", "OUT 96200")
    check("amazon pay bill", null, "Your bill payment of ₹962 for APSPDCL was successful", "OUT 96200 to=APSPDCL")
    check("bill of amount paid", null, "Electricity bill of ₹962 paid successfully", "OUT 96200 to=Electricity")
    check("payment towards bill successful", null, "Payment of Rs 962 towards your electricity bill is successful", "OUT 96200 to=electricity")
    check("water bill paid te sender", "VK-HMWSSB-S", "Your water bill of Rs.450 has been paid. Receipt No 778899", "OUT 45000 to=water")
    // The company's own receipt (electricity / water / gas boards name the service number, not "your").
    check("discom receipt towards sc no", "AD-APCPDC-S", "Dear Consumer, Rs.962 received towards SC No 1234567890123 on 22-11-2026. Receipt No 998877. Thank you", "OUT 96200 to=APCPDC")
    check("discom payment received for sc no", "AD-APCPDC-S", "Payment of Rs.962 received for SC No 1234567890123. Receipt No 998877", "OUT 96200 to=APCPDC")
    check("bill payment received", "VM-APCPDC", "Bill payment of Rs 962 received successfully. Receipt 123", "OUT 96200 to=APCPDC")
    val ack = PaymentAlertParser.parse("AD-APCPDC-S", "Dear Consumer, Rs.962 received towards SC No 1234567890123 on 22-11-2026. Receipt No 998877")
    yes("company receipt = biller, not the bank's word", ack is Result.Outgoing && ack.biller && !ack.bill && !ack.ownAccount)
    // Any service payment that is DONE from the person's own account (recharge, premium, transfer ...).
    check("recharge from own account", null, "Recharge of Rs 299 for 98XXXXXX21 is successful from your HDFC Bank A/c XX1234", "OUT 29900 to=null acct=1234")
    check("paid from own account", null, "Rs 500 paid from A/c XX1234 to RAMESH on 22-11-26", "OUT 50000 to=RAMESH acct=1234")
    check("premium from own account", null, "Payment of Rs 2,500 for LIC premium has been made from your SBI A/c XX1234", "OUT 250000")
    check("premium paid", null, "Your LIC premium of Rs 2,500 for policy 123456789 has been paid successfully", "OUT 250000")
    check("emi paid from own account", null, "EMI of Rs 2,500 for loan a/c XX12 has been paid from your A/c XX1234", "OUT 250000")
    check("lender got the emi", "AD-BAJAJF-S", "Your EMI of Rs 2,500 for loan XX12 has been received. Thank you", "OUT 250000 to=BAJAJF")
    // The payer's own success message without the word "bill" (was read as money RECEIVED).
    check("payment to biller successful", "PhonePe", "Payment of ₹962 to APCPDCL successful", "OUT 96200 to=APCPDCL")
    check("payment for service successful", null, "Gas booking payment of Rs 950 for Indane is successful. Paid via UPI", "OUT 95000 to=Indane")
    check("payment for your order successful", null, "Payment of ₹350 for your order was successful", "OUT 35000")
    check("payment successful from a person stays in", null, "Payment of ₹500 to your account from Ramesh is successful", "IN 50000")
    check("payment for order stays as it was", null, "Payment of ₹500 for order 123 was successful", "IN 50000")
    check("paid to a card", "CRED", "paid ₹5,000 to HDFC Bank credit card. payment successful", "OUT 500000 to=null")
    check("autopay done", "AD-HDFCBK-S", "HDFC Bank: Autopay (E-mandate) of Rs 199 towards Netflix is successfully processed from your Credit Card ending 1234", "OUT 19900 to=Netflix")
    // The bank's own debit SMS is money that left -- whatever it was FOR (these were dropped for the words EMI / loan / recharge).
    check("emi debit sms", "AD-HDFCBK-S", "Rs 1,941 debited from A/c XX1234 towards EMI of loan", "OUT 194100 to=null acct=1234")
    check("emi debited from your account", "AD-HDFCBK-S", "EMI of Rs 2,500 for loan a/c XX12 has been debited from your A/c XX1234", "OUT 250000")
    check("recharge debit sms", "AD-HDFCBK-S", "Rs 299 debited from A/c XX1234 for Jio recharge on 22-11-26", "OUT 29900")
    check("bill payment debit sms", "AD-HDFCBK-S", "Rs 962.00 debited from A/c XX1234 towards bill payment of APCPDCL on 22-11-26", "OUT 96200")
    check("card dues debit sms", "AD-HDFCBK-S", "Rs 5,000 debited from A/c XX1234 towards credit card dues", "OUT 500000")
    check("you paid for recharge", "Google Pay", "You paid ₹299 for Jio recharge", "OUT 29900")
    check("sbi has a debit by transfer", "AD-SBIBNK-S", "Dear Customer, Your A/C XXXXX1234 has a debit by transfer of Rs 962.00 on 22/11/26. Avl Bal Rs 5,000.00.-SBI", "OUT 96200 to=null acct=1234")
    check("emi will be debited = not yet", "AD-HDFCBK-S", "EMI of Rs 2,500 will be debited from your A/c XX1234 on 05-Dec. Maintain balance", "IGNORED")
    check("emi is due, to be debited", "AD-HDFCBK-S", "Your EMI of Rs 2,500 is due on 05-Dec-2026. Amount to be debited from A/c XX1234", "IGNORED")
    check("loan advert", "AD-HDFCBK-S", "Pre-approved loan of Rs 5,00,000. Apply now, EMI debited monthly from your account", "IGNORED")
    check("loan disbursed, fee debited = not a payment of the loan amount", "AD-HDFCBK-S", "Your loan of Rs 50,000 has been disbursed and credited to your A/c XX1234. Processing fee of Rs 590 debited", "IGNORED")
    check("debit failed for emi", "AD-HDFCBK-S", "EMI of Rs 2,500 could not be debited from A/c XX1234: debit failed. Please pay", "IGNORED")
    // Company receipts in every wording.
    check("discom paid for usc", "AD-TSSPDC-S", "TSSPDCL: Rs.1941 paid for USC No 123456789 on 22-11-2026, Receipt No 123. Thank you", "OUT 194100 to=TSSPDC")
    check("card payment received", "AD-HDFCBK-S", "Payment of Rs 5,000 received on your HDFC Bank Credit Card ending 1234 on 22-11-26. Thank you", "OUT 500000")
    check("insurer got the premium", "AD-LICIND-S", "Premium of Rs.2500 for policy 123456789 received on 22/11/2026. Next due 02/2027", "OUT 250000 to=LICIND")
    check("emi received from a person is not my payment", null, "EMI amount Rs 2,500 received from Ramesh", "IGNORED")
    check("done, biller updates later", null, "Bill payment of Rs 962 for APCPDCL is successful. It will be updated at the biller's end in 2 working days", "OUT 96200 to=APCPDCL")
    check("premium paid, next due named", "AD-LICIND-S", "Premium of Rs.2500 for policy 123456789 paid successfully. Next due 02/2027", "OUT 250000")
    // A shop's own message about money that CAME IN is never a company receipt.
    check("received towards a bill from a person stays in", null, "Rs.500 received towards bill no 12 from Ramesh", "IN 50000")
    check("bill payment received from a person is not my payment", null, "Bill payment of Rs 500 received from Ramesh", "IGNORED")
    check("received for consumer from a person stays in", null, "Rs 500 received for consumer no 12 from Ramesh Kumar", "IN 50000")
    check("received, settlement later stays in", "Paytm for Business", "Received ₹500 from Ramesh. Settlement will be processed tomorrow", "IN 50000 payer=Ramesh")
    check("payment to your shop is not my payment out", null, "Payment of ₹500 to your shop is successful", "IN 50000")
    check("operator recharge message stays ignored", null, "Recharge of Rs 299 successful. Validity 28 days", "IGNORED")
    // NOT paid: generated / due / failed / pending / asked for / an offer -- never money that went out.
    check("bill generated ignore if paid", "AD-APCPDC-S", "Your electricity bill of Rs 962 is generated. Due date 05-12-2026. Please ignore if already paid.", "IGNORED")
    check("bill payment failed", null, "Bill payment of Rs 962 for APSPDCL failed. Amount will be refunded in 3 days", "IGNORED")
    check("bill payment pending", null, "Your bill payment of Rs 962 for APSPDCL is pending. We will update you", "IGNORED")
    check("pay your bill offer", null, "Pay your electricity bill of Rs 962 now and get cashback", "IGNORED")
    check("bill not paid yet", null, "Your APCPDCL bill of Rs 962 is not paid. Pay now to avoid disconnection", "IGNORED")
    check("payment can be made", null, "Dear customer, bill of Rs 962 for Nov. Payment can be made online or at the counter", "IGNORED")
    check("otp for bill payment", null, "123456 is OTP for bill payment of Rs 962 from your A/c XX1234. Do not share", "IGNORED")
    check("autopay will be processed", null, "Autopay of Rs 199 for Netflix will be processed from A/c XX1234 on 5 Dec", "IGNORED")
    // Money that came IN stays in, whatever it says about a bill.
    check("paid you for bill stays in", null, "Ramesh paid you ₹500 for bill 12", "IN 50000 payer=Ramesh")
    check("somebody else paid a bill = not my money out", null, "Ramesh paid ₹500 for bill 12", "IGNORED")
    check("bill paid by another person", null, "Bill 12 of Rs 500 paid by Ramesh via UPI", "IGNORED")
    check("bill that only names the last payment", "AD-APCPDC-S", "Bill for SC 1234567890123: Rs 962. Last paid Rs 900 on 20-Oct", "IGNORED")
    check("refund of a paid bill = in", "AX-HDFCBK-S", "Refund of Rs.962.00 for your bill paid on 20-Nov credited to your HDFC Bank A/c XX1234", "IN 96200")
    yes("failed bill = failed / refund note", PaymentAlertParser.notice(null, "Bill payment of Rs 962 for APSPDCL failed. Amount will be refunded in 3 days")?.kind in setOf("failed", "refund_started"))
    // One bill, several messages: the bank's "Bill Paid" SMS (billpay), its debit SMS (sms) and the company's receipt (biller).
    yes("debit sms 2 min after bill paid sms = same", PaymentAlertParser.samePaymentWindow("sms", listOf("billpay"), 2 * min))
    yes("bill paid sms 2 min after debit sms = same", PaymentAlertParser.samePaymentWindow("billpay", listOf("sms"), 2 * min))
    yes("company receipt 45 min after bill paid sms = same", PaymentAlertParser.samePaymentWindow("biller", listOf("billpay"), 45 * min))
    yes("app message 5 min before bill paid sms = same", PaymentAlertParser.samePaymentWindow("billpay", listOf("upi"), 5 * min))
    yes("debit sms 30 min away from the bill paid sms = another payment", !PaymentAlertParser.samePaymentWindow("sms", listOf("billpay"), -30 * min))
    yes("two bill paid sms never join", !PaymentAlertParser.samePaymentWindow("billpay", listOf("billpay"), 0))
    yes("bill paid sms 20 min after app = new", !PaymentAlertParser.samePaymentWindow("billpay", listOf("upi"), 20 * min))
    // Bill generated / due: "ignore if already paid" is not a payment; an SMS sender id is shown as the company's name.
    val gen = PaymentAlertParser.dueReminder("AD-APCPDC-S", "Dear Consumer, your bill for SC No 1234567890123 is Rs.962.00. Due date 05-12-2026. Please ignore if already paid.", 2026)
    yes("bill generated with 'ignore if paid' = a due", gen?.amountPaise == 96200L && gen.dueDate == "2026-12-05" && gen.label == "APCPDC")
    val gen2 = PaymentAlertParser.dueReminder("VM-AIRTEL-S", "Your Airtel bill of Rs 499 is generated. Pay by 25-Nov-2026. If you have already paid, kindly ignore.", 2026)
    yes("pay by + 'if already paid ignore' = a due", gen2?.amountPaise == 49900L && gen2.dueDate == "2026-11-25")
    val gen3 = PaymentAlertParser.dueReminder("AD-AIRTEL-S", "Your Airtel bill dated 20-Nov-26 for Rs 499 is generated. Due date 05-Dec-26.", 2026)
    yes("the date after 'due date' is the due date, not the bill's own date", gen3?.dueDate == "2026-12-05" && gen3.amountPaise == 49900L && gen3.label == "AIRTEL")
    val gen4 = PaymentAlertParser.dueReminder("AD-APCPDC-S", "Bill dt 01-11-2026 for SC 1234567890123: Rs.962 payable by 15-11-2026", 2026)
    yes("payable by", gen4?.dueDate == "2026-11-15")
    yes("a paid bill is not a due", PaymentAlertParser.dueReminder("AD-HDFCBK-S", "Bill Paid! APCPDC Ele Bill 1234567890123 of Rs. 962.00 paid on 22-Nov-2026 from HDFC Bank Account XXXXXXXXXX1234.", 2026) == null)
    yes("bill generated without a date = a bill note", PaymentAlertParser.notice("AD-APCPDC-S", "Your electricity bill of Rs 962 has been generated for Nov-2026")?.kind == "bill")
    // Owner 2026-11-22 ("refunds, credits, cancel, generated, autopay ... read those words too; a fake one = warn")
    check("cashback landed = in", "AX-HDFCBK-S", "Rs.50.00 cashback credited to your HDFC Bank A/c XX1234 on 22-11-26", "IN 5000")
    check("cashback offer = ignored", null, "Win up to ₹100 cashback on your next recharge!", "IGNORED")
    check("interest credited = in", "AX-SBIINB-S", "Interest of Rs 120.00 credited to your A/c XX1234 on 22-11-26", "IN 12000")
    yes("cashback is spoken as cashback", (PaymentAlertParser.parse("AX-HDFCBK-S", "Rs.50.00 cashback credited to your HDFC Bank A/c XX1234") as? Result.Accepted)?.bonus == "cashback")
    yes("interest is spoken as interest", (PaymentAlertParser.parse("AX-SBIINB-S", "Interest of Rs 120.00 credited to your A/c XX1234") as? Result.Accepted)?.bonus == "interest")
    yes("a plain credit has no bonus", (PaymentAlertParser.parse(null, "Ramesh paid you ₹250") as? Result.Accepted)?.bonus == null)
    check("cancelled payment = not money", null, "Your payment of ₹300 to Ramesh was cancelled", "IGNORED")
    yes("notice cancelled", PaymentAlertParser.notice(null, "Your payment of ₹300 to Ramesh was cancelled")?.kind == "cancelled")
    yes("notice request", PaymentAlertParser.notice(null, "Ramesh has requested ₹2,000 from you. Approve on PhonePe")?.let { it.kind == "request" && it.amountPaise == 200000L } == true)
    yes("notice collect request", PaymentAlertParser.notice("AX-HDFCBK-S", "Collect request of Rs 500 from ramesh@ybl is pending for approval")?.kind == "request")
    yes("notice autopay set up", PaymentAlertParser.notice(null, "Your AutoPay mandate of Rs 499 for Netflix has been successfully created")?.kind == "autopay")
    yes("notice autopay stopped", PaymentAlertParser.notice(null, "Your AutoPay of Rs 499 for Netflix has been revoked")?.kind == "autopay_off")
    yes("autopay to run later stays a pending note", PaymentAlertParser.notice(null, "Autopay of Rs 199 for Netflix will be processed from A/c XX1234 on 5 Dec")?.kind == "pending")
    yes("refund started stays refund_started", PaymentAlertParser.notice(null, "Refund of ₹499 initiated. It will be credited in 5-7 days")?.kind == "refund_started")
    // What the phone SAYS: never the "received" words for a notice.
    yes("bill paid voice te", PaymentAlertParser.billPaidParts(413300, "te", "Bajaj Finance", true).joinToString(" ") == "Bajaj Finance లోన్ వాయిదా 4133 రూపాయలు కట్టారు.")
    yes("bill paid voice en", PaymentAlertParser.billPaidParts(96200, "en", null, false).joinToString(" ") == "Bill of 962 rupees paid.")
    yes("cashback voice te", PaymentAlertParser.bonusParts(5000, "te", "cashback").joinToString(" ") == "50 రూపాయలు క్యాష్‌బ్యాక్ ఖాతాలో పడింది.")
    for (k in listOf("refund_started", "pending", "failed", "cancelled", "bill", "autopay", "autopay_off", "request", "suspect")) {
        for (lang in listOf("te", "hi", "en", "ta")) {
            val said = PaymentAlertParser.noticeParts(k, 29900, lang).joinToString(" ")
            yes("notice voice $k $lang", said.isNotBlank() && !said.contains("జమ") && !said.contains("అందింది") &&
                !said.contains("received", ignoreCase = true))
        }
    }
    yes("fake warning without an amount", PaymentAlertParser.noticeParts("suspect", null, "te").first().startsWith("జాగ్రత్త"))
    yes("voice kind of a notice", PaymentAlertParser.voiceKindOf("refund_started") == "pending" &&
        PaymentAlertParser.voiceKindOf("cancelled") == "failed" && PaymentAlertParser.voiceKindOf("bill") == "due" &&
        PaymentAlertParser.voiceKindOf("suspect") == "fake" && PaymentAlertParser.voiceKindOf("autopay_off") == "autopay")
    // Owner 2026-11-22 (a JK-xxxxx-S "DEPOSIT SUCCESS ... Rs.8,551,00 ... A/c: <10 digits> ... bit.ly" SMS was said and
    // counted as ₹8,55,100 received). Made-up numbers only.
    val fake = "TRADESFORNSEBILLAMT\nDEPOSIT SUCCESS\nA/c: 9000012345\nTime: 18:20 PM\nAmount: Rs.8,551,00\nStatus: RECEIVED\nOpen: bit.ly/4kYG0he\n-EXAMPLESECURITIES"
    val fakeNoLink = fake.replace("\nOpen: bit.ly/4kYG0he", "")
    check("fake deposit SMS = never money", "JK-ABCDEF-S", fake, "IGNORED")
    check("fake deposit SMS without its link = never money", "JK-ABCDEF-S", fakeNoLink, "IGNORED")
    yes("fake deposit = a ⚠️ warning, no amount (the amount itself is broken)",
        PaymentAlertParser.notice("JK-ABCDEF-S", fakeNoLink)?.let { it.kind == "suspect" && it.amountPaise == null } == true)
    yes("fake signs", PaymentAlertParser.fakeSigns(fake) == listOf("link", "bad_amount", "open_account"))
    yes("an earlier confirmed wording does not make a fake one money",
        PaymentAlertParser.parse("JK-ABCDEF-S", fakeNoLink, learnedIn = listOf(PaymentAlertParser.template(fakeNoLink))) is Result.Ignored)
    yes("the person's own 'wrong -> came in' on that message still wins",
        PaymentAlertParser.parse("JK-ABCDEF-S", fakeNoLink, learnedKinds = mapOf(PaymentAlertParser.skeleton(fakeNoLink) to "in")) is Result.Accepted)
    check("whole account number + received = never money", "JK-ABCDEF-S", "Rs.5,000.00 received in A/c No. 9000012345 Status: SUCCESS", "IGNORED")
    check("tinyurl credit = never money", null, "Rs 2,000 credited to your account. Open tinyurl.com/abcd to claim", "IGNORED")
    for (g in listOf("8,55,100", "855,100", "8551", "8551.00", "1,00,000.50", "12,34,567", "500,")) yes("amount $g is well grouped", PaymentAlertParser.wellGrouped(g))
    for (g in listOf("8,551,00", "85,5100", "1,0000")) yes("amount $g is broken", !PaymentAlertParser.wellGrouped(g))
    check("real credit 8,551.00 stays money", "AX-HDFCBK-S", "Rs.8,551.00 credited to your A/c XX1234 on 22-11-26 by UPI", "IN 855100")
    check("real NEFT from a broker stays money", "AX-SBIINB-S", "Rs 1,00,000.00 credited to A/c XXXXXX1234 by NEFT from EXAMPLE SECURITIES LTD", "IN 10000000")
    check("bank's own link line is cut, credit stays", "AX-HDFCBK-S", "Rs.500.00 credited to A/c XX1234 on 22-11-26. Not you? Visit https://hdfcbk.io/a/x", "IN 50000")
    check("EMI debit with a whole loan number stays a debit", "AX-HDFCBK-S", "Rs 4,133.00 debited from A/c XX1234 towards loan account 123456789012 EMI on 22-11-26", "OUT 413300")
    // ---------------------------------------------------------------- ONE payment = ONE voice (owner's real reports)
    // Owner 2026-11-22: notification first (name on it), the bank SMS an HOUR later -> the SMS was spoken again.
    Sim().run {
        get(PHONEPE, "upi", null, "MOHAMMAD HAFIZ (9502072317@ibl) sent you ₹300", 0)
        val late = get(SMS, "sms", "JD-HDFCBK-S", "Rs.300.00 credited to HDFC Bank A/c XX6911 on 22-11-26 from VPA 9502072317@ibl (UPI 532612345678)", 60)
        yes("notification, then bank SMS 1 h later = spoken once", late == "joined" && spoken == 1 && rows.size == 1)
        yes("the first voice has the payer's name", rows[0].payer == "MOHAMMAD HAFIZ")
    }
    // Owner 2026-11-22: bank SMS first, the app's notification later -> the notification was spoken again.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.300.00 credited to HDFC Bank A/c XX6911 on 22-11-26 from VPA *2317@ibl (UPI 532612345678)", 0)
        val late = get(PHONEPE, "upi", null, "MOHAMMAD HAFIZ (9502072317@ibl) sent you ₹300", 75)
        yes("bank SMS, then notification 75 min later = spoken once", late == "joined" && spoken == 1)
    }
    // Same, with nothing in common but the amount (SBI SMS has no payer): still one voice within 2 h.
    Sim().run {
        get(PHONEPE, "upi", "Received ₹300", "Bhagya sent ₹300 to you.", 0)
        val late = get(SMS, "sms", "JD-SBIUPI-S", "Dear SBI UPI User, ur A/cX1234 credited by Rs300 on 22Nov26 by (Ref no 532612345678)", 70)
        yes("no clue, SMS 70 min later = spoken once", late == "joined" && spoken == 1)
    }
    // The bank's own app notification very late after an SMS + PhonePe pair: joined by the payer's name.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.300.00 credited to HDFC Bank A/c XX6911 on 22-11-26 (UPI 532612345678)", 0)
        get(PHONEPE, "upi", null, "MOHAMMAD HAFIZ (9502072317@ibl) sent you ₹300", 1)
        val late = get(HDFC_APP, "bank", null, "You have received Rs.300.00 from MOHAMMAD HAFIZ", 150)
        yes("late bank app 2.5 h later, same payer = silent", late == "joined" && spoken == 1)
    }
    // QR safety: ANOTHER customer's ₹300 (QR = SMS only) 30 min after a PhonePe ₹300 must still be spoken.
    Sim().run {
        get(PHONEPE, "upi", null, "MOHAMMAD HAFIZ (9502072317@ibl) sent you ₹300", 0)
        val qr = get(SMS, "sms", "JD-HDFCBK-S", "Rs.300.00 credited to HDFC Bank A/c XX6911 on 22-11-26 from VPA *akar@ibl (UPI 532612349999)", 30)
        val own = get(SMS, "sms", "JD-HDFCBK-S", "Rs.300.00 credited to HDFC Bank A/c XX6911 on 22-11-26 from VPA 9502072317@ibl (UPI 532612345678)", 50)
        yes("another payer's QR ₹300 = spoken", qr == "spoken")
        yes("the first payer's late SMS joins HIS row", own == "joined" && spoken == 2 && rows[0].kinds.contains("sms"))
    }
    // Two different RRNs are two payments, whatever the time.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.300.00 credited to HDFC Bank A/c XX6911 (UPI 532612345678)", 0)
        val second = get(HDFC_APP, "bank", null, "Rs.300.00 credited to A/c XX6911 UPI Ref 532612340000", 5)
        yes("different RRN = second payment spoken", second == "spoken" && spoken == 2)
    }
    // Rs 1 + Rs 1 from the same app a minute apart = two payments (owner 2026-11-15).
    Sim().run {
        get(PHONEPE, "upi", null, "Bhagya sent ₹1 to you.", 0)
        val second = get(PHONEPE, "upi", null, "Bhagya sent ₹1 to you.", 1)
        yes("same app, same amount twice = two voices", second == "spoken" && spoken == 2)
    }
    // Two SMS-only ₹500 payments, then a notification: it joins the CLOSEST one, the count stays right.
    Sim().run {
        get(SMS, "sms", "JD-SBIUPI-S", "Dear SBI UPI User, ur A/cX1234 credited by Rs500 on 22Nov26 by (Ref no 532612340001)", 0)
        get(SMS, "sms", "JD-SBIUPI-S", "Dear SBI UPI User, ur A/cX1234 credited by Rs500 on 22Nov26 by (Ref no 532612340002)", 85)
        val note = get(PHONEPE, "upi", "Received ₹500", "Bhagya sent ₹500 to you.", 86)
        yes("notification joins the closest SMS", note == "joined" && spoken == 2 && rows[1].kinds.contains("upi") && !rows[0].kinds.contains("upi"))
    }
    // A different account tail is a different payment.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.300.00 credited to HDFC Bank A/c XX6911 on 22-11-26", 0)
        val other = get(HDFC_APP, "bank", null, "Rs.300.00 credited to A/c XX7571", 3)
        yes("another account = spoken", other == "spoken")
    }
    // Owner 2026-11-23 (PhonePe "2 new completed transaction updates": last night's ₹3,000 that CAME IN and
    // yesterday's ₹3,360 that went to someone were read as ONE message -- "₹3,000 went to <that someone>", spoken
    // 9 h after the money had come in): a payment app's SUMMARY of several transactions is several messages, each
    // read alone; it tells EARLIER payments, so it never speaks as new money. (Names and numbers are made up.)
    val sumTitle = "2 new completed transaction updates"
    val sumText = "· KOTA SRINIVAS RAO has sent ₹3,000 to your bank account HDFC Bank-4321\n· ₹3,360 has been sent to mahesh"
    check("summary read whole is never one payment", sumTitle, sumText, "IGNORED")
    val sumLines = PaymentAlertParser.digestLines(sumTitle, sumText)
    yes("summary = its two lines", sumLines.size == 2)
    check("summary line 1 = money in", null, sumLines.getOrElse(0) { "" }, "IN 300000 payer=KOTA SRINIVAS RAO acct=4321")
    check("summary line 2 = money out", null, sumLines.getOrElse(1) { "" }, "OUT 336000 to=mahesh")
    yes("heading inside the text", PaymentAlertParser.digestLines(null, "3 new payments\nRamesh sent ₹10 to you\nPaid ₹20 to Ravi\nSuresh sent ₹30 to you").size == 3)
    yes("bullet points without a heading", PaymentAlertParser.digestLines("PhonePe", "• Ramesh sent ₹10 to you • Paid ₹20 to Ravi").size == 2)
    yes("one transaction is not a summary", PaymentAlertParser.digestLines("1 new transaction update", "· Ramesh has sent ₹10 to your bank account").isEmpty())
    yes("bank SMS + balance line is not a summary", PaymentAlertParser.digestLines("JD-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX1234\nAvl Bal Rs.5,230.00").isEmpty())
    yes("multi-line debit SMS is not a summary", PaymentAlertParser.digestLines("JD-HDFCBK-S", "Sent Rs.100.00\nFrom HDFC Bank A/C *1234\nTo RAMESH\nOn 15/11/26").isEmpty())
    yes("amount + balance in one sentence is not a summary", PaymentAlertParser.digestLines(null, "Rs 500 credited to A/c XX1234. Avl Bal Rs 5,230").isEmpty())
    yes("two lines, no heading, no bullets = one message", PaymentAlertParser.digestLines("Payment update", "Paid ₹500 to Ramesh\nCashback ₹10 earned").isEmpty())
    check("multi-line debit SMS still read as before", "JD-HDFCBK-S", "Sent Rs.100.00\nFrom HDFC Bank A/C *1234\nTo RAMESH\nOn 15/11/26", "OUT 10000 to=RAMESH acct=1234")
    yes("account after 'Bank-'", PaymentAlertParser.accountTail("to your bank account HDFC Bank-4321") == "4321")
    yes("a phone number after 'Bank -' is not an account", PaymentAlertParser.accountTail("Call HDFC Bank - 1800 258 6161") == null)
    yes("names clash only when no word is shared", PaymentAlertParser.namesClash("RAMESH", "SURESH KUMAR") &&
        !PaymentAlertParser.namesClash("mahesh", "MAHESH BABU") && !PaymentAlertParser.namesClash(null, "RAMESH"))
    // The notification's pieces: the same summary in two layouts is read ONCE; lines in separate pieces need a heading.
    yes("same summary in text + big text = its two lines, not four", PaymentAlertParser.digestLinesOf(sumTitle,
        listOf(sumText.replace("\n", " "), sumText, sumLines.last())).size == 2)
    yes("lines in separate pieces under a counting heading", PaymentAlertParser.digestLinesOf(sumTitle,
        listOf("KOTA SRINIVAS RAO has sent ₹3,000 to your bank account HDFC Bank-4321", "₹3,360 has been sent to mahesh",
            "₹3,360 has been sent to mahesh")).size == 2)
    yes("text + longer big text of ONE payment is not a summary", PaymentAlertParser.digestLinesOf("Money received",
        listOf("Ramesh sent ₹500 to you", "Ramesh sent ₹500 to you. Tap to see details")).isEmpty())
    yes("one payment told two ways, no counting heading = not a summary", PaymentAlertParser.digestLinesOf("PhonePe",
        listOf("You received ₹500", "Ramesh sent ₹500 to your bank account")).isEmpty())
    // The reported morning: debit SMS yesterday, credit SMS last night, the app's summary 9.5 h later.
    Sim().run {
        any(SMS, "sms", "JD-HDFCBK-S", "Sent Rs.3360.00 From HDFC Bank A/C *4321 To MAHESH BABU On 22/11/26 Ref 532612340777", 0)
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.3000.00 credited to HDFC Bank A/c XX4321 on 22-11-26 (UPI 532612345111)", 300)
        val said = spoken
        val r = summary(PHONEPE, "upi", sumTitle, sumText, 873)
        yes("summary 9.5 h later: both lines join their rows", r == listOf("joined", "joined"))
        yes("summary: nothing spoken, no new row", spoken == said && rows.size == 2)
        yes("summary: the payer's name fills the bank SMS row", rows[1].payer == "KOTA SRINIVAS RAO" && rows[1].direction == "in")
        val again = summary(PHONEPE, "upi", "3 new completed transaction updates", sumText + "\n· ₹500 has been sent to Ravi", 900)
        yes("the summary again with one more line: old lines stay silent, the new one is written late",
            again == listOf("joined", "joined", "late") && spoken == said && rows.size == 3)
    }
    // The app told the payment at the time; its own summary later repeats it (same app = still the same money).
    Sim().run {
        get(PHONEPE, "upi", "Received ₹3,000", "KOTA SRINIVAS RAO has sent ₹3,000 to your bank account HDFC Bank-4321", 0)
        val r = summary(PHONEPE, "upi", sumTitle, sumText, 500)
        yes("summary repeats the app's own earlier message = silent", r.getOrNull(0) == "joined")
        yes("a line nobody told before = written late, never said as new money", r.getOrNull(1) == "late" && spoken == 1 && rows.size == 2)
    }
    // Rs 1 + Rs 1 (owner 2026-11-15) inside a summary: one row each; a second equal line with no row = a missed payment.
    Sim().run {
        get(PHONEPE, "upi", null, "Bhagya sent ₹1 to you.", 0)
        get(PHONEPE, "upi", null, "Bhagya sent ₹1 to you.", 1)
        val r = summary(PHONEPE, "upi", sumTitle, "· Bhagya has sent ₹1 to your bank account HDFC Bank-4321\n· Bhagya has sent ₹1 to your bank account HDFC Bank-4321", 300)
        yes("two equal lines take the two rows, one each", r == listOf("joined", "joined") && rows.size == 2 && spoken == 2)
    }
    Sim().run {
        get(PHONEPE, "upi", null, "Bhagya sent ₹1 to you.", 0)
        val r = summary(PHONEPE, "upi", sumTitle, "· Bhagya has sent ₹1 to your bank account HDFC Bank-4321\n· Bhagya has sent ₹1 to your bank account HDFC Bank-4321", 300)
        yes("two equal lines, one row: the second is a payment the phone missed", r == listOf("joined", "late") && rows.size == 2 && spoken == 1)
    }
    // Another person's payment of the same amount is not swallowed by a summary line; an old row is out of reach.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX4321 on 22-11-26 from VPA ramesh@ybl (UPI 532612345222)", 0)
        val r = summary(PHONEPE, "upi", sumTitle, "· SURESH KUMAR has sent ₹500 to your bank account HDFC Bank-4321\n· ₹20 has been sent to Ravi", 600)
        yes("a different person's same amount = his own (late) row", r.getOrNull(0) == "late" && rows.size == 3)
    }
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.3000.00 credited to HDFC Bank A/c XX4321 on 20-11-26 (UPI 532612345333)", 0)
        val r = summary(PHONEPE, "upi", sumTitle, sumText, 49 * 60)
        yes("a row older than two days is not the summary's payment", r.getOrNull(0) == "late")
    }
    // Owner 2026-11-25 (own ₹6,500 paid at 14:03: the bank's debit SMS came at once, PhonePe's notification of the SAME
    // payment came at 22:10 -- 8 hours late -- and was said + written again as new money going out). Money the person
    // SENT: the bank's debit SMS and a UPI / bank app's message of the same amount join silently up to a day apart, in
    // any order, unless the two names clash. Money RECEIVED keeps the 2 h / 6 h windows (two customers, same amount).
    Sim().run {
        any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.6500.00 From HDFC Bank A/C *1234 To RAVI TEJA On 25/11/26 Ref 532912345678", 0)
        val late = any(PHONEPE, "upi", "Paid ₹6,500", "Payment of ₹6,500 to RAVI TEJA is successful", 8 * 60 + 7)
        yes("own debit: app notification 8 h after the bank SMS = silent (owner 2026-11-25)", late == "joined" && spoken == 1 && rows.size == 1)
    }
    Sim().run {
        any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.6500.00 From HDFC Bank A/C *1234 To RAVI TEJA On 25/11/26 Ref 532912345678", 0)
        val late = any(PHONEPE, "upi", null, "Your payment of ₹6,500 was successful", 8 * 60 + 7)
        yes("own debit: late app message with no name = silent", late == "joined" && spoken == 1)
    }
    Sim().run {
        any(PHONEPE, "upi", "Paid ₹6,500", "Payment of ₹6,500 to RAVI TEJA is successful", 0)
        val late = any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.6500.00 From HDFC Bank A/C *1234 To RAVI TEJA On 25/11/26 Ref 532912345678", 5 * 60)
        yes("own debit: bank SMS 5 h after the app = silent", late == "joined" && spoken == 1)
    }
    Sim().run {
        any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.6500.00 From HDFC Bank A/C *1234 To RAVI TEJA On 25/11/26 Ref 532912345678", 0)
        val other = any(PHONEPE, "upi", "Paid ₹6,500", "Payment of ₹6,500 to SURESH KUMAR is successful", 3 * 60)
        yes("own debit: another person's name 3 h later = a second payment", other == "spoken" && spoken == 2)
    }
    Sim().run {
        any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.6500.00 From HDFC Bank A/C *1234 To RAVI TEJA On 25/11/26 Ref 532912345678", 0)
        val nextDay = any(PHONEPE, "upi", "Paid ₹6,500", "Payment of ₹6,500 to RAVI TEJA is successful", 25 * 60)
        yes("own debit: more than a day later = a new payment", nextDay == "spoken" && spoken == 2)
    }
    Sim().run {
        any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.6500.00 From HDFC Bank A/C *1234 To RAVI TEJA On 25/11/26 Ref 532912345678", 0)
        val second = any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.6500.00 From HDFC Bank A/C *1234 To RAVI TEJA On 25/11/26 Ref 532912349999", 3 * 60)
        yes("own debit: a second bank SMS = a second payment", second == "spoken" && spoken == 2)
    }
    // ---------------------------------------------------------------- the bank's alert E-MAIL (owner 2026-11-25)
    // Owner 2026-11-25 (Rs 30,000 paid: no app notification, no SMS): the bank's alert e-mail is read too. Only a sender
    // that names a bank; the mail must name the person's own account. Notification + SMS + e-mail of ONE payment = ONE
    // voice, ONE row, whatever the order and however late one of them comes.
    yes("mail from HDFC InstaAlerts = bank", PaymentAlertParser.bankMail("HDFC Bank InstaAlerts"))
    yes("mail from alerts@hdfcbank.net = bank", PaymentAlertParser.bankMail("alerts@hdfcbank.net"))
    yes("mail from State Bank of India = bank", PaymentAlertParser.bankMail("State Bank of India"))
    yes("mail from SBI = bank", PaymentAlertParser.bankMail("SBI"))
    yes("mail from Axis Bank Alerts = bank", PaymentAlertParser.bankMail("Axis Bank Alerts"))
    yes("mail from ICICI Bank = bank", PaymentAlertParser.bankMail("ICICI Bank"))
    yes("mail from Kotak = bank", PaymentAlertParser.bankMail("Kotak Mahindra Bank"))
    yes("mail from Amazon is not a bank", !PaymentAlertParser.bankMail("Amazon.in"))
    yes("mail from Swiggy is not a bank", !PaymentAlertParser.bankMail("Swiggy"))
    yes("mail from BankBazaar is not a bank", !PaymentAlertParser.bankMail("BankBazaar"))
    yes("mail from HDFC Life is not the bank", !PaymentAlertParser.bankMail("HDFC Life"))
    yes("mail from ICICI Prudential is not the bank", !PaymentAlertParser.bankMail("ICICI Prudential Life"))
    yes("mail with no sender is not a bank", !PaymentAlertParser.bankMail(null))
    check("hdfc mail: UPI debit", "HDFC Bank InstaAlerts", "❗ You have done a UPI txn. Check details! Dear Customer, Rs.30000.00 has been debited from account **1234 to VPA shop.x@okaxis SHOP X on 25-11-26. Your UPI transaction reference number is 532912345678.", "OUT 3000000")
    check("hdfc mail: UPI debit account", "HDFC Bank InstaAlerts", "Dear Customer, Rs.30000.00 has been debited from account **1234 to VPA shop.x@okaxis SHOP X on 25-11-26. Your UPI transaction reference number is 532912345678.", "OUT 3000000 to=null acct=1234")
    check("hdfc mail: UPI credit", "HDFC Bank InstaAlerts", "You have received a credit in your Bank Account Dear Customer, Rs. 500.00 is successfully credited to your account **1234 by VPA ravi.teja@ybl RAVI TEJA on 25-11-26. Your UPI transaction reference number is 532912345111.", "IN 50000 payer=ravi teja acct=1234 ref=532912345111")
    check("icici mail: debit", "ICICI Bank", "Transaction alert for your ICICI Bank Account Dear Customer, Your ICICI Bank Account XX123 has been debited with INR 6,500.00 on 25-Nov-26. Info: UPI-532912345678-RAVI TEJA. The Available Balance is INR 1,000.00.", "OUT 650000")
    check("sbi mail: debit", "SBI", "Transaction Alert Dear Customer, Your A/C XXXXX1234 has a debit by transfer of Rs 500.00 on 25/11/26 transfer to RAVI Ref No 532912345222. Avl Bal Rs 1000.00", "OUT 50000")
    check("axis mail: debit", "Axis Bank Alerts", "Debit transaction alert for Axis Bank A/c Dear Customer, INR 750.00 was debited from your A/c no. XX1234 on 25-11-2026 at 14:03:11 IST. Transaction Info: UPI/P2A/532912345333/RAVI TEJA", "OUT 75000")
    check("kotak mail: credit", "Kotak Bank", "Kotak Bank Alert: Rs.200.00 credited to your account xx1234 on 25-11-26 by UPI from ravi@okhdfc. UPI Ref 532912345444", "IN 20000")
    check("bank offer mail = not money", "HDFC Bank", "Exclusive offer! Get cashback up to Rs.500 on your HDFC Bank Credit Card. Apply now", "IGNORED")
    check("card statement mail = not money", "HDFC Bank", "Your HDFC Bank Credit Card statement for Nov 2026: Total amount due Rs.12,000.00, payment due date 05-Dec-2026", "IGNORED")
    // Owner 2026-11-26 ("did you make all the words?"): the shapes every bank's alert e-mail / SMS uses (made-up numbers).
    check("pnb mail debit", "PNB", "Alert: Your A/c XX1234 debited INR 500.00 on 25-11-26 through UPI Ref 532912345601. Avl Bal INR 1,200.00", "OUT 50000 to=null acct=1234")
    check("bob mail debit", "Bank of Baroda", "Rs.500.00 Dr. from A/C XXXXXX1234 and Cr. to ravi@ybl. Ref:532912345602. AvlBal:Rs1200.00", "OUT 50000 to=ravi acct=1234")
    check("canara mail debit", "Canara Bank", "An amount of INR 500.00 has been DEBITED to your account XXX1234 on 25/11/2026 towards UPI/532912345603/RAVI. Total Avail.bal INR 1,200.00", "OUT 50000 to=null acct=1234")
    check("union mail debit", "Union Bank of India", "A/c *1234 Debited for Rs:500.00 on 25-11-2026 by Mob Bk ref no 532912345604 Avl Bal Rs:1200.00", "OUT 50000 to=null acct=1234")
    check("idfc mail debit", "IDFC FIRST Bank", "Your A/C XXXXXXX1234 has been debited by INR 500.00 on 25-NOV-2026 for UPI txn to ravi@okicici. UPI Ref 532912345605", "OUT 50000 to=null acct=1234")
    check("indusind mail debit, middle masked", "IndusInd Bank", "Dear Customer, your A/C 1234XXXX1234 is debited by INR 500.00 towards UPI/532912345606/RAVI on 25-11-2026. Available balance INR 1,200.00", "OUT 50000 to=null acct=1234")
    check("yes mail debit", "Yes Bank", "INR 500.00 debited from YES BANK A/c XX1234 on 25-11-2026 Info: UPI/532912345607/RAVI", "OUT 50000 to=null acct=1234")
    check("federal mail debit", "Federal Bank", "Rs 500.00 debited from your A/c XX1234 using UPI on 25-11-2026 to VPA ravi@ybl Ref No 532912345608", "OUT 50000 to=null acct=1234")
    check("au mail debit", "AU Small Finance Bank", "Your AU Bank A/c XX1234 is debited with INR 500.00 on 25-11-26 for UPI-532912345609", "OUT 50000 to=null acct=1234")
    check("neft credit mail", "HDFC Bank InstaAlerts", "Update! INR 25,000.00 deposited in HDFC Bank A/c XX1234 on 25-NOV-26 for NEFT Cr-SBIN0001234-RAVI TEJA-532912345610. Avl bal INR 30,000.00", "IN 2500000")
    check("imps credit mail", "ICICI Bank", "Your account XX123 is credited with INR 2,000.00 on 25-Nov-26 by IMPS from RAVI TEJA. IMPS Ref No. 532912345611", "IN 200000")
    check("sbi credit mail", "SBI", "Dear Customer, your a/c no. XXXXXXXX1234 is credited by Rs.700.00 on 25Nov26 transfer from RAVI Ref No 532912345613", "IN 70000")
    check("card purchase mail", "HDFC Bank InstaAlerts", "Thank you for using your HDFC Bank Credit Card ending 4321 for Rs 1,250.00 at AMAZON on 25-11-2026 14:03:11", "OUT 125000 to=AMAZON acct=4321")
    check("card spent mail", "SBI Card", "Rs.799.00 spent on your SBI Credit Card ending with 4321 at SWIGGY on 25/11/26", "OUT 79900 to=SWIGGY acct=4321")
    check("debit card purchase sms", "AX-HDFCBK-S", "Rs.350.00 spent using HDFC Bank Debit Card XX4321 at ZOMATO on 2026-11-25", "OUT 35000 to=ZOMATO acct=4321")
    check("atm withdrawal mail", "Axis Bank Alerts", "INR 2,000.00 withdrawn from A/c no. XX1234 at ATM on 25-11-2026. Avl Bal INR 3,000.00", "OUT 200000")
    check("nach mail debit", "Kotak Bank", "Rs.1,500.00 debited from a/c XX1234 on 25-11-26 towards NACH mandate for ICICI PRU MF. Ref 532912345612", "OUT 150000")
    check("emi mail debit", "HDFC Bank InstaAlerts", "Rs.1000.00 has been debited from account **1234 towards EMI for loan 9876 on 25-11-26", "OUT 100000")
    check("refund landed mail", "ICICI Bank", "Dear Customer, Rs 300.00 has been refunded to your ICICI Bank Account XX123 on 25-Nov-26. Info: REFUND/UPI/532912345614", "IN 30000")
    check("refund will be credited = not yet", "ICICI Bank", "Dear Customer, Rs 300.00 will be refunded to your ICICI Bank Account XX123 in 5-7 days", "IGNORED")
    check("otp mail = not money", "HDFC Bank InstaAlerts", "Your OTP for transaction of Rs 500.00 is 123456. Do not share", "IGNORED")
    check("money request mail = not money", "HDFC Bank InstaAlerts", "Request for money: ravi@ybl has requested Rs 500.00 from your account. Pay only if you know", "IGNORED")
    check("failed mail = not money", "HDFC Bank InstaAlerts", "Your UPI transaction of Rs.500.00 from account **1234 has FAILED. Amount if debited will be reversed", "IGNORED")
    check("card declined = not money", "HDFC Bank InstaAlerts", "Your HDFC Bank Credit Card ending 4321 transaction of Rs 500.00 at AMAZON was declined", "IGNORED")
    check("card limit mail = not a purchase", "SBI Card", "Your SBI Credit Card ending 4321 limit has been increased to Rs 1,00,000. Use it for purchases", "IGNORED")
    // Owner 2026-11-26 (real HDFC e-mail for Rs 1, made-up numbers): banner ad words above, "account ending", the payee
    // in brackets after the UPI id. It was IGNORED (no account read + "offers / Loans / EMI" in the banner).
    val hdfcMail1 = "❗ You have done a UPI txn. Check details! HDFC Bank Festive Treats Lets You Treat With All Your Heart Go big with 10,000+ offers on Loans | Cards | Accounts | EASYEMI Explore Now>> Dear Customer, Greetings from HDFC Bank! Rs.1.00 is debited from your account ending 1234 towards VPA ******9999@ybl (RAVI TEJA) on 26-11-26. UPI transaction reference no.: 641000000001."
    check("hdfc mail Rs 1 with banner ad", "HDFC Bank InstaAlerts", hdfcMail1, "OUT 100 to=RAVI TEJA acct=1234")
    check("hdfc mail Rs 1 without banner", "HDFC Bank InstaAlerts", "Dear Customer, Rs.1.00 is debited from your account ending 1234 towards VPA ******9999@ybl (RAVI TEJA) on 26-11-26. UPI transaction reference no.: 641000000001.", "OUT 100 to=RAVI TEJA acct=1234")
    check("proven debit + failed = still not money", "HDFC Bank InstaAlerts", "Rs.1.00 debit from your account ending 1234 FAILED. UPI transaction reference no.: 641000000002. Amount if debited will be reversed", "IGNORED")
    // Owner's phone 2026-12-16 (real HDFC CREDIT e-mail for Rs 1, made-up name + numbers): the advert above the sentence
    // made the whole mail "cashback / reward" -> no row, no voice.
    val hdfcSubject = "View: Account update for your HDFC Bank A/c"
    val hdfcCredit = "Dear Customer, Greetings from HDFC Bank! We're writing to inform you that Rs.1.00 has been successfully credited to your HDFC Bank account ending in 4321."
    val hdfcRest = " Transaction Details: a. Date: 16-12-26 b. Sender: RAVI TEJA (VPA: *********teja@axl) c. UPI Reference No.: 712300450678 Need Help? India (Toll-Free): 1800 000 0000"
    val banner = "PayZapp Pay safely. Stay in control. Get rewarded. Zapp Account Your safe second account MyCards Up to Rs 1,241 Monthly Cashback Download now"
    val inFull = "IN 100 payer=RAVI TEJA acct=4321 ref=712300450678"
    check("hdfc credit mail, whole", "alerts@hdfcbank.bank.in", "$hdfcSubject $hdfcSubject\n$hdfcCredit$hdfcRest", inFull, mail = true)
    check("hdfc credit mail under a cashback banner", "alerts@hdfcbank.bank.in", "$hdfcSubject $banner $hdfcCredit$hdfcRest", inFull, mail = true)
    check("hdfc credit mail cut after the account", "alerts@hdfcbank.bank.in", "$hdfcSubject $banner $hdfcCredit", "IN 100 payer=null acct=4321", mail = true)
    check("bank mail: landed-cashback advert never gives its own amount", "alerts@hdfcbank.bank.in",
        "Rs 1,241 cashback credited to your account every month! $hdfcCredit$hdfcRest", inFull, mail = true)
    check("bank mail with a fraud tip", "HDFC Bank InstaAlerts", "$hdfcCredit Never share your OTP. Do not click unknown links.", "IN 100", mail = true)
    check("debit mail read the same way as before", "HDFC Bank InstaAlerts", hdfcMail1, "OUT 100 to=RAVI TEJA acct=1234", mail = true)
    check("subject alone = nothing", "alerts@hdfcbank.bank.in", "$hdfcSubject $hdfcSubject", "IGNORED", mail = true)
    check("banner alone = nothing", "alerts@hdfcbank.bank.in", "$hdfcSubject $banner", "IGNORED", mail = true)
    check("failed mail stays not money", "HDFC Bank InstaAlerts", "Your UPI transaction of Rs.500.00 from account **1234 has FAILED. Amount if debited will be reversed", "IGNORED", mail = true)
    check("offer mail stays not money", "HDFC Bank", "Exclusive offer! Get cashback up to Rs.500 on your HDFC Bank Credit Card. Apply now", "IGNORED", mail = true)
    check("statement mail stays not money", "HDFC Bank", "Your HDFC Bank Credit Card statement for Nov 2026: Total amount due Rs.12,000.00, payment due date 05-Dec-2026", "IGNORED", mail = true)
    check("will be credited stays not money", "ICICI Bank", "Dear Customer, Rs 300.00 will be credited to your ICICI Bank Account XX123 in 5-7 days.", "IGNORED", mail = true)
    yes("a fake link in a mail is never money", PaymentAlertParser.parseBankMail("HDFC Bank", "$hdfcCredit Open bit.ly/x") !is Result.Accepted)
    yes("the person's own 'not a payment' wins on a mail",
        PaymentAlertParser.parseBankMail("HDFC Bank", hdfcCredit, learnedKinds = mapOf(PaymentAlertParser.skeleton(hdfcCredit) to "none")) is Result.Ignored)
    yes("an account mail is noted even with only its subject", PaymentAlertParser.mailAboutBankAccount("alerts", hdfcSubject))
    yes("a card advert is not noted", !PaymentAlertParser.mailAboutBankAccount("HDFC Bank", "Get a new credit card today"))
    yes("own bank account named in the words", PaymentAlertParser.namesOwnBankAccount(hdfcCredit) && !PaymentAlertParser.namesOwnBankAccount(banner))
    // Owner 2026-12-16 ("mail, SMS and notification of one payment: join them, one sound"): the real HDFC mail with the
    // bank's SMS and the app's notification, in EVERY order, in the same minute or minutes / hours apart.
    val three = listOf(
        listOf(GMAIL, "email", "alerts@hdfcbank.bank.in", "$hdfcSubject $banner $hdfcCredit$hdfcRest"),
        listOf(SMS, "sms", "AX-HDFCBK-S", "Credit Alert! Rs.1.00 credited to HDFC Bank A/c XX4321 on 16-12-26 from VPA *teja@axl (UPI 712300450678)"),
        listOf(PHONEPE, "upi", "Received Rs 1", "RAVI TEJA sent Rs 1 to you."),
    )
    for (order in listOf(listOf(0, 1, 2), listOf(0, 2, 1), listOf(1, 0, 2), listOf(1, 2, 0), listOf(2, 0, 1), listOf(2, 1, 0))) {
        for (gap in listOf(0L, 1L, 20L, 55L)) Sim().run {
            for ((n, i) in order.withIndex()) three[i].let { (p, k, t, m) -> any(p, k, t, m, n * gap) }
            yes("3 sources, order $order, $gap min apart = one voice, one row", spoken == 1 && rows.size == 1)
            yes("3 sources, order $order, $gap min: name + reference kept",
                rows[0].reference == "712300450678" && PaymentAlertParser.samePayer(rows[0].payer, "RAVI TEJA"))
        }
    }
    Sim().run { // the cut mail (no reference, no name) still joins the SMS and the app
        three[1].let { (p, k, t, m) -> any(p, k, t, m, 0) }
        any(GMAIL, "email", "alerts@hdfcbank.bank.in", "$hdfcSubject $banner $hdfcCredit", 3)
        three[2].let { (p, k, t, m) -> any(p, k, t, m, 4) }
        yes("a cut mail joins too", spoken == 1 && rows.size == 1)
    }
    Sim().run { // two customers pay Rs 1 each: both are said, whatever source tells them
        three.forEach { (p, k, t, m) -> any(p, k, t, m, 0) }
        any(GMAIL, "email", "alerts@hdfcbank.bank.in", "$hdfcCredit$hdfcRest".replace("712300450678", "712300459999").replace("RAVI TEJA", "SITA"), 2)
        any(SMS, "sms", "AX-HDFCBK-S", "Credit Alert! Rs.1.00 credited to HDFC Bank A/c XX4321 on 16-12-26 from VPA *sita@axl (UPI 712300459999)", 2)
        yes("two payments of the same amount stay two", spoken == 2 && rows.size == 2)
    }
    Sim().run { // money that went out
        any(PHONEPE, "upi", null, "Paid Rs 1 to RAVI TEJA", 0)
        any(SMS, "sms", "AX-HDFCBK-S", "Sent Rs.1.00 From HDFC Bank A/C *1234 To RAVI TEJA On 26/11/26 Ref 641000000001", 1)
        any(GMAIL, "email", "HDFC Bank InstaAlerts", hdfcMail1, 2)
        yes("a paid amount from 3 sources = one voice", spoken == 1 && rows.size == 1)
    }
    yes("a clear debit is said at once", PaymentAlertParser.debitWaitMs(bankSms = false, unsure = false) == 0L)
    yes("the bank's word is said at once", PaymentAlertParser.debitWaitMs(bankSms = true, unsure = true) == 0L)
    yes("an unsure debit waits for the bank", PaymentAlertParser.debitWaitMs(bankSms = false, unsure = true) == 60_000L)
    yes("a voice the phone keeps never waits long", PaymentVoicePack.partsBudgetMs(true) < 2_000L)
    // Every mail shape tested above must read the same through the mail reader (all banks, not only HDFC).
    for ((t, m, want) in listOf(
        Triple("ICICI Bank", "Dear Customer, Your ICICI Bank Account XX123 has been debited with INR 6,500.00 on 25-Nov-26. Info: UPI-532912345678-RAVI TEJA. The Available Balance is INR 1,000.00.", "OUT 650000"),
        Triple("SBI", "Dear Customer, your a/c no. XXXXXXXX1234 is credited by Rs.700.00 on 25Nov26 transfer from RAVI Ref No 532912345613", "IN 70000"),
        Triple("Axis Bank Alerts", "Dear Customer, INR 750.00 was debited from your A/c no. XX1234 on 25-11-2026 at 14:03:11 IST. Transaction Info: UPI/P2A/532912345333/RAVI TEJA", "OUT 75000"),
        Triple("Kotak Bank", "Rs.200.00 credited to your account xx1234 on 25-11-26 by UPI from ravi@okhdfc. UPI Ref 532912345444", "IN 20000"),
        Triple("Bank of Baroda", "Rs.500.00 Dr. from A/C XXXXXX1234 and Cr. to ravi@ybl. Ref:532912345602. AvlBal:Rs1200.00", "OUT 50000"),
        Triple("Canara Bank", "An amount of INR 500.00 has been DEBITED to your account XXX1234 on 25/11/2026 towards UPI/532912345603/RAVI. Total Avail.bal INR 1,200.00", "OUT 50000"),
        Triple("ICICI Bank", "Dear Customer, Rs 300.00 has been refunded to your ICICI Bank Account XX123 on 25-Nov-26. Info: REFUND/UPI/532912345614", "IN 30000"),
    )) {
        check("mail reader: $t", t, m, want, mail = true)
        check("mail reader under an advert: $t", t, "Get rewarded. Up to Rs 999 cashback on loans. Apply now! $m", want, mail = true)
    }
    check("offer ad with no account / no ref = not money", "HDFC Bank", "Get offers! Rs 500 cashback when Rs 5000 is debited on your card. Apply now", "IGNORED")
    // ---------------------------------------------------------------- ASKODOX payment mail (owner 2026-12-08)
    // The server sends the bank's own sentence with account numbers cut to XX + last 4 (paymail.mask_accounts) and the
    // balance removed: the phone must read the same amount, account and reference from it.
    check("paymail: server-masked hdfc credit", "HDFC Bank", "You have received a credit. Dear Customer, Rs. 500.00 is successfully credited to your account XX1234 by VPA ravi.teja@ybl RAVI TEJA on 08-12-26. Your UPI transaction reference number is 532912345111.", "IN 50000 payer=ravi teja acct=1234 ref=532912345111")
    check("paymail: server-masked sbi debit", "SBI", "Transaction Alert. Dear Customer, Your A/C XX1234 has a debit by transfer of Rs 500.00 on 25/11/26 transfer to RAVI Ref No 532912345222.", "OUT 50000")
    yes("paymail is the bank's word", "paymail" in PaymentAlertParser.BANK_KINDS)
    yes("paymail account: known tail = ok", PaymentAlertParser.mailAccountKnown("1234", listOf("9999", "1234")))
    yes("paymail account: 3-digit ICICI tail matches 4", PaymentAlertParser.mailAccountKnown("234", listOf("1234")))
    yes("paymail account: someone else's account = no", !PaymentAlertParser.mailAccountKnown("5678", listOf("1234")))
    yes("paymail account: phone knows no account yet = ok", PaymentAlertParser.mailAccountKnown("5678", emptyList()))
    Sim().run {
        val upi = any(PHONEPE, "upi", "Received ₹500", "RAVI TEJA has sent ₹500 to your bank account. UPI Ref 532912345111", 0)
        val sms = any(SMS, "sms", "AX-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX1234 on 08-12-26 from VPA ravi.teja@ybl (UPI Ref No 532912345111)", 1)
        val mail = any("askodox.mail", "paymail", "HDFC Bank", "Dear Customer, Rs. 500.00 is successfully credited to your account XX1234 by VPA ravi.teja@ybl RAVI TEJA on 08-12-26. Your UPI transaction reference number is 532912345111.", 7)
        yes("paymail: notification + SMS + mail of one payment = one voice", upi == "spoken" && sms == "joined" && mail == "joined" && spoken == 1)
    }
    Sim().run {
        val mail = any("askodox.mail", "paymail", "HDFC Bank", "Dear Customer, Rs. 500.00 is successfully credited to your account XX1234 by VPA ravi.teja@ybl RAVI TEJA on 08-12-26. Your UPI transaction reference number is 532912345111.", 0)
        val upi = any(PHONEPE, "upi", "Received ₹500", "RAVI TEJA has sent ₹500 to your bank account. UPI Ref 532912345111", 50)
        yes("paymail first (no notification, no SMS) speaks; a late notification joins silently", mail == "spoken" && upi == "joined" && spoken == 1)
    }
    Sim().run {
        val gm = any("com.google.android.gm", "email", "HDFC Bank InstaAlerts", "Rs. 500.00 is successfully credited to your account **1234 by VPA ravi.teja@ybl RAVI TEJA on 08-12-26.", 0)
        val pm = any("askodox.mail", "paymail", "HDFC Bank", "Dear Customer, Rs. 500.00 is successfully credited to your account XX1234 on 08-12-26.", 2)
        yes("paymail: Gmail on the phone + the same mail at ASKODOX (no UTR) = one voice", gm == "spoken" && pm == "joined" && spoken == 1)
    }
    Sim().run {
        any("askodox.mail", "paymail", "HDFC Bank", "Dear Customer, Rs. 500.00 is successfully credited to your account XX1234 on 08-12-26. Your UPI transaction reference number is 532912345111.", 0)
        val second = any("askodox.mail", "paymail", "HDFC Bank", "Dear Customer, Rs. 500.00 is successfully credited to your account XX1234 on 08-12-26. Your UPI transaction reference number is 532912345999.", 1)
        yes("paymail: two mails, two references = two payments", second == "spoken" && spoken == 2)
    }
    yes("spoken account name: A/c ••1234 = nothing", PaymentAlertParser.spokenAccountName("A/c ••1234") == "")
    yes("spoken account name: HDFC ••1234 = HDFC", PaymentAlertParser.spokenAccountName("HDFC ••1234") == "HDFC")
    yes("spoken account name: Savings = Savings", PaymentAlertParser.spokenAccountName("Savings") == "Savings")
    yes("spoken account name: A/C XX1234 = nothing", PaymentAlertParser.spokenAccountName("A/C XX1234") == "")
    yes("spoken account name: SBI A/c 1234 = SBI", PaymentAlertParser.spokenAccountName("SBI A/c 1234") == "SBI")
    yes("spoken account name: Telugu name kept", PaymentAlertParser.spokenAccountName("షాప్ ఖాతా ••1234") == "షాప్ ఖాతా")
    val hdfcDebitSms = "Sent Rs.30000.00 From HDFC Bank A/C *1234 To SHOP X On 25/11/26 Ref 532912345678 Not You? Call 18002586161"
    val hdfcDebitMail = "❗ You have done a UPI txn. Check details! Dear Customer, Rs.30000.00 has been debited from account **1234 to VPA shop.x@okaxis SHOP X on 25-11-26. Your UPI transaction reference number is 532912345678."
    // Money SENT: e-mail first (no SMS, no notification yet) = spoken at once; the SMS 3 h later and the app 8 h later join.
    Sim().run {
        val first = any(GMAIL, "email", "HDFC Bank InstaAlerts", hdfcDebitMail, 0)
        val sms = any(SMS, "sms", "AX-HDFCBK-S", hdfcDebitSms, 3 * 60)
        val app = any(PHONEPE, "upi", "Paid ₹30,000", "Payment of ₹30,000 to SHOP X is successful", 8 * 60)
        yes("e-mail first = the one voice (owner 2026-11-25)", first == "spoken")
        yes("SMS 3 h later + app 8 h later = silent, ONE row", sms == "joined" && app == "joined" && spoken == 1 && rows.size == 1)
        yes("the row holds e-mail + SMS + app", rows[0].kinds.containsAll(listOf("email", "sms", "upi")))
    }
    // Money SENT: SMS, app, e-mail in the usual order, minutes apart = one voice.
    Sim().run {
        any(SMS, "sms", "AX-HDFCBK-S", hdfcDebitSms, 0)
        val app = any(PHONEPE, "upi", "Paid ₹30,000", "Payment of ₹30,000 to SHOP X is successful", 1)
        val mail = any(GMAIL, "email", "HDFC Bank InstaAlerts", hdfcDebitMail, 4)
        yes("SMS + app + e-mail = one voice", app == "joined" && mail == "joined" && spoken == 1 && rows.size == 1)
    }
    // Money RECEIVED: notification, SMS, then the e-mail 90 min later with the same RRN = one voice.
    Sim().run {
        get(PHONEPE, "upi", null, "RAVI TEJA (9000000001@ybl) sent you ₹500", 0)
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX1234 on 25-11-26 from VPA 9000000001@ybl (UPI 532912345111)", 1)
        val mail = any(GMAIL, "email", "HDFC Bank InstaAlerts", "You have received a credit in your Bank Account Dear Customer, Rs. 500.00 is successfully credited to your account **1234 by VPA 9000000001@ybl RAVI TEJA on 25-11-26. Your UPI transaction reference number is 532912345111.", 90)
        yes("received: notification + SMS + e-mail 90 min later = one voice", mail == "joined" && spoken == 1 && rows.size == 1)
    }
    // Money RECEIVED: the e-mail 5 h after the SMS -- the same RRN = the same money.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX1234 on 25-11-26 from VPA 9000000001@ybl (UPI 532912345111)", 0)
        val mail = any(GMAIL, "email", "HDFC Bank InstaAlerts", "Dear Customer, Rs. 500.00 is successfully credited to your account **1234 by VPA 9000000001@ybl RAVI TEJA on 25-11-26. Your UPI transaction reference number is 532912345111.", 5 * 60)
        yes("received: e-mail 5 h after the SMS, same RRN = silent", mail == "joined" && spoken == 1)
    }
    // Two customers, same amount: the e-mail with ANOTHER RRN is another payment.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.100.00 credited to HDFC Bank A/c XX1234 on 25-11-26 (UPI 532912340001)", 0)
        val mail = any(GMAIL, "email", "HDFC Bank InstaAlerts", "Dear Customer, Rs. 100.00 is successfully credited to your account **1234 by VPA 9000000002@ybl SURESH on 25-11-26. Your UPI transaction reference number is 532912340002.", 2)
        yes("received: e-mail with another RRN = a second payment", mail == "spoken" && spoken == 2)
    }
    // Two e-mails of the same amount (two payments) = two voices; the same mail in Gmail AND Outlook = one.
    Sim().run {
        any(GMAIL, "email", "HDFC Bank InstaAlerts", "Dear Customer, Rs.500.00 has been debited from account **1234 to VPA a@ybl A on 25-11-26. Your UPI transaction reference number is 532912340011.", 0)
        val second = any(GMAIL, "email", "HDFC Bank InstaAlerts", "Dear Customer, Rs.500.00 has been debited from account **1234 to VPA a@ybl A on 25-11-26. Your UPI transaction reference number is 532912340012.", 3)
        yes("two bank e-mails, two RRNs = two payments", second == "spoken" && spoken == 2)
    }
    Sim().run {
        any(GMAIL, "email", "HDFC Bank InstaAlerts", hdfcDebitMail, 0)
        val again = any(OUTLOOK, "email", "HDFC Bank InstaAlerts", hdfcDebitMail, 1)
        yes("the same mail in Gmail and Outlook = one", again == "joined" && spoken == 1)
    }
    // An ordinary (not summary) message hours later is still a new payment, as before.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.3000.00 credited to HDFC Bank A/c XX4321 on 22-11-26 (UPI 532612345111)", 0)
        val later = get(PHONEPE, "upi", null, "Ramesh sent ₹3,000 to you.", 573)
        yes("a real message 9.5 h later is still a new payment", later == "spoken" && spoken == 2)
    }
    // Owner 2026-11-23 (Jio recharge Rs 448 paid from ICICI: the bank SMS "debited for Rs 448.00 ...; Jio Prepaid Recharge
    // credited" gave no voice and no row). The payee's NAME ("... Recharge credited", "to jiorecharge@paytm", "OFFER
    // MART") never decides; the bank's debit wording does. Every bank shape, made-up numbers only.
    check("icici debit for a recharge", "AD-ICICIT-S", "ICICI Bank Acct XX123 debited for Rs 448.00 on 23-Nov-26; Jio Prepaid Recharge credited. UPI:532012345678. Call 18002662 for dispute. SMS BLOCK 123 to 9215676766.", "OUT 44800 to=Jio Prepaid Recharge acct=123")
    check("icici debit for an emi", "AD-ICICIT-S", "ICICI Bank Acct XX123 debited for Rs 1,941.00 on 23-Nov-26; HDFC LOAN EMI credited. UPI:532012345678.", "OUT 194100 to=HDFC LOAN EMI acct=123")
    check("icici debit for a bill pay", "AD-ICICIT-S", "ICICI Bank Acct XX123 debited for Rs 962.00 on 23-Nov-26; APSPDCL BILL PAY credited. UPI:532012345678.", "OUT 96200 to=APSPDCL BILL PAY acct=123")
    check("icici debit to a shop named offer", "AD-ICICIT-S", "ICICI Bank Acct XX123 debited for Rs 500.00 on 23-Nov-26; OFFER MART credited. UPI:532012345678.", "OUT 50000 to=OFFER MART acct=123")
    check("hdfc sent to a recharge", "AD-HDFCBK-S", "Sent Rs.448.00 From HDFC Bank A/C *1234 To JIO PREPAID RECHARGE On 23/11/26 Ref 532012345678 Not You? Call 18002586161", "OUT 44800 to=JIO PREPAID RECHARGE acct=1234")
    check("kotak sent to a recharge id", "AD-KOTAKB-S", "Sent Rs.448.00 from Kotak Bank AC X1234 to jiorecharge@paytm on 23-11-26.UPI Ref 532012345678. Not you, https://kotak.com/KBANKT/Fraud", "OUT 44800 to=jiorecharge acct=1234")
    check("bob dr / cr debit", "AD-BOBTXN-S", "Rs.100.00 Dr. from A/C XXXXXX1234 and Cr. to ramesh@ybl. Ref:532012345678. AvlBal:Rs5000.00(2026:11:15 10:20:30). Not you? Call 18005700 -BOB", "OUT 10000 to=ramesh acct=1234")
    check("bob dr / cr debit for a recharge", "AD-BOBTXN-S", "Rs.448.00 Dr. from A/C XXXXXX1234 and Cr. to jiorecharge@paytm. Ref:532012345678. AvlBal:Rs5000.00(2026:11:23 10:20:30). Not you? Call 18005700 -BOB", "OUT 44800 to=jiorecharge acct=1234")
    check("sbi debit for a recharge", "AD-SBIUPI-S", "Dear UPI user A/C X1234 debited by 448.0 on date 23Nov26 trf to Jio Prepaid Recharge Refno 532012345678. If not u? call 1800111109. -SBI", "OUT 44800 to=Jio Prepaid Recharge acct=1234")
    // The operator's own "Recharge Successful" goes to the number that was recharged -- it may be somebody else's money.
    check("jio recharge successful, no rupee sign", "JG-JioPay-S", "Recharge Successful !\nPlan Name : 448.00\nJio Number : 9000000001\nTransaction ID : BR000TEST1\nView plan details - http://tiny.jio.com/dmyjioplans", "IGNORED")
    check("jio recharge successful, telugu", "JM-JioPay-S", "రీఛార్జ్ విజయవంతమైంది!\nప్లాన్ పేరు : 448.00\nJio నంబర్ : 9000000001\nలావాదేవీ ID : BR000TEST1", "IGNORED")
    // Still NOT money that went out.
    check("icici failed for a recharge", "AD-ICICIT-S", "ICICI Bank: Transaction of Rs 448.00 to Jio Prepaid Recharge failed on 23-Nov-26. Amount will be reversed.", "IGNORED")
    check("collect request from a recharge id", null, "Collect request of Rs 448 from jiorecharge@paytm. Approve in your UPI app.", "IGNORED")
    check("recharge autopay will be debited", "AD-ICICIT-S", "Rs 448 will be debited from your a/c XX1234 for Jio recharge autopay on 25-Nov-26", "IGNORED")
    check("loan in, fee out stays ignored", "AD-ICICIT-S", "Loan of Rs 50,000 credited to your a/c XX1234. Processing fee Rs 590 debited.", "IGNORED")
    // The three messages of one recharge = ONE row, ONE voice, in any order.
    val icici448 = "ICICI Bank Acct XX123 debited for Rs 448.00 on 23-Nov-26; Jio Prepaid Recharge credited. UPI:532012345678. Call 18002662 for dispute."
    val jioEn = "Recharge Successful !\nPlan Name : 448.00\nJio Number : 9000000001\nTransaction ID : BR000TEST1"
    val jioTe = "రీఛార్జ్ విజయవంతమైంది!\nప్లాన్ పేరు : 448.00\nJio నంబర్ : 9000000001\nలావాదేవీ ID : BR000TEST1"
    Sim().run {
        val a = any(SMS, "sms", "JM-JioPay-S", jioTe, 0)
        val b = any(SMS, "sms", "JG-JioPay-S", jioEn, 0)
        val c = any(SMS, "sms", "AD-ICICIT-S", icici448, 0)
        yes("jio recharge: one row, one voice, from the bank's SMS", a == "ignored" && b == "ignored" && c == "spoken" &&
            rows.size == 1 && spoken == 1 && rows[0].direction == "out")
        val d = any(PHONEPE, "upi", null, "Paid ₹448 to Jio Prepaid", 2)
        yes("the UPI app's own 'paid' message joins it silently", d == "joined" && rows.size == 1 && spoken == 1)
    }
    // What the phone SAYS (owner 2026-11-23): an unsure message asks to check, a late one says so, a wrong voice says sorry.
    yes("unsure voice asks to check the bank balance", PaymentAlertParser.noticeParts("unsure", 300000, "te").joinToString(" ").let {
        it.contains("3000 రూపాయలు") && it.contains("బ్యాంక్ బ్యాలెన్స్") && !it.contains("వెళ్ళాయి") })
    yes("late voice says it is an earlier payment", PaymentAlertParser.noticeParts("late_out", 336000, "te", "mahesh").joinToString(" ").let {
        it.startsWith("ఆలస్యంగా తెలిసింది") && it.contains("mahesh కి 3360 రూపాయలు") })
    yes("late voice, money in, English", PaymentAlertParser.noticeParts("late_in", 300000, "en", "Ramesh").joinToString(" ") ==
        "Found out late: 3000 rupees came in earlier from Ramesh.")
    yes("sorry voice", PaymentAlertParser.noticeParts("sorry_out", 300000, "te").joinToString(" ").let { it.startsWith("సారీ") && it.contains("వెళ్ళలేదు") })
    yes("voice switches of the new lines", PaymentAlertParser.voiceKindOf("late_in") == "in" &&
        PaymentAlertParser.voiceKindOf("late_out") == "out" && PaymentAlertParser.voiceKindOf("unsure") == "check" &&
        PaymentAlertParser.voiceKindOf("sorry_in") == "sorry")
    // Owner 2026-11-25 (the ❓ net): a registered bank's money SMS that the phone could not read is ASKED about once
    // (came in / went out / not a payment), never guessed. Made-up shapes and numbers.
    val odd = "INR 1,250.00 moved in your A/c XX4417 on 25-11-26 through NEFT-ABCD0001234. Ref 998877665544"
    yes("ask-net: the odd shape is not read as a payment today", PaymentAlertParser.parse("JD-NEWBNK-S", odd).let {
        it is Result.Ignored || it is Result.Unknown })
    yes("ask-net: a registered bank's money SMS with my account + an amount is asked about",
        PaymentAlertParser.unreadBankMoney("JD-NEWBNK-S", odd) == 125000L)
    yes("ask-net: never from a person's number or a promo sender",
        PaymentAlertParser.unreadBankMoney("+91 98765 43210", odd) == null && PaymentAlertParser.unreadBankMoney("JD-NEWBNK-P", odd) == null)
    yes("ask-net: OTP / limit / offer / due / statement messages are never asked about", listOf(
        "Your OTP for txn of INR 1,250.00 on A/c XX4417 is 482913. Do not share it.",
        "Credit limit on your card XX4417 is now Rs 50,000.",
        "Pre-approved loan offer of Rs 2,00,000 on your A/c XX4417. Apply now.",
        "Total amount due Rs 4,200 on card XX4417 by 05-12-26.",
        "Statement for A/c XX4417 is ready. Closing balance Rs 9,100.",
    ).all { PaymentAlertParser.unreadBankMoney("JD-NEWBNK-S", it) == null })
    yes("ask-net: no account of mine in the message -> not asked",
        PaymentAlertParser.unreadBankMoney("JD-NEWBNK-S", "INR 1,250.00 moved through NEFT today.") == null)
    yes("ask-net: a fake-looking message is never asked about (it is a warning)",
        PaymentAlertParser.unreadBankMoney("JD-NEWBNK-S", "INR 1,250.00 moved in your A/c 123456789012. Open bit.ly/x") == null)
    // Owner 2026-12-17: a bank's balance SMS is clear -- said as the balance, never "did it come or go?". Made-up numbers.
    for ((from, body, paise) in listOf(
        Triple("AX-AXISBK-S", "Balance in your Axis Bank A/c no. XX1234 as on 17-12-26 is Rs 19706.00.", 1970600L),
        Triple("VM-HDFCBK-S", "Available Bal in HDFC Bank A/c XX4321 as on yesterday:16-DEC-26 is INR 1,234.50. Cheques are subject to clearing.", 123450L),
        Triple("JD-SBIINB-T", "Dear Customer, your A/C XXXXX123456 has available balance of INR 500.00 as on 17-12-26 -SBI", 50000L),
        Triple("AD-ICICIT-S", "ICICI Bank Account XX123 Avl Bal: Rs. 8,551.00 on 17-Dec-26.", 855100L),
    )) yes("owner 2026-12-17: balance SMS of $from", PaymentAlertParser.balanceOnly(from, body) == PaymentAlertParser.Notice("balance", paise))
    yes("balance: a payment / limit / low-balance / fake / person's message is never 'only a balance'", listOf(
        "AX-AXISBK-S" to "INR 500.00 credited to A/c XX1234 on 17-12-26. Avl Bal INR 20,206.00",
        "AX-AXISBK-S" to "A/c XX1234 Dr Rs1.00 on 17-12-26. Bal: Rs 500.00",
        "AX-AXISBK-S" to "Balance in your A/c XX1234 is below the minimum of Rs 10,000. Maintain it to avoid charges.",
        "AX-AXISBK-S" to "Available limit on card XX1234, balance Rs 10,000",
        "AX-AXISBK-S" to "Balance in your A/c XX1234 is Rs 5,000. See bit.ly/abc",
        "AX-AXISBK-P" to "Balance in your Axis Bank A/c no. XX1234 is Rs 19706.00.",
        "+91 98765 43210" to "Balance in your Axis Bank A/c no. XX1234 is Rs 19706.00.",
    ).all { PaymentAlertParser.balanceOnly(it.first, it.second) == null })
    yes("balance: the bank is named, the account number never", PaymentAlertParser.bankNameIn("Balance in your Axis Bank A/c no. XX1234") == "Axis Bank" &&
        PaymentAlertParser.noticeParts("balance", 1970600, "te", "Axis Bank").joinToString(" ").let { it.contains("Axis Bank") && it.contains("19706") && it.contains("బ్యాలెన్స్ ఉంది") })
    val oddKey = PaymentAlertParser.skeleton(odd)
    yes("ask-net: once answered, the same kind of message is not asked again",
        PaymentAlertParser.unreadBankMoney("JD-NEWBNK-S", odd, mapOf(oddKey to "none")) == null)
    yes("ask-net: the answer is learned -- the next one of this kind is read as money in",
        (PaymentAlertParser.parse("JD-NEWBNK-S", "INR 300.00 moved in your A/c XX4417 on 26-11-26 through NEFT-ABCD0009999. Ref 112233445566",
            learnedKinds = mapOf(oddKey to "in")) as? Result.Accepted)?.amountPaise == 30000L)
    voicePackChecks()
    oneVoiceChecks()
    println(if (fails == 0) "ALL PASS" else "$fails FAILED")
    if (fails > 0) kotlin.system.exitProcess(1)
}

/**
 * Owner 2026-11-23 (ASKODOX Lite step 1): any amount is said with NO internet in the same ElevenLabs voice, from a
 * pack of clips fetched once; ASKODOX lines (hello, customer line, night count) follow fixed rules.
 */
fun voicePackChecks() {
    fun ok(name: String, cond: Boolean) {
        if (!cond) fails++
        println((if (cond) "ok   " else "FAIL ") + name)
    }
    val P = PaymentVoicePack
    // Owner 2026-12-11: on a call (SIM or WhatsApp-type) the payment voice is soft, never the full blast.
    ok("on call: SIM call", P.onCall(2, false))
    ok("on call: WhatsApp / VoIP call", P.onCall(3, false))
    ok("on call: VoIP app that only plays call audio", P.onCall(0, true))
    ok("on call: screening / redirect modes", P.onCall(4, false) && P.onCall(5, false) && P.onCall(6, false))
    ok("not on call: normal / ringing", !P.onCall(0, false) && !P.onCall(1, false))
    ok("call volume: 25% of 15 steps = 4", P.callVolumeIndex(15, 15, 25) == 4)
    ok("call volume: never louder than the person's own level", P.callVolumeIndex(15, 2, 25) == 2)
    ok("call volume: a muted phone still hears it softly", P.callVolumeIndex(15, 0, 25) == 4)
    ok("call volume: at least one step", P.callVolumeIndex(7, 7, 10) == 1)
    ok("call volume: no stream = 0", P.callVolumeIndex(0, 0, 25) == 0)
    // Owner 2026-11-26: the customer line says "free for YOU too" (any person, not only a shop owner).
    // Owner 2026-12-13: customers asked "what is free? which app?" -- the line names the app and what it does.
    ok("customer line te = app name + what it does + free for you", P.customerPart("te") == "డబ్బు వచ్చిందని చెప్పే ఈ యాప్ పేరు ఆస్కోడాక్స్. మీకు కూడా ఫ్రీ.")
    ok("customer line en = app name + what it does + free for you", P.customerPart("en") == "The app that tells you money came is Askodox. Free for you too.")
    ok("customer line never claims the Play Store yet (owner: add after the public launch)", listOf("te", "hi", "en", "ta", "kn", "ml", "bn", "mr", "gu", "pa", "or", "ur").none {
        val l = P.customerPart(it).lowercase(); l.contains("play") || l.contains("ప్లే") || l.contains("प्ले")
    })
    ok("customer line never says shop", listOf("te", "hi", "en", "ta", "kn", "ml", "bn", "mr", "gu", "pa", "or", "ur").none {
        val l = P.customerPart(it).lowercase()
        l.contains("shop") || l.contains("షాప్") || l.contains("दुकान") || l.contains("கடை") || l.contains("ಅಂಗಡಿ") ||
            l.contains("കട") || l.contains("দোকান") || l.contains("દુકાન") || l.contains("ਦੁਕਾਨ") || l.contains("ଦୋକାନ") || l.contains("دکان")
    })
    ok("te 1234", P.numberWords(1234, "te") == listOf("వెయ్యి", "రెండు వందల", "ముప్పై నాలుగు"))
    ok("te 500", P.numberWords(500, "te") == listOf("ఐదు వందల"))
    ok("te 100 / 150", P.numberWords(100, "te") == listOf("వంద") && P.numberWords(150, "te") == listOf("నూట", "యాభై"))
    ok("te 2000", P.numberWords(2000, "te") == listOf("రెండు", "వేల"))
    ok("te 1,25,000", P.numberWords(125_000, "te") == listOf("ఒక లక్ష", "ఇరవై ఐదు", "వేల"))
    ok("te 1 rupee", P.numberWords(1, "te") == listOf("ఒక్క"))
    ok("te 1 crore", P.numberWords(10_000_000, "te") == listOf("ఒక కోటి"))
    ok("hi 1234", P.numberWords(1234, "hi") == listOf("एक", "हज़ार", "दो", "सौ", "चौंतीस"))
    ok("en 25,30,045", P.numberWords(2_530_045, "en") == listOf("twenty five", "lakh", "thirty", "thousand", "forty five"))
    ok("hi 1..99 all different", (1..99).map { P.below100(it, "hi") }.toSet().size == 99)
    ok("te 1..99 all different", (1..99).map { P.below100(it, "te") }.toSet().size == 99)
    ok("a language without number words is not guessed", P.numberWords(5, "ta") == null && P.clipsFor("5 ரூபாய்", "ta") == null)
    ok("no 0 / no number past 99 crore", P.numberWords(0, "te") == null && P.numberWords(1_000_000_000L, "te") == null)
    ok("segments", P.segments("1,250 రూపాయలు 50 పైసలు జమ అయ్యాయి.") == listOf(
        PaymentVoicePack.Seg(1250, "1,250"), PaymentVoicePack.Seg(null, "రూపాయలు"), PaymentVoicePack.Seg(50, "50"),
        PaymentVoicePack.Seg(null, "పైసలు జమ అయ్యాయి.")))
    ok("clips of a credit line", P.clipsFor("1250 రూపాయలు జమ అయ్యాయి.", "te") ==
        listOf("వెయ్యి", "రెండు వందల", "యాభై", "రూపాయలు జమ అయ్యాయి."))
    ok("words with no number stay one clip", P.clipsFor("మాకు అందాయి.", "te") == listOf("మాకు అందాయి."))

    // EVERY clip of every sentence the phone says (no names) is in the pack -- any amount, rupees and paise.
    val amounts = listOf(1L, 7L, 99L, 100L, 101L, 999L, 1000L, 1001L, 12_345L, 99_999L, 100_000L, 250_075L, 9_999_999L, 10_000_000L)
    for (lang in listOf("te", "hi", "en")) {
        val shop = "Lakshmi Kirana"
        val pack = P.packTexts(lang, shop).toSet()
        val missing = LinkedHashSet<String>()
        for (rupees in amounts) for (paise in listOf(0L, 5L, 50L)) {
            val a = rupees * 100 + paise
            if (a > 1_000_000_000L) continue
            val sentences = ArrayList<List<String>>()
            for (credit in listOf(true, false)) sentences += PaymentAlertParser.personalParts(a, lang, credit, null)
            sentences += PaymentAlertParser.announcementParts(a, lang, false, null, shop)
            sentences += PaymentAlertParser.announcementParts(a, lang, false, null, null)
            sentences += PaymentAlertParser.billPaidParts(a, lang, null, true)
            sentences += PaymentAlertParser.bonusParts(a, lang, "cashback")
            for (k in listOf("refund_started", "failed", "unsure", "late_in", "sorry_in", "request", "ask"))
                sentences += PaymentAlertParser.noticeParts(k, a, lang, null)
            // Owner 2026-12-13: bills / dues with ANY number of days left (number words + the pack's fixed words).
            for (k in listOf("bill", "due_remind")) for (left in listOf(null, -1, 0, 1, 3, 17, 45))
                sentences += PaymentAlertParser.noticeParts(k, a, lang, null, left)
            sentences += P.nightParts(3, a, lang)
            for (s in sentences) for (part in s) {
                val clips = P.clipsFor(part, lang)
                if (clips == null) missing += "<no clips> $part" else clips.filter { it !in pack }.forEach { missing += it }
            }
        }
        ok("$lang: every clip is in the pack" + (if (missing.isEmpty()) "" else " -- missing $missing"), missing.isEmpty())
        ok("$lang: pack is small (${pack.size} clips)", pack.size in 60..400)
    }
    ok("the shop's own words are in its pack", "Lakshmi Kirana కి అందాయి." in P.packTexts("te", "Lakshmi Kirana"))

    // ASKODOX lines: ASKODOX is the VOICE, never where the money went.
    for (lang in listOf("te", "hi", "en", "ta", "kn", "ml", "bn", "mr", "gu", "pa", "or", "ur")) {
        val all = (listOf(P.helloPart(lang), P.customerPart(lang)) + P.nightParts(2, 120_000, lang)).joinToString(" ")
        ok("$lang: ASKODOX lines exist", lang == "en" || P.helloPart(lang) != P.helloPart("en"))
        ok("$lang: lines never say money came INTO ASKODOX", !all.contains("ASKODOX లో") && !all.lowercase().contains("in askodox"))
    }
    ok("night, one payment (te)", P.nightParts(1, 50_000, "te") ==
        listOf("ఆస్కోడాక్స్ లెక్క:", "ఈరోజు ఒక్క పేమెంట్ వచ్చింది,", "మొత్తం 500 రూపాయలు.", "రేపు కలుద్దాం!"))
    ok("night, 45 payments (en)", P.nightParts(45, 1_240_000, "en")[1] == "45 payments came today,")

    // Owner 2026-11-23: no payment that day = no night count at all (no voice, no notification).
    val rows = listOf(PaymentVoicePack.DayRow(20_000, 50_000, true), PaymentVoicePack.DayRow(20_000, 30_000, true),
        PaymentVoicePack.DayRow(19_999, 99_900, true), PaymentVoicePack.DayRow(20_000, 70_000, false))
    ok("night count = today's counted payments only", P.dayTotals(rows, 20_000) == (2 to 80_000L))
    ok("a day with no payment = nothing", P.dayTotals(rows, 20_001) == (0 to 0L) && P.dayTotals(emptyList(), 5) == (0 to 0L))

    // Hello before the FIRST payment of the day; customer line never with the hello, then at most once an hour
    // (owner 2026-12-13, was 2 a day, 2 h apart).
    val h = 60 * 60_000L
    var st = PaymentVoicePack.BrandState()
    val day = 20_000L
    val t0 = day * 86_400_000L
    val seen = ArrayList<String>()
    for ((i, at) in listOf(0L, 10 * 60_000L, 20 * 60_000L, 30 * 60_000L, 3 * h, 4 * h, 9 * h).withIndex()) {
        val c = P.brandChoice(day, t0 + at, st, helloOn = true, customerOn = true)
        seen += "${i + 1}:" + (if (c.hello) "H" else "") + (if (c.customer) "C" else "")
        st = c.next
    }
    ok("hello once, then the customer line at most once an hour -- $seen",
        seen == listOf("1:H", "2:C", "3:", "4:", "5:C", "6:C", "7:C"))
    val next = P.brandChoice(day + 1, t0 + 25 * h, st, helloOn = true, customerOn = true)
    ok("a new day starts with hello again", next.hello && !next.customer && next.next.payCount == 1)
    var off = PaymentVoicePack.BrandState()
    val offSeen = ArrayList<Boolean>()
    for (i in 0 until 3) { val c = P.brandChoice(day, t0 + i * h, off, helloOn = false, customerOn = true); offSeen += c.hello; off = c.next }
    ok("hello switched off is never said", offSeen.none { it })
    val noLine = P.brandChoice(day, t0, PaymentVoicePack.BrandState(day, 5, day, -1, 0, 0), helloOn = true, customerOn = false)
    ok("customer line switched off is never said", !noLine.customer)

    // Owner 2026-12-13: a bill is said as a REMINDER -- days left + "if you already paid, ignore this".
    ok("bill te, 3 days left", PaymentAlertParser.noticeParts("bill", 96_200, "te", "కరెంట్", 3) ==
        listOf("కరెంట్ బిల్లు 962 రూపాయలు వచ్చింది. ఇంకా 3 రోజుల్లో కట్టాలి. గుర్తు చేస్తున్నాను. ఇప్పటికే కట్టేసి ఉంటే పట్టించుకోకండి."))
    ok("bill te, no date", PaymentAlertParser.noticeParts("bill", 10_000, "te", null) ==
        listOf("బిల్లు 100 రూపాయలు వచ్చింది. గుర్తు చేస్తున్నాను. ఇప్పటికే కట్టేసి ఉంటే పట్టించుకోకండి."))
    ok("bill te, today / tomorrow / passed", PaymentAlertParser.noticeParts("bill", 10_000, "te", null, 0)[0].contains("ఈరోజే కట్టాలి") &&
        PaymentAlertParser.noticeParts("bill", 10_000, "te", null, 1)[0].contains("రేపటి లోపు") &&
        PaymentAlertParser.noticeParts("bill", 10_000, "te", null, -2)[0].contains("దాటిపోయింది"))
    ok("bill en says ignore if paid", PaymentAlertParser.noticeParts("bill", 10_000, "en", "Airtel", 2)[0] ==
        "A bill from Airtel of 100 rupees has come. It is due in 2 days. Just a reminder: if you have already paid, please ignore this.")
    ok("due reminder te names the payment", PaymentAlertParser.noticeParts("due_remind", 194_100, "te", "EMI", 2) ==
        listOf("EMI 1941 రూపాయలు: ఇంకా 2 రోజుల్లో కట్టాలి. గుర్తు చేస్తున్నాను. ఇప్పటికే కట్టేసి ఉంటే పట్టించుకోకండి."))
    ok("❓ ask says the amount, never came / went as a fact", PaymentAlertParser.noticeParts("ask", 100, "te").single()
        .let { it.startsWith("1 రూపాయి") || it.contains("రూపాయ") } && PaymentAlertParser.voiceKindOf("ask") == "check")
    ok("due reminder follows the due switch", PaymentAlertParser.voiceKindOf("due_remind") == "due")
    // EMI / premium / fee DUE messages (no date) are bills to pay, never money moved.
    ok("EMI due = bill", PaymentAlertParser.notice("JK-HDFCBK-S", "Dear Customer, your EMI of Rs 1,941 for loan a/c XX1234 is due. Please keep balance.")?.kind == "bill")
    ok("premium due = bill", PaymentAlertParser.notice("AD-LICIND-G", "Premium of Rs 2,500 for policy 123456 is due. Pay by 20-Dec.")?.kind == "bill")
    ok("school fee due = bill", PaymentAlertParser.notice("VM-SCHOOL-S", "Term fee of Rs 12,000 for your ward is overdue.")?.kind == "bill")

    // The night count at 21:00 local time (India +5:30).
    val ist = 19_800_000L
    val todayStart = day * 86_400_000L - ist
    ok("before 9 pm -> today 9 pm", P.nextNightAt(todayStart + 20 * h, ist, 21 * 60) == todayStart + 21 * h)
    ok("after 9 pm -> tomorrow 9 pm", P.nextNightAt(todayStart + 22 * h, ist, 21 * 60) == todayStart + 45 * h)
    ok("time setting", P.minuteOf("21:30") == 1290 && P.minuteOf("bad") == 1260 && P.minuteOf(null) == 1260)

    // Owner 2026-11-23: each ACCOUNT is ON for "mine" / "shop" / "off"; the account decides, not the app.
    val sides = mapOf("1234" to "shop", "5678" to "mine", "999" to "off")
    val apps = mapOf(PHONEPE to "mine")
    ok("bank SMS into the shop's account -> shop, even from the SMS app on the My phone list",
        PaymentAlertParser.accountSide("1234", SMS, sides, apps) == "shop")
    ok("same app, the person's own account -> mine", PaymentAlertParser.accountSide("5678", SMS, sides, apps) == "mine")
    ok("an account switched OFF -> off", PaymentAlertParser.accountSide("4999", SMS, sides, apps) == "off")
    ok("XX1234 written as 234 is the same account", PaymentAlertParser.accountSide("234", SMS, sides, emptyMap()) == "shop")
    ok("no account digits -> the app linked to an account", PaymentAlertParser.accountSide(null, PHONEPE, sides, apps) == "mine")
    ok("nothing chosen -> null (the app decides, as before)", PaymentAlertParser.accountSide("4321", SMS, sides, emptyMap()) == null)
    ok("an unknown word is never a side", PaymentAlertParser.accountSide("1111", SMS, mapOf("1111" to "x"), emptyMap()) == null)
    val shopAcct = PaymentAlertParser.parse(null,
        "Money Received - INR 100.00 in your HDFC Bank A/c xx1234 on 23-11-26 by A/c linked to VPA mrs.manasa@okaxis (UPI Ref No. 532012345678).")
    ok("a real bank SMS shape carries the account the side is read from",
        shopAcct is Result.Accepted && PaymentAlertParser.accountSide(shopAcct.account, SMS, sides, apps) == "shop")
}


/**
 * Owner 2026-11-24 ("one payment twice; the voice stops before the last word and then says it all again; at 9 pm the
 * count came 4-5 times"). Names and numbers are made up; the shapes and the gaps are the real ones.
 */
fun oneVoiceChecks() {
    fun ok(name: String, cond: Boolean) { if (!cond) fails++; println((if (cond) "ok   " else "FAIL ") + name) }
    // 1. TWO UPI apps tell the SAME credit (PhonePe and Paytm both notify money landing in the linked bank account).
    Sim().run {
        get(PHONEPE, "upi", "Received ₹500", "RAMESH KUMAR sent ₹500 to your bank account HDFC Bank-4321", 0)
        val b = get(PAYTM, "upi", null, "Received ₹500 in your HDFC Bank a/c from Ramesh Kumar", 1)
        ok("owner 2026-11-24: PhonePe + Paytm for one credit = one voice", b == "joined" && spoken == 1)
    }
    // Owner 2026-11-24 ("two people can pay the same amount at the same moment"): the same amount from two apps a
    // minute apart with NOTHING that proves it is one payment = two payments, two voices.
    Sim().run {
        get(PHONEPE, "upi", null, "Bhagya sent ₹500 to you.", 0)
        val b = get(PAYTM, "upi", null, "Received ₹500 from Suresh on Paytm", 1)
        ok("owner 2026-11-24: two apps, two different people, 1 min apart = two voices", b == "spoken" && spoken == 2)
    }
    Sim().run {
        get(PHONEPE, "upi", "Received ₹500", "You received ₹500 in your bank account", 0)
        val b = get(PAYTM, "upi", null, "Received ₹500 in your bank account", 1)
        ok("owner 2026-11-24: same amount, two apps, no id / name / same text = two voices", b == "spoken" && spoken == 2)
    }
    Sim().run {
        get(SMS, "sms", "AX-CANBNK-S", "An amount of INR 500.00 has been CREDITED to your account XXX1234 on 24/11/2026 towards UPI. Total Avail.bal INR 5,000.00 - Canara Bank", 0)
        val b = get(TRUECALLER, "sms", "AX-CANBNK-S", "An amount of INR 500.00 has been CREDITED to your account XXX1234 on 24/11/2026 towards UPI. Total Avail.bal INR 5,500.00 - Canara Bank", 1)
        ok("two SMS apps, different balance in the text = two payments", b == "spoken" && spoken == 2)
    }
    // ... but two DIFFERENT customers through two apps, 40 min apart, nothing in common = two payments.
    Sim().run {
        get(PHONEPE, "upi", null, "Bhagya sent ₹500 to you.", 0)
        val b = get(PAYTM, "upi", null, "Received ₹500 from Suresh on Paytm", 40)
        ok("two apps, two people, 40 min apart = two voices", b == "spoken" && spoken == 2)
    }
    // 2. ONE bank SMS shown by TWO SMS apps (Messages + Truecaller), no reference on it.
    Sim().run {
        get(SMS, "sms", "AX-CANBNK-S", "An amount of INR 500.00 has been CREDITED to your account XXX1234 on 24/11/2026 towards UPI. Total Avail.bal INR 5,000.00 - Canara Bank", 0)
        val b = get(TRUECALLER, "sms", "AX-CANBNK-S", "An amount of INR 500.00 has been CREDITED to your account XXX1234 on 24/11/2026 towards UPI. Total Avail.bal INR 5,000.00 - Canara Bank", 0)
        ok("owner 2026-11-24: one SMS in two SMS apps = one voice", b == "joined" && spoken == 1)
    }
    // ... while two real SMS-only payments in ONE SMS app stay two (owner 2026-11-15).
    Sim().run {
        get(SMS, "sms", "AX-CANBNK-S", "An amount of INR 500.00 has been CREDITED to your account XXX1234 on 24/11/2026 towards UPI. - Canara Bank", 0)
        val b = get(SMS, "sms", "AX-CANBNK-S", "An amount of INR 500.00 has been CREDITED to your account XXX1234 on 24/11/2026 towards UPI. - Canara Bank", 3)
        ok("two SMS in one SMS app = two payments", b == "spoken" && spoken == 2)
    }
    // 3. The SAME reference twice from the same app (a re-sent / second SMS of one payment) = the same money.
    Sim().run {
        get(SMS, "sms", "JD-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX6911 on 24-11-26 (UPI 532612345678)", 0)
        val b = get(SMS, "sms", "JD-HDFCBK-S", "Money Received - INR 500.00 in your HDFC Bank A/c xx6911 on 24-11-26 by A/c linked to VPA ramesh.k@okaxis (UPI Ref No. 532612345678).", 55)
        ok("owner 2026-11-24: same RRN again from the same app, 55 min later = silent", b == "joined" && spoken == 1)
    }
    Sim().run {
        get(PHONEPE, "upi", null, "Ramesh sent ₹500 to you. UPI Ref 532612345678", 0)
        val b = get(PHONEPE, "upi", null, "Payment of ₹500 received from Ramesh. Ref No 532612345678", 60)
        ok("same app shows the same RRN an hour later = silent", b == "joined" && spoken == 1)
    }
    // 4. The payer's UPI id written with another bank handle on the SMS (9876543210@ybl in the app, @axl on the SMS).
    Sim().run {
        get(PHONEPE, "upi", null, "RAMESH KUMAR (9876543210@ybl) sent you ₹500", 0)
        val b = get(SMS, "sms", "JD-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX6911 on 24-11-26 from VPA 9876543210@axl (UPI 532612345678)", 60)
        ok("owner 2026-11-24: same payer number, other handle, SMS 1 h later = silent", b == "joined" && spoken == 1)
    }
    // ... a really different payer id is still a different payment (QR safety stays).
    Sim().run {
        get(PHONEPE, "upi", null, "RAMESH KUMAR (9876543210@ybl) sent you ₹500", 0)
        val b = get(SMS, "sms", "JD-HDFCBK-S", "Rs.500.00 credited to HDFC Bank A/c XX6911 on 24-11-26 from VPA *akar@ibl (UPI 532612349999)", 20)
        ok("another payer's id = another payment", b == "spoken" && spoken == 2)
    }

    // 5. A payment heard from ANOTHER phone / the bank (push) and later this phone's own message of the same shop money.
    val H = PaymentAlertParser
    val m = 60_000L
    val heard = ArrayList<PaymentAlertParser.Heard>()
    fun hear(path: String, scope: String, paise: Long, atMin: Long): Boolean = H.claimHeard(heard, path, scope, paise, atMin * m)
    ok("push for the shop's ₹500 is said", hear("remote", "shop1", 50000, 0))
    ok("owner 2026-11-24: this phone's own SMS for it 60 min later = silent", !hear("local", "shop1", 50000, 60))
    ok("a second real ₹500 of the shop later = said", hear("local", "shop1", 50000, 70))
    ok("the person's own money never pairs with the shop's push", hear("remote", "shop1", 7000, 100) && hear("local", "", 7000, 101))
    ok("another shop's push never pairs", hear("remote", "shop2", 9900, 200) && hear("local", "shop1", 9900, 201))
    ok("older than 2 h = a new payment", hear("remote", "shop1", 12300, 300) && hear("local", "shop1", 12300, 300 + 121))

    // 6. The voice is one MP3 made of parts. Each part's own tags (ID3, the "Info" frame) are dropped when joined, and
    //    the real length is counted from the frames -- the player stopped a sentence at the FIRST part's length.
    fun frame(): ByteArray { // MPEG-1 Layer III, 128 kbps, 44.1 kHz, no padding: 417 bytes, 1152 samples
        val f = ByteArray(417); f[0] = 0xFF.toByte(); f[1] = 0xFB.toByte(); f[2] = 0x90.toByte(); f[3] = 0x64; return f
    }
    fun infoFrame(): ByteArray { val f = frame(); "Info".toByteArray().copyInto(f, 4 + 32); return f }
    val id3 = byteArrayOf('I'.code.toByte(), 'D'.code.toByte(), '3'.code.toByte(), 4, 0, 0, 0, 0, 0, 20) + ByteArray(20)
    fun part(n: Int) = id3 + infoFrame() + (1..n).map { frame() }.reduce { a, b -> a + b }
    val V = PaymentVoicePack
    val joined = V.joinMp3(listOf(part(40), part(25), part(60)))
    ok("joined voice = only the sound frames", joined.size == 125 * 417)
    ok("joined voice length counted from its frames (125 x 26.1 ms)", V.mp3DurationMs(joined) in 3260L..3270L)
    ok("one part keeps its frames", V.mp3DurationMs(V.joinMp3(listOf(part(10)))) in 260L..262L)
    ok("not an MP3 -> no length", V.mp3DurationMs(ByteArray(100)) == 0L)
    // 7. A voice that already PLAYED is never said a second time by the fallback voice.
    ok("cut after the voice played = no second voice", !V.sayAgainAfterFailure(playedMs = 2600, expectedMs = 3000))
    ok("failed before any sound = the fallback voice says it", V.sayAgainAfterFailure(playedMs = 0, expectedMs = 3000))

    // 8. The night count: ONE voice per phone, whatever sides it listens for.
    val one = V.nightTotal(listOf(9 to 4_100_000L, 2 to 50_000L))
    ok("owner 2026-11-24: shop 9 + own 2 = one night line of 11", one == (11 to 4_150_000L))
    ok("no payment anywhere = nothing", V.nightTotal(listOf(0 to 0L, 0 to 0L)) == (0 to 0L))
}

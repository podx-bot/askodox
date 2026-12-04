import com.askodox.askodox.OperatorSms

// Operator recharge SMS (owner 2026-12-04, recharge through shops). Made-up numbers only (public repo).
private var failed = 0
private var ran = 0
private fun check(name: String, ok: Boolean) {
    ran++
    if (!ok) { failed++; println("FAIL: $name") }
}

fun main() {
    val jio = OperatorSms.parse("JX-JIOPAY-S", "Recharge of Rs. 299.00 is successful for 9XXXXXX210. Plan valid till 31-12-2026. Thank you.")
    check("jio hit", jio != null && jio.operator == "jio" && jio.amountPaise == 29900L && jio.validTill == "2026-12-31")
    val airtel = OperatorSms.parse("AD-AIRTEL-S", "Your recharge of INR 349 has been done successfully. Validity till 15 Jan 2027.")
    check("airtel words date", airtel != null && airtel.operator == "airtel" && airtel.amountPaise == 34900L && airtel.validTill == "2027-01-15")
    val vi = OperatorSms.parse("VM-VICARE", "Recharge of ₹1,999 successful. Valid upto 02/12/27")
    check("vi comma + 2-digit year", vi != null && vi.operator == "vi" && vi.amountPaise == 199900L && vi.validTill == "2027-12-02")
    val dth = OperatorSms.parse("BZ-TATASK", "Recharge of Rs 450 successful for your Tata Play ID 1XXXXXXX90.")
    check("dth tata play", dth != null && dth.operator == "tata_play" && dth.validTill == null)
    check("failed recharge ignored", OperatorSms.parse("JX-JIOPAY-S", "Recharge of Rs 299 failed. Amount will be refunded.") == null)
    check("offer ignored", OperatorSms.parse("JX-JIOINF", "Recharge now with Rs 299 plan and get cashback upto Rs 50!") == null)
    check("expiry warning ignored", OperatorSms.parse("AD-AIRTEL", "Your plan will expire tomorrow. Recharge now.") == null)
    check("promo route ignored", OperatorSms.parse("JX-JIOPAY-P", "Recharge of Rs 299 successful") == null)
    check("person number ignored", OperatorSms.parse("+919876500000", "Recharge of Rs 299 successful") == null)
    check("unknown sender ignored", OperatorSms.parse("AD-HDFCBK", "Recharge of Rs 299 successful") == null)
    check("text naming jio but bank sender", OperatorSms.parse("AX-ICICIB", "Jio recharge of Rs 299 successful") == null)
    check("no amount", OperatorSms.parse("JX-JIOPAY", "Recharge successful") == null)
    check("bad date dropped", OperatorSms.validTill("valid till 45-13-2026") == null)
    println("OperatorSms: $ran checks, $failed failed")
    if (failed > 0) kotlin.system.exitProcess(1)
}

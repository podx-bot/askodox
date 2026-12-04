package com.askodox.askodox

import java.util.Locale

/**
 * Operator recharge SMS ("Recharge of Rs 299 successful ... valid till 31-12-2026") -- owner 2026-12-04, recharge
 * through shops. PURE (no Android), compiled in the payment-parser gate with android/parser-tests/OperatorSmsTest.kt.
 *
 * Read ONLY on the person's own phone, ONLY while their payment-alerts listener is on, and used ONLY after they say
 * yes in the recharge card ("check the operator SMS myself?"). It never becomes a payment row and is never spoken.
 * Kept on the phone (last 20, 40 days); the app sends the server just "confirmed by SMS" + nothing of the text.
 */
object OperatorSms {
    data class Hit(val operator: String, val amountPaise: Long, val validTill: String?)

    private val senders = listOf(
        "tata_play" to Regex("TATASK|TATAPL|TPLAY"),
        "dish_tv" to Regex("DISHTV|DSHTV"),
        "sun_direct" to Regex("SUNDTH|SUNDIR"),
        "videocon_dth" to Regex("D2H|VIDCON|VDCON"),
        "airtel_dth" to Regex("AIRDTH|ATLDTH"),
        "jio" to Regex("JIO"),
        "airtel" to Regex("AIRTEL|ARTL"),
        "vi" to Regex("VICARE|VIINFO|VIPAY|VODA|IDEA|^..-VI[A-Z]*(-[A-Z])?$"),
        "bsnl" to Regex("BSNL"),
    )
    private val recharge = Regex("recharg|రీఛార్జ్|रिचार्ज|top ?up|plan (of|for)", RegexOption.IGNORE_CASE)
    private val success = Regex("success|is done|has been (done|recharged|processed|activated)|activated|credited|" +
        "విజయవంతం|सफल", RegexOption.IGNORE_CASE)
    private val failed = Regex("fail|unsuccess|declined|could not|reversed|pending|due (on|by)|recharge now|" +
        "expir(es|ing) (soon|today|tomorrow)|will expire|offer|cashback upto", RegexOption.IGNORE_CASE)
    private val amount = Regex("(?:rs\\.?|inr|₹)\\s*([0-9][0-9,]*(?:\\.[0-9]{1,2})?)", RegexOption.IGNORE_CASE)
    private val months = mapOf("jan" to 1, "feb" to 2, "mar" to 3, "apr" to 4, "may" to 5, "jun" to 6, "jul" to 7,
        "aug" to 8, "sep" to 9, "oct" to 10, "nov" to 11, "dec" to 12)
    private val validNumeric = Regex("(?:valid(?:ity)?\\s*(?:till|upto|up to|until)|expir(?:y|es)\\s*(?:on|date)?:?)\\s*:?\\s*" +
        "(\\d{1,2})[-/.](\\d{1,2})[-/.](\\d{2,4})", RegexOption.IGNORE_CASE)
    private val validWords = Regex("(?:valid(?:ity)?\\s*(?:till|upto|up to|until)|expir(?:y|es)\\s*(?:on|date)?:?)\\s*:?\\s*" +
        "(\\d{1,2})[- ]?([A-Za-z]{3})[A-Za-z]*[- ,]*(\\d{2,4})", RegexOption.IGNORE_CASE)

    /** Which operator sent it, from the registered sender id only (never from the text: anyone can write "Jio"). */
    fun operatorOf(sender: String?): String? {
        val s = (sender ?: "").uppercase(Locale.ROOT).trim()
        if (!Regex("^[A-Z]{2}-[A-Z0-9]{3,9}(-[A-Z])?$").matches(s)) return null
        if (s.endsWith("-P")) return null // promotional route: offers, never a completed recharge
        return senders.firstOrNull { it.second.containsMatchIn(s) }?.first
    }

    fun parse(sender: String?, text: String?): Hit? {
        val op = operatorOf(sender) ?: return null
        val t = (text ?: "").replace('\n', ' ')
        if (!recharge.containsMatchIn(t) || !success.containsMatchIn(t) || failed.containsMatchIn(t)) return null
        val m = amount.find(t) ?: return null
        val rupees = m.groupValues[1].replace(",", "").toDoubleOrNull() ?: return null
        if (rupees < 10 || rupees > 10000) return null
        return Hit(op, Math.round(rupees * 100), validTill(t))
    }

    /** "valid till 31-12-2026" / "31/12/26" / "Validity till 31 Dec 2026" -> "2026-12-31"; unknown -> null. */
    fun validTill(text: String): String? {
        validNumeric.find(text)?.let { m ->
            return date(m.groupValues[1].toInt(), m.groupValues[2].toInt(), m.groupValues[3].toInt())
        }
        validWords.find(text)?.let { m ->
            val mon = months[m.groupValues[2].lowercase(Locale.ROOT).take(3)] ?: return null
            return date(m.groupValues[1].toInt(), mon, m.groupValues[3].toInt())
        }
        return null
    }

    private fun date(d: Int, m: Int, yIn: Int): String? {
        val y = if (yIn < 100) 2000 + yIn else yIn
        if (d !in 1..31 || m !in 1..12 || y !in 2020..2100) return null
        return String.format(Locale.ROOT, "%04d-%02d-%02d", y, m, d)
    }
}

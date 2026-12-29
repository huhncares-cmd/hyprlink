package dev.matjeschk.hyprlink

/**
 * Finds the one-time code in a notification.
 *
 * The PC has the same rules (otp.py), both are tested with the same examples (otp.json). A word like
 * "code" or "TAN" has to be near the number, and numbers that are clearly something else, such as an
 * amount, a time, a year or an order number, do not count.
 */
internal object OneTimeCode {
    /** Letters and digits. Spelled out, because Android and Java disagree on what a word character is. */
    private const val L = "0-9A-Za-zÀ-ɏ"
    private const val START = "(?<![$L])"
    private const val END = "(?![$L])"

    /** These words name a code. */
    private val STRONG = Regex(
        "$START(?:(?i:[$L-]*codes?)|TAN|(?i:(?:sms|push|m|chip|photo|foto)-?tan)|(?i:(?:[$L]+-)?(?:pin|otp|2fa|mfa))" +
            "|(?i:einmal-?(?:passwort|kennwort))|(?i:one-?time[ -](?:password|pin)))(?:-[$L]+)?$END",
    )

    /** With these a code is likely. */
    private val WEAK = Regex(
        "(?i)$START(?:log-?in|sign-?in|anmeld[$L]*|einlogg[$L]*|bestätig[$L]*|verifi[$L]*|verify|sicherheits[$L]*|security|token|auth" +
            "|authenti(?:cat|fi[zc])[$L]*|autorisier[$L]*|authori[sz][$L]*|freigabe|zwei-?faktor[$L-]*|two-?factor|einmal[$L]+|passwor[dt]|kennwort)$END",
    )
    private val OTHER_CODE = Regex(
        "(?i)(?:^(?:de|en|uni)|rabatt|gutschein|promo|aktions|discount|coupon|voucher|gift|referral|bar|qr|post|postal|zip|area|source|quell|fehler|error|exit" +
            "|status|country|länder|farb|product|vs)[ -]?codes?$",
    )
    private val NUMBER = Regex("(?<![0-9])([0-9]{4,8}|[0-9]{3}[-\\s\\u00a0\\u202f][0-9]{3})(?![0-9])")
    private val UNIT = Regex(
        "^(?:[$L]|[.,:/-][0-9]|[\\s\\u00a0\\u202f]?[0-9]|[\\s\\u00a0\\u202f]*(?:[€\\$£%]|(?i:eur|euro|usd|chf|gbp|uhr|[gm]b|km|kg|min|minuten|minutes|punkte|points)$END))",
    )
    private val OTHER_NUMBER = Regex(
        "(?:[$L]|[+*#€\\$£]|[0-9][.,:/\\s-]" +
            "|$START(?i:(?:bestell|rechnung|auftrag|paket|sendung|kunden|vertrag|ticket)[$L]*|order|invoice|parcel|package|shipment|tracking|customer|ref|reference)" +
            "(?i:[\\s-]*(?:id|nr|nummer|no|number))?[.:]*\\s*" +
            "|$START(?i:konto|karte|card|account)(?i:[\\s-]*(?:nr|nummer|no|number)[.:]*)?\\s*" +
            "|$START(?i:endet auf|ending in|ending with|endziffern?|version|build|tel|telefon|phone|hotline|call|plz|um|at|ab|bis|von|until|since|seit|jahr)[.:]?\\s*)$",
    )
    private val YEAR = Regex("^(?:19|20)[0-9]{2}$")
    private val NAMED = Regex("(?:(?i:code|pin|otp)|TAN)\\s*(?i:is|ist|lautet)?\\s*[:=]?\\s*$")
    private const val REACH = 100
    private const val NEAR = 25

    private fun distance(words: List<IntRange>, start: Int, end: Int): Int =
        words.minOfOrNull { maxOf(it.first - end, start - it.last - 1, 0) } ?: Int.MAX_VALUE

    fun find(title: String, text: String): String {
        val whole = "$title $text"
        val strong = STRONG.findAll(whole).map { it.range }
            .filterNot { OTHER_CODE.containsMatchIn(whole.substring(maxOf(0, it.first - 10), it.last + 1)) }.toList()
        val weak = WEAK.findAll(whole).map { it.range }.toList()
        var best = ""
        var bestScore = Int.MAX_VALUE
        for (m in NUMBER.findAll(whole)) {
            val start = m.range.first
            val end = m.range.last + 1
            val before = whole.substring(maxOf(0, start - 40), start)
            val digits = m.value.filter { it in '0'..'9' }
            if (UNIT.containsMatchIn(whole.substring(end)) || OTHER_NUMBER.containsMatchIn(before)) continue
            if (YEAR.matches(digits) && !NAMED.containsMatchIn(before)) continue
            val near = distance(strong, start, end)
            val likely = distance(weak, start, end)
            val score = when {
                near <= REACH -> near
                likely <= (if (digits.length == 6) REACH else NEAR) -> REACH + likely
                else -> continue
            }
            if (score < bestScore) {
                best = digits
                bestScore = score
            }
        }
        return best
    }
}

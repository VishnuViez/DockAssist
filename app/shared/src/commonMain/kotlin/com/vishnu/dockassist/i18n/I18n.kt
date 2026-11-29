package com.vishnu.dockassist.i18n

/**
 * Translations. Strings are looked up by their English text (so untranslated ones simply stay English), then
 * `%s` / `%d` are filled in order. The language follows the phone unless the panel settings pick one.
 */
object I18n {
    /** Two-letter (or zh-Hant / pt-BR) language code in use. */
    var language: String = "en"
        set(v) { field = resolve(v) }

    val available: List<Pair<String, String>> = listOf("en" to "English") + Strings.tables.map { it.key to it.value.first }

    fun resolve(code: String): String {
        val c = code.replace('_', '-')
        // Traditional Chinese has no table yet: English rather than Simplified.
        if (c.startsWith("zh") && (c.contains("Hant") || c.contains("TW") || c.contains("HK"))) {
            return if (Strings.tables.containsKey("zh-Hant")) "zh-Hant" else "en"
        }
        if (c.startsWith("pt-BR")) return "pt-BR"
        val base = c.substringBefore('-').lowercase()
        return if (base == "en" || Strings.tables.containsKey(base) || base == "zh") base else "en"
    }

    fun lookup(s: String): String = if (language == "en") s else Strings.tables[language]?.second?.get(s) ?: s
}

fun t(s: String, vararg args: Any?): String {
    val base = I18n.lookup(s)
    if (args.isEmpty()) return base
    val out = StringBuilder()
    var i = 0
    var a = 0
    while (i < base.length) {
        val ch = base[i]
        if (ch == '%' && i + 1 < base.length && (base[i + 1] == 's' || base[i + 1] == 'd')) {
            out.append(args.getOrNull(a++)?.toString() ?: "")
            i += 2
        } else {
            out.append(ch)
            i++
        }
    }
    return out.toString()
}

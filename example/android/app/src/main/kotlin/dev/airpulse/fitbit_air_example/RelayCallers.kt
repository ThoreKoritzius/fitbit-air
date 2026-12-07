package dev.airpulse.fitbit_air_example

import java.text.Normalizer
import java.util.Locale
import java.util.UUID

/**
 * A person picked from the phone's contacts whose calls may ring the Air.
 * [lookupKey] is the contact's lookup key when the contacts app gave one;
 * [numberKeys] holds [RelayCallerMatch.numberKey] of each picked number.
 * Stays on this phone: never in reports or backups.
 */
internal data class SavedCaller(
    val id: String,
    val label: String,
    val lookupKey: String? = null,
    val numberKeys: Set<String> = emptySet(),
) {
    init { require(label.isNotBlank() || numberKeys.isNotEmpty()) }
}

/**
 * What a ringing call's notification says about the caller: display names
 * (a contact name, or the number itself for an unknown caller) and person
 * URIs (`tel:`, a contact lookup URI). Read in memory only, never stored.
 */
internal data class RelayCaller(val names: Set<String> = emptySet(), val uris: Set<String> = emptySet()) {
    val known: Boolean get() = names.isNotEmpty() || uris.isNotEmpty()

    /** What this and a later post of the same call named, at most [MAX] of each. */
    fun with(other: RelayCaller): RelayCaller =
        RelayCaller((names + other.names).take(MAX).toSet(), (uris + other.uris).take(MAX).toSet())

    companion object { const val MAX = 8 }
}

/**
 * Matches a caller against picked contacts without the Contacts or Call log
 * permission, using only what the call notification carries:
 *
 * - the phone app's contact link (`content://com.android.contacts/contacts/lookup/<key>/…`),
 * - a phone number, in a `tel:` URI or as the title of an unknown caller,
 *   compared on its last [NUMBER_DIGITS] digits so `+49 176 …` and `0176 …` agree,
 * - the caller's name, as chat apps such as WhatsApp show the phone's contact name.
 */
internal object RelayCallerMatch {
    /** Enough digits to tell numbers apart, few enough to ignore country and trunk prefixes. */
    const val NUMBER_DIGITS = 9
    /** Shorter digit runs are service codes or not numbers at all. */
    const val MIN_DIGITS = 5
    /**
     * A number saved without its area code still matches the full number when
     * it has at least this many digits: a whole local number, not a fragment.
     */
    const val LOCAL_DIGITS = 7

    private val numberChars = Regex("[0-9+()./\\-\\s\\u00A0]+")
    private val spaces = Regex("\\s+")
    // Bidi marks phone apps wrap around numbers and names.
    private val invisible = Regex("[\\u200E\\u200F\\u202A-\\u202E\\u2066-\\u2069]")
    private const val LOOKUP_PREFIX = "content://com.android.contacts/contacts/lookup/"

    /** The comparable tail of a phone number, or null if [raw] is not one. */
    fun numberKey(raw: String?): String? {
        if (raw == null) return null
        var text = invisible.replace(raw, "").trim()
        if (text.startsWith("tel:", ignoreCase = true)) text = percentDecode(text.substring(4)).substringBefore(';')
        if (text.isEmpty() || !numberChars.matches(text)) return null
        val digits = text.filter(Char::isDigit)
        if (digits.length < MIN_DIGITS) return null
        return digits.takeLast(NUMBER_DIGITS)
    }

    /** Whether two [numberKey]s are the same number, one perhaps without its area code. */
    fun sameNumber(a: String, b: String): Boolean = a == b ||
        (minOf(a.length, b.length) >= LOCAL_DIGITS && (a.endsWith(b) || b.endsWith(a)))

    /** A name as compared: case, spacing, invisible marks and Unicode form do not matter. */
    fun name(raw: String?): String? {
        if (raw == null) return null
        val text = spaces.replace(Normalizer.normalize(invisible.replace(raw, ""), Normalizer.Form.NFKC).trim(), " ")
        return text.lowercase(Locale.ROOT).ifEmpty { null }
    }

    /** The lookup key of a contact URI, or null. */
    fun lookupKey(uri: String): String? {
        if (!uri.startsWith(LOOKUP_PREFIX, ignoreCase = true)) return null
        return percentDecode(uri.substring(LOOKUP_PREFIX.length).substringBefore('/').substringBefore('?')).ifEmpty { null }
    }

    fun matches(saved: SavedCaller, caller: RelayCaller): Boolean {
        if (saved.lookupKey != null && caller.uris.any { lookupKey(it) == saved.lookupKey }) return true
        if (saved.numberKeys.isNotEmpty() && (caller.uris + caller.names).any { raw ->
                val key = numberKey(raw)
                key != null && saved.numberKeys.any { sameNumber(it, key) }
            }) return true
        val label = name(saved.label) ?: return false
        // A name that is only a number was compared as one above.
        return numberKey(saved.label) == null && caller.names.any { name(it) == label }
    }

    fun find(callers: Collection<SavedCaller>, caller: RelayCaller?): SavedCaller? =
        caller?.takeIf { it.known }?.let { c -> callers.firstOrNull { matches(it, c) } }

    private fun percentDecode(text: String): String {
        if ('%' !in text) return text
        val bytes = java.io.ByteArrayOutputStream()
        var i = 0
        while (i < text.length) {
            val c = text[i]
            val hex = if (c == '%' && i + 2 < text.length) text.substring(i + 1, i + 3)
                .takeIf { pair -> pair.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' } }?.toInt(16) else null
            if (hex != null) { bytes.write(hex); i += 3 } else { bytes.write(c.toString().toByteArray(Charsets.UTF_8)); i++ }
        }
        return bytes.toString(Charsets.UTF_8.name())
    }
}

/** Who may ring the Air: everyone, or only [callers] when [onlyCallers] is on. */
internal object RelayCallerPolicy {
    const val MAX_CALLERS = 32

    /**
     * Adds a number picked from the contacts. A number of a contact already
     * added joins that contact; a number already added changes nothing.
     * Returns the callers and the one that holds the number.
     */
    fun add(
        callers: List<SavedCaller>,
        label: String?,
        lookupKey: String?,
        number: String?,
        newId: () -> String = { UUID.randomUUID().toString() },
    ): Pair<List<SavedCaller>, SavedCaller> {
        val key = RelayCallerMatch.numberKey(number)
        val name = label?.trim()?.takeIf { it.isNotEmpty() }?.take(80)
        require(key != null || name != null) { "That contact has no phone number." }
        callers.firstOrNull { key != null && it.numberKeys.any { saved -> RelayCallerMatch.sameNumber(saved, key) } }
            ?.let { return callers to it }
        val index = callers.indexOfFirst { lookupKey != null && it.lookupKey == lookupKey }
        if (index >= 0) {
            val merged = callers[index].let { it.copy(numberKeys = it.numberKeys + listOfNotNull(key)) }
            return callers.toMutableList().apply { set(index, merged) } to merged
        }
        require(callers.size < MAX_CALLERS) { "You can add up to $MAX_CALLERS callers." }
        val added = SavedCaller(newId(), name ?: number!!.trim().take(40), lookupKey?.take(512), setOfNotNull(key))
        return callers + added to added
    }

    /** A short hint that tells two callers of the same name apart: the last digits of a number. */
    fun hint(caller: SavedCaller): String? = caller.numberKeys.firstOrNull()?.takeLast(3)
}

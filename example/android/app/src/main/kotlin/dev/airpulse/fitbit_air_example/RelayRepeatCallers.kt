package dev.airpulse.fitbit_air_example

/**
 * "Repeat callers" for quiet hours, as Android's Do Not Disturb does it:
 * someone who calls again within [WINDOW_MS] of their last call is probably
 * urgent. In memory only, kept for [WINDOW_MS], and only while the option is on.
 *
 * Each call is one episode, from its first post until its notification goes
 * away or the call state stops ringing ([ended]); re-posts of a ringing call
 * add what they name to the same episode, so one call never repeats itself.
 * A caller is known by what [RelayCallerMatch] trusts: a phone number's tail
 * or a contact lookup key, and for app calls the name that app shows. A phone
 * call's title alone ("Unknown", "Private number") is never an identity.
 */
internal class RelayRepeatCallers(private val windowMillis: Long = WINDOW_MS) {
    private class Episode(val startedAt: Long) {
        val ids = LinkedHashSet<String>()
    }

    private val episodes = ArrayDeque<Episode>()
    private val current = mutableMapOf<String, Episode>()

    /**
     * Notes a post of the call under [key]. Returns whether its caller already
     * called, in an earlier call that started within the window.
     */
    fun called(key: String, packageName: String, phoneCall: Boolean, caller: RelayCaller?, now: Long): Boolean {
        prune(now)
        val episode = current[key]?.takeIf { now - it.startedAt < EPISODE_MAX_MS }
            ?: Episode(now).also {
                current[key] = it
                episodes.addLast(it)
                if (episodes.size > MAX_EPISODES) episodes.removeFirst()
            }
        val ids = identities(packageName, phoneCall, caller)
        val repeat = ids.isNotEmpty() && episodes.any { earlier ->
            earlier !== episode && earlier.startedAt <= episode.startedAt &&
                episode.startedAt - earlier.startedAt <= windowMillis && earlier.ids.any(ids::contains)
        }
        for (id in ids) if (episode.ids.size < MAX_IDS) episode.ids += id
        return repeat
    }

    /** The call under [key] stopped ringing: its next post is a new call. */
    fun ended(key: String) { current.remove(key) }

    fun clear() {
        episodes.clear()
        current.clear()
    }

    private fun prune(now: Long) {
        while (episodes.isNotEmpty() && now - episodes.first().startedAt > windowMillis + EPISODE_MAX_MS) {
            val gone = episodes.removeFirst()
            current.values.removeAll { it === gone }
        }
    }

    companion object {
        const val WINDOW_MS = 15 * 60_000L
        /** A call rings for about a minute; a key still "ringing" after this is a new call. */
        const val EPISODE_MAX_MS = 3 * 60_000L
        private const val MAX_EPISODES = 32
        private const val MAX_IDS = 16

        internal fun identities(packageName: String, phoneCall: Boolean, caller: RelayCaller?): Set<String> {
            if (caller == null) return emptySet()
            val ids = LinkedHashSet<String>()
            for (raw in caller.uris + caller.names) RelayCallerMatch.numberKey(raw)?.let { ids += "tel:$it" }
            for (uri in caller.uris) RelayCallerMatch.lookupKey(uri)?.let { ids += "contact:$it" }
            // Phone apps title an unknown caller "Unknown" or "Private number": not a person.
            if (!phoneCall) for (name in caller.names) {
                if (RelayCallerMatch.numberKey(name) == null) RelayCallerMatch.name(name)?.let { ids += "$packageName:$it" }
            }
            return ids
        }
    }
}

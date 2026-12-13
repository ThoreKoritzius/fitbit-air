package dev.airpulse.fitbit_air_example

/**
 * A named set of rules the user can switch to, such as "Only family" or "Work".
 * [rules] carries everything that decides what buzzes and how; its silence is unused,
 * because quiet hours and pauses belong to all modes ([RelayModeSet.silence]).
 * Names are the user's own words and can name people: they stay on this phone.
 */
internal data class RelayMode(val id: String, val name: String, val icon: String, val rules: RelayRuleConfig) {
    init {
        require(id.matches(ID_PATTERN))
        require(icon in ICONS)
        require(validName(name)) { "Choose another name" }
    }

    companion object {
        /**
         * A storage bound, not the visible limit: the app limits names to 32 characters as
         * people see them, and one emoji such as 👨‍👩‍👧‍👦 takes up to 14 UTF-16 units here.
         */
        const val MAX_NAME_UNITS = 512
        private val ID_PATTERN = Regex("[A-Za-z0-9-]{1,40}")
        /** Icons the app can draw; an unknown one from a newer version falls back to [DEFAULT_ICON]. */
        val ICONS = setOf("home", "work", "people", "person", "bedtime", "fitness", "car", "mail", "star", "focus")
        const val DEFAULT_ICON = "home"
        fun validName(name: String) = name == name.trim() && name.length in 1..MAX_NAME_UNITS && name.none(Char::isISOControl)
    }
}

/**
 * Every mode, which one is on, and the silence they share. The active mode's rules plus
 * [silence] are the [config] the relay follows; editing rules always edits the active mode,
 * so what Rules shows is what buzzes now.
 */
internal data class RelayModeSet(val activeId: String, val modes: List<RelayMode>, val silence: RelaySilence = RelaySilence()) {
    init {
        require(modes.size in 1..MAX_MODES)
        require(modes.map { it.id }.toSet().size == modes.size)
        require(modes.map { it.name.lowercase() }.toSet().size == modes.size) { "Another mode has this name" }
        require(modes.any { it.id == activeId })
    }

    val active: RelayMode get() = modes.first { it.id == activeId }

    /** What the relay follows right now. */
    val config: RelayRuleConfig get() = active.rules.copy(silence = silence)

    /** Applies an edit of [config]: silence to all modes, everything else to the active one. */
    fun withConfig(next: RelayRuleConfig): RelayModeSet = copy(
        modes = modes.map { if (it.id == activeId) it.copy(rules = next.copy(silence = RelaySilence())) else it },
        silence = next.silence,
    )

    /** A copy of the active mode under [name], switched on so nothing changes until it is edited. */
    fun create(id: String, name: String, icon: String): RelayModeSet {
        require(modes.size < MAX_MODES) { "You can have up to $MAX_MODES modes" }
        return copy(activeId = id, modes = modes + RelayMode(id, name, icon, active.rules))
    }

    fun switchTo(id: String): RelayModeSet {
        require(modes.any { it.id == id }) { "That mode was deleted" }
        return copy(activeId = id)
    }

    fun edit(id: String, name: String, icon: String): RelayModeSet {
        require(modes.any { it.id == id }) { "That mode was deleted" }
        return copy(modes = modes.map { if (it.id == id) it.copy(name = name, icon = icon) else it })
    }

    /** The last mode cannot go; deleting the active one switches to the mode before it. */
    fun delete(id: String): RelayModeSet {
        val index = modes.indexOfFirst { it.id == id }
        require(index >= 0) { "That mode was deleted" }
        require(modes.size > 1) { "Keep at least one mode" }
        val rest = modes - modes[index]
        val active = if (id == activeId) rest[(index - 1).coerceAtLeast(0)].id else activeId
        return RelayModeSet(active, rest, silence)
    }

    companion object {
        const val MAX_MODES = 8
        const val DEFAULT_ID = "everyday"
        const val DEFAULT_NAME = "Everyday"

        /** Settings saved before modes existed become one mode, so nothing changes. */
        fun single(config: RelayRuleConfig) = RelayModeSet(DEFAULT_ID,
            listOf(RelayMode(DEFAULT_ID, DEFAULT_NAME, RelayMode.DEFAULT_ICON, config.copy(silence = RelaySilence()))), config.silence)
    }
}

package dev.airpulse.fitbit_air_example

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class RelayModesTest {
    private val everything = RelayRuleConfig(apps = mapOf("com.whatsapp" to RelayAppRule(true), "com.mail" to RelayAppRule(true)))
    private val quiet = RelaySilence(quietEnabled = true, startMinute = 1320, endMinute = 420)
    private fun base() = RelayModeSet.single(everything.copy(silence = quiet))

    @Test fun `settings from before modes become one mode and behave the same`() {
        val modes = base()
        assertEquals(1, modes.modes.size)
        assertEquals(RelayModeSet.DEFAULT_NAME, modes.active.name)
        assertEquals(everything.copy(silence = quiet), modes.config)
        val json = RelayRuleStore.encode(everything.copy(silence = quiet))
        assertEquals(modes, RelayRuleStore.decodeModes(json))
    }

    @Test fun `a new mode copies the active one and switches to it, so nothing changes yet`() {
        val modes = base().create("work", "Work", "work")
        assertEquals("work", modes.activeId)
        assertEquals(base().config, modes.config)
    }

    @Test fun `edits change only the active mode while silence belongs to every mode`() {
        val modes = base().create("work", "Work", "work")
        val edited = modes.withConfig(modes.config.copy(
            apps = mapOf("com.mail" to RelayAppRule(true)),
            silence = quiet.copy(pauseUntil = -1)))
        assertEquals(setOf("com.mail"), edited.config.selectedPackages)
        val back = edited.switchTo(RelayModeSet.DEFAULT_ID)
        assertEquals(setOf("com.whatsapp", "com.mail"), back.config.selectedPackages)
        assertEquals(-1L, back.config.silence.pauseUntil)
    }

    @Test fun `rules and the active mode survive a save, and the document stays readable as version 2`() {
        val modes = base().create("work", "Work", "work")
            .let { it.withConfig(it.config.copy(apps = mapOf("com.mail" to RelayAppRule(true, RelayPreset.DOUBLE)))) }
            .create("family", "Only family", "people")
            .let { it.withConfig(it.config.copy(onlySavedChats = setOf("com.whatsapp"))) }
        val json = JSONObject(RelayRuleStore.encodeModes(modes).toString())
        assertEquals(modes, RelayRuleStore.decodeModes(json))
        // An older version that knows nothing of modes reads what buzzes now.
        assertEquals(2, json.getInt("version"))
        assertEquals(modes.config, RelayRuleStore.decode(json))
    }

    @Test fun `broken mode data keeps the active rules instead of turning everything off`() {
        val modes = base().create("work", "Work", "work")
        val json = RelayRuleStore.encodeModes(modes)
        json.getJSONArray("modes").getJSONObject(0).remove("rules")
        assertEquals(RelayModeSet.single(modes.config), RelayRuleStore.decodeModes(json))
    }

    @Test fun `an icon from a newer version falls back instead of failing`() {
        val json = RelayRuleStore.encodeModes(base().create("work", "Work", "work"))
        json.getJSONArray("modes").getJSONObject(1).put("icon", "rocket")
        assertEquals(RelayMode.DEFAULT_ICON, RelayRuleStore.decodeModes(json).active.icon)
    }

    @Test fun `deleting the active mode switches to the one before it and the last one stays`() {
        val modes = base().create("work", "Work", "work").create("gym", "Gym", "fitness").switchTo("work")
        val after = modes.delete("work")
        assertEquals(RelayModeSet.DEFAULT_ID, after.activeId)
        assertEquals(listOf(RelayModeSet.DEFAULT_ID, "gym"), after.modes.map { it.id })
        // Deleting another mode keeps the active one on.
        assertEquals("work", modes.delete("gym").activeId)
        assertThrows(IllegalArgumentException::class.java) { base().delete(RelayModeSet.DEFAULT_ID) }
        assertThrows(IllegalArgumentException::class.java) { modes.delete("missing") }
    }

    @Test fun `names are trimmed, short, unique and modes are limited`() {
        val modes = base()
        assertThrows(IllegalArgumentException::class.java) { modes.create("a", "", "home") }
        assertThrows(IllegalArgumentException::class.java) { modes.create("a", " Work", "home") }
        assertThrows(IllegalArgumentException::class.java) { modes.create("a", "x".repeat(513), "home") }
        // 32 emoji as people see them fit, even though each is many UTF-16 units.
        assertEquals(2, modes.create("a", "👨‍👩‍👧‍👦".repeat(32), "home").modes.size)
        assertThrows(IllegalArgumentException::class.java) { modes.create("a", "everyday", "home") }
        assertThrows(IllegalArgumentException::class.java) { modes.create("a", "Work", "rocket") }
        assertThrows(IllegalArgumentException::class.java) { modes.switchTo("missing") }
        val full = (1 until RelayModeSet.MAX_MODES).fold(modes) { set, i -> set.create("m$i", "Mode $i", "star") }
        assertThrows(IllegalArgumentException::class.java) { full.create("one-more", "One more", "star") }
        assertEquals("Renamed", full.edit("m1", "Renamed", "car").modes[1].name)
    }

    @Test fun `switching changes which rules match a notification`() {
        val modes = base().create("family", "Only family", "people").let {
            it.withConfig(it.config.copy(
                chats = mapOf("peter" to SavedChat("com.whatsapp", "P")),
                onlySavedChats = setOf("com.whatsapp"),
                apps = mapOf("com.whatsapp" to RelayAppRule(true))))
        }
        assertNull(modes.config.match("com.mail", emptySet()))
        assertNull(modes.config.match("com.whatsapp", setOf("someone-else")))
        assertNotNull(modes.config.match("com.whatsapp", setOf("peter")))
        val everyday = modes.switchTo(RelayModeSet.DEFAULT_ID).config
        assertNotNull(everyday.match("com.mail", emptySet()))
        assertNotNull(everyday.match("com.whatsapp", setOf("someone-else")))
    }
}

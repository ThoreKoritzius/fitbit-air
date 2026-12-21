package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONObject

class RelayRuleStoreTest {
    @Test fun pulsePatternsRoundTripThroughModesAppsAndCalls() {
        for ((id, count) in mapOf("double" to 2, "triple" to 3, "quadruple" to 4)) {
            val preset = RelayPreset.parse(id)
            val config = RelayRuleConfig(defaultPreset = preset, apps = mapOf("chat" to RelayAppRule(true, preset)),
                calls = RelayCallRule(true, preset, ring = false))
            assertEquals(config, RelayRuleStore.decode(JSONObject(RelayRuleStore.encode(config).toString())))
            assertEquals(count, preset.pulses)
            assertNull(preset.intensity)
        }
    }

    @Test fun perAppReminderIntervalRoundTripsAndOlderRulesDefaultOff() {
        val config = RelayRuleConfig(apps = mapOf("app" to RelayAppRule(true, repeatSeconds = 60)))
        val json = RelayRuleStore.encode(config)
        assertEquals(config, RelayRuleStore.decode(json))
        json.getJSONObject("apps").getJSONObject("app").remove("repeatSeconds")
        assertEquals(0, RelayRuleStore.decode(json).apps.getValue("app").repeatSeconds)
    }

    @Test fun unknownReminderIntervalTurnsRepeatingOffAndKeepsTheRules() {
        val config = RelayRuleConfig(apps = mapOf("app" to RelayAppRule(true, repeatSeconds = 60)))
        val json = RelayRuleStore.encode(config)
        json.getJSONObject("apps").getJSONObject("app").put("repeatSeconds", 120)
        assertEquals(config.copy(apps = mapOf("app" to RelayAppRule(true))), RelayRuleStore.decode(json))
    }

    @Test fun callRuleRoundTripsAndDefaultsOffForOlderSettings() {
        val expected = RelayRuleConfig(calls = RelayCallRule(true, RelayPreset.LOW, appCalls = false))
        val encoded = RelayRuleStore.encode(expected)
        assertEquals(expected, RelayRuleStore.decode(encoded))
        // Older settings without appCalls default appCalls to true.
        encoded.getJSONObject("calls").remove("appCalls")
        assertTrue(RelayRuleStore.decode(encoded).calls.appCalls)
        encoded.remove("calls")
        assertEquals(RelayCallRule(), RelayRuleStore.decode(encoded).calls)
    }

    @Test fun `calls through quiet hours round trip and older settings let none through`() {
        val expected = RelayRuleConfig(calls = RelayCallRule(true, urgentCallers = true, repeatCallers = true))
        val encoded = RelayRuleStore.encode(expected)
        assertEquals(expected, RelayRuleStore.decode(encoded))
        encoded.getJSONObject("calls").apply { remove("urgentCallers"); remove("repeatCallers") }
        val older = RelayRuleStore.decode(encoded).calls
        assertFalse(older.urgentCallers)
        assertFalse(older.repeatCallers)
    }

    @Test fun `picked callers round trip and older settings let everyone ring`() {
        val expected = RelayRuleConfig(calls = RelayCallRule(true, onlyCallers = true, callers = listOf(
            SavedCaller("a", "Mum", "0r1-ABC", linkedSetOf("612345678", "098765432")),
            SavedCaller("b", "+49 30 1234567", null, setOf("301234567")))))
        val actual = RelayRuleStore.decode(JSONObject(RelayRuleStore.encode(expected).toString()))
        assertEquals(expected, actual)
        assertEquals(listOf("612345678", "098765432"), actual.calls.callers[0].numberKeys.toList())
        val older = RelayRuleStore.encode(RelayRuleConfig(calls = RelayCallRule(true))).apply {
            getJSONObject("calls").apply { remove("onlyCallers"); remove("callers") }
        }
        assertEquals(RelayCallRule(true), RelayRuleStore.decode(older).calls)
    }

    @Test fun `settings round trip preserves inheritance mute pause and quiet window`() {
        val expected = RelayRuleConfig(RelayPreset.DOUBLE,
            mapOf("com.whatsapp" to RelayAppRule(true, RelayPreset.LOW), "com.calendar" to RelayAppRule(false)),
            mapOf("private-chat-hash" to SavedChat("com.whatsapp", "Chat", "name", RelayPreset.MUTE),
                "other-hash" to SavedChat("com.whatsapp.w4b", "Shop")),
            RelaySilence(-1, true, 540, 1020), onlySavedChats = setOf("com.whatsapp", "org.thoughtcrime.securesms"))
        val actual = RelayRuleStore.decode(JSONObject(RelayRuleStore.encode(expected).toString()))
        assertEquals(expected, actual)
        assertNull(actual.apps["com.calendar"]!!.preset)
        assertTrue(actual.apps["com.whatsapp"]!!.enabled)
    }
    @Test fun `old WhatsApp-only switch migrates and is still written for downgrades`() {
        val legacy = RelayRuleStore.encode(RelayRuleConfig()).apply { remove("onlySavedChats"); put("everyoneElseSilent", true) }
        assertEquals(RelayConversationPolicy.whatsappPackages, RelayRuleStore.decode(legacy).onlySavedChats)
        val signalOnly = RelayRuleStore.encode(RelayRuleConfig(onlySavedChats = setOf("org.thoughtcrime.securesms")))
        assertFalse(signalOnly.getBoolean("everyoneElseSilent"))
        assertTrue(RelayRuleStore.encode(RelayRuleConfig(onlySavedChats = setOf("com.whatsapp"))).getBoolean("everyoneElseSilent"))
    }
    @Test fun `tone rules round trip and older configs decode with tone off`() {
        val expected = RelayRuleConfig(tone = RelayToneRules(true, RelayPreset.DOUBLE, null, RelayPreset.MUTE))
        assertEquals(expected, RelayRuleStore.decode(JSONObject(RelayRuleStore.encode(expected).toString())))
        val legacy = RelayRuleStore.encode(RelayRuleConfig(RelayPreset.LOW)).apply { remove("tone") }
        assertEquals(RelayToneRules(), RelayRuleStore.decode(legacy).tone)
    }
    @Test fun `sleep rule round trips and defaults off for existing settings`() {
        val expected = RelayRuleConfig(silence = RelaySilence(onlyWhileAsleep = true))
        val encoded = RelayRuleStore.encode(expected)
        assertEquals(expected, RelayRuleStore.decode(encoded))
        encoded.getJSONObject("silence").remove("onlyWhileAsleep")
        assertFalse(RelayRuleStore.decode(encoded).silence.onlyWhileAsleep)
    }
    @Test(expected = IllegalArgumentException::class) fun `newer schema is not treated as an empty default`() {
        val json = RelayRuleStore.encode(RelayRuleConfig()).put("version", 3)
        RelayRuleStore.decode(json)
    }
    @Test fun `version 1 merges the separately saved chats and Selected mode`() {
        val json = RelayRuleStore.encode(RelayRuleConfig()).put("version", 1)
            .put("chats", JSONObject().put("alice-hash", "high"))
        json.remove("everyoneElseSilent")
        val legacy = mapOf("alice-hash" to SavedChat("com.whatsapp", "Alice"), "bob-hash" to SavedChat("com.whatsapp", "Bob", "name"))
        val config = RelayRuleStore.decode(json, legacy to true)
        assertEquals(SavedChat("com.whatsapp", "Alice", preset = RelayPreset.HIGH), config.chats["alice-hash"])
        assertEquals(SavedChat("com.whatsapp", "Bob", "name"), config.chats["bob-hash"])
        assertTrue(config.everyoneElseSilent)
    }
    @Test(expected = IllegalArgumentException::class) fun `version 1 needs the legacy chat list`() {
        RelayRuleStore.decode(RelayRuleStore.encode(RelayRuleConfig()).put("version", 1))
    }
    @Test(expected = IllegalArgumentException::class) fun `invalid preset is rejected rather than silently matching`() {
        val json = RelayRuleStore.encode(RelayRuleConfig()).put("defaultPreset", "unknown")
        RelayRuleStore.decode(json)
    }
}

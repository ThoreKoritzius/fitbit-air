package dev.airpulse.fitbit_air_example

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** Versioned, app-private settings. Chat identities never enter reports or backups. */
internal object RelayRuleStore {
    private val packagePattern = Regex("[A-Za-z0-9_]+(\\.[A-Za-z0-9_]+)+")
    private fun prefs(context: Context) = context.getSharedPreferences("relay_rules", Context.MODE_PRIVATE)

    /** What the relay follows now: the active mode's rules and the shared silence. */
    fun read(context: Context): RelayRuleConfig = readModes(context).config

    @Synchronized fun readModes(context: Context): RelayModeSet {
        val raw = prefs(context).getString("config", null)
        if (raw == null) {
            val legacy = context.getSharedPreferences("calendar_relay", Context.MODE_PRIVATE)
            val config = migrateRelayRules(RelayAppSelection.selected(context), RelayAppSelection.pulseStyle(context), legacy.getBoolean("rules_migrated", false))
            val modes = RelayModeSet.single(config)
            write(context, modes)
            check(legacy.edit().putBoolean("rules_migrated", true).commit()) { "Could not finish migrating settings" }
            return modes
        }
        // Corrupt or newer configs fail closed; never silently enable all chats/apps.
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return RelayModeSet.single(RelayRuleConfig())
        if (json.optInt("version") == 1) {
            // Version 1 kept saved chats and "Selected" mode outside this config.
            val config = runCatching { decode(json, RelayConversations.legacy(context)) }.getOrElse { return RelayModeSet.single(RelayRuleConfig()) }
            val modes = RelayModeSet.single(config)
            write(context, modes)
            RelayConversations.dropLegacy(context)
            return modes
        }
        return runCatching { decodeModes(json) }.getOrElse { RelayModeSet.single(RelayRuleConfig()) }
    }

    /**
     * The saved document is the active mode's version 2 settings, so an older app still
     * reads what buzzes now; "activeMode" and "modes" add every mode's name and icon, and
     * the other modes' rules. Settings saved before modes become one mode. Broken mode
     * data keeps the active rules as a single mode rather than turning everything off.
     */
    internal fun decodeModes(json: JSONObject): RelayModeSet {
        val config = decode(json)
        val list = json.optJSONArray("modes") ?: return RelayModeSet.single(config)
        return runCatching {
            val activeId = json.getString("activeMode")
            RelayModeSet(activeId, (0 until list.length()).map { i ->
                val mode = list.getJSONObject(i)
                val id = mode.getString("id")
                val icon = mode.optString("icon").takeIf { it in RelayMode.ICONS } ?: RelayMode.DEFAULT_ICON
                val rules = if (id == activeId) config.copy(silence = RelaySilence()) else decode(mode.getJSONObject("rules")).copy(silence = RelaySilence())
                RelayMode(id, mode.getString("name"), icon, rules)
            }, config.silence)
        }.getOrElse { RelayModeSet.single(config) }
    }

    internal fun encodeModes(modes: RelayModeSet): JSONObject = encode(modes.config)
        .put("activeMode", modes.activeId)
        .put("modes", JSONArray(modes.modes.map { mode ->
            JSONObject().put("id", mode.id).put("name", mode.name).put("icon", mode.icon).apply {
                if (mode.id != modes.activeId) put("rules", encode(mode.rules))
            }
        }))

    /** [legacy] holds version 1's separately stored saved chats and "Selected" flag. */
    internal fun decode(json: JSONObject, legacy: Pair<Map<String, SavedChat>, Boolean>? = null): RelayRuleConfig {
        val version = json.getInt("version")
        require(version == 2 || (version == 1 && legacy != null))
        val apps = json.getJSONObject("apps")
        val chats = json.getJSONObject("chats")
        val quiet = json.getJSONObject("silence")
        // Configs saved before message tone existed decode with it switched off.
        val tone = json.optJSONObject("tone")
        val calls = json.optJSONObject("calls")
        // Before chat rules covered every app, one WhatsApp-only switch stood for this list.
        val onlySaved = json.optJSONArray("onlySavedChats")
        // Configs saved before keyword rules existed decode with none.
        val keywords = json.optJSONArray("keywords")
        fun tonePreset(key: String) = if (tone == null || tone.isNull(key)) null else RelayPreset.parse(tone.getString(key))
        return RelayRuleConfig(
            RelayPreset.parse(json.getString("defaultPreset")),
            apps.keys().asSequence().associateWith { key ->
                val value = apps.getJSONObject(key)
                RelayAppRule(value.getBoolean("enabled"), if (value.isNull("preset")) null else RelayPreset.parse(value.getString("preset")),
                    // An interval this version does not offer (saved by a newer one) turns repeating
                    // off rather than failing the whole config closed.
                    value.optInt("repeatSeconds", 0).takeIf { it in RelayAppRule.REPEAT_INTERVALS } ?: 0)
            },
            if (version == 1) {
                // Version 1 stored only presets here; labels came from the saved list.
                val presets = chats.keys().asSequence().associateWith { RelayPreset.parse(chats.getString(it)) }
                legacy!!.first.mapValues { (id, chat) -> chat.copy(preset = presets[id]) }
            } else chats.keys().asSequence().associateWith { id ->
                val chat = chats.getJSONObject(id)
                SavedChat(chat.getString("packageName"), chat.getString("label"), chat.getString("kind"),
                    if (chat.isNull("preset")) null else RelayPreset.parse(chat.getString("preset")))
            },
            RelaySilence(quiet.getLong("pauseUntil"), quiet.getBoolean("quietEnabled"), quiet.getInt("startMinute"), quiet.getInt("endMinute"),
                quiet.optBoolean("onlyWhileAsleep")),
            RelayToneRules(tone?.getBoolean("enabled") ?: false, tonePreset("urgent"), tonePreset("negative"), tonePreset("neutral")),
            when {
                version == 1 -> legacyOnlySavedChats(legacy!!.second)
                onlySaved != null -> (0 until onlySaved.length()).map(onlySaved::getString).toSet()
                else -> legacyOnlySavedChats(json.getBoolean("everyoneElseSilent"))
            },
            RelayCallRule(calls?.optBoolean("enabled") ?: false,
                calls?.optString("preset", RelayPreset.CURRENT.id)?.let(RelayPreset::parse) ?: RelayPreset.CURRENT,
                // Saved before calls could ring: ringing is the default.
                calls?.optBoolean("ring", true) ?: true,
                // Saved before callers could be picked: everyone rings.
                calls?.optBoolean("onlyCallers", false) ?: false,
                calls?.optJSONArray("callers")?.let { list ->
                    (0 until list.length()).map { i ->
                        val caller = list.getJSONObject(i)
                        val keys = caller.getJSONArray("numberKeys")
                        SavedCaller(caller.getString("id"), caller.getString("label"),
                            if (caller.isNull("lookupKey")) null else caller.getString("lookupKey"),
                            (0 until keys.length()).map(keys::getString).toCollection(LinkedHashSet()))
                    }
                } ?: emptyList(),
                // Saved before calls could get through quiet hours: none do.
                calls?.optBoolean("urgentCallers", false) ?: false,
                calls?.optBoolean("repeatCallers", false) ?: false,
                // Saved before app calls had their own switch: on by default so WhatsApp/Signal calls work.
                calls?.optBoolean("appCalls", true) ?: true),
            if (keywords == null) emptyList() else (0 until keywords.length()).map { i ->
                val rule = keywords.getJSONObject(i)
                val words = rule.getJSONArray("words")
                RelayKeywordRule((0 until words.length()).map(words::getString), RelayPreset.parse(rule.getString("preset")))
            },
        )
    }

    internal fun encode(config: RelayRuleConfig): JSONObject {
        val apps = JSONObject()
        config.apps.forEach { (key, rule) -> apps.put(key, JSONObject().put("repeatSeconds", rule.repeatSeconds).put("enabled", rule.enabled).put("preset", rule.preset?.id ?: JSONObject.NULL)) }
        val chats = JSONObject()
        config.chats.forEach { (id, chat) ->
            chats.put(id, JSONObject().put("packageName", chat.packageName).put("label", chat.label)
                .put("kind", chat.kind).put("preset", chat.preset?.id ?: JSONObject.NULL))
        }
        val s = config.silence
        val json = JSONObject().put("version", 2).put("defaultPreset", config.defaultPreset.id)
            .put("apps", apps).put("chats", chats).put("onlySavedChats", JSONArray(config.onlySavedChats.sorted()))
            // Kept so an older version reading these settings still knows the WhatsApp choice.
            .put("everyoneElseSilent", config.everyoneElseSilent)
            .put("silence", JSONObject().put("pauseUntil", s.pauseUntil).put("quietEnabled", s.quietEnabled)
                .put("startMinute", s.startMinute).put("endMinute", s.endMinute)
                .put("onlyWhileAsleep", s.onlyWhileAsleep))
        json.put("calls", JSONObject().put("enabled", config.calls.enabled).put("preset", config.calls.preset.id)
            .put("ring", config.calls.ring).put("onlyCallers", config.calls.onlyCallers)
            .put("urgentCallers", config.calls.urgentCallers).put("repeatCallers", config.calls.repeatCallers)
            .put("appCalls", config.calls.appCalls)
            .put("callers", JSONArray(config.calls.callers.map { caller ->
                JSONObject().put("id", caller.id).put("label", caller.label)
                    .put("lookupKey", caller.lookupKey ?: JSONObject.NULL).put("numberKeys", JSONArray(caller.numberKeys.toList()))
            })))
        val t = config.tone
        json.put("tone", JSONObject().put("enabled", t.enabled).put("urgent", t.urgent?.id ?: JSONObject.NULL)
            .put("negative", t.negative?.id ?: JSONObject.NULL).put("neutral", t.neutral?.id ?: JSONObject.NULL))
        json.put("keywords", JSONArray(config.keywords.map { rule ->
            JSONObject().put("words", JSONArray(rule.words)).put("preset", rule.preset.id)
        }))
        return json
    }

    private fun write(context: Context, modes: RelayModeSet) {
        check(prefs(context).edit().putString("config", encodeModes(modes).toString()).commit()) { "Could not save settings" }
    }

    /** Edits the active mode's rules, or the silence every mode shares. */
    @Synchronized fun update(context: Context, change: (RelayRuleConfig) -> RelayRuleConfig) {
        val modes = readModes(context)
        val next = change(modes.config)
        require(next.chats.size <= 64)
        require(next.calls.callers.size <= RelayCallerPolicy.MAX_CALLERS)
        require(next.defaultPreset != RelayPreset.MUTE)
        require(next.onlySavedChats.all { it.matches(packagePattern) })
        require(next.apps.keys.all { it != context.packageName && it.matches(packagePattern) })
        write(context, modes.withConfig(next))
        CalendarRelayService.active?.settingsChanged()
    }

    /** Creates, switches, renames or deletes modes; a switch takes effect from the next notification. */
    @Synchronized fun updateModes(context: Context, change: (RelayModeSet) -> RelayModeSet) {
        write(context, change(readModes(context)))
        CalendarRelayService.active?.settingsChanged()
    }

    fun status(context: Context): Map<String, Any?> {
        val modes = readModes(context)
        val c = modes.config
        return mapOf("defaultPreset" to c.defaultPreset.id,
            // Names are for this phone's own screens; the diagnostic report keeps only the count.
            "activeMode" to modes.activeId,
            "modes" to modes.modes.map {
                val selected = it.rules.selectedPackages
                // Apps where only saved chats buzz, and how many chats those are, for the summary.
                val restricted = it.rules.onlySavedChats.intersect(selected)
                mapOf("id" to it.id, "name" to it.name, "icon" to it.icon,
                    "selectedApps" to selected.sorted(), "calls" to it.rules.calls.enabled,
                    "appCalls" to it.rules.calls.appCalls,
                    "onlySavedApps" to restricted.sorted(),
                    "savedChats" to it.rules.chats.values.count { chat -> chat.packageName in restricted },
                    "onlyCallers" to it.rules.calls.onlyCallers, "callers" to it.rules.calls.callers.size)
            },
            "apps" to c.apps.mapValues { (_, r) -> mapOf("repeatSeconds" to r.repeatSeconds, "enabled" to r.enabled, "preset" to r.preset?.id) },
            "chats" to c.chats.map { (id, chat) ->
                mapOf("id" to id, "packageName" to chat.packageName, "label" to chat.label, "kind" to chat.kind,
                    "preset" to chat.preset?.id)
            },
            "onlySavedChats" to c.onlySavedChats.sorted(),
            "pauseUntil" to c.silence.pauseUntil, "quietEnabled" to c.silence.quietEnabled,
            "startMinute" to c.silence.startMinute, "endMinute" to c.silence.endMinute,
            "onlyWhileAsleep" to c.silence.onlyWhileAsleep,
            "silenceReason" to c.silence.reason(System.currentTimeMillis()),
            "callAlertsSupported" to true, // Every version; kept for older readers.
            "callAlertsEnabled" to c.calls.enabled, "callPreset" to c.calls.preset.id, "callRing" to c.calls.ring,
            "callOnlyCallers" to c.calls.onlyCallers,
            "callUrgentCallers" to c.calls.urgentCallers, "callRepeatCallers" to c.calls.repeatCallers,
            "callAppCalls" to c.calls.appCalls,
            // For this phone's own screens; the diagnostic report keeps only the count.
            "callers" to c.calls.callers.map { caller ->
                mapOf("id" to caller.id, "label" to caller.label, "numberCount" to caller.numberKeys.size,
                    "hint" to RelayCallerPolicy.hint(caller))
            },
            "toneEnabled" to c.tone.enabled, "toneUrgent" to c.tone.urgent?.id,
            "toneNegative" to c.tone.negative?.id, "toneNeutral" to c.tone.neutral?.id,
            "keywordRules" to c.keywords.map { mapOf("words" to it.words, "preset" to it.preset.id) })
    }
}

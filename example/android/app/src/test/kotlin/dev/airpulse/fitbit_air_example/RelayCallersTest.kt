package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test

/** Matching a ringing call against contacts picked for "only my callers". Synthetic numbers only. */
class RelayCallersTest {
    private val mum = SavedCaller("1", "Mum", lookupKey = "0r1-ABC.2", numberKeys = setOf("612345678"))

    @Test fun `numbers agree with or without country code, trunk prefix and formatting`() {
        val key = RelayCallerMatch.numberKey("+49 176 12345678")
        assertEquals("612345678", key)
        assertEquals(key, RelayCallerMatch.numberKey("0176 12345678"))
        assertEquals(key, RelayCallerMatch.numberKey("(0176) 123-456-78"))
        assertEquals(key, RelayCallerMatch.numberKey("tel:%2B4917612345678"))
        assertEquals(key, RelayCallerMatch.numberKey("tel:+49-176-12345678;phone-context=x"))
        assertEquals(key, RelayCallerMatch.numberKey("‪+49 176 12345678‬"))
    }

    @Test fun `names, service codes and blanks are not numbers`() {
        assertNull(RelayCallerMatch.numberKey("Mum"))
        assertNull(RelayCallerMatch.numberKey("Office 2"))
        assertNull(RelayCallerMatch.numberKey("112"))
        assertNull(RelayCallerMatch.numberKey(""))
        assertNull(RelayCallerMatch.numberKey(null))
        assertNull(RelayCallerMatch.numberKey("content://com.android.contacts/contacts/lookup/x/1"))
    }

    @Test fun `short numbers compare whole`() {
        assertEquals("12345", RelayCallerMatch.numberKey("12 345"))
    }

    @Test fun `a number saved without its area code matches the full number`() {
        val local = SavedCaller("2", "Bakery", numberKeys = setOf(RelayCallerMatch.numberKey("123 4567")!!))
        assertTrue(RelayCallerMatch.matches(local, RelayCaller(uris = setOf("tel:+49301234567"))))
        assertFalse(RelayCallerMatch.matches(local, RelayCaller(uris = setOf("tel:+49301234568"))))
        // A fragment shorter than a local number never matches by its tail.
        val short = SavedCaller("3", "Desk", numberKeys = setOf("34567"))
        assertFalse(RelayCallerMatch.matches(short, RelayCaller(uris = setOf("tel:+49301234567"))))
    }

    @Test fun `what several posts of one call named adds up, capped`() {
        val first = RelayCaller(names = setOf("Incoming call"))
        val merged = first.with(RelayCaller(names = setOf("Mum"), uris = setOf("tel:+4917612345678")))
        assertEquals(setOf("Incoming call", "Mum"), merged.names)
        assertTrue(RelayCallerMatch.matches(mum, merged))
        val many = (1..20).fold(RelayCaller()) { c, i -> c.with(RelayCaller(names = setOf("n$i"))) }
        assertEquals(RelayCaller.MAX, many.names.size)
    }

    @Test fun `a contact link matches by lookup key`() {
        val caller = RelayCaller(uris = setOf("content://com.android.contacts/contacts/lookup/0r1-ABC.2/17"))
        assertTrue(RelayCallerMatch.matches(mum, caller))
        val other = RelayCaller(uris = setOf("content://com.android.contacts/contacts/lookup/0r9-XYZ/17"))
        assertFalse(RelayCallerMatch.matches(mum.copy(numberKeys = emptySet(), label = "Someone"), other))
    }

    @Test fun `an encoded lookup key still matches`() {
        val saved = mum.copy(lookupKey = "a b")
        assertTrue(RelayCallerMatch.matches(saved, RelayCaller(uris = setOf("content://com.android.contacts/contacts/lookup/a%20b/3"))))
    }

    @Test fun `a number in a tel URI or as an unknown caller's title matches`() {
        assertTrue(RelayCallerMatch.matches(mum, RelayCaller(uris = setOf("tel:017612345678"))))
        assertTrue(RelayCallerMatch.matches(mum, RelayCaller(names = setOf("+49 176 12345678"))))
        assertFalse(RelayCallerMatch.matches(mum, RelayCaller(names = setOf("+49 176 99999999"))))
    }

    @Test fun `chat apps match by the contact's name, ignoring case and spacing`() {
        assertTrue(RelayCallerMatch.matches(mum, RelayCaller(names = setOf("  mum "))))
        assertTrue(RelayCallerMatch.matches(SavedCaller("2", "Anna  Müller"), RelayCaller(names = setOf("anna müller"))))
        assertFalse(RelayCallerMatch.matches(mum, RelayCaller(names = setOf("Mummy"))))
    }

    @Test fun `a number saved as a name matches only as a number`() {
        val numberOnly = SavedCaller("3", "+49 176 12345678", numberKeys = setOf("612345678"))
        assertFalse(RelayCallerMatch.matches(numberOnly.copy(numberKeys = emptySet()), RelayCaller(names = setOf("+49 176 00000000"))))
        assertTrue(RelayCallerMatch.matches(numberOnly, RelayCaller(names = setOf("0176 12345678"))))
    }

    @Test fun `only my callers keeps unknown and other callers quiet`() {
        val rule = RelayCallRule(enabled = true, onlyCallers = true, callers = listOf(mum))
        assertTrue(rule.needsCaller)
        assertTrue(rule.accepts(RelayCaller(names = setOf("Mum"))))
        assertFalse(rule.accepts(RelayCaller(names = setOf("Alex"))))
        assertFalse(rule.accepts(RelayCaller()))
        assertFalse(rule.accepts(null))
        // Nobody picked yet: nothing rings, as the screen says.
        assertFalse(rule.copy(callers = emptyList()).accepts(RelayCaller(names = setOf("Mum"))))
    }

    @Test fun `everyone rings while only my callers is off`() {
        val rule = RelayCallRule(enabled = true, callers = listOf(mum))
        assertFalse(rule.needsCaller)
        assertTrue(rule.accepts(null))
        assertTrue(rule.accepts(RelayCaller(names = setOf("Alex"))))
    }

    @Test fun `picking adds a caller, merges a contact's second number and ignores repeats`() {
        var ids = 0
        val id = { "id${++ids}" }
        val (one, added) = RelayCallerPolicy.add(emptyList(), "Mum", "key", "+49 176 12345678", id)
        assertEquals(listOf(SavedCaller("id1", "Mum", "key", setOf("612345678"))), one)
        assertEquals("id1", added.id)
        val (two, merged) = RelayCallerPolicy.add(one, "Mum", "key", "030 98765432", id)
        assertEquals(1, two.size)
        assertEquals(setOf("612345678", "3098765432".takeLast(9)), merged.numberKeys)
        val (same, existing) = RelayCallerPolicy.add(two, "Mum (work)", null, "0176 12345678", id)
        assertSame(two, same)
        assertEquals("id1", existing.id)
        assertEquals("678", RelayCallerPolicy.hint(merged))
    }

    @Test fun `a contact without a name keeps its number as label, one without either is refused`() {
        val (callers, added) = RelayCallerPolicy.add(emptyList(), null, null, "+49 176 12345678") { "x" }
        assertEquals("+49 176 12345678", added.label)
        assertEquals(1, callers.size)
        assertThrows(IllegalArgumentException::class.java) { RelayCallerPolicy.add(emptyList(), " ", null, null) }
    }

    @Test fun `the list is capped`() {
        val full = (1..RelayCallerPolicy.MAX_CALLERS).map { SavedCaller("$it", "P$it", numberKeys = setOf("1000000$it".takeLast(9))) }
        assertThrows(IllegalArgumentException::class.java) { RelayCallerPolicy.add(full, "New", null, "0176 55555555") }
    }
}

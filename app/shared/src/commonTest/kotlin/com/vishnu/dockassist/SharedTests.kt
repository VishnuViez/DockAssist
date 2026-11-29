package com.vishnu.dockassist

import com.vishnu.dockassist.net.HostRules
import com.vishnu.dockassist.net.PairLink
import com.vishnu.dockassist.net.PairedMac
import com.vishnu.dockassist.net.backoffMillis
import com.vishnu.dockassist.net.checkCode
import com.vishnu.dockassist.protocol.RunMsg
import com.vishnu.dockassist.protocol.StatsMsg
import com.vishnu.dockassist.protocol.Topics
import com.vishnu.dockassist.protocol.decodeToPhone
import com.vishnu.dockassist.protocol.encode
import com.vishnu.dockassist.ui.Fmt
import com.vishnu.dockassist.ui.widgets.shortModel
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

class SharedTests {
    private val fp = "ab".repeat(32)

    @Test fun parsesTheMacsPairLink() {
        // Exactly what the Swift side's PairLink.url produces (URLComponents encoding, "+" as %2B).
        val raw = "dockassist://pair?v=1&id=m-1&name=Vishnu's%20Mac%20%2B%20Co&fp=$fp&code=K7Q2-9FXA-M3TD&port=8770&hosts=192.168.1.20,100.101.102.103"
        val l = PairLink.parse(raw)!!
        assertEquals("Vishnu's Mac + Co", l.name)
        assertEquals(listOf("192.168.1.20", "100.101.102.103"), l.hosts)
        assertEquals(8770, l.port)
        assertEquals("ABAB ABAB", l.checkCode)
    }

    @Test fun rejectsBadLinksAndPublicHosts() {
        assertNull(PairLink.parse("https://example.com"))
        assertNull(PairLink.parse("dockassist://pair?v=1&id=m&name=n&fp=zz&code=c&port=1"))
        val l = PairLink.parse("dockassist://pair?v=1&id=m&name=n&fp=$fp&code=c&port=8770&hosts=8.8.8.8,10.0.2.2")!!
        assertEquals(listOf("10.0.2.2"), l.hosts)
        assertTrue(HostRules.isAllowed("172.20.1.1"))
        assertTrue(!HostRules.isAllowed("172.32.1.1"))
    }

    @Test fun checkCodeMatchesSwift() = assertEquals("A1B2 C3D4", checkCode("a1b2c3d4ffff"))

    @Test fun backoffGrowsToThirtySeconds() {
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L, 16000L, 30000L, 30000L), (0..6).map { backoffMillis(it) })
    }

    @Test fun messagesCarryTheirTag() {
        assertEquals("""{"t":"run","req":3,"id":"x"}""", encode(RunMsg(3, "x")))
        assertIs<StatsMsg>(decodeToPhone("""{"t":"stats","s":{"ts":1,"cpu":1.0,"memUsed":1,"memTotal":2,"extra":true}}"""))
        assertNull(decodeToPhone("""{"t":"fromTheFuture"}"""))
    }

    @Test fun pairingRoundTrips() {
        val m = PairedMac("m", "Mac", "Air", fp, "tok", 8770, listOf("10.0.0.2"), "10.0.0.2:8770")
        assertEquals(m, PairedMac.decode(m.encode()))
        assertNull(PairedMac.decode("garbage"))
    }

    @Test fun widgetTopics() {
        fun c(type: String, vararg o: Pair<String, String>) = com.vishnu.dockassist.protocol.Cell("x", type, 0, 0, 1, 1, o.toMap())
        assertEquals(listOf(Topics.STATS), Topics.forCell(c("gauge")))
        assertEquals(listOf(Topics.MEDIA), Topics.forCell(c("volume")))
        assertTrue(Topics.forCell(c("clock")).isEmpty())
        assertEquals(listOf("command:git@15"), Topics.forCell(c("command", "key" to "git", "every" to "15")))
        val stack = c("stack").copy(children = listOf(c("quotas"), c("obs")))
        assertEquals(listOf("quotas", "obs"), Topics.forCell(stack))
    }

    @Test fun formatting() {
        assertEquals("1.5 GB", Fmt.bytes(1_610_612_736))
        assertEquals("3:05", Fmt.clock(185.0))
        assertEquals("48.2k", Fmt.tokens(48_211))
        assertEquals("5.2M", Fmt.tokens(5_210_000))
        assertEquals("Opus 5.5", shortModel("claude-opus-5-5"))
        assertEquals("Sonnet 5.5", shortModel("claude-sonnet-5-5-20261001"))
    }
}

package com.vishnu.dockassist

import com.vishnu.dockassist.protocol.ProtocolJson
import com.vishnu.dockassist.protocol.ToMac
import com.vishnu.dockassist.protocol.ToPhone
import com.vishnu.dockassist.protocol.decodeToPhone
import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** Decodes the fixtures the Swift agent's tests also decode (/protocol/fixtures). */
class FixtureTests {
    private val root: File = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "protocol/fixtures") }.first { it.isDirectory }

    @Test fun everyToPhoneFixtureDecodes() {
        val files = File(root, "to-phone").listFiles { f -> f.extension == "json" }!!.sorted()
        assertTrue(files.size >= 16)
        for (f in files) assertNotNull(decodeToPhone(f.readText()), f.name)
    }

    @Test fun everyToMacFixtureRoundTrips() {
        val files = File(root, "to-mac").listFiles { f -> f.extension == "json" }!!.sorted()
        assertTrue(files.size >= 8)
        for (f in files) {
            val m = ProtocolJson.decodeFromString(ToMac.serializer(), f.readText())
            assertEquals(m, ProtocolJson.decodeFromString(ToMac.serializer(), ProtocolJson.encodeToString(ToMac.serializer(), m)), f.name)
        }
    }

    @Test fun phoneMessagesRoundTrip() {
        for (f in File(root, "to-phone").listFiles { f -> f.extension == "json" }!!) {
            val m = decodeToPhone(f.readText())!!
            assertEquals(m, decodeToPhone(ProtocolJson.encodeToString(ToPhone.serializer(), m)), f.name)
        }
    }
}

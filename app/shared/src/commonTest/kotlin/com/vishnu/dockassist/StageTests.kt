package com.vishnu.dockassist

import com.vishnu.dockassist.i18n.I18n
import kotlin.test.assertNotNull
import com.vishnu.dockassist.ui.widgets.Weather
import com.vishnu.dockassist.ui.deckGlyphs
import com.vishnu.dockassist.ui.Glyphs
import com.vishnu.dockassist.protocol.DeckMsg
import com.vishnu.dockassist.i18n.Strings
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.protocol.ActMsg
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.DataMsg
import com.vishnu.dockassist.protocol.GotoMsg
import com.vishnu.dockassist.protocol.NotifyMsg
import com.vishnu.dockassist.protocol.PointerMsg
import com.vishnu.dockassist.protocol.decodeToPhone
import com.vishnu.dockassist.protocol.encode
import com.vishnu.dockassist.state.num
import com.vishnu.dockassist.ui.Looks
import com.vishnu.dockassist.ui.inTimeRange
import com.vishnu.dockassist.ui.edit.Grid
import com.vishnu.dockassist.ui.edit.Templates
import com.vishnu.dockassist.ui.widgets.Catalog
import com.vishnu.dockassist.ui.widgets.moonPhase
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

class StageTests {
    @AfterTest fun english() { I18n.language = "en" }

    @Test fun thirtyTemplatesThatFitBothOrientations() {
        assertEquals(30, Templates.all.size)
        assertEquals(30, Templates.all.map { it.id }.toSet().size)
        for (tpl in Templates.all) {
            val p = tpl.page()
            for ((cells, cols, rows) in listOf(Triple(p.land, 12, 6), Triple(p.port, 6, 12))) {
                cells.forEach { assertTrue(Grid.fits(it, cols, rows), "${tpl.id}: ${it.type} doesn't fit $cols×$rows") }
                for (i in cells.indices) for (j in i + 1 until cells.size) {
                    assertTrue(!Grid.overlaps(cells[i], cells[j]), "${tpl.id}: ${cells[i].type} overlaps ${cells[j].type}")
                }
            }
            assertEquals(p.land.size, p.port.size, "${tpl.id}: portrait lost widgets")
            tpl.cells.forEach { assertTrue(Catalog.spec(it.type) != null, "${tpl.id}: unknown widget ${it.type}") }
        }
    }

    @Test fun pickerHasAboutOneHundredFortyWidgets() {
        assertTrue(Catalog.presets.size >= 135, "only ${Catalog.presets.size} presets")
        assertEquals(Catalog.specs.size, Catalog.specs.map { it.type }.toSet().size)
    }

    @Test fun placementFindsRoomOrSaysFull() {
        val full = listOf(Cell("a", "x", 0, 0, 12, 6))
        assertNull(Grid.place(full, Cell("b", "x", 0, 0, 1, 1), 12, 6))
        val half = listOf(Cell("a", "x", 0, 0, 6, 6))
        val placed = Grid.place(half, Cell("b", "x", 0, 0, 8, 3), 12, 6)!!
        assertEquals(6, placed.x)
        assertTrue(placed.w <= 6)
    }

    @Test fun appearanceLayersOverrideOnlyWhatTheySet() {
        val l = Looks.resolve(mapOf("preset" to "flat"), mapOf("gap" to "12"), mapOf("radius" to "30"))
        assertEquals(30f, l.radius.value)
        assertEquals(12f, l.gap.value)
        assertTrue(l.border)
        val none = Looks.resolve(mapOf("surface" to "none"))
        assertTrue(!none.showSurface)
    }

    @Test fun translationsLineUpAndKeepPlaceholders() {
        val n = Strings.counts.getValue("keys")
        Strings.counts.forEach { (lang, count) -> assertEquals(n, count, "$lang has $count lines, keys $n") }
        fun holes(s: String) = Regex("%[sd]").findAll(s).count()
        for ((lang, table) in Strings.tables) {
            table.second.forEach { (k, v) -> assertEquals(holes(k), holes(v), "$lang: “$v” for “$k”") }
        }
        I18n.language = "de-DE"
        assertEquals("Abbrechen", t("Cancel"))
        assertEquals("Verbinde mit Air…", t("Connecting to %s…", "Air"))
        assertEquals("Not in the table", t("Not in the table"))
        I18n.language = "zh-Hant-TW"
        assertEquals("en", I18n.language)
        I18n.language = "pt-BR"
        assertEquals("Salvar", t("Save"))
    }

    @Test fun newMessages() {
        assertEquals("""{"t":"act","req":1,"target":"obs","op":"scene","args":{"name":"A"}}""",
                     encode(ActMsg(1, "obs", "scene", mapOf("name" to "A"))))
        assertEquals("""{"t":"pointer","op":"move","dx":1.0,"dy":2.0}""", encode(PointerMsg("move", 1.0, 2.0)))
        val d = decodeToPhone("""{"t":"data","topic":"quotas","value":{"used":42}}""")
        assertIs<DataMsg>(d)
        assertEquals(42.0, d.value.num("used"))
        assertIs<GotoMsg>(decodeToPhone("""{"t":"goto","page":"claude"}"""))
        assertIs<NotifyMsg>(decodeToPhone("""{"t":"notify","id":"1","title":"Hi"}"""))
        assertEquals(JsonPrimitive(1), buildJsonObject { put("a", 1) }["a"])
    }

    @Test fun nightWindowWrapsMidnight() {
        assertTrue(inTimeRange("23:00" to "07:00", 23 * 60 + 30))
        assertTrue(inTimeRange("23:00" to "07:00", 6 * 60))
        assertTrue(!inTimeRange("23:00" to "07:00", 12 * 60))
    }

    @Test fun moonPhaseNearAKnownFullMoon() {
        // Full moon on 2026-11-24 14:53 UTC.
        val p = moonPhase(1_795_531_980_000L)
        assertTrue(p in 0.45..0.55, "phase $p")
    }

    @Test fun everyIconNameHasADrawing() {
        assertTrue(deckGlyphs.size >= 60)
        for (name in deckGlyphs + listOf("edit", "settings", "close", "check", "up", "down", "return", "backspace", "drop",
                                         "battery", "trackpad", "headset_off", "sunrise", "music", "build", "hand")) {
            assertTrue(Glyphs.has(name), name)
            assertNotNull(Glyphs.vector(name), name)
        }
        for (code in listOf(0, 1, 3, 45, 51, 61, 71, 95, 200)) for (day in listOf(true, false)) {
            assertTrue(Glyphs.has(Weather.icon(code, day)), "weather $code")
        }
    }

    @Test fun deckKeysCarryAnIcon() {
        val msg = decodeToPhone("""{"t":"deck","buttons":[{"id":"a","label":"A","kind":"terminal","icon":"terminal"},""" +
                                """{"id":"b","label":"B","emoji":"🦄","kind":"keys"}]}""")
        assertIs<DeckMsg>(msg)
        assertEquals("terminal", msg.buttons[0].icon)
        assertTrue(Glyphs.has(msg.buttons[0].icon))
        assertNull(msg.buttons[1].icon, "keys saved before icons still decode")
    }
}

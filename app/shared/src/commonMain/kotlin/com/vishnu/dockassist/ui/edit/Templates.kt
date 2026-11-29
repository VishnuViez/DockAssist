package com.vishnu.dockassist.ui.edit

import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.Page
import com.vishnu.dockassist.randomHex

/** Grid placement shared by templates and the editor. Landscape 12 × 6, portrait 6 × 12. */
object Grid {
    const val LAND_COLS = 12
    const val LAND_ROWS = 6
    const val PORT_COLS = 6
    const val PORT_ROWS = 12

    fun fits(c: Cell, cols: Int, rows: Int) = c.x >= 0 && c.y >= 0 && c.w >= 1 && c.h >= 1 && c.x + c.w <= cols && c.y + c.h <= rows

    fun overlaps(a: Cell, b: Cell) = a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h

    /** The first free top-left spot for a w × h widget, or null. */
    fun freeSpot(cells: List<Cell>, w: Int, h: Int, cols: Int, rows: Int): Pair<Int, Int>? {
        for (y in 0..rows - h) for (x in 0..cols - w) {
            val probe = Cell("", "", x, y, w, h)
            if (cells.none { overlaps(it, probe) }) return x to y
        }
        return null
    }

    /** Places [c] somewhere free, shrinking it if needed; null when the page is full. */
    fun place(cells: List<Cell>, c: Cell, cols: Int, rows: Int): Cell? {
        var w = minOf(c.w, cols)
        var h = minOf(c.h, rows)
        while (true) {
            freeSpot(cells, w, h, cols, rows)?.let { (x, y) -> return c.copy(x = x, y = y, w = w, h = h) }
            when {
                h > 1 && h >= w / 2 -> h--
                w > 1 -> w--
                else -> return null
            }
        }
    }

    /**
     * A portrait arrangement of a landscape page. Landscape units are about as wide and tall as portrait ones on
     * a 2:1 screen, so widgets keep their size (capped at 6 wide) and are packed in reading order.
     */
    fun portraitOf(land: List<Cell>): List<Cell> {
        val out = mutableListOf<Cell>()
        for (c in land.sortedWith(compareBy({ it.y }, { it.x }))) {
            place(out, c.copy(w = minOf(c.w, PORT_COLS)), PORT_COLS, PORT_ROWS)?.let { out += it }
        }
        return out
    }

    fun newId(type: String) = "$type-" + randomHex(3)
}

/** A starting page: landscape cells; portrait is derived. */
class Template(val id: String, val name: String, val about: String, val cells: List<Cell>) {
    fun page(pageId: String = id + "-" + randomHex(2), pageName: String = name): Page {
        val land = cells.map { it.copy(id = Grid.newId(it.type), children = it.children?.map { k -> k.copy(id = Grid.newId(k.type)) }) }
        return Page(pageId, pageName, land, Grid.portraitOf(land), opts = mapOf("template" to id))
    }
}

private fun c(type: String, x: Int, y: Int, w: Int, h: Int, vararg opts: Pair<String, String>) =
    Cell(type, type, x, y, w, h, opts.toMap())

private fun stack(x: Int, y: Int, w: Int, h: Int, vararg kids: Cell) =
    Cell("stack", "stack", x, y, w, h, mapOf("every" to "15"), children = kids.map { it.copy(x = 0, y = 0, w = w, h = h) })

object Templates {
    val all: List<Template> = listOf(
        Template("home", "Home", "Clock, weather, now playing, CPU / GPU / RAM / network", listOf(
            c("clock", 0, 0, 4, 3, "status" to "1"), c("weather", 0, 3, 4, 1), c("media", 4, 0, 8, 4),
            c("stat", 0, 4, 3, 2, "metric" to "cpu"), c("stat", 3, 4, 3, 2, "metric" to "gpu"),
            c("stat", 6, 4, 3, 2, "metric" to "ram"), c("stat", 9, 4, 3, 2, "metric" to "down"))),
        Template("dashboard", "Dashboard", "Gauges, clock, media and a few keys", listOf(
            c("gauge", 0, 0, 3, 3, "metric" to "cpu"), c("gauge", 3, 0, 3, 3, "metric" to "gpu"),
            c("gauge", 6, 0, 3, 3, "metric" to "ram"), c("clock", 9, 0, 3, 3), c("media", 0, 3, 6, 3, "compact" to "1"),
            c("shortcuts", 6, 3, 6, 3, "columns" to "3"))),
        Template("ai", "AI quotas", "Claude and Codex limits with the pace forecast", listOf(
            c("quotas", 0, 0, 6, 4), c("quotaring", 6, 0, 3, 3, "provider" to "claude"),
            c("quotaring", 9, 0, 3, 3, "provider" to "codex"), c("sessions", 6, 3, 6, 3), c("clock", 0, 4, 6, 2))),
        Template("sessions", "Sessions", "Claude Code, Codex and OpenCode sessions with GitHub", listOf(
            c("sessions", 0, 0, 7, 6), c("github", 7, 0, 5, 3), c("prompts", 7, 3, 5, 3))),
        Template("system", "System", "CPU, GPU, memory, disks, network and ping charts", listOf(
            c("chart", 0, 0, 6, 2, "metric" to "cpu"), c("chart", 6, 0, 6, 2, "metric" to "gpu"),
            c("chart", 0, 2, 6, 2, "metric" to "net"), c("chart", 6, 2, 6, 2, "metric" to "ping"),
            c("meters", 0, 4, 6, 2), c("stat", 6, 4, 3, 2, "metric" to "cputemp"), c("stat", 9, 4, 3, 2, "metric" to "uptime"))),
        Template("processes", "Processes", "Heaviest apps; tap one to end it", listOf(
            c("processes", 0, 0, 8, 6), c("gauge", 8, 0, 4, 3, "metric" to "cpu"), c("gauge", 8, 3, 4, 3, "metric" to "ram"))),
        Template("status", "Status", "Quota rings, phone battery, top CPU, volume, sessions", listOf(
            c("quotaring", 0, 0, 2, 2), c("quotaring", 2, 0, 2, 2, "provider" to "codex"), c("battery", 4, 0, 2, 2),
            c("clock", 6, 0, 6, 2), c("topprocs", 0, 2, 4, 4), c("sessions", 4, 2, 8, 3), c("volume", 4, 5, 8, 1))),
        Template("ambient", "Ambient", "Analog clock, sun & moon, air quality, quote, forecast", listOf(
            c("analog", 0, 0, 4, 4), c("sun", 4, 0, 4, 2), c("air", 8, 0, 4, 2), c("quote", 4, 2, 8, 2),
            c("forecast", 0, 4, 12, 2))),
        Template("markets", "Markets", "Exchange rates, crypto, stocks, Hacker News", listOf(
            c("exchange", 0, 0, 3, 3), c("crypto", 3, 0, 3, 3), c("stocks", 0, 3, 6, 3), c("hackernews", 6, 0, 6, 6))),
        Template("feeds", "Feeds", "Values and notifications pushed by webhooks", listOf(
            c("push", 0, 0, 3, 2, "key" to "temperature", "label" to "Temperature"), c("push", 3, 0, 3, 2, "key" to "build", "label" to "Build"),
            c("push", 6, 0, 3, 2, "key" to "door", "label" to "Door"), c("mqtt", 9, 0, 3, 2), c("inbox", 0, 2, 6, 4),
            c("feeds", 6, 2, 6, 4))),
        Template("daily", "Daily", "Checklist, time progress, timer, counter, stopwatch", listOf(
            c("checklist", 0, 0, 4, 6), c("progress", 4, 0, 4, 3), c("timer", 8, 0, 4, 3), c("counter", 4, 3, 2, 3),
            c("water-intake", 6, 3, 2, 3), c("stopwatch", 8, 3, 4, 3))),
        Template("world", "World", "World clocks, hourly forecast, calendar", listOf(
            c("worldclock", 0, 0, 6, 3), c("calendar", 6, 0, 3, 3), c("clock", 9, 0, 3, 3), c("forecast", 0, 3, 12, 3))),
        Template("music", "Music", "A big now-playing card", listOf(
            c("media", 0, 0, 8, 6), c("lyrics", 8, 0, 4, 4), c("volume", 8, 4, 4, 2))),
        Template("shortcuts", "Shortcuts", "Stream Deck–style keys", listOf(c("shortcuts", 0, 0, 12, 6, "columns" to "4"))),
        Template("planner", "Planner", "Next up, month, agenda, checklist", listOf(
            c("nextup", 0, 0, 6, 2), c("calendar", 6, 0, 3, 3), c("clock", 9, 0, 3, 3), c("agenda", 0, 2, 6, 4),
            c("checklist", 6, 3, 6, 3))),
        Template("automation", "Automation", "Rules, on air, pushed values, batteries, notifications", listOf(
            c("rules", 0, 0, 4, 4), c("onair", 4, 0, 4, 2), c("push", 8, 0, 4, 2, "key" to "onair", "label" to "On air"),
            c("batteries", 4, 2, 4, 2), c("ha", 8, 2, 4, 4), c("inbox", 0, 4, 8, 2))),
        Template("nightstand", "Nightstand", "Word clock, moon, battery care, next hours", listOf(
            c("wordclock", 0, 0, 8, 4), c("moon", 8, 0, 4, 2), c("chargecare", 8, 2, 4, 2), c("forecast", 0, 4, 12, 2))),
        Template("deepwork", "Deep work", "Pomodoro, next up, sessions, quota ring, rules", listOf(
            c("pomodoro", 0, 0, 4, 4), c("nextup", 4, 0, 5, 2), c("quotaring", 9, 0, 3, 2), c("sessions", 4, 2, 8, 4),
            c("focushistory", 0, 4, 4, 2))),
        Template("clock", "Clock", "Just the time", listOf(c("clock", 0, 0, 12, 6, "seconds" to "1"))),
        Template("focus", "Focus", "Pomodoro and a note", listOf(c("pomodoro", 0, 0, 5, 6), c("note", 5, 0, 7, 6))),
        Template("calm", "Calm", "A breathing guide", listOf(c("breathe", 0, 0, 8, 6), c("analog", 8, 0, 4, 3), c("quote", 8, 3, 4, 3))),
        Template("devops", "DevOps", "Command output, containers and CI", listOf(
            c("command", 0, 0, 6, 3, "key" to "git-status", "every" to "30"), c("docker", 6, 0, 6, 3), c("github", 0, 3, 6, 3),
            c("llama-swap", 6, 3, 6, 3))),
        Template("weekend", "Weekend", "Forecast, music, moon, analog clock, quote", listOf(
            c("forecast", 0, 0, 8, 2, "mode" to "daily"), c("analog", 8, 0, 4, 4), c("media", 0, 2, 8, 4, "compact" to "1"),
            c("moon", 8, 4, 2, 2), c("quote", 10, 4, 2, 2))),
        Template("codexbar", "CodexBar", "Every provider CodexBar reports", listOf(
            c("codexbar", 0, 0, 8, 6), c("quotaring", 8, 0, 4, 3), c("sessions", 8, 3, 4, 3))),
        // Control Deck templates
        Template("deck-stream", "Stream deck", "OBS scenes, on air, microphone and keys", listOf(
            c("obs", 0, 0, 6, 4), c("onair", 6, 0, 3, 2), c("mic", 9, 0, 3, 2), c("shortcuts", 6, 2, 6, 4, "columns" to "3"),
            c("emergency", 0, 4, 2, 2), c("soundboard", 2, 4, 4, 2))),
        Template("deck-meeting", "Meeting", "Mute, camera, leave, timer and status", listOf(
            c("meeting-status", 0, 0, 4, 2), c("meeting-timer", 4, 0, 4, 2), c("clock", 8, 0, 4, 2),
            c("button", 0, 2, 3, 4, "key" to "meeting-mute"), c("button", 3, 2, 3, 4, "key" to "meeting-video"),
            c("ptt", 6, 2, 3, 4), c("emergency", 9, 2, 3, 4))),
        Template("deck-audio", "Audio", "Volume, outputs, microphone, profiles, soundboard", listOf(
            c("mixer", 0, 0, 6, 4), c("mic", 6, 0, 3, 2), c("ptt", 9, 0, 3, 2), c("audio-profiles", 6, 2, 6, 2),
            c("soundboard", 0, 4, 9, 2), c("emergency", 9, 4, 3, 2))),
        Template("deck-media", "Media", "Now playing, radio, spectrum and volume", listOf(
            c("media", 0, 0, 6, 4, "compact" to "1"), c("radio", 6, 0, 6, 4), c("spectrum", 0, 4, 9, 2), c("volume", 9, 4, 3, 2))),
        Template("deck-dev", "Developer", "Terminal keys, command output and sessions", listOf(
            c("shortcuts", 0, 0, 6, 3, "columns" to "3"), c("command", 6, 0, 6, 3, "key" to "git-status"),
            c("sessions", 0, 3, 8, 3), c("prompts", 8, 3, 4, 3))),
        Template("deck-control", "Trackpad & system", "Trackpad, dictation, windows and power", listOf(
            c("trackpad", 0, 0, 8, 5), c("shortcuts", 8, 0, 4, 4, "columns" to "2",
                "keys" to "mission-control,app-expose,show-desktop,minimize,space-left,space-right,fullscreen,lock-screen"),
            c("power", 8, 4, 4, 2), c("dictate", 0, 5, 8, 1))),
    )

    fun byId(id: String) = all.firstOrNull { it.id == id }
}

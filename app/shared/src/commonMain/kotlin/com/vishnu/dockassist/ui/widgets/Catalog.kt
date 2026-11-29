package com.vishnu.dockassist.ui.widgets

/** Widget options the editor shows: each one is a string in `Cell.opts`. */
sealed class Opt(val key: String, val label: String) {
    class Text(key: String, label: String, val hint: String = "", val multiline: Boolean = false) : Opt(key, label)
    class Number(key: String, label: String, val min: Int, val max: Int, val default: Int) : Opt(key, label)
    class Toggle(key: String, label: String, val default: Boolean = false) : Opt(key, label)
    class Choice(key: String, label: String, val choices: List<Pair<String, String>>) : Opt(key, label)
    /** One of the Mac's deck keys (by id). */
    class Key(key: String, label: String, val shellOnly: Boolean = false) : Opt(key, label)
    /** Several deck keys, comma-separated (empty = all). */
    class Keys(key: String, label: String) : Opt(key, label)
    /** A page of this layout. */
    class PageRef(key: String, label: String) : Opt(key, label)
}

enum class Category(val title: String) {
    Time("Time"), Weather("Weather & sky"), Computer("Computer"), Ai("AI & code"), Deck("Control Deck"),
    Personal("Personal"), Web("Web & data"), Layout("Layout"),
}

data class WidgetSpec(
    val type: String, val title: String, val category: Category, val w: Int, val h: Int,
    val opts: List<Opt> = emptyList(), val about: String = "",
)

/** One entry in the Add widget picker: a widget with preset options. */
data class Preset(val spec: WidgetSpec, val title: String, val opts: Map<String, String> = emptyMap(),
                  val w: Int = spec.w, val h: Int = spec.h)

private val metricChoices = listOf("cpu" to "CPU", "gpu" to "GPU", "ram" to "Memory", "swap" to "Swap",
    "down" to "Download", "up" to "Upload", "ping" to "Ping", "cputemp" to "CPU temperature", "battery" to "Mac battery",
    "disk" to "Disk", "uptime" to "Uptime")
private val city = Opt.Text("city", "City", "Empty: the panel's city (Settings)")
private val units = Opt.Choice("units", "Units", listOf("" to "Panel default", "c" to "°C", "f" to "°F"))
private val tz = Opt.Text("tz", "Time zone", "e.g. Asia/Tokyo; empty = this phone's")

object Catalog {
    val specs: List<WidgetSpec> = listOf(
        // Time
        WidgetSpec("clock", "Clock", Category.Time, 4, 3, listOf(
            Opt.Choice("hours", "Hours", listOf("" to "Panel default", "12" to "12-hour", "24" to "24-hour")),
            Opt.Toggle("seconds", "Seconds"), Opt.Toggle("date", "Date", true),
            Opt.Toggle("status", "Status line (CPU, quota, weather)"), tz)),
        WidgetSpec("analog", "Analog clock", Category.Time, 3, 3, listOf(tz, Opt.Toggle("seconds", "Second hand", true),
            Opt.Text("label", "Label"))),
        WidgetSpec("wordclock", "Word clock", Category.Time, 4, 3),
        WidgetSpec("worldclock", "World clocks", Category.Time, 4, 3, listOf(
            Opt.Text("zones", "Clocks", "Tokyo=Asia/Tokyo, London=Europe/London, New York=America/New_York"))),
        WidgetSpec("calendar", "Calendar", Category.Time, 3, 3, listOf(
            Opt.Choice("first", "Week starts", listOf("mon" to "Monday", "sun" to "Sunday")))),
        WidgetSpec("nextup", "Next up", Category.Time, 4, 2, about = "The next event from the Mac's calendars"),
        WidgetSpec("progress", "Time progress", Category.Time, 3, 2, listOf(
            Opt.Choice("span", "Show", listOf("all" to "Day, week, month, year", "day" to "Day", "week" to "Week",
                                              "month" to "Month", "year" to "Year")))),
        WidgetSpec("countdown", "Countdown", Category.Time, 3, 2, listOf(Opt.Text("title", "Title"),
            Opt.Text("date", "Date", "2027-01-01 or 2027-01-01 09:30"))),
        WidgetSpec("pomodoro", "Pomodoro", Category.Time, 3, 3, listOf(
            Opt.Number("work", "Focus minutes", 5, 120, 25), Opt.Number("break", "Break minutes", 1, 60, 5))),
        WidgetSpec("focushistory", "Focus history", Category.Time, 4, 2, about = "Pomodoros finished, this week"),
        WidgetSpec("timer", "Quick timer", Category.Time, 3, 2, listOf(Opt.Text("presets", "Minutes", "1, 3, 5, 10, 25"))),
        WidgetSpec("stopwatch", "Stopwatch", Category.Time, 3, 2),
        WidgetSpec("meeting-timer", "Meeting timer", Category.Time, 3, 2, listOf(
            Opt.Number("minutes", "Length (minutes)", 5, 240, 30))),
        // Weather & sky
        WidgetSpec("weather", "Weather", Category.Weather, 3, 2, listOf(city, units)),
        WidgetSpec("forecast", "Forecast", Category.Weather, 6, 2, listOf(city, units,
            Opt.Choice("mode", "Show", listOf("hourly" to "Next hours", "daily" to "7 days")))),
        WidgetSpec("sun", "Sun & moon", Category.Weather, 3, 2, listOf(city)),
        WidgetSpec("moon", "Moon", Category.Weather, 2, 2),
        WidgetSpec("air", "Air quality", Category.Weather, 3, 2, listOf(city)),
        // Computer
        WidgetSpec("stat", "Metric tile", Category.Computer, 3, 2, listOf(Opt.Choice("metric", "Metric", metricChoices),
            Opt.Toggle("spark", "Sparkline", true))),
        WidgetSpec("gauge", "Gauge", Category.Computer, 3, 3, listOf(Opt.Choice("metric", "Metric", metricChoices))),
        WidgetSpec("chart", "Chart", Category.Computer, 6, 3, listOf(Opt.Choice("metric", "Metric", metricChoices + ("net" to "Network")))),
        WidgetSpec("meters", "Memory & disks", Category.Computer, 4, 3),
        WidgetSpec("gpu", "GPU details", Category.Computer, 4, 3),
        WidgetSpec("topprocs", "Top processes", Category.Computer, 4, 3, listOf(
            Opt.Choice("sort", "Sort by", listOf("cpu" to "CPU", "mem" to "Memory")), Opt.Number("count", "How many", 3, 12, 5))),
        WidgetSpec("processes", "Processes", Category.Computer, 6, 4),
        WidgetSpec("media", "Now playing", Category.Computer, 6, 3, listOf(Opt.Toggle("compact", "Compact"))),
        WidgetSpec("volume", "Volume", Category.Computer, 4, 1),
        WidgetSpec("lyrics", "Synced lyrics", Category.Computer, 4, 3, about = "From LRCLIB, for the track playing on the Mac"),
        WidgetSpec("radio", "Radio", Category.Computer, 4, 3, about = "Internet radio played by the Mac"),
        WidgetSpec("spectrum", "Spectrum bars", Category.Computer, 6, 2, listOf(
            Opt.Choice("look", "Look", listOf("led" to "LED", "bars" to "Bars")))),
        WidgetSpec("shortcuts", "Shortcut grid", Category.Computer, 6, 3, listOf(Opt.Number("columns", "Columns", 1, 8, 4),
            Opt.Keys("keys", "Keys (empty = all)"), Opt.Toggle("labels", "Labels", true))),
        WidgetSpec("button", "Big button", Category.Computer, 2, 2, listOf(Opt.Key("key", "Key"),
            Opt.Toggle("hold", "Hold to confirm"))),
        WidgetSpec("command", "Command", Category.Computer, 6, 3, listOf(Opt.Key("key", "Shell key", shellOnly = true),
            Opt.Number("every", "Refresh every (seconds)", 2, 3600, 30)),
            about = "Output of a shell key from the Mac's Control Deck"),
        WidgetSpec("trackpad", "Trackpad", Category.Computer, 6, 4, listOf(
            Opt.Choice("haptics", "Haptic feedback", listOf("normal" to "Normal", "light" to "Light", "strong" to "Strong", "off" to "Off")),
            Opt.Toggle("tick", "Tick while scrolling"), Opt.Number("speed", "Speed", 1, 10, 5))),
        WidgetSpec("rules", "Rules", Category.Computer, 4, 3),
        WidgetSpec("chargecare", "Battery care", Category.Computer, 3, 2),
        WidgetSpec("onair", "On air", Category.Computer, 3, 2),
        WidgetSpec("obs", "OBS Studio", Category.Computer, 6, 3),
        WidgetSpec("dictate", "Dictation", Category.Computer, 6, 2, about = "Type with the phone's keyboard or dictation; it's typed on the Mac"),
        WidgetSpec("app-console", "App console", Category.Computer, 6, 2, about = "Keys for the app in front (set per app on the Mac)"),
        WidgetSpec("steam-library", "Steam library", Category.Computer, 6, 3, listOf(Opt.Number("count", "Games shown", 2, 30, 8))),
        WidgetSpec("batteries", "Device batteries", Category.Computer, 3, 2),
        WidgetSpec("docker", "Docker / Podman", Category.Computer, 4, 3),
        WidgetSpec("meeting-status", "Meeting status", Category.Computer, 3, 2),
        WidgetSpec("discord", "Discord", Category.Computer, 4, 2),
        WidgetSpec("apps", "App dock", Category.Computer, 6, 1, about = "The Mac's app keys and busiest apps"),
        // AI & code
        WidgetSpec("quotas", "AI quotas", Category.Ai, 4, 3, listOf(Opt.Text("providers", "Providers", "claude, codex; empty = all"))),
        WidgetSpec("quotaring", "Quota ring", Category.Ai, 2, 2, listOf(
            Opt.Choice("provider", "Provider", listOf("claude" to "Claude", "codex" to "Codex")),
            Opt.Number("window", "Window", 0, 3, 0))),
        WidgetSpec("codexbar", "CodexBar", Category.Ai, 6, 3, listOf(Opt.Number("rotate", "Rotate providers (seconds, 0 = off)", 0, 120, 0))),
        WidgetSpec("sessions", "AI sessions", Category.Ai, 6, 4),
        WidgetSpec("github", "GitHub", Category.Ai, 4, 3),
        WidgetSpec("llama-swap", "llama-swap", Category.Ai, 4, 2),
        WidgetSpec("prompts", "Permission prompts", Category.Ai, 4, 2, about = "Allow or deny Claude Code from the phone"),
        // Control Deck
        WidgetSpec("pagebuttons", "Page buttons", Category.Deck, 6, 1, listOf(Opt.Text("pages", "Pages", "ids, comma-separated; empty = all"))),
        WidgetSpec("mixer", "Volume & output", Category.Deck, 4, 3),
        WidgetSpec("mic", "Microphone", Category.Deck, 3, 2),
        WidgetSpec("ptt", "Push to talk", Category.Deck, 2, 2),
        WidgetSpec("audio-profiles", "Audio profiles", Category.Deck, 4, 2),
        WidgetSpec("soundboard", "Soundboard", Category.Deck, 6, 2),
        WidgetSpec("emergency", "Emergency mute", Category.Deck, 2, 2),
        WidgetSpec("power", "Power buttons", Category.Deck, 4, 1, about = "Hold to sleep, restart or shut down the Mac"),
        WidgetSpec("dial", "Dial", Category.Deck, 3, 2, listOf(Opt.Key("key", "Key (gets {value})"),
            Opt.Number("min", "From", -1000, 1000, 0), Opt.Number("max", "To", -1000, 1000, 100),
            Opt.Number("step", "Step", 1, 100, 1), Opt.Text("label", "Label"))),
        // Personal
        WidgetSpec("agenda", "Agenda", Category.Personal, 4, 4, listOf(Opt.Number("days", "Days", 1, 14, 3))),
        WidgetSpec("note", "Note", Category.Personal, 4, 3),
        WidgetSpec("checklist", "Checklist", Category.Personal, 3, 3, listOf(Opt.Text("items", "Items", "One per line", multiline = true),
            Opt.Toggle("daily", "Reset every day", true))),
        WidgetSpec("counter", "Counter", Category.Personal, 2, 2, listOf(Opt.Text("label", "Label"), Opt.Number("step", "Step", 1, 100, 1))),
        WidgetSpec("water-intake", "Water", Category.Personal, 2, 2, listOf(Opt.Number("goal", "Glasses a day", 1, 20, 8))),
        WidgetSpec("breathe", "Breathe", Category.Personal, 3, 3, listOf(
            Opt.Choice("pattern", "Pattern", listOf("box" to "Box 4-4-4-4", "478" to "4-7-8", "calm" to "In 4, out 6")))),
        WidgetSpec("quote", "Quote", Category.Personal, 4, 2),
        WidgetSpec("label", "Title", Category.Personal, 4, 1, listOf(Opt.Text("text", "Text"),
            Opt.Number("size", "Size", 12, 96, 28))),
        WidgetSpec("battery", "Phone battery", Category.Personal, 2, 2),
        WidgetSpec("pcswitch", "Computers", Category.Personal, 4, 2, about = "Switch between paired Macs, or wake one"),
        WidgetSpec("photos", "Photo frame", Category.Personal, 4, 3, listOf(Opt.Number("every", "Change every (seconds)", 5, 3600, 30))),
        // Web & data
        WidgetSpec("html", "Custom HTML", Category.Web, 4, 3, listOf(Opt.Text("url", "Web address", "https://…"),
            Opt.Text("html", "Or HTML", multiline = true))),
        WidgetSpec("ha", "Home Assistant", Category.Web, 4, 3, listOf(Opt.Text("entities", "Entities", "Empty = all shared ones"))),
        WidgetSpec("hadash", "Home Assistant dashboard", Category.Web, 6, 5, listOf(Opt.Text("path", "Dashboard path", "/lovelace/0"))),
        WidgetSpec("push", "Pushed value", Category.Web, 3, 2, listOf(Opt.Text("key", "Key"), Opt.Text("label", "Label"),
            Opt.Choice("style", "Style", listOf("value" to "Value", "gauge" to "Gauge", "list" to "List")))),
        WidgetSpec("inbox", "Notifications", Category.Web, 4, 3),
        WidgetSpec("feeds", "News feeds", Category.Web, 4, 4, listOf(Opt.Text("category", "Only this category"),
            Opt.Text("feed", "Only this feed"))),
        WidgetSpec("hackernews", "Hacker News", Category.Web, 4, 4, listOf(Opt.Number("count", "Stories", 3, 30, 10))),
        WidgetSpec("exchange", "Exchange rates", Category.Web, 3, 3, listOf(Opt.Text("base", "Base", "EUR"),
            Opt.Text("symbols", "Currencies", "USD, GBP, JPY, CHF"))),
        WidgetSpec("crypto", "Crypto prices", Category.Web, 3, 3, listOf(Opt.Text("coins", "Coins", "bitcoin, ethereum, solana"),
            Opt.Text("currency", "Currency", "usd"))),
        WidgetSpec("stocks", "Stocks", Category.Web, 3, 3, listOf(Opt.Text("symbols", "Symbols", "AAPL, MSFT, NVDA"))),
        WidgetSpec("image", "Image / webcam", Category.Web, 4, 3, listOf(Opt.Text("url", "Image address", "https://…"),
            Opt.Number("every", "Reload every (seconds)", 0, 3600, 60))),
        WidgetSpec("camera", "Camera", Category.Web, 4, 3, listOf(Opt.Text("camera", "Camera name (as on the Mac)"))),
        WidgetSpec("mqtt", "MQTT status", Category.Web, 3, 1),
        // Layout
        WidgetSpec("stack", "Smart Stack", Category.Layout, 4, 3, listOf(Opt.Number("every", "Rotate every (seconds, 0 = off)", 0, 600, 15)),
            about = "Up to 12 widgets in one slot"),
    )

    private val byType = specs.associateBy { it.type }
    fun spec(type: String): WidgetSpec? = byType[type]
    fun title(type: String): String = byType[type]?.title ?: type

    private fun p(type: String, title: String? = null, opts: Map<String, String> = emptyMap(), w: Int? = null, h: Int? = null): Preset {
        val s = byType.getValue(type)
        return Preset(s, title ?: s.title, opts, w ?: s.w, h ?: s.h)
    }

    /** Everything in the Add widget picker. */
    val presets: List<Preset> = buildList {
        add(p("clock")); add(p("clock", "Clock with status line", mapOf("status" to "1")))
        add(p("clock", "Clock, 24-hour", mapOf("hours" to "24"))); add(p("clock", "Clock with seconds", mapOf("seconds" to "1")))
        add(p("analog")); add(p("analog", "Analog clock, Tokyo", mapOf("tz" to "Asia/Tokyo", "label" to "Tokyo")))
        add(p("wordclock")); add(p("worldclock")); add(p("calendar")); add(p("nextup"))
        add(p("progress")); listOf("day", "week", "month", "year").forEach { add(p("progress", "Progress: $it", mapOf("span" to it), 3, 1)) }
        add(p("countdown")); add(p("pomodoro")); add(p("focushistory")); add(p("timer")); add(p("stopwatch")); add(p("meeting-timer"))
        add(p("weather")); add(p("forecast", "Forecast: next hours")); add(p("forecast", "Forecast: 7 days", mapOf("mode" to "daily")))
        add(p("sun")); add(p("moon")); add(p("air"))
        metricChoices.forEach { (k, v) -> add(p("stat", v, mapOf("metric" to k))) }
        listOf("cpu", "gpu", "ram", "cputemp", "battery").forEach { k -> add(p("gauge", "Gauge: " + metricChoices.first { it.first == k }.second, mapOf("metric" to k))) }
        listOf("cpu" to "CPU", "gpu" to "GPU", "ram" to "Memory", "net" to "Network", "ping" to "Ping", "cputemp" to "Temperature")
            .forEach { (k, v) -> add(p("chart", "Chart: $v", mapOf("metric" to k))) }
        add(p("meters")); add(p("gpu")); add(p("topprocs", "Top processes: CPU")); add(p("topprocs", "Top processes: memory", mapOf("sort" to "mem")))
        add(p("processes")); add(p("media")); add(p("media", "Now playing, compact", mapOf("compact" to "1"), 4, 2))
        add(p("volume")); add(p("lyrics")); add(p("radio")); add(p("spectrum"))
        add(p("shortcuts")); add(p("shortcuts", "Shortcut row", mapOf("columns" to "6"), 6, 1)); add(p("button"))
        add(p("command")); add(p("trackpad")); add(p("rules")); add(p("chargecare")); add(p("onair")); add(p("obs"))
        add(p("dictate")); add(p("app-console")); add(p("steam-library")); add(p("batteries")); add(p("docker"))
        add(p("meeting-status")); add(p("discord")); add(p("apps"))
        add(p("quotas")); add(p("quotaring", "Quota ring: Claude")); add(p("quotaring", "Quota ring: Codex", mapOf("provider" to "codex")))
        add(p("codexbar")); add(p("sessions")); add(p("github")); add(p("llama-swap")); add(p("prompts"))
        add(p("pagebuttons")); add(p("mixer")); add(p("mic")); add(p("ptt")); add(p("audio-profiles")); add(p("soundboard"))
        add(p("emergency")); add(p("power")); add(p("dial"))
        add(p("agenda")); add(p("note")); add(p("checklist")); add(p("counter")); add(p("water-intake")); add(p("breathe"))
        add(p("quote")); add(p("label")); add(p("battery")); add(p("pcswitch")); add(p("photos"))
        add(p("html", "Web page")); add(p("html", "Custom HTML", mapOf("html" to "<h1 style='color:white'>Hello</h1>")))
        add(p("ha")); add(p("hadash")); add(p("push")); add(p("push", "Pushed gauge", mapOf("style" to "gauge")))
        add(p("push", "Pushed list", mapOf("style" to "list"))); add(p("inbox")); add(p("feeds")); add(p("hackernews"))
        add(p("exchange")); add(p("crypto")); add(p("stocks")); add(p("image")); add(p("camera")); add(p("mqtt"))
        add(p("stack"))
        // More ready-made variants.
        add(p("worldclock", "World clocks: Asia", mapOf("zones" to "Tokyo=Asia/Tokyo, Singapore=Asia/Singapore, Mumbai=Asia/Kolkata, Dubai=Asia/Dubai")))
        add(p("worldclock", "World clocks: Americas", mapOf("zones" to "New York=America/New_York, Chicago=America/Chicago, Los Angeles=America/Los_Angeles, São Paulo=America/Sao_Paulo")))
        add(p("analog", "Analog clock, London", mapOf("tz" to "Europe/London", "label" to "London")))
        add(p("analog", "Analog clock, New York", mapOf("tz" to "America/New_York", "label" to "New York")))
        add(p("countdown", "Countdown to New Year", mapOf("title" to "New Year", "date" to "2027-01-01")))
        add(p("quotas", "AI quotas: Claude", mapOf("providers" to "claude")))
        add(p("quotas", "AI quotas: Codex", mapOf("providers" to "codex")))
        add(p("shortcuts", "Big shortcut keys", mapOf("columns" to "2"), 4, 4))
        add(p("shortcuts", "Window keys", mapOf("columns" to "4", "keys" to "mission-control,app-expose,show-desktop,minimize,fullscreen,space-left,space-right,lock-screen"), 6, 2))
        listOf("new-terminal" to "Key: New Terminal", "new-claude" to "Key: New Claude session", "lock-screen" to "Key: Lock screen",
               "screenshot" to "Key: Screenshot", "mission-control" to "Key: Mission Control")
            .forEach { (k, title) -> add(p("button", title, mapOf("key" to k))) }
        add(p("label", "Section title", mapOf("size" to "20"), 6, 1))
        add(p("timer", "Tea timer", mapOf("presets" to "3, 4, 5")))
        add(p("checklist", "Morning routine", mapOf("items" to "Water\nStretch\nPlan the day")))
        add(p("breathe", "4-7-8 breathing", mapOf("pattern" to "478")))
    }
}

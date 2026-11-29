package com.vishnu.dockassist.ui.edit

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.vishnu.dockassist.i18n.I18n
import com.vishnu.dockassist.i18n.t
import com.vishnu.dockassist.protocol.Cell
import com.vishnu.dockassist.protocol.Layout
import com.vishnu.dockassist.protocol.Page
import com.vishnu.dockassist.protocol.Topics
import com.vishnu.dockassist.randomHex
import com.vishnu.dockassist.state.AppState
import com.vishnu.dockassist.ui.GridBox
import com.vishnu.dockassist.ui.Looks
import com.vishnu.dockassist.ui.Palette
import com.vishnu.dockassist.ui.GlyphButton
import com.vishnu.dockassist.ui.StyledCell
import com.vishnu.dockassist.ui.widgets.Catalog
import com.vishnu.dockassist.ui.widgets.Category
import com.vishnu.dockassist.ui.widgets.Opt
import com.vishnu.dockassist.ui.widgets.Preset
import com.vishnu.dockassist.ui.widgets.Widget
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

private sealed interface Sheet {
    data object Picker : Sheet
    data object StackPicker : Sheet
    data object Options : Sheet
    data class Style(val level: String) : Sheet
    data object Pages : Sheet
    data object Templates : Sheet
    data object Panel : Sheet
}

/** Layout editing helpers: every widget exists once per orientation, sharing its id, options and style. */
private fun Page.cells(land: Boolean) = if (land) this.land else port
private fun Page.with(land: Boolean, cells: List<Cell>) = if (land) copy(land = cells) else copy(port = cells)
private fun Page.mapCell(id: String, f: (Cell) -> Cell) = copy(land = land.map { if (it.id == id) f(it) else it },
                                                             port = port.map { if (it.id == id) f(it) else it })

@Composable
fun Editor(state: AppState, initial: Layout, onDone: () -> Unit) {
    var layout by remember { mutableStateOf(initial) }
    var pageIdx by remember { mutableStateOf(0) }
    var selected by remember { mutableStateOf<String?>(null) }
    var sheet by remember { mutableStateOf<Sheet?>(null) }
    var saving by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    DisposableEffect(Unit) { state.editing = true; onDispose { state.editing = false } }

    fun setPage(f: (Page) -> Page) {
        layout = layout.copy(pages = layout.pages.mapIndexed { i, p -> if (i == pageIdx) f(p) else p })
    }
    val page = layout.pages.getOrNull(pageIdx) ?: layout.pages.first()
    // Widgets show live data while you arrange them.
    LaunchedEffect(page) {
        state.setTopics((page.land + page.port).flatMap { it.flattened }.flatMap { Topics.forCell(it) }.toSet())
    }

    BoxWithConstraints(Modifier.fillMaxSize().background(Palette.bg).safeDrawingPadding()) {
        val land = maxWidth > maxHeight
        val cols = if (land) Grid.LAND_COLS else Grid.PORT_COLS
        val rows = if (land) Grid.LAND_ROWS else Grid.PORT_ROWS
        val sel = page.cells(land).firstOrNull { it.id == selected }

        fun add(preset: Preset) {
            val base = Cell(Grid.newId(preset.spec.type), preset.spec.type, 0, 0, preset.w, preset.h, preset.opts)
            val here = Grid.place(page.cells(land), base, cols, rows)
            if (here == null) { state.toast(t("This page is full. Make room or add a page."), true); return }
            val (oc, or) = if (land) Grid.PORT_COLS to Grid.PORT_ROWS else Grid.LAND_COLS to Grid.LAND_ROWS
            val there = Grid.place(page.cells(!land), base.copy(w = minOf(base.w, oc)), oc, or)
            setPage { p -> p.with(land, p.cells(land) + here).with(!land, p.cells(!land) + listOfNotNull(there)) }
            selected = here.id
        }

        Column(Modifier.fillMaxSize()) {
            // Toolbar
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 8.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Tool("‹") { pageIdx = (pageIdx - 1).mod(layout.pages.size); selected = null }
                Text(page.name, color = Palette.text, fontWeight = FontWeight.SemiBold, maxLines = 1,
                     modifier = Modifier.widthIn(max = 160.dp).clickable { sheet = Sheet.Pages })
                Tool("›") { pageIdx = (pageIdx + 1).mod(layout.pages.size); selected = null }
                Divider()
                Tool("+ " + t("Widget"), accent = true) { sheet = Sheet.Picker }
                if (sel != null) {
                    Tool(t("Options")) { sheet = Sheet.Options }
                    Tool(t("Style")) { sheet = Sheet.Style("cell") }
                    Tool(t("Copy")) {
                        val copy = sel.copy(id = Grid.newId(sel.type))
                        val here = Grid.place(page.cells(land), copy, cols, rows)
                        if (here == null) state.toast(t("This page is full. Make room or add a page."), true) else {
                            val other = page.cells(!land).firstOrNull { it.id == sel.id }?.copy(id = copy.id)
                            val (oc, or) = if (land) Grid.PORT_COLS to Grid.PORT_ROWS else Grid.LAND_COLS to Grid.LAND_ROWS
                            val there = other?.let { Grid.place(page.cells(!land), it, oc, or) }
                            setPage { p -> p.with(land, p.cells(land) + here).with(!land, p.cells(!land) + listOfNotNull(there)) }
                            selected = here.id
                        }
                    }
                    Tool(t("Delete"), danger = true) {
                        setPage { p -> p.copy(land = p.land.filter { it.id != sel.id }, port = p.port.filter { it.id != sel.id }) }
                        selected = null
                    }
                }
                Divider()
                Tool(t("Pages")) { sheet = Sheet.Pages }
                Tool(t("Page style")) { sheet = Sheet.Style("page") }
                Tool(t("Appearance")) { sheet = Sheet.Style("global") }
                Tool(t("Panel")) { sheet = Sheet.Panel }
                Divider()
                Tool(t("Cancel")) { onDone() }
                Tool(if (saving) t("Saving…") else t("Save"), accent = true) {
                    if (!saving) {
                        saving = true
                        scope.launch {
                            val err = state.saveLayout(layout)
                            saving = false
                            if (err != null) state.toast(err, true) else { state.toast(t("Layout saved on the Mac")); onDone() }
                        }
                    }
                }
            }
            Text(if (land) t("Editing the landscape layout. Turn the phone to edit portrait.")
                 else t("Editing the portrait layout. Turn the phone to edit landscape."),
                 color = Palette.faint, fontSize = 11.sp, modifier = Modifier.padding(horizontal = 12.dp))

            val look = Looks.resolve(layout.style, page.style)
            Box(Modifier.fillMaxSize().padding(look.pagePad)
                .pointerInput(pageIdx) { detectTapGestures { selected = null } }) {
                GridLines(cols, rows, look.gap)
                GridBox(page.cells(land), cols, rows, look.gap, Modifier.fillMaxSize()) { c, unitW, unitH ->
                    EditCell(state, layout, page, c, c.id == selected, unitW, unitH,
                             onSelect = { selected = c.id },
                             onChange = { moved ->
                                 val others = page.cells(land).filter { it.id != c.id }
                                 if (Grid.fits(moved, cols, rows) && others.none { Grid.overlaps(it, moved) }) {
                                     setPage { p -> p.with(land, p.cells(land).map { if (it.id == c.id) moved else it }) }
                                 }
                             })
                }
            }
        }

        when (val s = sheet) {
            Sheet.Picker -> PickerSheet(onClose = { sheet = null }) { add(it); sheet = null }
            Sheet.StackPicker -> PickerSheet(onClose = { sheet = Sheet.Options }) { preset ->
                val id = selected ?: return@PickerSheet
                setPage { p -> p.mapCell(id) { st ->
                    val kids = st.children.orEmpty()
                    if (kids.size >= 12) st else st.copy(children = kids + Cell(Grid.newId(preset.spec.type), preset.spec.type,
                        0, 0, st.w, st.h, preset.opts))
                } }
                sheet = Sheet.Options
            }
            Sheet.Options -> sel?.let { c ->
                OptionsSheet(state, layout, c, onClose = { sheet = null }, onAddCard = { sheet = Sheet.StackPicker }) { f ->
                    setPage { p -> p.mapCell(c.id, f) }
                }
            } ?: run { sheet = null }
            is Sheet.Style -> StyleSheet(
                level = s.level,
                current = when (s.level) { "cell" -> sel?.style; "page" -> page.style; else -> layout.style }.orEmpty(),
                onClose = { sheet = null },
            ) { new ->
                when (s.level) {
                    "cell" -> sel?.let { c -> setPage { p -> p.mapCell(c.id) { it.copy(style = new.ifEmpty { null }) } } }
                    "page" -> setPage { it.copy(style = new.ifEmpty { null }) }
                    else -> layout = layout.copy(style = new.ifEmpty { null })
                }
            }
            Sheet.Pages -> PagesSheet(layout, pageIdx, onClose = { sheet = null }, onPick = { pageIdx = it; selected = null; sheet = null },
                                      onAdd = { sheet = Sheet.Templates }) { pages, idx ->
                layout = layout.copy(pages = pages)
                pageIdx = idx.coerceIn(0, pages.lastIndex)
            }
            Sheet.Templates -> TemplateSheet(onClose = { sheet = Sheet.Pages }) { p ->
                layout = layout.copy(pages = layout.pages + p)
                pageIdx = layout.pages.lastIndex
                selected = null
                sheet = null
            }
            Sheet.Panel -> PanelSheet(layout, onClose = { sheet = null }) { layout = layout.copy(settings = it) }
            null -> {}
        }
    }
}

@Composable
private fun Divider() = Box(Modifier.width(1.dp).height(18.dp).background(Palette.line))

@Composable
private fun Tool(label: String, accent: Boolean = false, danger: Boolean = false, onClick: () -> Unit) {
    Text(label, fontSize = 14.sp, fontWeight = FontWeight.Medium, maxLines = 1,
         color = when { danger -> Palette.red; accent -> Palette.bg; else -> Palette.text },
         modifier = Modifier.clip(RoundedCornerShape(10.dp)).background(if (accent) Palette.blue else Palette.cardHi)
             .clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 7.dp))
}

@Composable
private fun GridLines(cols: Int, rows: Int, gap: Dp) {
    GridBox((0 until cols * rows).map { Cell("g$it", "", it % cols, it / cols, 1, 1) }, cols, rows, gap, Modifier.fillMaxSize()) { _, _, _ ->
        Box(Modifier.fillMaxSize().clip(RoundedCornerShape(6.dp)).background(Palette.card.copy(alpha = 0.5f)))
    }
}

@Composable
private fun EditCell(state: AppState, layout: Layout, page: Page, c: Cell, selected: Boolean, unitW: Dp, unitH: Dp,
                     onSelect: () -> Unit, onChange: (Cell) -> Unit) {
    val d = LocalDensity.current
    val uw = with(d) { unitW.toPx() }
    val uh = with(d) { unitH.toPx() }
    var drag by remember { mutableStateOf(Offset.Zero) }
    var grow by remember { mutableStateOf(Offset.Zero) }
    val dx = (drag.x / uw).roundToInt()
    val dy = (drag.y / uh).roundToInt()
    Box(Modifier.fillMaxSize().offset(with(d) { drag.x.toDp() }, with(d) { drag.y.toDp() })) {
        Box(Modifier.fillMaxSize().alpha(0.85f)) { StyledCell(layout, page, c) { Widget(c, state) } }
        // The overlay takes every touch, so widgets don't react while editing.
        Box(Modifier.fillMaxSize().clip(RoundedCornerShape(12.dp))
            .border(if (selected) 2.dp else 1.dp, if (selected) Palette.blue else Palette.line, RoundedCornerShape(12.dp))
            .pointerInput(c.id, uw, uh) {
                detectDragGestures(
                    onDragStart = { onSelect() },
                    onDragEnd = {
                        val nx = c.x + (drag.x / uw).roundToInt()
                        val ny = c.y + (drag.y / uh).roundToInt()
                        drag = Offset.Zero
                        if (nx != c.x || ny != c.y) onChange(c.copy(x = nx, y = ny))
                    },
                    onDragCancel = { drag = Offset.Zero },
                ) { ch, amount -> ch.consume(); drag += amount }
            }
            .pointerInput(c.id) { detectTapGestures { onSelect() } })
        if (drag != Offset.Zero) {
            Text("${c.x + dx}, ${c.y + dy}", color = Palette.text, fontSize = 12.sp,
                 modifier = Modifier.align(Alignment.Center).clip(RoundedCornerShape(8.dp)).background(Palette.bg).padding(6.dp))
        }
        if (selected) {
            val gw = (grow.x / uw).roundToInt()
            val gh = (grow.y / uh).roundToInt()
            Text(com.vishnu.dockassist.ui.widgets.Catalog.title(c.type) + " · ${c.w + gw}×${c.h + gh}", color = Palette.text,
                 fontSize = 11.sp, modifier = Modifier.align(Alignment.TopStart).padding(4.dp).clip(RoundedCornerShape(6.dp))
                     .background(Palette.blue.copy(alpha = 0.85f)).padding(horizontal = 6.dp, vertical = 2.dp))
            Box(Modifier.align(Alignment.BottomEnd).padding(2.dp).size(30.dp).clip(CircleShape).background(Palette.blue)
                .pointerInput(c.id, uw, uh) {
                    detectDragGestures(
                        onDragEnd = {
                            val nw = (c.w + (grow.x / uw).roundToInt()).coerceAtLeast(1)
                            val nh = (c.h + (grow.y / uh).roundToInt()).coerceAtLeast(1)
                            grow = Offset.Zero
                            if (nw != c.w || nh != c.h) onChange(c.copy(w = nw, h = nh))
                        },
                        onDragCancel = { grow = Offset.Zero },
                    ) { ch, amount -> ch.consume(); grow += amount }
                }, contentAlignment = Alignment.Center) {
                Text("⤡", color = Palette.bg, fontSize = 16.sp)
            }
        }
    }
}

// MARK: Sheets

@Composable
private fun SheetFrame(title: String, onClose: () -> Unit, wide: Boolean = false, content: @Composable () -> Unit) {
    Box(Modifier.fillMaxSize().background(Palette.bg.copy(alpha = 0.7f))
        .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { onClose() },
        contentAlignment = Alignment.Center) {
        Column(Modifier.padding(12.dp).widthIn(max = if (wide) 900.dp else 560.dp).fillMaxWidth().fillMaxHeight(0.92f)
            .clip(RoundedCornerShape(20.dp)).background(Palette.card)
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {}
            .padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, color = Palette.text, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                TextButton(onClick = onClose) { Text(t("Done"), color = Palette.blue) }
            }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                content()
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Chips(options: List<Pair<String, String>>, selected: (String) -> Boolean, onPick: (String) -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        options.forEach { (v, label) ->
            val on = selected(v)
            Text(label, fontSize = 13.sp, color = if (on) Palette.bg else Palette.text,
                 modifier = Modifier.clip(RoundedCornerShape(10.dp)).background(if (on) Palette.blue else Palette.cardHi)
                     .clickable { onPick(v) }.padding(horizontal = 10.dp, vertical = 6.dp))
        }
    }
}

@Composable
private fun Field(label: String, value: String, hint: String = "", multiline: Boolean = false, onChange: (String) -> Unit) {
    Column {
        Text(label, color = Palette.dim, fontSize = 13.sp)
        OutlinedTextField(value, onChange, singleLine = !multiline, minLines = if (multiline) 3 else 1,
                          placeholder = { if (hint.isNotEmpty()) Text(hint, color = Palette.faint, fontSize = 13.sp) },
                          modifier = Modifier.fillMaxWidth())
    }
}

@Composable
private fun ToggleRow(label: String, on: Boolean, onChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = Palette.text, modifier = Modifier.weight(1f))
        Switch(on, onChange)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PickerSheet(onClose: () -> Unit, onPick: (Preset) -> Unit) {
    var query by remember { mutableStateOf("") }
    var cat by remember { mutableStateOf<Category?>(null) }
    SheetFrame(t("Add a widget"), onClose, wide = true) {
        OutlinedTextField(query, { query = it }, singleLine = true, placeholder = { Text(t("Search %d widgets", Catalog.presets.size)) },
                          modifier = Modifier.fillMaxWidth())
        Chips(listOf("" to t("All")) + Category.entries.map { it.name to t(it.title) }, { (cat?.name ?: "") == it }) { v ->
            cat = Category.entries.firstOrNull { it.name == v }
        }
        val list = Catalog.presets.filter { (cat == null || it.spec.category == cat) &&
            (query.isBlank() || t(it.title).contains(query, true) || it.spec.type.contains(query, true)) }
        Category.entries.forEach { c ->
            val inCat = list.filter { it.spec.category == c }
            if (inCat.isEmpty()) return@forEach
            Text(t(c.title), color = Palette.dim, fontWeight = FontWeight.Medium)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                inCat.forEach { p ->
                    Column(Modifier.width(150.dp).clip(RoundedCornerShape(12.dp)).background(Palette.cardHi)
                        .clickable { onPick(p) }.padding(10.dp)) {
                        Text(t(p.title), color = Palette.text, fontSize = 14.sp, maxLines = 2)
                        Text("${p.w}×${p.h}" + (p.spec.about.takeIf { it.isNotEmpty() }?.let { " · " + t(it) } ?: ""),
                             color = Palette.faint, fontSize = 11.sp, maxLines = 2)
                    }
                }
            }
        }
    }
}

@Composable
private fun OptionsSheet(state: AppState, layout: Layout, c: Cell, onClose: () -> Unit, onAddCard: () -> Unit,
                         update: ((Cell) -> Cell) -> Unit) {
    val spec = Catalog.spec(c.type)
    val deck by state.deck.collectAsState()
    SheetFrame(t(spec?.title ?: c.type), onClose) {
        spec?.about?.takeIf { it.isNotEmpty() }?.let { Text(t(it), color = Palette.dim, fontSize = 13.sp) }
        fun set(k: String, v: String) = update { it.copy(opts = if (v.isEmpty()) it.opts - k else it.opts + (k to v)) }
        for (o in spec?.opts.orEmpty()) {
            val v = c.opts[o.key].orEmpty()
            when (o) {
                is Opt.Text -> Field(t(o.label), v, t(o.hint), o.multiline) { set(o.key, it) }
                is Opt.Number -> Column {
                    Text(t(o.label) + ": " + (v.toIntOrNull() ?: o.default), color = Palette.dim, fontSize = 13.sp)
                    Slider((v.toIntOrNull() ?: o.default).toFloat(), { set(o.key, it.roundToInt().toString()) },
                           valueRange = o.min.toFloat()..o.max.toFloat())
                }
                is Opt.Toggle -> ToggleRow(t(o.label), if (v.isEmpty()) o.default else v == "1") { set(o.key, if (it) "1" else "0") }
                is Opt.Choice -> Column {
                    Text(t(o.label), color = Palette.dim, fontSize = 13.sp)
                    Chips(o.choices.map { it.first to t(it.second) }, { it == v || (v.isEmpty() && it == o.choices.first().first) }) { set(o.key, it) }
                }
                is Opt.Key -> Column {
                    Text(t(o.label), color = Palette.dim, fontSize = 13.sp)
                    val keys = deck.filter { !o.shellOnly || it.kind == "shell" }
                    if (keys.isEmpty()) Text(t("Add keys in the Mac's Control Deck settings."), color = Palette.faint, fontSize = 13.sp)
                    Chips(keys.map { it.id to it.label }, { it == v }) { set(o.key, it) }
                }
                is Opt.Keys -> Column {
                    Text(t(o.label), color = Palette.dim, fontSize = 13.sp)
                    val chosen = v.split(",").filter { it.isNotBlank() }
                    Chips(deck.map { it.id to it.label }, { it in chosen }) { id ->
                        set(o.key, (if (id in chosen) chosen - id else chosen + id).joinToString(","))
                    }
                }
                is Opt.PageRef -> Column {
                    Text(t(o.label), color = Palette.dim, fontSize = 13.sp)
                    Chips(layout.pages.map { it.id to it.name }, { it == v }) { set(o.key, it) }
                }
            }
        }
        if (c.type == "stack") {
            Text(t("Cards"), color = Palette.text, fontWeight = FontWeight.Medium)
            c.children.orEmpty().forEachIndexed { i, k ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("${i + 1}. " + t(Catalog.title(k.type)), color = Palette.text, modifier = Modifier.weight(1f))
                    GlyphButton("up", Palette.dim, 18.dp) {
                        update { st -> st.copy(children = st.children.orEmpty().toMutableList().also { l -> if (i > 0) l.add(i - 1, l.removeAt(i)) }) }
                    }
                    Text(if (k.opts["off"] == "1") t("Off") else t("On"), color = Palette.dim, modifier = Modifier.clickable {
                        update { st -> st.copy(children = st.children.orEmpty().map { if (it.id == k.id) it.copy(opts = it.opts + ("off" to if (k.opts["off"] == "1") "0" else "1")) else it }) }
                    }.padding(6.dp))
                    GlyphButton("close", Palette.red, 18.dp) {
                        update { st -> st.copy(children = st.children.orEmpty().filter { it.id != k.id }) }
                    }
                }
            }
            if (c.children.orEmpty().size < 12) TextButton(onClick = onAddCard) { Text("+ " + t("Add a card"), color = Palette.blue) }
            Text(t("A card's own options: add it as a widget first, set it up, then copy its settings here."),
                 color = Palette.faint, fontSize = 12.sp)
        }
        if (spec?.opts.isNullOrEmpty() && c.type != "stack") Text(t("This widget has no options."), color = Palette.faint)
    }
}

@Composable
private fun StyleSheet(level: String, current: Map<String, String>, onClose: () -> Unit, onChange: (Map<String, String>) -> Unit) {
    var s by remember { mutableStateOf(current) }
    fun set(k: String, v: String?) { s = if (v.isNullOrEmpty()) s - k else s + (k to v); onChange(s) }
    val title = when (level) { "cell" -> t("Widget style"); "page" -> t("Page style"); else -> t("Appearance") }
    SheetFrame(title, onClose) {
        Text(if (level == "global") t("Applies to every page and widget unless a page or widget sets its own.")
             else t("Only what you set here overrides the levels above."), color = Palette.dim, fontSize = 13.sp)
        Text(t("Preset"), color = Palette.dim, fontSize = 13.sp)
        Chips(Looks.presets.map { it.second["preset"]!! to t(it.first) }, { s["preset"] == it }) { p ->
            s = Looks.presets.first { it.second["preset"] == p }.second
            onChange(s)
        }
        @Composable
        fun slider(label: String, key: String, max: Float, def: Float) = Column {
            val v = s[key]?.toFloatOrNull() ?: def
            Text("${t(label)}: ${v.roundToInt()}", color = Palette.dim, fontSize = 13.sp)
            Slider(v, { set(key, it.roundToInt().toString()) }, valueRange = 0f..max)
        }
        slider("Corner radius", "radius", 40f, 18f)
        slider("Inner padding", "pad", 32f, 12f)
        if (level != "cell") { slider("Widget spacing", "gap", 24f, 8f); slider("Page padding", "pagepad", 32f, 6f) }
        ToggleRow(t("Border"), s["border"] == "1") { set("border", if (it) "1" else "0") }
        ToggleRow(t("Shadow"), s["shadow"] == "1") { set("shadow", if (it) "1" else "0") }
        Text(t("Surface"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("" to t("Default"), "none" to t("None"), "#161A21" to t("Graphite"), "#1B2A3A" to t("Navy"),
                     "#2A1E2E" to t("Plum"), "#1E2B22" to t("Forest"), "#2E261A" to t("Amber"), "#000000" to t("Black")),
              { (s["surface"] ?: "") == it }) { set("surface", it) }
        Text(t("Text size"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("" to "100 %", "0.85" to "85 %", "1.15" to "115 %", "1.3" to "130 %", "1.5" to "150 %"),
              { (s["fontscale"] ?: "") == it }) { set("fontscale", it) }
        Text(t("Accent"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("" to t("Default"), "#7AA2F7" to t("Blue"), "#7BD88F" to t("Green"), "#F2A65A" to t("Orange"),
                     "#C3A6FF" to t("Purple"), "#F07178" to t("Red"), "#6CD4E0" to t("Cyan")), { (s["accent"] ?: "") == it }) { set("accent", it) }
        if (level != "cell") {
            Text(t("Background"), color = Palette.dim, fontSize = 13.sp)
            Chips(listOf("" to t("Theme"), "#000000" to t("Black"), "#0D1015" to t("Night"), "#101826" to t("Deep blue"),
                         "#17120E" to t("Espresso")), { (s["bg"] ?: "") == it }) { set("bg", it) }
        }
        TextButton(onClick = { s = emptyMap(); onChange(s) }) { Text(t("Reset to inherited"), color = Palette.red) }
    }
}

@Composable
private fun PagesSheet(layout: Layout, current: Int, onClose: () -> Unit, onPick: (Int) -> Unit, onAdd: () -> Unit,
                       onChange: (List<Page>, Int) -> Unit) {
    var pages by remember { mutableStateOf(layout.pages) }
    var confirmDelete by remember { mutableStateOf<String?>(null) }
    fun commit(p: List<Page>, idx: Int = current) { pages = p; onChange(p, idx) }
    SheetFrame(t("Pages"), onClose) {
        pages.forEachIndexed { i, p ->
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(if (i == current) Palette.cardHi else Palette.bg)
                .padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                OutlinedTextField(p.name, { n -> commit(pages.map { if (it.id == p.id) it.copy(name = n) else it }) },
                                  singleLine = true, modifier = Modifier.fillMaxWidth())
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(t("Edit"), color = Palette.blue, modifier = Modifier.clickable { onPick(i) })
                    GlyphButton("up", Palette.dim, 18.dp) {
                        if (i > 0) commit(pages.toMutableList().also { it.add(i - 1, it.removeAt(i)) }, i - 1)
                    }
                    GlyphButton("down", Palette.dim, 18.dp) {
                        if (i < pages.lastIndex) commit(pages.toMutableList().also { it.add(i + 1, it.removeAt(i)) }, i + 1)
                    }
                    Text(t("Copy"), color = Palette.dim, modifier = Modifier.clickable {
                        val copy = p.copy(id = p.id + "-" + randomHex(2), name = p.name + " 2",
                                          land = p.land.map { it.copy(id = Grid.newId(it.type)) }).let { c ->
                            c.copy(port = Grid.portraitOf(c.land)) }
                        commit(pages.toMutableList().also { it.add(i + 1, copy) })
                    })
                    val hidden = p.opts?.get("hidden") == "1"
                    Text(if (hidden) t("Hidden") else t("Shown"), color = if (hidden) Palette.amber else Palette.dim,
                         modifier = Modifier.clickable {
                             commit(pages.map { if (it.id == p.id) it.copy(opts = it.opts.orEmpty() + ("hidden" to if (hidden) "0" else "1")) else it })
                         })
                    // Two steps, so a stray touch while scrolling can't delete a page.
                    if (pages.size > 1) {
                        if (confirmDelete == p.id) {
                            Text(t("Delete %s?", p.name), color = Palette.red, fontWeight = FontWeight.SemiBold, modifier = Modifier.clickable {
                                confirmDelete = null
                                commit(pages.filter { it.id != p.id }, (current - if (i <= current) 1 else 0).coerceAtLeast(0))
                            })
                            Text(t("Keep"), color = Palette.dim, modifier = Modifier.clickable { confirmDelete = null })
                        } else {
                            Text(t("Delete"), color = Palette.red, modifier = Modifier.clickable { confirmDelete = p.id })
                        }
                    }
                }
                val stay = p.opts?.get("stay").orEmpty()
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(t("Return home after"), color = Palette.faint, fontSize = 12.sp)
                    Chips(listOf("" to t("Panel default"), "60" to "1 min", "600" to "10 min", "3600" to "1 h", "0" to t("Never")),
                          { it == stay }) { v ->
                        commit(pages.map { if (it.id == p.id) it.copy(opts = if (v.isEmpty()) it.opts.orEmpty() - "stay" else it.opts.orEmpty() + ("stay" to v)) else it })
                    }
                }
            }
        }
        Button(onClick = onAdd, colors = ButtonDefaults.buttonColors(containerColor = Palette.blue)) { Text("+ " + t("Add a page")) }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun TemplateSheet(onClose: () -> Unit, onPick: (Page) -> Unit) {
    SheetFrame(t("Start a page"), onClose, wide = true) {
        Text(t("%d templates — change anything afterwards.", Templates.all.size), color = Palette.dim, fontSize = 13.sp)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Column(Modifier.width(200.dp).clip(RoundedCornerShape(12.dp)).background(Palette.cardHi)
                .clickable { onPick(Page("page-" + randomHex(3), t("New page"), emptyList(), emptyList())) }.padding(12.dp)) {
                Text(t("Blank page"), color = Palette.text, fontWeight = FontWeight.Medium)
                Text(t("Start from scratch"), color = Palette.faint, fontSize = 12.sp)
            }
            Templates.all.forEach { tpl ->
                Column(Modifier.width(200.dp).clip(RoundedCornerShape(12.dp)).background(Palette.cardHi)
                    .clickable { onPick(tpl.page(pageName = t(tpl.name))) }.padding(12.dp)) {
                    Text(t(tpl.name), color = Palette.text, fontWeight = FontWeight.Medium)
                    Text(t(tpl.about), color = Palette.faint, fontSize = 12.sp, maxLines = 2)
                    TemplatePreview(tpl.cells)
                }
            }
        }
    }
}

@Composable
private fun TemplatePreview(cells: List<Cell>) {
    Box(Modifier.padding(top = 6.dp).fillMaxWidth().height(88.dp)) {
        GridBox(cells, Grid.LAND_COLS, Grid.LAND_ROWS, 2.dp, Modifier.fillMaxSize()) { c, _, _ ->
            Box(Modifier.fillMaxSize().clip(RoundedCornerShape(3.dp)).background(Palette.line), contentAlignment = Alignment.Center) {
                if (c.w >= 3) Text(t(Catalog.title(c.type)), color = Palette.dim, fontSize = 8.sp, maxLines = 1)
            }
        }
    }
}

@Composable
private fun PanelSheet(layout: Layout, onClose: () -> Unit, onChange: (Map<String, String>) -> Unit) {
    var s by remember { mutableStateOf(layout.settings.orEmpty()) }
    fun set(k: String, v: String?) { s = if (v.isNullOrEmpty()) s - k else s + (k to v); onChange(s) }
    SheetFrame(t("Panel settings"), onClose) {
        Text(t("Home page"), color = Palette.dim, fontSize = 13.sp)
        Chips(layout.pages.map { it.id to it.name }, { (s["home"] ?: layout.pages.first().id) == it }) { set("home", it) }
        Text(t("Return to the home page when idle"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("60" to "1 min", "" to "5 min", "900" to "15 min", "3600" to "1 h", "0" to t("Never")), { (s["idle"] ?: "") == it }) { set("idle", it) }
        Text(t("Theme"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("" to t("Dark"), "amoled" to t("AMOLED black"), "slate" to t("Slate"), "warm" to t("Warm")), { (s["theme"] ?: "") == it }) { set("theme", it) }
        Text(t("Page navigation"), color = Palette.dim, fontSize = 13.sp)
        ToggleRow(t("Always show the page bar"), s["pagebar"] == "1") { set("pagebar", if (it) "1" else "") }
        ToggleRow(t("Page dots"), s["dots"] != "0") { set("dots", if (it) "" else "0") }
        ToggleRow(t("Volume keys change pages (Android)"), s["volkeys"] != "0") { set("volkeys", if (it) "" else "0") }
        Text(t("Night screen"), color = Palette.dim, fontSize = 13.sp)
        ToggleRow(t("Dim to a clock at night"), s["night"] == "1") { set("night", if (it) "1" else "") }
        if (s["night"] == "1") Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.weight(1f)) { Field(t("From"), s["nightFrom"] ?: "23:00") { set("nightFrom", it) } }
            Box(Modifier.weight(1f)) { Field(t("To"), s["nightTo"] ?: "07:00") { set("nightTo", it) } }
        }
        Text(t("OLED burn-in protection"), color = Palette.dim, fontSize = 13.sp)
        ToggleRow(t("Move the panel a few pixels every 2 minutes"), s["shift"] == "1") { set("shift", if (it) "1" else "") }
        Text(t("Dim after no touch for"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("" to t("Never"), "300" to "5 min", "900" to "15 min", "1800" to "30 min", "3600" to "1 h"), { (s["dim"] ?: "") == it }) { set("dim", it) }
        Text(t("Weather"), color = Palette.dim, fontSize = 13.sp)
        Field(t("City"), s["city"].orEmpty(), t("Empty: from the phone's time zone")) { set("city", it) }
        Chips(listOf("" to "°C", "f" to "°F"), { (s["units"] ?: "") == it }) { set("units", it) }
        Text(t("Clock"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("" to t("12-hour"), "24" to t("24-hour")), { (s["hours"] ?: "") == it }) { set("hours", it) }
        Text(t("Language"), color = Palette.dim, fontSize = 13.sp)
        Chips(listOf("" to t("Phone's language")) + I18n.available, { (s["lang"] ?: "") == it }) { set("lang", it) }
    }
}

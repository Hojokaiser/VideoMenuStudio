package vms

// The page designer. Left: things to drag onto the page. Middle: the page itself. Below: all pages and videos,
// to connect buttons with. Whatever is selected has a small bar of its own.

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:unicode/utf8"
import sdl "vendor:sdl3"

EDGE :: Rect{64, 32, PAGE_W - 128, PAGE_H - 64} // TVs may cut off what lies outside
HEADING :: "-" // stands for the heading where an id is expected
EDIT :: 0x5ED17 // typing into a button or the heading
EDIT_TEXT :: 0x5ED18 // typing into a text element
STRIP :: 134

@(private = "file")
Thing :: struct {id: string, kind: enum {Item, Heading, Button}, r: Rect}

@(private = "file")
ds: struct {
	press:      enum {None, Move, Size, Tile, Card, Link, Text, Other, Draw},
	from, grab: V2, // on the screen, on the page
	moved:      bool,
	was:        Rect,
	was_size:   f32,
	grip:       [2]int,
	what:       string, // tile or card being dragged, or the button a link starts from
	bar:        Rect, // where the small bar was drawn last
	at:         V2, // where the page is
	k:          f32,
	page:       Rect,
	scroll:     f32,
	typing:     string, // text element being edited
	kept:       enum {Nothing, Button, Item}, // copied
	button:     Button,
	item:       Item,
	show:       string, // bring this card into view
	tool:       string, // chosen in the Toolbox, for the next click on the page
}

@(private = "file")
things :: proc(m: ^Menu) -> []Thing { // lowest first
	out := make([dynamic]Thing, context.temp_allocator)
	for q in items_of(m) do append(&out, Thing{q.id, .Item, {q.x, q.y, q.w, q.h}})
	if m.heading != "" {
		w := min(text_width(m.heading, m.heading_size, true) + 30, PAGE_W - 60)
		append(&out, Thing{HEADING, .Heading, {(PAGE_W - w) / 2, m.heading_y - m.heading_size * 0.62, w, m.heading_size * 1.24}})
	}
	for b in m.buttons do append(&out, Thing{b.id, .Button, {b.x, b.y, b.w, b.h}})
	return out[:]
}

@(private = "file")
thing :: proc(m: ^Menu, id: string) -> (Thing, bool) {
	for t in things(m) do if t.id == id do return t, true
	return {}, false
}

@(private = "file")
put_rect :: proc(m: ^Menu, t: Thing, to: Rect, size: f32 = 0) {
	r := Rect{math.round(to.x), math.round(to.y), math.round(to.w), math.round(to.h)}
	switch t.kind {
	case .Heading: m.heading_y = clamp(math.round(r.y + m.heading_size * 0.62), 20, PAGE_H - 20)
	case .Button: if b := button_by_id(m, t.id); b != nil do b.x, b.y, b.w, b.h = r.x, r.y, r.w, r.h
	case .Item: if q, ok := item_by_id(m, t.id); ok {
			q.x, q.y, q.w, q.h = r.x, r.y, r.w, r.h
			if size > 0 do q.size = math.round(size)
			item_put(m, q)
		}
	}
}

@(private = "file")
colour_for :: proc(t: Target) -> Color {
	if !exists(&app.p, t) do return K_BAD
	return K_MENU if t.kind == .Menu else K_TITLE if t.kind == .Title else K_STOP
}

// ---------------------------------------------------------------- adding
@(private = "file")
add_button :: proc(m: ^Menu, label: string, to: Target, at: V2) {
	if len(m.buttons) >= MAX_BUTTONS {
		say(fmt.tprintf("A page can have %d buttons at most.", MAX_BUTTONS))
		return
	}
	w := clamp(text_width(label, 28, true) + 60, 200, 420)
	append(&m.buttons, new_button(strings.clone(label), to, math.round(clamp(at.x - w / 2, 0, PAGE_W - w)), math.round(clamp(at.y - 27, 0, PAGE_H - 54)), math.round(w)))
	app.button = m.buttons[len(m.buttons) - 1].id
}

@(private = "file")
add_item :: proc(m: ^Menu, kind: Item_Kind, at: V2) -> string {
	q := Item{id = new_id(), kind = kind, color = "#ffffff", align = "left", size = 36, opacity = 1, length = 8, w = 340, h = 45}
	switch kind {
	case .Text: q.text = "Your text"
	case .Image: q.w, q.h = 320, 180
	case .Clip: q.w, q.h = 400, 225
	case .Shape: q.w, q.h, q.color, q.opacity, q.radius = 380, 220, "#000000", 0.5, 16
	}
	q.x, q.y = math.round(clamp(at.x - q.w / 2, 0, PAGE_W - q.w)), math.round(clamp(at.y - q.h / 2, 0, PAGE_H - q.h))
	item_put(m, q)
	app.button = q.id
	return q.id
}

@(private = "file")
add_page :: proc(back: ^Menu) -> string { // a new page that leads back here
	p := &app.p
	from := back.id
	at := V2{240, TOP}
	for q in p.menus {
		b := node_box(p, q.id)
		if b.x < at.x + 200 do at.y = max(at.y, b.y + b.h + 40)
	}
	q := new_menu("New page")
	q.bg_color, q.accent, q.fg, q.bg_image = strings.clone(back.bg_color), strings.clone(back.accent), strings.clone(back.fg), strings.clone(back.bg_image)
	append(&q.buttons, new_button("Back", to_menu(from), 40, 490, 200, 48))
	append(&p.menus, q)
	p.pos[q.id] = at
	return q.id
}

@(private = "file")
free_spot :: proc(m: ^Menu) -> V2 { // for something that was not dragged: where it covers no button or text
	for x in ([3]f32{PAGE_W / 2, PAGE_W * 0.18, PAGE_W * 0.82}) do for i in 0 ..= 7 {
		y := PAGE_H / 2 + f32(i) * 32
		free := y + 32 < PAGE_H
		for t in things(m) do if q, item := item_by_id(m, t.id); !item || q.kind == .Text do if t.r.x < x + 130 && t.r.x + t.r.w > x - 130 && t.r.y < y + 32 && t.r.y + t.r.h > y - 32 do free = false
		if free do return {x, y}
	}
	return {PAGE_W / 2, PAGE_H / 2}
}

@(private = "file")
place_tool :: proc(m: ^Menu, tool: string, at: V2, drawn := Rect{}) { // drawn: the box the user drew for it
	ds.tool = ""
	ui.again = true
	is_button := tool == "Button" || strings.has_suffix(tool, " button")
	if is_button && len(m.buttons) >= MAX_BUTTONS {
		add_button(m, "", {}, at)
		return
	}
	if tool == "Background" {
		backgrounds_open(m.id, false)
		return
	}
	remember()
	size := V2{}
	id := ""
	p := &app.p
	movie := flow_of(p, m.id)
	if movie == "" && len(p.titles) == 1 do movie = p.titles[0].id
	switch tool {
	case "Button", "Picture button":
		add_button(m, "New button", {}, at)
		if tool == "Picture button" do size = {220, 158}
	case "Play button": add_button(m, "Play", to_title(movie) if movie != "" else {}, at)
	case "Scenes button":
		to := Target{}
		if movie != "" do for q in p.menus do if to.kind == .None && q.id != m.id && flow_of(p, q.id) == movie do for b in q.buttons do if b.thumb != "" do to = to_menu(q.id)
		add_button(m, "Scenes", to, at)
	case "Main menu button": add_button(m, "Main menu", p.first if p.first.kind == .Menu && p.first.id != m.id else {}, at)
	case "Quit button": add_button(m, "Quit", STOP, at)
	case "Text", "Title text", "Subtitle text", "Paragraph":
		id = add_item(m, .Text, at)
		if tool != "Text" do if q, ok := item_by_id(m, id); ok {
			switch tool {
			case "Title text": q.text, q.size, q.bold, q.w = "Title", 64, true, 620
			case "Subtitle text": q.text, q.size, q.w, q.color = "Subtitle", 30, 520, "#c8ccd4"
			case: q.text, q.size, q.w = "Write a few lines here.", 22, 460
			}
			item_put(m, q)
			size = {q.w, 0}
		}
	case "Image": id = add_item(m, .Image, at)
	case "Clip": id = add_item(m, .Clip, at)
	case "Heading":
		if m.heading == "" do m.heading = strings.clone(m.name)
		app.button = HEADING
	case: // shapes
		id = add_item(m, .Shape, at)
		if q, ok := item_by_id(m, id); ok {
			switch tool {
			case "Shape": q.radius = 0
			case "Circle": size, q.radius, q.color, q.opacity = {180, 180}, 90, "#ffb347", 1
			case "Line": size, q.radius, q.color, q.opacity = {420, 4}, 2, "#ffffff", 0.8
			case "Dark band": q.radius = 0
			}
			item_put(m, q)
		}
		item_layer(m, id, false) // behind the texts, that is what it is for
	}
	t, ok := thing(m, app.button)
	if ok && t.kind != .Heading {
		r := t.r
		if size.x > 0 do r = {at.x - size.x / 2, at.y - (size.y if size.y > 0 else r.h) / 2, size.x, size.y if size.y > 0 else r.h}
		if drawn.w > 12 && (drawn.h > 8 || tool == "Line") {
			r = {drawn.x, drawn.y, drawn.w, drawn.h if tool != "Line" else 4}
			if is_button do r.w, r.h = max(r.w, 60), max(r.h, 30)
			if tool == "Circle" do r.w, r.h = min(r.w, r.h), min(r.w, r.h)
		}
		if tool == "Dark band" do r = {0, clamp(r.y, 0, PAGE_H - r.h), PAGE_W, r.h}
		r.x, r.y = clamp(r.x, 0, PAGE_W - r.w), clamp(r.y, 0, PAGE_H - r.h)
		put_rect(m, t, r)
		if tool == "Circle" do if q, found := item_by_id(m, t.id); found {
			q.radius = min(min(q.w, q.h) / 2, 144)
			item_put(m, q)
		}
	}
	b := button_by_id(m, app.button)
	switch {
	case id != "" && (tool == "Image" || tool == "Clip"): item_ask_(id, tool == "Clip")
	case tool == "Picture button" && b != nil: item_ask_(b.id, false)
	case id != "" && (tool == "Text" || tool == "Title text" || tool == "Subtitle text" || tool == "Paragraph"): type_into(m, id)
	case b != nil && b.target.kind == .None: say("Now drag its red dot to a page or video below. Double-click it to change its text.")
	}
}
@(private = "file")
item_ask_ :: proc(id: string, clip: bool) {if !script.on do item_ask(id, clip)}

@(private = "file")
type_into :: proc(m: ^Menu, id: string) {
	s := item_text(m, id)
	if s == nil do return
	edit_begin(EDIT_TEXT, s, {})
	edit_several()
	ds.typing = id
	ui.again = true
}

// A file from the desktop. False if this page has no use for it.
design_drop :: proc(path: string, at: V2) -> bool {
	m := menu_by_id(&app.p, app.sel)
	if app.page != .Design || test.on || export_shown() || templates_shown() || dvd_shown() || m == nil || !inside(ds.page, at) || (!is_image(path) && !is_clip(path)) do return false
	q := (at - ds.at) / ds.k
	#reverse for t in things(m) do if inside(t.r, q) {
		if i, ok := item_by_id(m, t.id); ok && i.path == "" && (i.kind == .Image || i.kind == .Clip) { // it was waiting for a file
			item_file(m, t.id, path)
			app.button = t.id
			return true
		}
	}
	steps := len(app.undo)
	remember()
	id := add_item(m, .Image if is_image(path) else .Clip, q)
	item_file(m, id, path)
	if len(app.undo) > steps + 1 do delete(pop(&app.undo)) // one step, not two
	if i, _ := item_by_id(m, id); i.path == "" {
		item_remove(m, id)
		app.button = ""
	}
	return true
}

// ---------------------------------------------------------------- the page
design_page :: proc(area: Rect) {
	box(area, BG)
	p := &app.p
	m := menu_by_id(p, app.sel)
	if m == nil && len(p.menus) > 0 {
		select(p.menus[0].id)
		m = &p.menus[0]
	}
	if m == nil {
		text("Add a video first, then its menu appears here.", {area.x + area.w / 2, area.y + area.h / 2}, 16, SOFT, align = .Centre)
		return
	}
	items_poll()
	if ds.typing != "" && ui.focus != EDIT_TEXT { // done: the box becomes as high as its lines
		if q, ok := item_by_id(m, ds.typing); ok {
			item_put(m, q)
			q, _ = item_by_id(m, ds.typing)
			if q.y + q.h > PAGE_H { // it grew over the edge
				q.y = max(0, PAGE_H - q.h)
				item_put(m, q)
			}
		}
		ds.typing = ""
	}

	// tools
	left := toolbox_width()
	x, y := area.x + left + 12, area.y + 8
	tool :: proc(x: ^f32, y: f32, name, label: string, w: f32, on := false, tip := "", enabled := true) -> bool {
		hit := button(name, label, {x^, y, w, 30}, on, enabled, tip = tip)
		x^ += w + 6
		return hit
	}
	if tool(&x, y, "d.grid", "Grid", 54, design.grid, "Show the grid") do design.grid = !design.grid
	if tool(&x, y, "d.step", fmt.tprintf("%d px", int(design.step)), 56, false, "Size of the grid") do design.step = 8 if design.step == 64 else design.step * 2
	if tool(&x, y, "d.snap", "Snap", 54, design.snap, "Snap to the grid and to other things. Hold Shift to move freely") do design.snap = !design.snap
	t, chosen := thing(m, app.button)
	if tool(&x, y, "d.cx", "Centre ↔", 82, enabled = chosen && t.kind != .Heading) {remember();put_rect(m, t, {(PAGE_W - t.r.w) / 2, t.r.y, t.r.w, t.r.h})}
	if tool(&x, y, "d.cy", "Centre ↕", 82, enabled = chosen && t.kind != .Heading) {remember();put_rect(m, t, {t.r.x, (PAGE_H - t.r.h) / 2, t.r.w, t.r.h})}
	if tool(&x, y, "d.space", "Space evenly", 100, enabled = len(m.buttons) > 2, tip = "Same gap between all buttons, top to bottom") do space_evenly(m)
	playing, spot := play_time(m) >= 0, Rect{x, y, 70, 30}
	if tool(&x, y, "d.play", "■ Stop" if playing else "▶ Play", 70, playing, "Shows this page with its animations") {
		if playing do play_end()
		else do play_start(m.id, false)
	} else if playing && ui.pressed && !over(spot) do play_end() // a click anywhere goes back to work
	if tool(&x, y, "d.test", "Test", 54, tip = "Try the menus from this page, like a viewer") do test_start(to_menu(m.id))

	stage := Rect{area.x + left, area.y + 44, area.w - left, area.h - 44 - STRIP}
	at, k := page_view(stage)
	page := Rect{at.x, at.y, PAGE_W * k, PAGE_H * k}
	ds.at, ds.k, ds.page = at, k, page
	mouse := (ui.mouse - at) / k
	free := over(stage) && !inside(ds.bar, ui.mouse)
	typing := ui.focus == EDIT || ui.focus == EDIT_TEXT

	// what is under the pointer
	all := things(m)
	hit: Thing
	for q in all do if inside(q.r, mouse) do hit = q
	if chosen && t.kind == .Item && inside(t.r, mouse) && hit.kind == .Item do hit = t // keep hold of what is selected
	dot :: proc(b: Button, at: V2, k: f32) -> V2 {return at + V2{b.x + b.w, b.y + b.h / 2} * k + {15, 0}}
	link := ""
	for b in m.buttons do if d := ui.mouse - dot(b, at, k); d.x * d.x + d.y * d.y < 150 do link = b.id
	grip: [2]int
	if chosen && t.kind != .Heading && link == "" do for gx in -1 ..= 1 do for gy in -1 ..= 1 {
		if gx == 0 && gy == 0 || is_text(m, t) && gx == 0 do continue
		c := V2{t.r.x + t.r.w * f32(gx + 1) / 2, t.r.y + t.r.h * f32(gy + 1) / 2} * k + at
		if abs(ui.mouse.x - c.x) < 8 && abs(ui.mouse.y - c.y) < 8 do grip = {gx, gy}
	}
	if ds.tool != "" do hit, link, grip = {}, "", {}
	if free && ds.tool != "" && !typing do ui.cursor = .CROSSHAIR
	else if free && !typing {
		ui.cursor = .CROSSHAIR if link != "" else .MOVE if hit.id != "" else .DEFAULT
		if grip != {} do ui.cursor = .EW_RESIZE if grip.y == 0 else .NS_RESIZE if grip.x == 0 else .NWSE_RESIZE if grip.x == grip.y else .NESW_RESIZE
	}

	// ---------------- mouse
	if ui.pressed && free && !(typing && inside(ui.field, ui.mouse)) {
		ds.from, ds.grab, ds.moved = ui.mouse, mouse, false
		switch {
		case ds.tool != "": ds.press, ds.what = .Draw, ds.tool
		case link != "":
			ds.press, ds.what = .Link, link
			app.button = link
		case grip != {}:
			ds.press, ds.grip, ds.was = .Size, grip, t.r
			if q, ok := item_by_id(m, t.id); ok do ds.was_size = q.size
		case hit.id != "":
			app.button = strings.clone(hit.id)
			t, chosen = hit, true
			ds.press, ds.was = .Move, hit.r
			if ui.double {
				ds.press = .None
				b := button_by_id(m, hit.id)
				q, _ := item_by_id(m, hit.id)
				switch {
				case hit.kind == .Heading: edit_begin(EDIT, &m.heading, {})
				case b != nil: edit_begin(EDIT, &b.label, {})
				case q.kind == .Text: type_into(m, hit.id)
				case q.kind == .Image || q.kind == .Clip: item_ask_(q.id, q.kind == .Clip)
				}
				ui.again = true
			}
		case:
			app.button = ""
			t, chosen = {}, false
			ds.press = .Other
		}
		typing = ui.focus == EDIT || ui.focus == EDIT_TEXT
	}
	if ds.press != .None && ui.down && !ds.moved && abs(ui.mouse.x - ds.from.x) + abs(ui.mouse.y - ds.from.y) > 5 {
		ds.moved = true
		if ds.press == .Move || ds.press == .Size do remember()
	}
	clear(&design.lines)
	if ds.moved && ui.down && chosen {
		d := mouse - ds.grab
		snap := design.snap && !ui.shift
		if ds.press == .Move {
			r := ds.was
			to := V2{r.x, r.y} + d
			if t.kind == .Heading do to = {r.x, snap_to(to.y, 8) if snap else to.y}
			else if snap do to = snapped(m, t.id, r, to, 7 / k)
			put_rect(m, t, {clamp(to.x, 0, PAGE_W - r.w), clamp(to.y, 0, PAGE_H - r.h), r.w, r.h})
		} else if ds.press == .Size do resize(m, t, d, snap)
		t, chosen = thing(m, app.button)
	}

	strip_page, dropped := strip(m, {area.x, area.y + area.h - STRIP, area.w, STRIP})
	if name, twice := toolbox({area.x, area.y, left, area.h - STRIP}, ds.what if ds.press == .Tile && ds.moved else ds.tool, ds.press != .None); name != "" {
		ds.press, ds.what, ds.from, ds.moved = .Tile, name, ui.mouse, false
		if name == "Pointer" do ds.press, ds.tool = .None, ""
		else if twice {
			ds.press = .None
			place_tool(m, name, free_spot(m))
			return
		}
		ui.again = true
	}
	m = menu_by_id(p, app.sel) // the list of pages may have grown
	if m == nil do return
	on_page := inside(page, ui.mouse)
	if ui.right && ui.list == 0 && ds.press == .None { // right click: the page's own menu, also on the cards below
		id := m.id if on_page else dropped
		if menu_by_id(p, id) != nil {
			page_menu(id)
			return
		}
	}
	if ui.released && ds.press != .None {
		press, what := ds.press, ds.what
		ds.press = .None
		ui.again = true
		#partial switch press {
		case .Tile: if on_page do place_tool(m, what, mouse)
			else if !ds.moved {
				if what == "Background" || what == "Heading" do place_tool(m, what, {})
				else do ds.tool = "" if ds.tool == what else what
			}
		case .Draw:
			lo, hi := drawn_box(mouse)
			if ds.moved do place_tool(m, what, (lo + hi) / 2, {lo.x, lo.y, hi.x - lo.x, hi.y - lo.y})
			else if on_page do place_tool(m, what, mouse)
		case .Card:
			if !ds.moved {
				if menu_by_id(p, what) != nil {
					select(what)
					return
				}
				say("Drag this card onto the page to make a button for it.")
			} else if on_page {
				remember()
				id := m.id
				to := target_for(m, what)
				m = menu_by_id(p, id)
				add_button(m, describe(p, to) if to.kind != .Stop else "Quit", to, mouse)
			}
		case .Link: if ds.moved {
				if dropped != "" {
					remember()
					id := m.id
					to := target_for(m, dropped)
					m = menu_by_id(p, id)
					if b := button_by_id(m, what); b != nil {
						b.target = to
						say(fmt.tprintf("“%s” goes to %s now.", b.label, describe(p, to)))
					}
				} else do say("Let go of it on a page or video below.")
			}
		}
		t, chosen = thing(m, app.button)
	}
	if ds.tool != "" && ui.focus == 0 && key(sdl.K_ESCAPE) do ds.tool = ""
	else if ui.focus == 0 && ui.list == 0 && !backgrounds_shown() && keys(m, t, chosen) do t, chosen = thing(m, app.button)

	// ---------------- drawing
	shade(page, 0)
	v := push_view(page, at, k)
	hide := "" if !typing else HEADING if ui.text == &m.heading else app.button
	b := button_by_id(m, app.button)
	menu_draw(m, b.id if b != nil else m.buttons[0].id if len(m.buttons) > 0 else "", hide)
	if play_time(m) < 0 do for q in m.buttons do if c, _ := q.raw["clear"].(json.Boolean); bool(c) { // so that they can be found
		frame({q.x, q.y, q.w, q.h}, {0, 0, 0, 0.6}, 3, 6)
		frame({q.x, q.y, q.w, q.h}, {1, 1, 1, 0.8}, 1, 6)
	}
	if design.grid && !playing {
		for g := design.step; g < PAGE_W; g += design.step do line({g, 0}, {g, PAGE_H}, {1, 1, 1, 0.10}, 1 / k)
		for g := design.step; g < PAGE_H; g += design.step do line({0, g}, {PAGE_W, g}, {1, 1, 1, 0.10}, 1 / k)
		frame(EDGE, {1, 1, 1, 0.25}, 1 / k)
	}
	if len(all) == 0 do text("Drag something from the Toolbox onto this page", {PAGE_W / 2, PAGE_H / 2}, 26, {1, 1, 1, 0.7}, align = .Centre)
	for l in design.lines {
		if l >= 10000 do line({0, l - 10000}, {PAGE_W, l - 10000}, hex(0xff4fa3), 1.5 / k)
		else do line({l, 0}, {l, PAGE_H}, hex(0xff4fa3), 1.5 / k)
	}
	if ui.focus == EDIT_TEXT do if q, ok := item_by_id(m, ds.typing); ok do typing_draw(q, mouse)
	pop_view(v)
	if free && !playing && hit.id != "" && hit.id != app.button && ds.press == .None do frame(on_screen(hit.r), fade(ACCENT, 0.9), 1.5)
	if chosen && ui.focus != EDIT && ui.focus != EDIT_TEXT && !playing {
		s := on_screen(t.r)
		frame(s, ACCENT, 2)
		if t.kind != .Heading && ui.focus == 0 do for gx in -1 ..= 1 do for gy in -1 ..= 1 {
			if gx == 0 && gy == 0 || is_text(m, t) && gx == 0 do continue
			c := V2{s.x + s.w * f32(gx + 1) / 2, s.y + s.h * f32(gy + 1) / 2}
			circle(c, 6, ACCENT)
			circle(c, 4.5, FG)
		}
	}
	if !playing do for q in m.buttons { // where they go
		c := dot(q, at, k)
		mine := q.id == app.button || q.id == link
		if mine && ds.press != .Link do for card in strip_page do if card.id == node_of(q.target) && exists(p, q.target) do curve(c, {card.r.x + card.r.w / 2, card.r.y}, colour_for(q.target))
		circle(c, 9 if mine else 7, FG)
		circle(c, 7 if mine else 5.5, colour_for(q.target))
		if q.id == link && ds.press == .None do ui.tip = fmt.tprintf("Goes to %s. Drag to change it", describe(p, q.target)) if exists(p, q.target) else "Goes nowhere yet. Drag this to a page or video below"
	}
	if ui.focus == EDIT {
		e := Rect{at.x + 60 * k, at.y + (m.heading_y - 40) * k, (PAGE_W - 120) * k, 80 * k}
		size := m.heading_size * k
		if hide != HEADING && b != nil {
			e = on_screen({b.x, b.y, b.w, b.h})
			size = min(b.size * k, e.h * 0.7)
			if b.thumb != "" {
				cap := max(28, min(34, b.h / 3) * k)
				e.y += e.h - cap
				e.h = cap
				size = 20 * k
			}
		}
		ui.field = e
		box(e, DARK, 8)
		frame(e, ACCENT, 2, 8)
		edit_draw(e, size, FG, true, true)
	}
	ds.bar = {}
	if chosen && !playing && ui.focus != EDIT && (ds.press == .None || !ds.moved) do bar(m, t, stage)
	if ds.moved && ds.press == .Draw {
		lo, hi := drawn_box(mouse)
		q := on_screen({lo.x, lo.y, hi.x - lo.x, hi.y - lo.y})
		box(q, fade(ACCENT, 0.2))
		frame(q, ACCENT, 1.5)
		text(fmt.tprintf("%d × %d", int(hi.x - lo.x), int(hi.y - lo.y)), {q.x + q.w / 2, q.y + q.h + 12}, 12.5, FG, align = .Centre)
	}
	if ds.moved && ds.press == .Link do if q := button_by_id(m, ds.what); q != nil do curve(dot(q^, at, k), ui.mouse, FG)
	if ds.moved && (ds.press == .Tile || ds.press == .Card) {
		label := ds.what
		if ds.press == .Card do label = "New page" if ds.what == "new" else "Quit" if ds.what == "stop" else describe(p, to_menu(ds.what)) if menu_by_id(p, ds.what) != nil else describe(p, to_title(ds.what))
		g := Rect{ui.mouse.x - 80, ui.mouse.y - 22, 160, 44}
		shade(g, 10)
		box(g, fade(ACCENT, 0.9 if on_page else 0.5), 10)
		text(label, {ui.mouse.x, ui.mouse.y}, 15, FG, true, 144, .Centre)
		ui.cursor = .MOVE
	}
}

@(private = "file")
drawn_box :: proc(mouse: V2) -> (lo, hi: V2) { // what is being drawn with a tool, on the page
	at :: proc(v: V2) -> V2 {
		v := v
		if design.snap && !ui.shift do v = {snap_to(v.x, design.step / 2), snap_to(v.y, design.step / 2)}
		return {clamp(v.x, 0, PAGE_W), clamp(v.y, 0, PAGE_H)}
	}
	a, b := at(ds.grab), at(mouse)
	return {min(a.x, b.x), min(a.y, b.y)}, {max(a.x, b.x), max(a.y, b.y)}
}

@(private = "file")
on_screen :: proc(r: Rect) -> Rect {return {ds.at.x + r.x * ds.k, ds.at.y + r.y * ds.k, r.w * ds.k, r.h * ds.k}}

@(private = "file")
is_text :: proc(m: ^Menu, t: Thing) -> bool {
	q, ok := item_by_id(m, t.id)
	return ok && q.kind == .Text
}

@(private = "file")
target_for :: proc(m: ^Menu, card: string) -> Target {
	switch {
	case card == "stop": return STOP
	case card == "new":
		id := add_page(m)
		ds.show = id
		say("A new page was made. Click it below to design it.")
		return to_menu(id)
	case menu_by_id(&app.p, card) != nil: return to_menu(strings.clone(card))
	}
	return to_title(strings.clone(card))
}

@(private = "file")
curve :: proc(a, b: V2, c: Color) {
	h := max(40, abs(b.y - a.y) * 0.5)
	pts: [33]V2 = ---
	for &q, i in pts {
		t := f32(i) / 32
		u := 1 - t
		q = screen(a * (u * u * u) + (a + {h * 0.7, 0}) * (3 * u * u * t) + (b - {0, h}) * (3 * u * t * t) + b * (t * t * t))
	}
	stroke(pts[:], {0, 0, 0, 0.35}, 6 * gr.k)
	stroke(pts[:], c, 3 * gr.k)
}

@(private = "file")
resize :: proc(m: ^Menu, t: Thing, d: V2, snap: bool) {
	r, g := ds.was, ds.grip
	lo, hi := V2{r.x, r.y}, V2{r.x + r.w, r.y + r.h}
	least := V2{min(40, r.w), min(24, r.h)}
	edge :: proc(v, low, high: f32, snap: bool) -> f32 {
		v := snap_to(v, design.step / 2) if snap else v
		return clamp(v, low, high)
	}
	if g.x < 0 do lo.x = edge(lo.x + d.x, 0, hi.x - least.x, snap)
	if g.x > 0 do hi.x = edge(hi.x + d.x, lo.x + least.x, PAGE_W, snap)
	if g.y < 0 do lo.y = edge(lo.y + d.y, 0, hi.y - least.y, snap)
	if g.y > 0 do hi.y = edge(hi.y + d.y, lo.y + least.y, PAGE_H, snap)
	q, item := item_by_id(m, t.id)
	size: f32
	if item && g.x != 0 && g.y != 0 && (q.kind == .Text || ((q.kind == .Image || q.kind == .Clip) && !ui.shift)) { // corners keep the proportions
		k := (hi.x - lo.x) / r.w
		k = min(k, (r.y + r.h) / r.h if g.y < 0 else (PAGE_H - r.y) / r.h)
		if q.kind == .Text {
			k = clamp(k, 10 / ds.was_size, 200 / ds.was_size)
			size = ds.was_size * k
		}
		w, h := r.w * k, r.h * k
		if g.x < 0 do lo.x = hi.x - w
		else do hi.x = lo.x + w
		if g.y < 0 {
			hi.y = r.y + r.h
			lo.y = hi.y - h
		} else {
			lo.y = r.y
			hi.y = lo.y + h
		}
	}
	put_rect(m, t, {lo.x, lo.y, hi.x - lo.x, hi.y - lo.y}, size)
}

// Copy, paste, delete and small steps with the arrow keys. True if something changed.
@(private = "file")
keys :: proc(m: ^Menu, t: Thing, chosen: bool) -> bool {
	if ui.ctrl {
		if chosen && (key(sdl.K_C) || key(sdl.K_X)) do copy_thing(m, t)
		if chosen && key(sdl.K_X) {
			remember()
			remove(m, t)
			return true
		}
		if key(sdl.K_V) && ds.kept != .Nothing {
			paste(m)
			return true
		}
		if chosen && key(sdl.K_D) {
			copy_thing(m, t)
			paste(m)
			return true
		}
		return false
	}
	if !chosen do return false
	if key(sdl.K_ESCAPE) {
		app.button = ""
		return true
	}
	if key(sdl.K_DELETE) || key(sdl.K_BACKSPACE) { // buttons may be gone already, the window does that
		remember()
		remove(m, t)
		return true
	}
	d := V2{f32(int(key(sdl.K_RIGHT)) - int(key(sdl.K_LEFT))), f32(int(key(sdl.K_DOWN)) - int(key(sdl.K_UP)))}
	if d == {} do return false
	@(static) last: struct {thing: u64, steps: int, at: u64} // a held key is one step for undo
	if last.thing != id_of(t.id) || last.steps != len(app.undo) || sdl.GetTicks() - last.at > 1000 do remember()
	last = {id_of(t.id), len(app.undo), sdl.GetTicks()}
	d *= 8 if ui.shift else 1
	put_rect(m, t, {clamp(t.r.x + d.x, 0, PAGE_W - t.r.w), clamp(t.r.y + d.y, 0, PAGE_H - t.r.h), t.r.w, t.r.h})
	return true
}

// Undo gives back the memory of old projects, so what was copied needs its own texts.
@(private = "file")
kept_copy :: proc(o: json.Object) -> json.Object {
	copy, _ := json.clone_value(o).(json.Object)
	return copy
}
@(private = "file")
copy_thing :: proc(m: ^Menu, t: Thing) {
	if b := button_by_id(m, t.id); b != nil {
		ds.kept, ds.button = .Button, b^
		ds.button.raw = kept_copy(b.raw)
		ds.button.label, ds.button.thumb, ds.button.target.id = strings.clone(b.label), strings.clone(b.thumb), strings.clone(b.target.id)
	} else if q, ok := item_by_id(m, t.id); ok {
		ds.kept, ds.item = .Item, q
		ds.item.raw = kept_copy(q.raw)
		ds.item.text, ds.item.path, ds.item.color, ds.item.align = strings.clone(q.text), strings.clone(q.path), strings.clone(q.color), strings.clone(q.align)
	}
}
@(private = "file")
paste :: proc(m: ^Menu) { // a little beside the original
	beside :: proc(x, y: ^f32, w, h: f32) {
		x^ = x^ + 24 if x^ + w + 24 <= PAGE_W else max(0, x^ - 24)
		y^ = y^ + 24 if y^ + h + 24 <= PAGE_H else max(0, y^ - 24)
	}
	if ds.kept == .Button {
		if len(m.buttons) >= MAX_BUTTONS {
			say(fmt.tprintf("A page can have %d buttons at most.", MAX_BUTTONS))
			return
		}
		remember()
		b := &ds.button
		beside(&b.x, &b.y, b.w, b.h)
		q := b^
		q.id, q.label, q.raw = new_id(), strings.clone(b.label), kept_copy(b.raw)
		append(&m.buttons, q)
		app.button = q.id
	} else {
		remember()
		q := &ds.item
		beside(&q.x, &q.y, q.w, q.h)
		i := q^
		i.id = new_id()
		item_put(m, i)
		app.button = i.id
	}
}
@(private = "file")
remove :: proc(m: ^Menu, t: Thing) {
	switch t.kind {
	case .Heading: m.heading = ""
	case .Item: item_remove(m, t.id)
	case .Button: for b, i in m.buttons do if b.id == t.id {
				ordered_remove(&m.buttons, i)
				break
			}
	}
	app.button = ""
}

// ---------------------------------------------------------------- the small bar at what is selected
@(private = "file")
bar :: proc(m: ^Menu, t: Thing, stage: Rect) {
	b := button_by_id(m, t.id)
	q, _ := item_by_id(m, t.id)
	item := t.kind == .Item
	width: f32
	switch {
	case b != nil: width = 200 + 2 * 38 + 76 + 58 + 66 + 5 * 6
	case !item: width = 2 * 38 + 66 + 2 * 6
	case q.kind == .Text: width = 6 * 38 + 6 * 30 + 58 + 66 + 8 * 6
	case q.kind == .Shape: width = 6 * 30 + 2 * 38 + 62 + 62 + 58 + 66 + 6 * 6
	case: width = 78 + 80 + 62 + 62 + 58 + 66 + 5 * 6 + (100 if q.kind == .Image else 0)
	}
	r := Rect{0, 0, width + 16, 42}
	s := on_screen(t.r)
	r.x = clamp(s.x + s.w / 2 - r.w / 2, stage.x + 6, max(stage.x + 6, stage.x + stage.w - r.w - 6))
	r.y = s.y - r.h - 12
	if r.y < stage.y + 2 do r.y = min(s.y + s.h + 12, stage.y + stage.h - r.h - 4)
	ds.bar = r
	shade(r, 9)
	box(r, PANEL, 9)
	frame(r, LINE, 1, 9)
	x := r.x + 8
	tool :: proc(x: ^f32, y: f32, name, label: string, w: f32, tip := "", on := false, danger := false) -> bool {
		hit := button(name, label, {x^, y + 6, w, 30}, on, danger = danger, tip = tip)
		x^ += w + 6
		return hit
	}
	colours :: proc(x: ^f32, y: f32, q: ^Item, list: []u32) -> bool {
		c := q.color
		swatches("bar.c", &c, {x^, y + 9, 180, 24}, list)
		x^ += 186
		if c == q.color do return false
		q.color = c
		return true
	}
	changed := false
	if b != nil {
		if to, ok := choose_target("bar.to", b.target, {x, r.y + 6, 200, 30}); ok {
			remember()
			b.target = to
		}
		if over({x, r.y + 6, 200, 30}) do ui.tip = "Where this button goes"
		x += 206
		if tool(&x, r.y, "bar.less", "A–", 38, "Smaller text") && b.size > 12 {remember();b.size -= 2}
		if tool(&x, r.y, "bar.more", "A+", 38, "Larger text") && b.size < 80 {remember();b.size += 2}
		if b.thumb == "" {
			if tool(&x, r.y, "bar.pic", "Picture…", 76, "Put a picture on this button") do item_ask(b.id, false)
		} else if tool(&x, r.y, "bar.nopic", "No picture", 76) {remember();b.thumb = "";b.h = min(b.h, 54)}
	} else if !item {
		if tool(&x, r.y, "bar.less", "A–", 38, "Smaller") && m.heading_size > 16 {remember();m.heading_size -= 4}
		if tool(&x, r.y, "bar.more", "A+", 38, "Larger") && m.heading_size < 160 {remember();m.heading_size += 4}
	} else {
		if q.kind == .Text {
			if tool(&x, r.y, "bar.less", "A–", 38, "Smaller") && q.size > 12 {remember();q.size -= 4 if q.size > 30 else 2;changed = true}
			if tool(&x, r.y, "bar.more", "A+", 38, "Larger") && q.size < 200 {remember();q.size += 4 if q.size >= 30 else 2;changed = true}
			if tool(&x, r.y, "bar.bold", "B", 38, "Bold", q.bold) {remember();q.bold = !q.bold;changed = true}
			for a in ([3]string{"left", "center", "right"}) {
				spot := Rect{x, r.y + 6, 38, 30}
				if tool(&x, r.y, a, "", 38, "Centre" if a == "center" else "Left" if a == "left" else "Right", q.align == a) {remember();q.align = a;changed = true}
				for w, i in ([3]f32{18, 11, 15}) {
					lx := spot.x + 10 + (0 if a == "left" else (18 - w) / 2 if a == "center" else 18 - w)
					box({lx, spot.y + 9 + f32(i) * 5, w, 2}, FG)
				}
			}
			changed |= colours(&x, r.y, &q, {0xffffff, 0x000000, 0xffd34d, 0xff6b6b, 0x4fc3f7, 0x81c784})
		} else if q.kind == .Shape {
			changed |= colours(&x, r.y, &q, {0x000000, 0xffffff, 0x1b2540, 0xffb347, 0xb3261e, 0x1b4033})
			if tool(&x, r.y, "bar.thin", "–", 38, "More see-through") && q.opacity > 0.15 {remember();q.opacity = math.round(q.opacity * 10 - 1) / 10;changed = true}
			if tool(&x, r.y, "bar.solid", "+", 38, "More solid") && q.opacity < 1 {remember();q.opacity = math.round(q.opacity * 10 + 1) / 10;changed = true}
		} else {
			if tool(&x, r.y, "bar.file", "Change…", 78, "Choose another file") do item_ask(q.id, q.kind == .Clip)
			if tool(&x, r.y, "bar.fill", "Fill page", 80, "As large as the page, behind everything") {
				remember()
				q.x, q.y, q.w, q.h, q.radius = 0, 0, PAGE_W, PAGE_H, 0
				item_put(m, q)
				item_layer(m, t.id, false)
				ui.again = true
				return
			}
			if q.kind == .Image && tool(&x, r.y, "bar.button", "Make button", 94, "Viewers can choose it, and it goes somewhere") {
				if len(m.buttons) >= MAX_BUTTONS do say(fmt.tprintf("A page can have %d buttons at most.", MAX_BUTTONS))
				else {
					remember()
					n := new_button("New button", {}, q.x, min(q.y, PAGE_H - min(q.h + 34, PAGE_H)), q.w, min(q.h + 34, PAGE_H), 20, q.path)
					item_remove(m, t.id)
					append(&m.buttons, n)
					app.button = n.id
					ui.again = true
					return
				}
			}
		}
		if q.kind != .Text {
			front := tool(&x, r.y, "bar.front", "Front", 62, "In front of the other elements")
			back := tool(&x, r.y, "bar.back", "Back", 62, "Behind the other elements")
			if front || back {
				remember()
				item_layer(m, t.id, front)
				ui.again = true
				return
			}
		}
		if changed do item_put(m, q)
	}
	if t.kind != .Heading && tool(&x, r.y, "bar.copy", "Copy", 58, "Another one like this (Ctrl+D)") {
		copy_thing(m, t)
		paste(m)
		ui.again = true
	}
	if tool(&x, r.y, "bar.del", "Delete", 66, danger = true) {
		remember()
		remove(m, t)
		ui.again = true
	}
}

// ---------------------------------------------------------------- typing over several lines, right on the page
@(private = "file")
typing_draw :: proc(q: Item, mouse: V2) {
	s := utf8.runes_to_string(ui.buf[:], context.temp_allocator)
	byte_at :: proc(n: int) -> int {return len(utf8.runes_to_string(ui.buf[:n], context.temp_allocator))}
	rows := text_lines(s, q.size, q.bold, q.w)
	high := q.size * LINE_H_TEXT
	r := Rect{q.x, q.y, q.w, high * f32(len(rows))}
	ui.field = on_screen({r.x - 8, r.y - 4, r.w + 16, r.h + 8})
	box({r.x - 8, r.y - 4, r.w + 16, r.h + 8}, {0, 0, 0, 0.45}, 6)
	frame({r.x - 8, r.y - 4, r.w + 16, r.h + 8}, ACCENT, 2 / ds.k, 6)
	row_of :: proc(rows: []Text_Line, at: int) -> (i: int) {
		for l, k in rows do if l.from <= at do i = k
		return
	}
	nearest :: proc(q: Item, s: string, l: Text_Line, x: f32) -> int { // as a number of runes
		left := line_x(q, s[l.from:l.to])
		best, gap := l.from, f32(1e9)
		for i := l.from; i <= l.to; i += 1 {
			if i < len(s) && s[i] & 0xC0 == 0x80 do continue
			if d := abs(left + text_width(s[l.from:i], q.size, q.bold) - x); d < gap do best, gap = i, d
		}
		return utf8.rune_count_in_string(s[:best])
	}
	caret := byte_at(ui.caret)
	row := row_of(rows, caret)
	cx := line_x(q, s[rows[row].from:rows[row].to]) + text_width(s[rows[row].from:min(caret, rows[row].to)], q.size, q.bold)
	to := -1
	if key(sdl.K_UP) do to = nearest(q, s, rows[row - 1], cx) if row > 0 else 0
	if key(sdl.K_DOWN) do to = nearest(q, s, rows[row + 1], cx) if row + 1 < len(rows) else len(ui.buf)
	if to >= 0 {
		ui.caret = to
		if !ui.shift do ui.mark = to
		ui.again = true
	}
	if ds.press == .None || ds.press == .Text {
		if ui.pressed && !ui.double && inside(ui.field, ui.mouse) do ds.press = .Text
		if ds.press == .Text && (ui.down || ui.pressed) {
			n := nearest(q, s, rows[clamp(int((mouse.y - q.y) / high), 0, len(rows) - 1)], mouse.x)
			if n != ui.caret || ui.pressed {
				ui.caret = n
				if ui.pressed do ui.mark = n
				ui.again = true
			}
		}
	}
	a, b := byte_at(min(ui.mark, ui.caret)), byte_at(max(ui.mark, ui.caret))
	for l, i in rows {
		part := s[l.from:l.to]
		x, y := line_x(q, part), q.y + (f32(i) + 0.5) * high
		if a < b && b > l.from && a <= l.to {
			x0, x1 := text_width(s[l.from:clamp(a, l.from, l.to)], q.size, q.bold), text_width(s[l.from:clamp(b, l.from, l.to)], q.size, q.bold)
			box({x + x0, y - high / 2, max(x1 - x0, 4), high}, fade(ACCENT, 0.7))
		}
		text(part, {x, y}, q.size, colour_of(q.color, 0xffffff), q.bold)
	}
	box({cx - 1 / ds.k, q.y + (f32(row) + 0.08) * high, 2 / ds.k, high * 0.84}, FG)
	if inside(ui.field, ui.mouse) do ui.cursor = .TEXT
}

LINE_H_TEXT :: 1.25 // as in the elements part

// ---------------------------------------------------------------- below: all pages and videos
@(private = "file")
Card :: struct {id: string, r: Rect}

@(private = "file")
strip :: proc(now: ^Menu, r: Rect) -> (cards: []Card, under: string) { // the cards in view, and the one under the pointer
	p := &app.p
	box(r, PANEL)
	line({r.x, r.y}, {r.x + r.w, r.y}, LINE)
	text("Pages and videos", {r.x + 14, r.y + 14}, 13, FG, true)
	text("Drag a button's dot to a card to connect it. Drag a card up to make a button. Click a page to design it.", {r.x + 130, r.y + 14}, 12.5, SOFT, maxw = r.w - 144)
	W :: 132
	out := make([dynamic]Card, context.temp_allocator)
	list := make([dynamic]string, context.temp_allocator)
	for m in p.menus do append(&list, m.id)
	for t in p.titles do append(&list, t.id)
	append(&list, "stop", "new")
	row := Rect{r.x, r.y + 26, r.w, r.h - 26}
	most := max(0, f32(len(list)) * (W + 10) + 18 - r.w)
	if over(row) do ds.scroll -= (ui.wheel.y + ui.wheel.x) * 70
	if ds.press == .Link && ds.moved && over(row) { // near the ends it moves by itself
		if ui.mouse.x > r.x + r.w - 40 do ds.scroll, ui.again = ds.scroll + 8, true
		if ui.mouse.x < r.x + 40 do ds.scroll, ui.again = ds.scroll - 8, true
	}
	if ds.show != "" do for id, i in list do if id == ds.show {
		ds.scroll = f32(i) * (W + 10) - r.w / 2
		ds.show = ""
	}
	ds.scroll = clamp(ds.scroll, 0, most)
	v := push_view(row, {0, 0}, 1)
	defer pop_view(v)
	for id, i in list {
		c := Rect{r.x + 14 + f32(i) * (W + 10) - ds.scroll, row.y + 2, W, 98}
		if c.x > r.x + r.w || c.x + c.w < r.x do continue
		append(&out, Card{id, c})
		pic := Rect{c.x, c.y, W, 74}
		hot := over(c) && inside(row, ui.mouse)
		if hot {
			under = id
			if ui.pressed do ds.press, ds.what, ds.from, ds.moved = .Card, id, ui.mouse, false
			if ds.press == .None do ui.cursor = .POINTER
		}
		name, colour := "", K_MENU
		if m := menu_by_id(p, id); m != nil {
			w := push_view(pic, {pic.x, pic.y}, W / f32(PAGE_W))
			menu_draw(m, m.buttons[0].id if len(m.buttons) > 0 else "")
			pop_view(w)
			name = m.name
		} else if t := title_by_id(p, id); t != nil {
			box(pic, {0, 0, 0, 1})
			image(t.thumb, pic)
			circle({c.x + W / 2, c.y + 37}, 14, {0, 0, 0, 0.55})
			tri := [3]V2{screen({c.x + W / 2 - 4, c.y + 30}), screen({c.x + W / 2 + 8, c.y + 37}), screen({c.x + W / 2 - 4, c.y + 44})}
			fill(tri[:], FG)
			name, colour = t.name, K_TITLE
		} else {
			box(pic, CARD)
			text("■" if id == "stop" else "+", {c.x + W / 2, c.y + 37}, 22 if id == "stop" else 34, FG, align = .Centre)
			name, colour = "Quit" if id == "stop" else "New page", K_STOP if id == "stop" else K_START
		}
		box({c.x, c.y + 74, W, 22}, colour)
		text(name, {c.x + 8, c.y + 85}, 12.5, DARK, true, W - 16)
		linking := ds.press == .Link && ds.moved && hot
		if id == now.id || linking || hot do frame({c.x, c.y, W, 96}, FG if id == now.id || linking else ACCENT, 3 if linking || id == now.id else 1.5)
	}
	return out[:], under
}

// Moves to the nearest line of something else, else to the grid.
@(private = "file")
snapped :: proc(m: ^Menu, id: string, r: Rect, to: V2, near: f32) -> V2 {
	best := V2{near, near}
	out := V2{snap_to(to.x, design.step / 2), snap_to(to.y, design.step / 2)}
	guide := V2{-1, -1}
	try :: proc(line, pos, size: f32, best, out, guide: ^f32) {
		for part in ([3]f32{0, 0.5, 1}) do if d := abs(pos + size * part - line); d < best^ {
			best^, out^, guide^ = d, line - size * part, line
		}
	}
	try(PAGE_W / 2, to.x, r.w, &best.x, &out.x, &guide.x)
	try(PAGE_H / 2, to.y, r.h, &best.y, &out.y, &guide.y)
	for q in things(m) do if q.id != id && q.kind != .Heading do for part in ([3]f32{0, 0.5, 1}) {
		try(q.r.x + q.r.w * part, to.x, r.w, &best.x, &out.x, &guide.x)
		try(q.r.y + q.r.h * part, to.y, r.h, &best.y, &out.y, &guide.y)
	}
	if guide.x >= 0 do append(&design.lines, guide.x)
	if guide.y >= 0 do append(&design.lines, guide.y + 10000)
	return out
}

@(private = "file")
space_evenly :: proc(m: ^Menu) {
	remember()
	order := make([dynamic]^Button, context.temp_allocator)
	for &b in m.buttons {
		i := len(order)
		for i > 0 && order[i - 1].y > b.y do i -= 1
		inject_at(&order, i, &b)
	}
	first, last := order[0], order[len(order) - 1]
	room := last.y + last.h - first.y
	for b in order do room -= b.h
	gap := max(0, room / f32(len(order) - 1))
	y := first.y
	for b in order {
		b.y = min(math.round(y), PAGE_H - b.h)
		y += b.h + gap
	}
}

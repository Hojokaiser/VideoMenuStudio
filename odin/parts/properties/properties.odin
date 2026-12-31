package vms

// The Properties window of Menu design: names on the left, values on the right, in groups that open and
// close. A line at the bottom explains the property under the pointer.

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

@(private = "file")
pr: struct {
	r:             Rect, // the list
	y, scroll, total: f32,
	about, info:   string, // the property being explained
	shut:          [dynamic]string,
	open:          string, // the property whose choices are shown below it
	hidden:        bool, // the group being drawn is closed
	sel:           string,
	// typing: what is typed goes to where it was begun, also if something else was selected meanwhile
	text, was:     string,
	id:            u64,
	menu, thing, prop: string,
}
@(private = "file")
ROW_H :: 27
@(private = "file")
Pair :: struct {value, name: string}

@(private = "file")
row :: proc(name, info: string) -> (value: Rect, seen: bool) {
	if pr.hidden do return
	r := Rect{pr.r.x, pr.y, pr.r.w, ROW_H}
	pr.y += ROW_H
	if r.y > pr.r.y + pr.r.h || r.y + r.h < pr.r.y do return
	if over(r) && inside(pr.r, ui.mouse) {
		box(r, HOVER)
		pr.about, pr.info = name, info
	}
	split := math.round(r.w * 0.40)
	line({r.x, r.y + r.h}, {r.x + r.w, r.y + r.h}, fade(LINE, 0.6))
	line({r.x + split, r.y}, {r.x + split, r.y + r.h}, fade(LINE, 0.6))
	text(name, {r.x + 22, r.y + r.h / 2}, 13, FG, maxw = split - 28)
	return {r.x + split + 1, r.y, r.w - split - 1, r.h}, true
}
@(private = "file")
hot :: proc(r: Rect) -> bool {return over(r) && inside(pr.r, ui.mouse)}

@(private = "file")
group :: proc(name: string) {
	r := Rect{pr.r.x, pr.y, pr.r.w, ROW_H}
	pr.y += ROW_H
	at := -1
	for s, i in pr.shut do if s == name do at = i
	box(r, HOVER if hot(r) else CARD)
	text("▸" if at >= 0 else "▾", {r.x + 11, r.y + r.h / 2}, 12, SOFT, align = .Centre)
	text(name, {r.x + 22, r.y + r.h / 2}, 13, FG, true)
	if hot(r) && click(id_of("pr.g", int(len(name)) * 131 + int(name[0])), r) {
		if at >= 0 do ordered_remove(&pr.shut, at)
		else do append(&pr.shut, name)
		ui.again = true
	}
	pr.hidden = at >= 0
}

@(private = "file")
BREAK :: " ↵ " // a line break, in a field of one line

@(private = "file")
typed :: proc(name, now: string, v: Rect) {
	id := id_of(name)
	if ui.focus == id {
		ui.field = v
		box(v, BG)
		frame(v, ACCENT)
		edit_draw(v, 13, FG)
		return
	}
	text(now, {v.x + 8, v.y + v.h / 2}, 13, FG, maxw = v.w - 14)
	if hot(v) {
		ui.cursor = .TEXT
		if ui.pressed {
			edit_begin(id, &pr.text, v) // ends what was typed before
			take()
			pr.text = strings.clone(now)
			edit_begin(id, &pr.text, v)
			pr.was, pr.id = pr.text, id
			pr.menu, pr.thing, pr.prop = strings.clone(app.sel), strings.clone(app.button), name
			ui.again = true
		}
	}
}

// Puts what was typed in its place.
@(private = "file")
take :: proc() {
	if pr.id == 0 || ui.focus == pr.id do return
	defer pr.id = 0
	if pr.text == pr.was do return
	m := menu_by_id(&app.p, pr.menu)
	if m == nil do return
	b := button_by_id(m, pr.thing)
	q, item := item_by_id(m, pr.thing)
	s, own := strings.replace_all(pr.text, BREAK, "\n")
	if !own do s = strings.clone(s)
	n, number := strconv.parse_f64(strings.trim_right(strings.trim_space(s), " %s"))
	v := f32(n)
	switch pr.prop {
	case "p.name": m.name = s
	case "p.heading": m.heading = s
	case "p.text": if b != nil do b.label = s
		if item {q.text = s;item_put(m, q)}
	case "p.colour": if item && good_colour(&s) {q.color = s;item_put(m, q)}
	case "p.accent": if good_colour(&s) do m.accent = s
	case: if number do set_number(m, pr.thing, pr.prop, v)
		else do say("That is not a number.")
	}
	ui.again = true
}
@(private = "file")
good_colour :: proc(s: ^string) -> bool {
	t := strings.trim_prefix(s^, "#")
	ok := len(t) == 6
	for ch in t do switch ch {
		case '0' ..= '9', 'a' ..= 'f', 'A' ..= 'F':
		case: ok = false
	}
	if ok do s^ = strings.concatenate({"#", t})
	else do say("A colour is written like #ffb347.")
	return ok
}

@(private = "file")
set_number :: proc(m: ^Menu, id, prop: string, v: f32) {
	place :: proc(prop: string, to: f32, x, y, w, h: ^f32) {
		v := math.round(to)
		switch prop {
		case "p.x": x^ = clamp(v, 0, PAGE_W - w^)
		case "p.y": y^ = clamp(v, 0, PAGE_H - h^)
		case "p.w": w^ = clamp(v, 4, PAGE_W);x^ = min(x^, PAGE_W - w^)
		case "p.h": h^ = clamp(v, 2, PAGE_H);y^ = min(y^, PAGE_H - h^)
		}
	}
	if b := button_by_id(m, id); b != nil {
		place(prop, v, &b.x, &b.y, &b.w, &b.h)
		b.w, b.h = max(b.w, 40), max(b.h, 24)
		b.x, b.y = min(b.x, PAGE_W - b.w), min(b.y, PAGE_H - b.h)
		if prop == "p.size" do b.size = clamp(math.round(v), 10, 80)
		if prop == "p.delay" do b.raw["delay"] = json.Float(f64(clamp(v, 0, 5)))
	} else if q, ok := item_by_id(m, id); ok {
		place(prop, v, &q.x, &q.y, &q.w, &q.h)
		switch prop {
		case "p.size": q.size = clamp(math.round(v), 10, 200)
		case "p.radius": q.radius = clamp(math.round(v), 0, 144)
		case "p.solid": q.opacity = clamp(math.round(v) / 100, 0.05, 1)
		case "p.start": q.start = max(0, v)
		case "p.length": q.length = clamp(v, 1, 30)
		case "p.delay":
			q.raw = raw_copy(q.raw, true)
			q.raw["delay"] = json.Float(f64(clamp(v, 0, 5)))
		}
		item_put(m, q)
	} else {
		if prop == "p.hsize" do m.heading_size = clamp(math.round(v), 16, 160)
		if prop == "p.hy" do m.heading_y = clamp(math.round(v), 20, PAGE_H - 20)
	}
}

@(private = "file")
number :: proc(m: ^Menu, prop, name, info: string, now, step: f32, unit := "") {
	v, seen := row(name, info)
	if !seen do return
	shown := fmt.tprintf("%d", int(math.round(now))) if step >= 1 else fmt.tprintf("%.2f", now)
	typed(prop, strings.concatenate({shown, unit}, context.temp_allocator), {v.x, v.y, v.w - 44, v.h})
	for sign, i in ([2]string{"–", "+"}) {
		b := Rect{v.x + v.w - 44 + f32(i) * 21, v.y + 3, 20, v.h - 6}
		box(b, ACCENT if hot(b) && ui.down else LINE if hot(b) else CARD, 4)
		text(sign, {b.x + 10, b.y + b.h / 2}, 13, FG, align = .Centre)
		if click(id_of(prop, i + 1), b) && hot(b) {
			remember()
			set_number(m, app.button, prop, now + step * (-1 if i == 0 else 1) * (5 if ui.shift else 1))
			ui.again = true
		}
	}
}

@(private = "file")
words :: proc(prop, name, info, now: string) {
	if v, seen := row(name, info); seen {
		one, _ := strings.replace_all(now, "\n", BREAK, context.temp_allocator)
		typed(prop, one, v)
	}
}

// A value out of a list, which opens below it. True when another one was chosen.
@(private = "file")
choice :: proc(prop, name, info, now: string, list: []Pair) -> (value: string, changed: bool) {
	v, seen := row(name, info)
	if pr.hidden do return
	if seen {
		shown := now
		for c in list do if c.value == now do shown = c.name
		text(shown, {v.x + 8, v.y + v.h / 2}, 13, FG if now != "" else SOFT, maxw = v.w - 30)
		text("▾", {v.x + v.w - 13, v.y + v.h / 2}, 12, SOFT, align = .Centre)
		if hot(v) && click(id_of(prop), v) {
			pr.open = "" if pr.open == prop else prop
			ui.again = true
			return
		}
	}
	if pr.open != prop do return
	for c, i in list {
		o := Rect{pr.r.x + math.round(pr.r.w * 0.40) + 1, pr.y, pr.r.w - math.round(pr.r.w * 0.40) - 1, 25}
		pr.y += 25
		box(o, ACCENT if hot(o) else BG)
		text(c.name, {o.x + 24, o.y + 12}, 13, FG, maxw = o.w - 30)
		if c.value == now do text("•", {o.x + 13, o.y + 12}, 15, FG, align = .Centre)
		if hot(o) && click(id_of(prop, i + 1), o) {
			pr.open = ""
			ui.again = true
			if c.value != now do value, changed = c.value, true
		}
	}
	return
}

@(private = "file")
yes_no :: proc(prop, name, info: string, now: bool) -> bool { // true when it was switched
	v, seen := row(name, info)
	if !seen do return false
	b := Rect{v.x + 8, v.y + 6, 15, 15}
	box(b, ACCENT if now else BG, 3)
	frame(b, ACCENT if now else SOFT, 1, 3)
	if now {
		tick := [3]V2{screen({b.x + 3, b.y + 8}), screen({b.x + 6, b.y + 11}), screen({b.x + 12, b.y + 4})}
		stroke(tick[:], FG, 2 * gr.k)
	}
	text("Yes" if now else "No", {b.x + 24, v.y + v.h / 2}, 13, FG)
	if hot(v) && click(id_of(prop), v) {
		remember()
		ui.again = true
		return true
	}
	return false
}

@(private = "file")
colour :: proc(prop, name, info, now: string, list: []u32) -> (string, bool) {
	v, seen := row(name, info)
	if pr.hidden do return "", false
	if seen {
		b := Rect{v.x + 7, v.y + 5, 24, v.h - 10}
		box(b, colour_of(now, 0xffffff), 3)
		frame(b, SOFT, 1, 3)
		typed(prop, now, {v.x + 34, v.y, v.w - 58, v.h})
		more := Rect{v.x + v.w - 24, v.y, 24, v.h}
		text("▾", {more.x + 11, v.y + v.h / 2}, 12, SOFT, align = .Centre)
		if (hot(more) || hot(b)) && click(id_of(prop, 1), more if hot(more) else b) {
			pr.open = "" if pr.open == prop else prop
			ui.again = true
		}
	}
	if pr.open != prop do return "", false
	s := now
	per := int((pr.r.w - 28) / 30)
	rows := (len(list) + per - 1) / per
	box({pr.r.x, pr.y, pr.r.w, f32(rows) * 32 + 6}, BG)
	for i in 0 ..< rows do swatches(fmt.tprintf("%s%d", prop, i), &s, {pr.r.x + 22, pr.y + 5 + f32(i) * 32, 0, 0}, list[i * per:min(len(list), (i + 1) * per)])
	pr.y += f32(rows) * 32 + 6
	return s, s != now
}
@(private = "file")
COLOURS := []u32{0xffffff, 0xc8ccd4, 0x808591, 0x000000, 0xffe066, 0xffb347, 0xff8a50, 0xff6b6b, 0xb3261e, 0xff8fc7, 0xba68c8, 0x5e35b1, 0x4fc3f7, 0x3f7fd8, 0x1b2540, 0x26a69a, 0x81c784, 0x1b4033}

@(private = "file")
action :: proc(prop, name, info, label: string, bad := false) -> bool {
	v, seen := row(name, info)
	if !seen do return false
	text(label, {v.x + 8, v.y + v.h / 2}, 13, BAD if bad else FG, maxw = v.w - 38)
	b := Rect{v.x + v.w - 28, v.y + 3, 24, v.h - 6}
	box(b, LINE if hot(v) else CARD, 4)
	text("…", {b.x + 12, b.y + b.h / 2 - 2}, 14, FG, align = .Centre)
	return hot(v) && click(id_of(prop), v)
}

@(private = "file")
goes_to :: proc(prop, name, info: string, t: ^Target, none := "") {
	v, seen := row(name, info)
	if !seen do return
	if to, ok := choose_target(prop, t^, {v.x + 1, v.y + 1, v.w - 2, v.h - 2}, none); ok {
		remember()
		t^ = to
	}
}

@(private = "file")
moves :: proc(m: ^Menu, o: ^json.Object, item: bool) -> bool { // how one thing is animated
	changed := false
	set :: proc(o: ^json.Object, key, v: string) {remember();o[key] = json.String(v)}
	group("Animation")
	if v, ok := choice("p.appear", "Appears", "How it comes in when the page opens", raw_text(o^, "appear"), {{"", "None"}, {"fade", "Fade in"}, {"rise", "Rise up"}, {"slide", "From left"}, {"right", "From right"}, {"pop", "Pop up"}}); ok {
		set(o, "appear", v)
		changed = true
	}
	if raw_text(o^, "appear") != "" do number(m, "p.delay", "After", "Seconds to wait before it appears", raw_number(o^, "delay"), 0.25, " s")
	if item do if v, ok := choice("p.move", "Keeps moving", "What it does while the page is shown", raw_text(o^, "move"), {{"", "No"}, {"float", "Float"}, {"sway", "Sway"}, {"pulse", "Pulse"}, {"blink", "Blink"}}); ok {
		set(o, "move", v)
		changed = true
	}
	return changed
}

@(private = "file")
name_of :: proc(q: Item) -> string {
	switch q.kind {
	case .Text:
		s := q.text
		if i := strings.index_byte(s, '\n'); i >= 0 do s = s[:i]
		return s
	case .Image, .Clip: return filepath.base(q.path) if q.path != "" else "no file yet"
	case .Shape: return "Shape"
	}
	return ""
}

properties :: proc(whole: Rect) {
	take()
	p := &app.p
	box(whole, PANEL)
	line({whole.x, whole.y}, {whole.x, whole.y + whole.h}, LINE)
	m := menu_by_id(p, app.sel)
	if m == nil do return
	r := Rect{whole.x + 1, whole.y, whole.w - 1, whole.h}
	box({r.x, r.y, r.w, 32}, CARD)
	text("Properties", {r.x + 12, r.y + 16}, 14, FG, true)
	if key := strings.concatenate({app.sel, app.button}, context.temp_allocator); key != pr.sel {
		delete(pr.sel)
		pr.sel, pr.scroll = strings.clone(key), 0
		pr.open = ""
	}
	b := button_by_id(m, app.button)
	q, item := item_by_id(m, app.button)
	head := app.button == "-" && m.heading != ""

	// what is selected. The list below it holds everything on the page
	kinds := [Item_Kind]string{.Text = "Text", .Image = "Image", .Clip = "Clip", .Shape = "Shape"}
	who, kind := m.name, "Page"
	switch {
	case b != nil: who, kind = b.label, "Button"
	case item: who, kind = name_of(q), kinds[q.kind]
	case head: who, kind = m.heading, "Heading"
	}
	c := Rect{r.x + 8, r.y + 38, r.w - 16, 30}
	box(c, HOVER if over(c) else BG, 5)
	frame(c, LINE, 1, 5)
	wide := text(who, {c.x + 10, c.y + 15}, 13.5, FG, true, c.w - 110)
	text(kind, {c.x + 18 + min(wide, c.w - 110), c.y + 15}, 13, SOFT)
	text("▾", {c.x + c.w - 14, c.y + 15}, 13, SOFT, align = .Centre)
	if over(c) do ui.tip = "Everything on this page"
	if click(id_of("pr.who"), c) {
		pr.open = "" if pr.open == "who" else "who"
		ui.again = true
	}
	low: f32 = 64
	pr.r = {r.x, r.y + 76, r.w, r.h - 76 - low}
	if over(pr.r) do pr.scroll -= ui.wheel.y * 54
	pr.scroll = clamp(pr.scroll, 0, max(0, pr.total - pr.r.h))
	line({r.x, pr.r.y}, {r.x + r.w, pr.r.y}, LINE)
	v := push_view(pr.r, {0, 0}, 1)
	pr.y, pr.hidden = pr.r.y - pr.scroll, false
	from := pr.y
	pr.about, pr.info = "", ""
	if pr.open == "who" do list(m)
	else do rows(p, m, b, q, item, head)
	pr.total = pr.y - from + 8
	pop_view(v)

	d := Rect{r.x, r.y + r.h - low, r.w, low}
	line({d.x, d.y}, {d.x + d.w, d.y}, LINE)
	if pr.about == "" do pr.about, pr.info = kind, "Click a value to change it. Shift with – or + makes larger steps."
	text(pr.about, {d.x + 12, d.y + 14}, 13, FG, true, d.w - 24)
	paragraph(pr.info, {d.x + 12, d.y + 26}, d.w - 24, 12.5, SOFT)
}

@(private = "file")
list :: proc(m: ^Menu) { // everything on the page, like a document outline
	one :: proc(id, name, kind: string) {
		o := Rect{pr.r.x, pr.y, pr.r.w, 27}
		pr.y += 27
		on := app.button == id
		if hot(o) || on do box(o, fade(ACCENT, 0.35) if on else HOVER)
		text(kind, {o.x + 14, o.y + 13}, 12.5, SOFT)
		text(name, {o.x + 80, o.y + 13}, 13, FG, maxw = o.w - 90)
		if hot(o) && click(id_of(id, 77), o) {
			app.button = strings.clone(id)
			pr.open = ""
			ui.again = true
		}
	}
	one("", m.name, "Page")
	if m.heading != "" do one("-", m.heading, "Heading")
	for q in m.buttons do one(q.id, q.label, "Button")
	kinds := [Item_Kind]string{.Text = "Text", .Image = "Image", .Clip = "Clip", .Shape = "Shape"}
	#reverse for q in items_of(m) do one(q.id, name_of(q), kinds[q.kind])
}

@(private = "file")
rows :: proc(p: ^Project, m: ^Menu, b: ^Button, q: Item, item, head: bool) {
	layout :: proc(m: ^Menu, x, y, w, h: f32, high := true) {
		group("Layout")
		number(m, "p.x", "Left", "Distance from the left edge. The page is 1024 wide", x, 1)
		number(m, "p.y", "Top", "Distance from the top edge. The page is 576 high", y, 1)
		number(m, "p.w", "Width", "How wide it is", w, 1)
		if high do number(m, "p.h", "Height", "How high it is", h, 1)
	}
	gone := false
	switch {
	case b != nil:
		group("Behaviour")
		goes_to("p.to", "Goes to", "The page or video that opens when a viewer chooses this button", &b.target)
		group("Appearance")
		words("p.text", "Text", "What the button says. You can also double-click it on the page", b.label)
		number(m, "p.size", "Text size", "How large the text is", b.size, 1)
		if action("p.pic", "Picture", "A picture on the button", filepath.base(b.thumb) if b.thumb != "" else "None") do item_ask(b.id, false)
		if b.thumb != "" && action("p.nopic", "", "Shows only the text again", "Remove the picture") {
			remember()
			b.thumb = ""
			b.h = min(b.h, 54)
		}
		if see := see_through(b^); yes_no("p.see", "See-through", "For a page whose picture already shows this button", see) do b.raw["clear"] = json.Boolean(!see)
		layout(m, b.x, b.y, b.w, b.h)
		if moves(m, &b.raw, false) do play_start(m.id, false)
		group("Delete")
		gone = action("p.del", "Button", "Removes this button from the page (Del)", "Delete it", true)
		if gone {
			remember()
			for o, i in m.buttons do if o.id == app.button {ordered_remove(&m.buttons, i);break}
			app.button = ""
			ui.again = true
		}
	case item:
		q := q
		q.raw = raw_copy(q.raw, true) // it is not the page's own yet
		changed := false
		group("Appearance")
		#partial switch q.kind {
		case .Text:
			words("p.text", "Text", "Double-click it on the page to write several lines", q.text)
			number(m, "p.size", "Size", "How large the letters are", q.size, 2)
			if yes_no("p.bold", "Bold", "Thicker letters", q.bold) do q.bold, changed = !q.bold, true
			if a, ok := choice("p.align", "Align", "Where each line begins", q.align, {{"left", "Left"}, {"center", "Centre"}, {"right", "Right"}}); ok {
				remember()
				q.align, changed = a, true
			}
		case .Image, .Clip:
			if action("p.file", "File", "The picture, GIF or video that is shown", name_of(q), q.path == "" || !os.exists(q.path)) do item_ask(q.id, q.kind == .Clip)
		}
		if q.kind == .Text || q.kind == .Shape do if s, ok := colour("p.colour", "Colour", "Choose one, or type it like #ffb347", q.color, COLOURS); ok do q.color, changed = s, true
		if q.kind == .Shape do number(m, "p.solid", "Solid", "100 % hides what is behind it, less lets it shine through", q.opacity * 100, 5, " %")
		if q.kind != .Text do number(m, "p.radius", "Round corners", "0 is square. Half of the height makes it round", q.radius, 2)
		if q.kind == .Clip {
			group("Playing")
			for t, i in p.titles do if action(fmt.tprintf("p.t%d", i), "From a movie", "Uses a piece of this video", t.name) {
				item_file(m, q.id, t.path)
				ui.again = true
				return
			}
			number(m, "p.start", "Starts at", "Seconds from the beginning of the file", q.start, 1, " s")
			number(m, "p.length", "Plays for", "Then it begins again. It has no sound in the menu", q.length, 1, " s")
		}
		layout(m, q.x, q.y, q.w, q.h, q.kind != .Text)
		group("Order")
		front := action("p.front", "To the front", "In front of the other elements", "Do it")
		back := action("p.back", "To the back", "Behind the other elements", "Do it")
		if moves(m, &q.raw, true) {
			changed = true
			play_start(m.id, false)
		}
		group("Delete")
		gone = action("p.del", "Element", "Removes it from the page (Del)", "Delete it", true)
		switch {
		case gone:
			remember()
			item_remove(m, q.id)
			app.button = ""
		case front || back:
			remember()
			item_layer(m, q.id, front)
		case changed: item_put(m, q)
		case: return
		}
		ui.again = true
	case head:
		group("Appearance")
		words("p.heading", "Text", "The heading of the page", m.heading)
		number(m, "p.hsize", "Size", "How large the heading is", m.heading_size, 2)
		number(m, "p.hy", "Height", "How far from the top the heading is", m.heading_y, 1)
		group("Delete")
		if action("p.del", "Heading", "Removes the heading (Del). The Toolbox can add it again", "Delete it", true) {
			remember()
			m.heading = ""
			app.button = ""
			ui.again = true
		}
	case:
		group("Page")
		words("p.name", "Name", "The name of this page in Flow. Viewers don't see it", m.name)
		if m.heading != "" do words("p.heading", "Heading", "The heading viewers see", m.heading)
		group("Appearance")
		now := "Video" if m.bg_video != "" else filepath.base(m.bg_image) if m.bg_image != "" else "Plain colour"
		if action("p.bg", "Background", "Pictures, scenes of the movie, colours, videos and movement", now) do backgrounds_open(m.id, false)
		if s, ok := colour("p.accent", "Chosen button", "The colour of the button the viewer is on", m.accent, COLOURS); ok do m.accent = s
		group("Animation")
		one :: proc(m: ^Menu, prop, key, name, info: string, list: []Pair) -> bool {
			v, ok := choice(prop, name, info, raw_text(m.raw, key), list)
			if ok {
				remember()
				m.raw[key] = json.String(v)
			}
			return ok
		}
		if one(m, "p.enter", "enter", "Opens with", "How the heading and buttons come in", {{"", "None"}, {"fade", "Fade in"}, {"rise", "Rise up"}, {"slide", "Slide in"}, {"pop", "Pop up"}, {"one", "One by one"}}) do play_start(m.id, false)
		one(m, "p.bgmove", "bg_move", "Background", "Movement behind everything", {{"", "None"}, {"zoom", "Zoom"}, {"drift", "Drift"}, {"snow", "Snow"}, {"lights", "Lights"}, {"stars", "Stars"}})
		one(m, "p.glow", "glow", "Chosen button", "What the chosen button does. Glow and shine play in the exported menu only", {{"", "None"}, {"pulse", "Pulse"}, {"glow", "Glow"}, {"shine", "Shine"}})
		group("Where the buttons go")
		for &o, i in m.buttons do goes_to(fmt.tprintf("p.b%d", i), o.label, "The page or video this button opens", &o.target)
		goes_to("p.time", "If nobody presses", "Where to go when the page has played once", &m.timeout, "Keeps waiting")
		group("Delete")
		if action("p.del", "Page", "Removes this page and all links to it", "Delete it", true) {
			remember()
			forget(p, m.id)
			select("")
		}
	}
}

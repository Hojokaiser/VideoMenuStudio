package vms

// The settings on the right: whatever is selected.

import "core:strings"
import "core:fmt"
import "core:encoding/json"
import "core:os"

@(private = "file")
pan: struct {y, x, w, scroll, total: f32, sel: string}

@(private = "file")
head :: proc(s: string) {
	pan.y += 14
	text(s, {pan.x, pan.y + 10}, 15, FG, true, pan.w)
	pan.y += 28
}

@(private = "file")
note :: proc(s: string, c := Color{}) {pan.y += paragraph(s, {pan.x, pan.y}, pan.w, 13, SOFT if c == {} else c) + 8}

@(private = "file")
label :: proc(s: string) {
	text(s, {pan.x, pan.y + 8}, 12.5, SOFT)
	pan.y += 20
}

@(private = "file")
slot :: proc(h: f32 = 32) -> Rect {
	r := Rect{pan.x, pan.y, pan.w, h}
	pan.y += h + 8
	return r
}

@(private = "file")
words :: proc(name, caption: string, s: ^string) {
	label(caption)
	field(name, s, slot())
}

@(private = "file")
goes_to :: proc(name, caption: string, t: ^Target, none := "") {
	if caption != "" do label(caption)
	if to, ok := choose_target(name, t^, slot(), none); ok {
		remember()
		t^ = to
	}
}

panel :: proc(r: Rect) {
	p := &app.p
	if app.page == .Design && menu_by_id(p, app.sel) != nil {
		properties(r)
		return
	}
	box(r, PANEL)
	line({r.x, r.y}, {r.x, r.y + r.h}, LINE)
	if pan.sel != app.sel do pan.sel, pan.scroll = strings.clone(app.sel), 0
	if over(r) do pan.scroll -= ui.wheel.y * 56
	pan.scroll = clamp(pan.scroll, 0, max(0, pan.total - r.h + 20))
	v := push_view(r, {0, 0}, 1)
	defer pop_view(v)
	pan.x, pan.w, pan.y = r.x + 18, r.w - 36, r.y + 4 - pan.scroll
	start := pan.y
	m, t := menu_by_id(p, app.sel), title_by_id(p, app.sel)
	switch {
	case m != nil:
		head("Menu page")
		words("m.name", "Name", &m.name)
		words("m.head", "Heading on the page", &m.heading)
		label("Background")
		if button("m.bg", "Change background…", slot(36), true, tip = "Pictures, colours, videos and movement, with a preview") do backgrounds_open(m.id, false)
		label("Colour of the chosen button")
		swatches("m.ac", &m.accent, slot(24), {0xffb347, 0x4fc3f7, 0x81c784, 0xff6b6b, 0xba68c8, 0xffe066, 0xffffff, 0xff8fc7})
		head("Animation of the whole page")
		label("Heading and buttons appear")
		if pick(&m.raw, "enter", {{"", "None"}, {"fade", "Fade in"}, {"rise", "Rise up"}, {"slide", "Slide in"}, {"pop", "Pop up"}, {"one", "One by one"}}) do play_start(m.id, false)
		label("Background")
		pick(&m.raw, "bg_move", {{"", "None"}, {"zoom", "Zoom"}, {"drift", "Drift"}, {"snow", "Snow"}, {"lights", "Lights"}, {"stars", "Stars"}})
		label("Chosen button")
		pick(&m.raw, "glow", {{"", "None"}, {"pulse", "Pulse"}, {"glow", "Glow"}, {"shine", "Shine"}})
		note("Glow and shine play in the exported menu, not here yet.")
		head("Where the buttons go")
		for &b, i in m.buttons {
			label(b.label)
			goes_to(fmt.tprintf("m.b%d", i), "", &b.target)
		}
		goes_to("m.time", "If nobody presses anything", &m.timeout, "The menu keeps waiting")
		if button("m.del", "Delete menu page", slot(), danger = true) {
			remember()
			forget(p, m.id)
			select("")
			return
		}
	case t != nil:
		head("Video")
		words("t.name", "Name", &t.name)
		note(fmt.tprintf("%s\n%s  ·  %s", t.path, clock(t.duration), t.size), Color{} if os.exists(t.path) else BAD)
		goes_to("t.end", "When it ends", &t.end)
		head("This flow")
		whole_flow(p, t.id)
		head("Chapters")
		if len(t.chapters) == 0 do note("This video has no chapter markers.")
		for &c, i in t.chapters {
			s := slot(28)
			text(clock(c.start), {s.x, s.y + 14}, 13, SOFT)
			field(fmt.tprintf("t.c%d", i), &c.name, {s.x + 62, s.y, s.w - 62, 28})
		}
		pan.y += 8
		if button("t.del", "Delete only this video card", slot(), danger = true) {
			remember()
			forget(p, t.id)
			select("")
			return
		}
	case:
		head("Project")
		note(fmt.tprintf("%d video%s, %d menu page%s", len(p.titles), "" if len(p.titles) == 1 else "s", len(p.menus), "" if len(p.menus) == 1 else "s"))
		goes_to("p.first", "Plays first", &p.first)
		if button("p.menu", "+ Menu page", slot()) {
			remember()
			at := V2{240, TOP}
			for q in p.menus {b := node_box(p, q.id);if b.x < at.x + 200 do at.y = max(at.y, b.y + b.h + 40)}
			append(&p.menus, new_menu("New menu"))
			q := &p.menus[len(p.menus) - 1]
			p.pos[q.id] = at
			select(q.id)
			return
		}
		if button("p.join", "Auto connect", slot(), enabled = len(p.titles) > 0, tip = "Finds a place for every red link") {
			flow_connect(p, "")
			return
		}
		if button("p.tidy", "Arrange the cards", slot(), enabled = len(p.menus) > 0) {
			remember()
			arrange(p)
			flow.fitted = false
		}
		if len(p.titles) > 0 {
			head("Movies, in this order")
			for t, i in p.titles {
				q := slot(30)
				if button(fmt.tprintf("f.n%d", i), fmt.tprintf("%d.  %s", i + 1, t.name), {q.x, q.y, q.w - 102, 30}, tip = t.name) {
					select(t.id)
					return
				}
				up := button(fmt.tprintf("f.u%d", i), "▲", {q.x + q.w - 98, q.y, 30, 30}, enabled = i > 0, tip = "Earlier")
				down := button(fmt.tprintf("f.d%d", i), "▼", {q.x + q.w - 64, q.y, 30, 30}, enabled = i + 1 < len(p.titles), tip = "Later")
				if up || down {
					flow_move(p, t.id, -1 if up else 1)
					return
				}
				if button(fmt.tprintf("f.x%d", i), "✕", {q.x + q.w - 30, q.y, 30, 30}, danger = true, tip = "Delete this flow") {
					flow_delete(p, t.id)
					return
				}
			}
			if len(p.titles) > 1 && button("f.sort", "Sort by name", slot(30)) {
				flows_sort(p)
				return
			}
		}
		bad := problems(p)
		head("Ready to export" if len(bad) == 0 else "Still to do")
		if len(bad) == 0 do note("Everything is connected. Click Export above to make an MKV or a DVD.")
		for s in bad do note(strings.concatenate({"•  ", s}, context.temp_allocator), BAD)
	}
	pan.total = pan.y - start
}

// What can be done with a video and all of its pages.
@(private = "file")
whole_flow :: proc(p: ^Project, id: string) {
	at := 0
	for t, i in p.titles do if t.id == id do at = i
	s := slot()
	half := s.w / 2 - 4
	if button("w.up", "▲ Earlier", {s.x, s.y, half, 32}, enabled = at > 0) {flow_move(p, id, -1);return}
	if button("w.down", "▼ Later", {s.x + half + 8, s.y, half, 32}, enabled = at + 1 < len(p.titles)) {flow_move(p, id, 1);return}
	if button("w.join", "Auto connect", slot(), tip = "Finds a place for the red links of this movie") {flow_connect(p, id);return}
	if button("w.back", "Background of all its pages…", slot()) do backgrounds_open(flow_main(p, id), true)
	if button("w.del", "Delete whole flow", slot(), danger = true, tip = "The video and all of its pages") do flow_delete(p, id)
}

// A choice out of a few, as buttons. True when it changed.
@(private = "file")
pick :: proc(o: ^json.Object, key: string, list: []Choice_Text) -> bool {
	now := raw_text(o^, key)
	changed := false
	w := (pan.w - 12) / 3
	for c, i in list {
		r := Rect{pan.x + f32(i % 3) * (w + 6), pan.y + f32(i / 3) * 36, w, 30}
		if button(fmt.tprintf("pick.%s.%d", key, i), c.name, r, now == c.value) && now != c.value {
			remember()
			o[key] = json.String(c.value)
			changed = true
		}
	}
	pan.y += f32((len(list) + 2) / 3) * 36 + 6
	return changed
}
@(private = "file")
Choice_Text :: struct {value, name: string}

package vms

// The flow: every menu and video as a card, every jump as an arrow. Inputs left, outputs right.

import "core:math"
import "core:strings"
import "core:fmt"
import sdl "vendor:sdl3"

kind_colour :: proc(t: Target) -> Color {
	switch t.kind {
	case .None: return K_BAD
	case .Menu: return K_MENU
	case .Title: return K_TITLE
	case .Stop: return K_STOP
	}
	return K_BAD
}

@(private = "file")
collect :: proc(p: ^Project) {
	add :: proc(p: ^Project, q: Port, to: Target, a: V2) {
		e := Edge{port = q, to = to, a = a}
		if exists(p, to) || (to.kind == .Menu && menu_by_id(p, to.id) != nil) {
			b := node_box(p, node_of(to))
			e.linked = true
			e.b = {b.x, b.y + (22 if to.kind == .Stop else HEAD / 2 if to.kind == .Menu else HEAD + THUMB + ROW * (f32(to.chapter) + 0.5))}
		} else do e.to = {}
		append(&flow.edges, e)
	}
	clear(&flow.edges)
	s := node_box(p, "start")
	add(p, {kind = .Start, node = "start"}, p.first, {s.x + s.w, s.y + 22})
	for m in p.menus {
		r := node_box(p, m.id)
		y := r.y + HEAD + THUMB + ROW / 2
		for b in m.buttons {
			add(p, {.Button, m.id, b.id}, b.target, {r.x + r.w, y})
			y += ROW
		}
		if m.timeout.kind != .None do add(p, {.Timeout, m.id, ""}, m.timeout, {r.x + r.w, y})
	}
	for t in p.titles {
		r := node_box(p, t.id)
		add(p, {.End, t.id, ""}, t.end, {r.x + r.w, r.y + HEAD + THUMB + ROW * (f32(max(1, len(t.chapters))) + 0.5)})
	}
}

@(private = "file")
curve :: proc(a, b: V2, c: Color, width: f32, dashed, arrow: bool) {
	k := max(50, abs(b.x - a.x) * 0.45)
	if b.x < a.x do k = min(220, 80 + (a.x - b.x) * 0.25)
	e := V2{b.x - (8 if arrow else 0), b.y}
	p1, p2 := V2{a.x + k, a.y}, V2{b.x - k, b.y}
	pts: [41]V2 = ---
	for &p, i in pts {
		t := f32(i) / 40
		u := 1 - t
		p = screen(a * (u * u * u) + p1 * (3 * u * u * t) + p2 * (3 * u * t * t) + e * (t * t * t))
	}
	if dashed {
		for i := 0; i < 40; i += 2 do stroke(pts[i:i + 2], c, width * gr.k)
	} else do stroke(pts[:], c, width * gr.k)
	if arrow {
		tip := [3]V2{screen(b), screen({b.x - 11, b.y + 6}), screen({b.x - 11, b.y - 6})}
		fill(tip[:], c)
	}
}

flow_fit :: proc(p: ^Project, r: Rect) {
	lo, hi := V2{1e9, 1e9}, V2{-1e9, -1e9}
	grow :: proc(b: Rect, lo, hi: ^V2) {
		lo^ = {min(lo.x, b.x), min(lo.y, b.y)}
		hi^ = {max(hi.x, b.x + b.w), max(hi.y, b.y + b.h)}
	}
	grow(node_box(p, "start"), &lo, &hi)
	grow(node_box(p, "stop"), &lo, &hi)
	for m in p.menus do grow(node_box(p, m.id), &lo, &hi)
	for t in p.titles {
		grow(node_box(p, t.id), &lo, &hi)
		grow(flow_area(p, t.id), &lo, &hi)
	}
	lo -= 40
	hi += 40
	flow.zoom = clamp(min(r.w / (hi.x - lo.x), r.h / (hi.y - lo.y)), 0.2, 1)
	flow.at = {(r.w - (lo.x + hi.x) * flow.zoom) / 2, (r.h - (lo.y + hi.y) * flow.zoom) / 2}
	flow.fitted = true
}

// The flow that is being dragged by its title bar, or was chosen there.
@(private = "file")
band: struct {id: string, drag: bool, cards: [dynamic]string, from: [dynamic]V2}

// Buttons of a flow, in the size of the window however small the cards are.
@(private = "file")
TOOLS_W :: 478
@(private = "file")
tools_at :: proc(b, r: Rect) -> Rect { // b: its band
	a := V2{r.x, r.y} + flow.at + {b.x, b.y} * flow.zoom
	h := 40 * flow.zoom
	y := a.y + (h - 30) / 2 if h >= 34 && b.w * flow.zoom > TOOLS_W + 160 else a.y - 38
	return {clamp(a.x + b.w * flow.zoom - TOOLS_W - 8, r.x + 8, max(r.x + 8, r.x + r.w - TOOLS_W - 8)), clamp(y, r.y + 8, r.y + r.h - 40), TOOLS_W, 32}
}
@(private = "file")
tools :: proc(p: ^Project, id: string, q: Rect) {
	at := 0
	for t, i in p.titles do if t.id == id do at = i
	shade(q, 8)
	box(q, PANEL, 8)
	x := q.x + 2
	tool :: proc(x: ^f32, y: f32, name, label: string, w: f32, enabled := true, danger := false, tip := "") -> bool {
		hit := button(name, label, {x^, y, w, 28}, enabled = enabled, danger = danger, tip = tip)
		x^ += w + 4
		return hit
	}
	switch {
	case tool(&x, q.y + 2, "ft.up", "▲", 34, at > 0, tip = "Move this flow up"): flow_move(p, id, -1)
	case tool(&x, q.y + 2, "ft.down", "▼", 34, at + 1 < len(p.titles), tip = "Move this flow down"): flow_move(p, id, 1)
	case tool(&x, q.y + 2, "ft.join", "Auto connect", 118, tip = "Finds a place for the red links of this movie"): flow_connect(p, id)
	case tool(&x, q.y + 2, "ft.back", "Background…", 122, tip = "Of all its pages"): backgrounds_open(flow_main(p, id), true)
	case tool(&x, q.y + 2, "ft.del", "Delete flow", 146, danger = true, tip = "The video and all of its pages"): flow_delete(p, id)
	}
}

flow_page :: proc(r: Rect) {
	p := &app.p
	if ui.focus == 0 && ui.list == 0 && !backgrounds_shown() && flow.drag == .None && key(sdl.K_DELETE) {
		if band.id != "" && band.id == app.sel do flow_delete(p, band.id)
		else do card_delete(p, app.sel)
	}
	if !flow.fitted do flow_fit(p, r)
	chosen := flow_of(p, app.sel)
	bar: Rect
	if chosen != "" && flow.drag == .None do bar = tools_at(flow_area(p, chosen), r)
	free := over(r) && !inside(bar, ui.mouse)
	if free && ui.wheel != {} {
		if ui.ctrl {
			m := (ui.mouse - {r.x, r.y} - flow.at) / flow.zoom
			flow.zoom = clamp(flow.zoom * math.pow(1.12, ui.wheel.y), 0.2, 2.5)
			flow.at = ui.mouse - {r.x, r.y} - m * flow.zoom
		} else do flow.at += V2{-ui.wheel.x, ui.wheel.y} * 60
	}
	mouse := (ui.mouse - {r.x, r.y} - flow.at) / flow.zoom
	collect(p)

	// what is under the pointer (last drawn is on top)
	hover, chapter := "", -1
	port: ^Edge
	if free {
		look :: proc(p: ^Project, id: string, m: V2, hover: ^string) {if inside(node_box(p, id), m) do hover^ = id}
		look(p, "start", mouse, &hover)
		for m in p.menus do look(p, m.id, mouse, &hover)
		for t in p.titles do look(p, t.id, mouse, &hover)
		look(p, "stop", mouse, &hover)
		for &e in flow.edges do if abs(e.a.x - mouse.x) < 14 && abs(e.a.y - mouse.y) < 13 do port = &e
		if t := title_by_id(p, hover); t != nil {
			k := int(math.floor((mouse.y - p.pos[hover].y - HEAD - THUMB) / ROW))
			chapter = k if k >= 0 && k < len(t.chapters) else 0 if k < 0 else -1
		}
	}
	grip := "" // the title bar of a flow
	if free && hover == "" && port == nil do for t in p.titles {
		b := flow_area(p, t.id)
		if inside({b.x, b.y, b.w, max(40, 24 / flow.zoom)}, mouse) do grip = t.id
	}
	chips := [4]Rect{} // Edit, Test, Background, delete
	if app.sel != "" && (menu_by_id(p, app.sel) != nil || title_by_id(p, app.sel) != nil) {
		b := node_box(p, app.sel)
		if menu_by_id(p, app.sel) != nil {
			for i in 0 ..< 2 do chips[i] = {b.x + 32 + f32(i) * 118, b.y + HEAD + THUMB / 2 - 48, 108, 44}
			chips[2] = {b.x + 32, b.y + HEAD + THUMB / 2 + 4, 226, 44}
		}
		chips[3] = {b.x + b.w - 32, b.y + 4, 26, 26}
	}
	chip := -1
	for c, i in chips do if inside(c, mouse) do chip = i
	if !free do chip = -1

	// ---------------- mouse
	if ui.right && free && menu_by_id(p, hover) != nil {
		select(hover)
		page_menu(hover)
		return
	}
	if ui.pressed && free {
		flow.mouse0, flow.moved = ui.mouse, false
		switch {
		case chip >= 0: flow.drag = .Chip
		case port != nil: flow.drag, flow.port, flow.port_at = .Link, port.port, port.a
		case hover != "":
			flow.drag, flow.from = .Card, p.pos[hover]
			select(hover)
			band.id = ""
			if ui.double && menu_by_id(p, hover) != nil {
				app.page, flow.drag = .Design, .None
				return
			}
		case grip != "":
			select(grip)
			flow.drag = .Card
			band.id, band.drag = strings.clone(grip), true
			clear(&band.cards)
			clear(&band.from)
			for c in flow_cards(p, grip) {
				append(&band.cards, strings.clone(c))
				append(&band.from, p.pos[c])
			}
		case: flow.drag, flow.from = .Pan, flow.at
		}
	}
	d := ui.mouse - flow.mouse0
	if flow.drag != .None && ui.down {
		if !flow.moved && abs(d.x) + abs(d.y) > 5 {
			flow.moved = true
			if flow.drag == .Card do remember()
		}
		if flow.moved && flow.drag == .Card {
			if band.drag do for c, i in band.cards do p.pos[c] = band.from[i] + d / flow.zoom
			else do p.pos[app.sel] = flow.from + d / flow.zoom
		}
		if flow.moved && flow.drag == .Pan do flow.at = flow.from + d
	}
	if ui.released && flow.drag != .None {
		#partial switch flow.drag {
		case .Chip:
			if chip == 0 do app.page = .Design
			if chip == 1 do test_start(to_menu(app.sel))
			if chip == 2 do backgrounds_open(app.sel, false)
			if chip == 3 {
				card_delete(p, app.sel)
				collect(p)
			}
		case .Card: if band.drag && flow.moved {
				flow_drop(p, band.id, mouse)
				collect(p)
			}
		case .Pan: if !flow.moved do select("")
		case .Link: if flow.moved && hover != "start" {
				to: Target
				switch {
				case hover == "stop": to = STOP
				case menu_by_id(p, hover) != nil: to = to_menu(hover)
				case hover != "": to = to_title(hover, max(0, chapter))
				}
				if q := target_of(p, flow.port); q != nil && (to.kind != .None || flow.port.kind != .Start) { // undo may have taken the button away
					remember()
					q^ = to
				}
			}
		}
		flow.drag, band.drag = .None, false
		ui.again = true
	}
	if free do ui.cursor = .POINTER if chip >= 0 else .CROSSHAIR if port != nil || flow.drag == .Link else .MOVE if hover != "" || grip != "" || band.drag else .DEFAULT

	// ---------------- drawing
	box(r, BG)
	v := push_view(r, {r.x + flow.at.x, r.y + flow.at.y}, flow.zoom)
	for t, i in p.titles { // one band per movie
		b := flow_area(p, t.id)
		mine := chosen == t.id
		box(b, fade(FG, 0.09 if mine else 0.05), 16)
		if grip == t.id || (band.drag && band.id == t.id) do box({b.x, b.y, b.w, 40}, fade(FG, 0.12), 16)
		if band.id == t.id && app.sel == t.id do frame(b, ACCENT, 2 / flow.zoom, 16)
		for k in 0 ..< 6 do circle({b.x + 18 + f32(k % 2) * 7, b.y + 13 + f32(k / 2) * 7}, 1.8, fade(FG, 0.6)) // here one can hold it
		size := max(15, 13 / flow.zoom)
		room := b.w - 60
		if mine && 40 * flow.zoom >= 34 && b.w * flow.zoom > TOOLS_W + 160 do room -= TOOLS_W / flow.zoom
		text(fmt.tprintf("%d.  %s", i + 1, t.name), {b.x + 38, b.y + 20}, size, fade(FG, 0.85), true, room)
	}
	if band.drag && flow.moved { // where it will go
		if index, on := flow_place(p, band.id, mouse); on {
			y, k, x, w := f32(0), 0, f32(0), f32(0)
			for t in p.titles do if t.id != band.id {
				b := flow_area(p, t.id)
				if k == index do y = b.y - 21
				if k < index do y = b.y + b.h + 21
				if k <= index do x, w = b.x, b.w
				k += 1
			}
			box({x, y - 4 / flow.zoom, w, 8 / flow.zoom}, ACCENT, 4 / flow.zoom)
		}
	}
	focus := hover if hover != "" else app.sel
	lit :: proc(e: Edge, port: ^Edge, focus: string, chapter: int) -> bool {
		if port != nil do return e.port == port.port
		if chapter > 0 do return e.to == to_title(focus, chapter)
		return focus == "" || e.port.node == focus || node_of(e.to) == focus
	}
	for bright in ([2]bool{false, true}) do for e in flow.edges {
		if !e.linked || lit(e, port, focus, chapter) != bright do continue
		calm := e.b.x < e.a.x && focus == "" // arrows that lead back stay faint
		curve(e.a, e.b, fade(kind_colour(e.to), 1 if bright && !calm else 0.25), 3 if bright && !calm else 2, e.port.kind == .End || e.port.kind == .Timeout, true)
	}
	came :: proc(id: string, chapter: int) -> (n: int, from: string) {
		for e in flow.edges do if e.linked && node_of(e.to) == id && e.to.chapter == chapter {
			n += 1
			from = "Start"
			if m := menu_by_id(&app.p, e.port.node); m != nil {
				b := button_by_id(m, e.port.button)
				from = b.label if b != nil else m.name
			} else if t := title_by_id(&app.p, e.port.node); t != nil do from = t.name
		}
		return
	}
	input :: proc(at: V2, used: bool, c: Color) {
		circle(at, 6, FG)
		circle(at, 4.5, c if used else CARD)
	}
	card :: proc(b: Rect, name, tag: string, c: Color) {
		shade(b, 10)
		box(b, CARD, 10)
		box({b.x, b.y, b.w, HEAD}, c, 10)
		box({b.x, b.y + HEAD / 2, b.w, HEAD / 2}, c)
		text(name, {b.x + 14, b.y + HEAD / 2}, 14, DARK, true, b.w - 78)
		text(tag, {b.x + b.w - (38 if app.sel != "" && node_box(&app.p, app.sel) == b else 12), b.y + HEAD / 2}, 10.5, DARK, align = .Right)
	}
	gone :: proc(c: Rect, hot: bool) { // deletes the card
		box(c, BAD if hot else DARK, 13)
		text("✕", {c.x + 13, c.y + 13}, 14, FG, true, align = .Centre)
		if hot do ui.tip = "Delete this card (Del)"
	}
	row :: proc(b: Rect, y: f32, label: string, to: Target) {
		text(label, {b.x + 14, y}, 13, FG, maxw = 122)
		ok := exists(&app.p, to)
		text(fmt.tprintf("→ %s", describe(&app.p, to, true)), {b.x + 142, y}, 13, SOFT if ok else BAD, maxw = b.w - 160)
	}
	for id, i in ([2]string{"start", "stop"}) {
		b := node_box(p, id)
		shade(b, 22)
		box(b, K_START if i == 0 else K_STOP, 22)
		text("▶  Start" if i == 0 else "■  Quit", {b.x + b.w / 2, b.y + 22}, 15, DARK, true, align = .Centre)
		if i == 1 do input({b.x, b.y + 22}, true, K_STOP)
		if app.sel == id do frame(b, FG, 3, 22)
	}
	for &m in p.menus {
		b := node_box(p, m.id)
		card(b, m.name, "MENU", K_MENU)
		w := push_view({b.x, b.y + HEAD, b.w, THUMB}, {b.x, b.y + HEAD - (b.w * PAGE_H / PAGE_W - THUMB) / 2}, b.w / PAGE_W)
		menu_draw(&m, m.buttons[0].id if len(m.buttons) > 0 else "")
		pop_view(w)
		n, _ := came(m.id, 0)
		input({b.x, b.y + HEAD / 2}, n > 0, K_MENU)
		y := b.y + HEAD + THUMB + ROW / 2
		for q in m.buttons {
			row(b, y, q.label, q.target)
			y += ROW
		}
		if m.timeout.kind != .None do row(b, y, "After one loop", m.timeout)
		if app.sel == m.id {
			frame(b, FG, 3, 10)
			for name, i in ([3]string{"✎  Edit", "▶  Test", "Background"}) {
				c := chips[i]
				box(c, fade(FG, 1 if chip == i else 0.92), 22)
				text(name, {c.x + c.w / 2, c.y + 22}, 15, DARK, true, align = .Centre)
			}
			gone(chips[3], chip == 3)
		}
	}
	for t in p.titles {
		b := node_box(p, t.id)
		card(b, t.name, "VIDEO", K_TITLE)
		box({b.x, b.y + HEAD, b.w, THUMB}, {0, 0, 0, 1})
		image(t.thumb, {b.x, b.y + HEAD, b.w, THUMB})
		for k in 0 ..< max(1, len(t.chapters)) {
			y := b.y + HEAD + THUMB + ROW * (f32(k) + 0.5)
			if hover == t.id && chapter == k && (flow.drag == .Link || mouse.y > b.y + HEAD + THUMB) do box({b.x, y - ROW / 2, b.w, ROW}, fade(K_TITLE, 0.3))
			c := t.chapters[k] if k < len(t.chapters) else Chapter{name = "Beginning"}
			n, from := came(t.id, k)
			text(clock(c.start), {b.x + 14, y}, 12.5, SOFT)
			text(c.name, {b.x + 66, y}, 13, FG, maxw = 112 if n > 0 else b.w - 80)
			if n > 0 do text(fmt.tprintf("← %s", from) if n == 1 else fmt.tprintf("← %d links", n), {b.x + 184, y}, 12.5, SOFT, maxw = b.w - 196)
			input({b.x, y}, n > 0, K_TITLE)
		}
		y := b.y + b.h - ROW / 2 - 8
		line({b.x, y - ROW / 2}, {b.x + b.w, y - ROW / 2}, fade(FG, 0.2))
		row(b, y, "When it ends", t.end)
		if app.sel == t.id {
			if band.id != t.id do frame(b, FG, 3, 10)
			gone(chips[3], chip == 3)
		}
	}
	for e in flow.edges do circle(e.a, 8 if port != nil && e.port == port.port else 6, kind_colour(e.to))
	if flow.drag == .Link && flow.moved do curve(flow.port_at, mouse, FG, 3, true, false)
	pop_view(v)
	if now := flow_of(p, app.sel); now != "" && flow.drag == .None do tools(p, now, tools_at(flow_area(p, now), r))
	_ = strings.compare
	_ = sdl.K_A
}

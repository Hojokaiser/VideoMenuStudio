package vms

// Immediate-mode controls: each frame the whole window is described again from the project. Only what
// the user is doing right now (pressing, typing, an open list) is remembered.

import "core:strings"
import "core:unicode/utf8"
import sdl "vendor:sdl3"

over :: proc(r: Rect) -> bool {return inside(r, ui.mouse) && (ui.in_list || ui.list == 0)}

key :: proc(k: sdl.Keycode) -> bool {
	for q in ui.keys do if q == k do return true
	return false
}

click :: proc(id: u64, r: Rect) -> bool {
	if over(r) {
		ui.cursor = .POINTER
		if ui.pressed do ui.active = id
	}
	return ui.released && ui.active == id && over(r)
}

button :: proc(name, label: string, r: Rect, on := false, enabled := true, danger := false, tip := "") -> bool {
	hit := enabled && click(id_of(name), r)
	c := ACCENT if on else HOVER if over(r) && enabled else CARD
	box(r, c, 7)
	text(label, {r.x + r.w / 2, r.y + r.h / 2}, 14, fade(BAD if danger else FG, 1 if enabled else 0.35), on, r.w - 12, .Centre)
	if tip != "" && over(r) do ui.tip = tip
	return hit
}

// ---------------------------------------------------------------- text fields
@(private = "file")
several: bool // the text being edited may have several lines

edit_several :: proc() {several = true} // call right after edit_begin

edit_begin :: proc(id: u64, s: ^string, r: Rect) {
	edit_end(true)
	ui.focus, ui.text, ui.field, several = id, s, r, false
	clear(&ui.buf)
	for ch in s^ do append(&ui.buf, ch)
	ui.mark, ui.caret = 0, len(ui.buf)
	_ = sdl.StartTextInput(app.win)
}

edit_end :: proc(keep: bool) {
	if ui.focus == 0 do return
	s := strings.trim_space(utf8.runes_to_string(ui.buf[:], context.temp_allocator))
	if keep && s != ui.text^ && s != "" {
		remember()
		ui.text^ = strings.clone(s)
	}
	ui.focus, ui.text = 0, nil
	_ = sdl.StopTextInput(app.win)
}

@(private = "file")
replace_marked :: proc(s: string) {
	a, b := min(ui.mark, ui.caret), max(ui.mark, ui.caret)
	remove_range(&ui.buf, a, b)
	n := 0
	for ch in s do if ch >= ' ' || (several && ch == '\n') {
		inject_at(&ui.buf, a + n, ch)
		n += 1
	}
	ui.caret = a + n
	ui.mark = ui.caret
}

@(private = "file")
move :: proc(to: int) {
	ui.caret = clamp(to, 0, len(ui.buf))
	if !ui.shift do ui.mark = ui.caret
}

// Handles typing for the text being edited. Called once a frame before anything is drawn.
edit_keys :: proc() {
	@(static) save_now: bool // one picture later, when the text is in its place
	if save_now {
		save_now = false
		save()
	}
	if ui.focus == 0 do return
	if ui.pressed && !inside(ui.field, ui.mouse) {
		edit_end(true)
		return
	}
	marked := utf8.runes_to_string(ui.buf[min(ui.mark, ui.caret):max(ui.mark, ui.caret)], context.temp_allocator)
	for k in ui.keys do switch {
	case several && (k == sdl.K_RETURN || k == sdl.K_KP_ENTER): replace_marked("\n")
	case k == sdl.K_RETURN || k == sdl.K_KP_ENTER || k == sdl.K_TAB: edit_end(true)
	case k == sdl.K_ESCAPE: edit_end(false)
	case ui.ctrl && k == sdl.K_S:
		edit_end(true)
		save_now, ui.again = true, true
	case ui.ctrl && k == sdl.K_A: ui.mark, ui.caret = 0, len(ui.buf)
	case ui.ctrl && (k == sdl.K_C || k == sdl.K_X):
		if marked != "" do sdl.SetClipboardText(strings.clone_to_cstring(marked, context.temp_allocator))
		if k == sdl.K_X do replace_marked("")
	case ui.ctrl && k == sdl.K_V:
		c := sdl.GetClipboardText()
		replace_marked(string(cstring(c)))
		sdl.free(rawptr(c))
	case k == sdl.K_LEFT: move(ui.caret - 1)
	case k == sdl.K_RIGHT: move(ui.caret + 1)
	case k == sdl.K_HOME: move(0)
	case k == sdl.K_END: move(len(ui.buf))
	case k == sdl.K_BACKSPACE || k == sdl.K_DELETE:
		if ui.mark == ui.caret do ui.mark = clamp(ui.caret + (-1 if k == sdl.K_BACKSPACE else 1), 0, len(ui.buf))
		replace_marked("")
	}
	if ui.focus != 0 {
		if s := strings.to_string(ui.typed); s != "" do replace_marked(s)
	}
	up, down := key(sdl.K_UP), key(sdl.K_DOWN)
	clear(&ui.keys) // they belong to the text, not to the page behind it
	if several && ui.focus != 0 { // whoever draws the lines knows what is above and below
		if up do append(&ui.keys, sdl.K_UP)
		if down do append(&ui.keys, sdl.K_DOWN)
	}
}

// The text being edited, with its cursor. Also used right on the menu page.
edit_draw :: proc(r: Rect, size: f32, c: Color, bold := false, centre := false) {
	s := utf8.runes_to_string(ui.buf[:], context.temp_allocator)
	at := proc(n: int, size: f32, bold: bool) -> f32 {
		return text_width(utf8.runes_to_string(ui.buf[:n], context.temp_allocator), size, bold)
	}
	x := r.x + (max(4, (r.w - text_width(s, size, bold)) / 2) if centre else 8)
	x -= max(0, x + at(ui.caret, size, bold) - (r.x + r.w - 8))
	v := push_view(r, {0, 0}, 1)
	a, b := at(min(ui.mark, ui.caret), size, bold), at(max(ui.mark, ui.caret), size, bold)
	y := r.y + r.h / 2
	if a != b do box({x + a, y - size * 0.65, b - a, size * 1.3}, fade(ACCENT, 0.6))
	text(s, {x, y}, size, c, bold)
	box({x + at(ui.caret, size, bold), y - size * 0.65, 1.5, size * 1.3}, c)
	if ui.pressed && !ui.double && inside(r, ui.mouse) {
		best := 0
		for i in 0 ..= len(ui.buf) do if abs(x + at(i, size, bold) - ui.mouse.x) < abs(x + at(best, size, bold) - ui.mouse.x) do best = i
		ui.caret = best
		ui.mark = best
		ui.again = true
	}
	pop_view(v)
}

field :: proc(name: string, s: ^string, r: Rect) {
	id := id_of(name)
	mine := ui.focus == id
	box(r, BG, 6)
	frame(r, ACCENT if mine else LINE, 1, 6)
	if over(r) do ui.cursor = .TEXT
	if mine {
		ui.field = r
		edit_draw(r, 14, FG)
	} else {
		text(s^, {r.x + 8, r.y + r.h / 2}, 14, FG, maxw = r.w - 16)
		if ui.pressed && over(r) {
			edit_begin(id, s, r)
			ui.again = true
		}
	}
}

// ---------------------------------------------------------------- lists
// A button that opens a list of places a link can go to. True with the choice when one was picked.
choose_target :: proc(name: string, now: Target, r: Rect, none := "") -> (Target, bool) {
	id := id_of(name)
	if click(id, r) {
		ui.list, ui.list_at, ui.list_scroll = id, r, 0
		ui.again = true
	}
	box(r, HOVER if over(r) else CARD, 6)
	ok := exists(&app.p, now)
	free := none != "" && now.kind == .None // may stay empty
	text(none if free else describe(&app.p, now), {r.x + 10, r.y + r.h / 2}, 14, SOFT if free else FG if ok else BAD, maxw = r.w - 32)
	text("▾", {r.x + r.w - 14, r.y + r.h / 2}, 13, SOFT, align = .Centre)
	if app.picked.id == id {
		app.picked.id = 0
		return app.picked.to, true
	}
	return {}, false
}

draw_list :: proc() {
	if ui.list == 0 do return
	ui.in_list = true
	defer ui.in_list = false
	all := make([dynamic]Choice, context.temp_allocator)
	p := &app.p
	append(&all, Choice{"Not connected", {}})
	for m in p.menus do append(&all, Choice{m.name, to_menu(m.id)})
	for t in p.titles {
		append(&all, Choice{strings.concatenate({"▶  ", t.name}, context.temp_allocator), to_title(t.id)})
		for c, k in t.chapters do if k > 0 do append(&all, Choice{strings.concatenate({"      ", clock(c.start), "  ", c.name}, context.temp_allocator), to_title(t.id, k)})
	}
	append(&all, Choice{"Quit", STOP})
	h := min(f32(len(all)) * 28 + 12, 420, app.size.y - 40)
	r := Rect{ui.list_at.x, clamp(ui.list_at.y + ui.list_at.h + 4, 8, app.size.y - h - 8), max(ui.list_at.w, 260), h}
	r.x = min(r.x, app.size.x - r.w - 8)
	ui.list_scroll = clamp(ui.list_scroll - ui.wheel.y * 56, 0, max(0, f32(len(all)) * 28 + 12 - h))
	shade(r, 8)
	box(r, CARD, 8)
	frame(r, LINE, 1, 8)
	v := push_view(shrink(r, 4), {0, 0}, 1)
	for c, i in all {
		q := Rect{r.x + 6, r.y + 6 + f32(i) * 28 - ui.list_scroll, r.w - 12, 28}
		if over(q) && inside(r, ui.mouse) {
			box(q, HOVER, 5)
			ui.cursor = .POINTER
			if ui.released && ui.active == 0 {
				app.picked = {ui.list, c.to}
				ui.list = 0
				ui.again = true
			}
		}
		text(c.name, {q.x + 8, q.y + 14}, 14, SOFT if c.to.chapter > 0 || c.to.kind == .None else FG, maxw = q.w - 16)
	}
	pop_view(v)
	if (ui.pressed && !inside(r, ui.mouse)) || key(sdl.K_ESCAPE) {
		ui.list = 0
		ui.again = true
		clear(&ui.keys)
	}
}

swatches :: proc(name: string, s: ^string, r: Rect, colours: []u32) {
	for c, i in colours {
		q := Rect{r.x + f32(i) * 30, r.y, 24, 24}
		mine := strings.equal_fold(s^, hex_text(c))
		box(q, hex(c), 12)
		frame(q, FG if mine else LINE, 2 if mine else 1, 12)
		if click(id_of(name, i), q) && !mine {
			remember()
			s^ = strings.clone(hex_text(c))
		}
	}
}

hex_text :: proc(c: u32) -> string {
	d := "0123456789abcdef"
	b := make([]u8, 7, context.temp_allocator)
	b[0] = '#'
	for i in 0 ..< 6 do b[i + 1] = d[c >> uint(20 - 4 * i) & 15]
	return string(b)
}

colour_of :: proc(s: string, other: u32) -> Color {
	v: u32
	t := strings.trim_prefix(s, "#")
	if len(t) != 6 do return hex(other)
	for ch in t {
		switch ch {
		case '0' ..= '9': v = v << 4 | u32(ch - '0')
		case 'a' ..= 'f': v = v << 4 | u32(ch - 'a' + 10)
		case 'A' ..= 'F': v = v << 4 | u32(ch - 'A' + 10)
		case: return hex(other)
		}
	}
	return hex(v)
}

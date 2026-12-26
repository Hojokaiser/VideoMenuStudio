package vms

// The Toolbox: everything that can be put on a page, in groups, with a search field.
// It only says what was chosen. The designer places it.

import "core:strings"

@(private = "file")
Tool :: struct {group, name, tip: string}

@(private = "file")
tools := [?]Tool{
	{"Common", "Pointer", "Select and move things on the page (Esc)"},
	{"Common", "Button", "Viewers choose it, and it goes somewhere"},
	{"Common", "Text", "Anything you want to write"},
	{"Common", "Image", "A photo, a logo or a film poster"},
	{"Common", "Clip", "A short piece of video or a GIF that keeps playing"},
	{"Common", "Shape", "A coloured box, for example behind a text"},
	{"Ready-made buttons", "Play button", "Plays the movie of this page"},
	{"Ready-made buttons", "Scenes button", "Goes to the scene page of this movie"},
	{"Ready-made buttons", "Main menu button", "Goes to the page that is shown first"},
	{"Ready-made buttons", "Quit button", "Ends the playback"},
	{"Ready-made buttons", "Picture button", "A button with a picture and its name below"},
	{"Texts", "Title text", "Large and bold"},
	{"Texts", "Subtitle text", "A smaller line below a title"},
	{"Texts", "Paragraph", "Several lines, for example about the movie"},
	{"Shapes", "Rounded box", "A dark, see-through box with round corners"},
	{"Shapes", "Circle", "A filled circle"},
	{"Shapes", "Line", "A thin line to separate things"},
	{"Shapes", "Dark band", "Across the whole page, makes texts easier to read"},
	{"Page", "Heading", "The heading of this page"},
	{"Page", "Background", "Pictures, colours, videos and movement"},
}

@(private = "file")
tb: struct {search: string, scroll, total: f32, shut: [dynamic]string, hidden: bool}

toolbox_width :: proc() -> f32 {return 30 if tb.hidden else 208}

@(private = "file")
is_shut :: proc(g: string) -> int {
	for s, i in tb.shut do if s == g do return i
	return -1
}

// held: the tool in use. Returns the tool that was pressed, and whether it was a double-click.
toolbox :: proc(r: Rect, held: string, busy: bool) -> (press: string, twice: bool) {
	box(r, PANEL)
	line({r.x + r.w, r.y}, {r.x + r.w, r.y + r.h}, LINE)
	if tb.hidden {
		if button("tb.open", "▸", {r.x + 3, r.y + 6, 24, 24}, tip = "Show the Toolbox") do tb.hidden = false
		for ch, i in "TOOLBOX" do text(string([]u8{u8(ch)}), {r.x + 15, r.y + 50 + f32(i) * 15}, 12, SOFT, true, align = .Centre)
		return
	}
	box({r.x, r.y, r.w, 32}, CARD)
	text("Toolbox", {r.x + 12, r.y + 16}, 14, FG, true)
	if button("tb.hide", "◂", {r.x + r.w - 30, r.y + 4, 24, 24}, tip = "Hide the Toolbox") do tb.hidden = true
	// search: it follows what is typed
	id := id_of("tb.search")
	s := Rect{r.x + 8, r.y + 38, r.w - 16, 28}
	now := tb.search
	if ui.focus == id {
		b := strings.builder_make(context.temp_allocator)
		for ch in ui.buf do strings.write_rune(&b, ch)
		now = strings.to_string(b)
	}
	box(s, BG, 5)
	frame(s, ACCENT if ui.focus == id else LINE, 1, 5)
	if over(s) do ui.cursor = .TEXT
	clear_at := Rect{s.x + s.w - 26, s.y + 2, 24, 24}
	if ui.focus == id {
		ui.field = s
		edit_draw({s.x, s.y, s.w - 26, s.h}, 13, FG)
	} else {
		text(now if now != "" else "Search the Toolbox", {s.x + 8, s.y + 14}, 13, FG if now != "" else SOFT, maxw = s.w - 36)
		if ui.pressed && over(s) && !inside(clear_at, ui.mouse) {
			steps := len(app.undo)
			edit_begin(id, &box_text, s)
			_ = steps
			ui.again = true
		}
	}
	if now != "" {
		text("✕", {clear_at.x + 12, s.y + 14}, 12, SOFT, align = .Centre)
		if over(clear_at) && ui.pressed {
			edit_end(false)
			tb.search, box_text, now = "", "", ""
			ui.again = true
		}
	}
	if ui.focus == id && now != tb.search {
		tb.search = strings.clone(now)
		box_text = tb.search // nothing is left to keep when typing ends
	}

	area := Rect{r.x, r.y + 72, r.w, r.h - 72}
	if over(area) do tb.scroll -= ui.wheel.y * 52
	tb.scroll = clamp(tb.scroll, 0, max(0, tb.total - area.h))
	v := push_view(area, {0, 0}, 1)
	defer pop_view(v)
	y := area.y - tb.scroll
	from := y
	find := strings.to_lower(strings.trim_space(now), context.temp_allocator)
	group, shown := "", 0
	has :: proc(s, find: string) -> bool {return strings.contains(strings.to_lower(s, context.temp_allocator), find)}
	named := false // names come first; what the hints say only counts if no name fits
	for t in tools do named |= has(t.name, find) || has(t.group, find)
	for t in tools {
		if find != "" && !(has(t.name, find) || has(t.group, find) if named else has(t.tip, find)) do continue
		shut := find == "" && is_shut(t.group) >= 0
		if t.group != group {
			group = t.group
			g := Rect{r.x, y, r.w, 26}
			hot := over(g) && inside(area, ui.mouse)
			box({g.x, g.y, g.w, 25}, HOVER if hot else CARD)
			text("▸" if shut else "▾", {g.x + 13, g.y + 12}, 12, SOFT, align = .Centre)
			text(t.group, {g.x + 24, g.y + 12}, 13, FG, true, g.w - 32)
			if hot && click(id_of(t.group), g) {
				if i := is_shut(t.group); i >= 0 do ordered_remove(&tb.shut, i)
				else do append(&tb.shut, t.group)
				ui.again = true
			}
			y += 28
		}
		if shut do continue
		shown += 1
		c := Rect{r.x + 4, y, r.w - 8, 28}
		y += 29
		if c.y > area.y + area.h || c.y + c.h < area.y do continue
		hot := over(c) && inside(area, ui.mouse) && !busy
		on := t.name == held || (held == "" && t.name == "Pointer")
		if on do box(c, fade(ACCENT, 0.35), 4)
		else if hot do box(c, HOVER, 4)
		if on do frame(c, ACCENT, 1, 4)
		icon(t.name, {c.x + 20, c.y + 14})
		text(t.name, {c.x + 40, c.y + 14}, 13.5, FG, maxw = c.w - 46)
		if hot {
			ui.tip = t.tip
			ui.cursor = .POINTER
			if ui.pressed do press, twice = t.name, ui.double
		}
	}
	if shown == 0 && find != "" do text("Nothing found", {r.x + r.w / 2, y + 18}, 13, SOFT, align = .Centre)
	tb.total = y - from + 10
	return
}

@(private = "file")
box_text: string

@(private = "file")
icon :: proc(name: string, c: V2) {
	at :: proc(c: V2, x, y: f32) -> V2 {return screen(c + {x, y})}
	label :: proc(c: V2, colour: Color) {
		box({c.x - 10, c.y - 5, 20, 10}, colour, 3)
		box({c.x - 5, c.y - 1, 10, 2}, DARK, 1)
	}
	orange := hex(0xffb347)
	switch name {
	case "Pointer":
		p := [3]V2{at(c, -5, -8), at(c, 6, 3), at(c, -5, 6)}
		fill(p[:], FG)
	case "Button": label(c, orange)
	case "Play button":
		label(c + {0, 0}, orange)
		p := [3]V2{at(c, -3, -4), at(c, 4, 0), at(c, -3, 4)}
		box({c.x - 10, c.y - 5, 20, 10}, orange, 3)
		fill(p[:], DARK)
	case "Scenes button": for i in 0 ..< 4 do box({c.x - 9 + f32(i % 2) * 10, c.y - 7 + f32(i / 2) * 8, 8, 6}, orange, 1)
	case "Main menu button":
		p := [3]V2{at(c, -9, 0), at(c, 0, -8), at(c, 9, 0)}
		fill(p[:], orange)
		box({c.x - 6, c.y, 12, 7}, orange)
	case "Quit button": box({c.x - 6, c.y - 6, 12, 12}, orange, 1)
	case "Picture button":
		box({c.x - 9, c.y - 8, 18, 11}, hex(0x4fc3f7), 1)
		box({c.x - 9, c.y + 4, 18, 4}, orange, 1)
	case "Text": text("Aa", c, 15, FG, true, align = .Centre)
	case "Title text", "Heading": text("T" if name == "Title text" else "H", c, 18, FG, true, align = .Centre)
	case "Subtitle text": text("t", c, 16, FG, align = .Centre)
	case "Paragraph": for w, i in ([4]f32{18, 18, 18, 10}) do box({c.x - 9, c.y - 7 + f32(i) * 4.5, w, 2}, FG)
	case "Image", "Background":
		box({c.x - 10, c.y - 7, 20, 14}, hex(0x4fc3f7), 2)
		circle(c + {5, -3}, 2, hex(0xfff3c4))
		p := [3]V2{at(c, -9, 7), at(c, -2, -2), at(c, 6, 7)}
		fill(p[:], hex(0x1b4033))
	case "Clip":
		box({c.x - 10, c.y - 7, 20, 14}, hex(0xba68c8), 2)
		p := [3]V2{at(c, -3, -4), at(c, 5, 0), at(c, -3, 4)}
		fill(p[:], FG)
	case "Shape": box({c.x - 9, c.y - 6, 18, 12}, fade(FG, 0.5))
	case "Rounded box": box({c.x - 9, c.y - 6, 18, 12}, fade(FG, 0.5), 4)
	case "Circle": circle(c, 7, fade(FG, 0.5))
	case "Line": box({c.x - 9, c.y - 1, 18, 2}, FG)
	case "Dark band":
		frame({c.x - 9, c.y - 7, 18, 14}, SOFT)
		box({c.x - 9, c.y, 18, 5}, fade(FG, 0.6))
	}
}

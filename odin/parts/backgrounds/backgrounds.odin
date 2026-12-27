package vms

// The background of a page: how it is drawn and moves, and the window for changing it quickly.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:hash"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import sdl "vendor:sdl3"

// ---------------------------------------------------------------- drawing; the export computes the same movement
background_draw :: proc(m: ^Menu) {
	page := Rect{0, 0, PAGE_W, PAGE_H}
	if clip_show(m.bg_video, page) do return
	t, kind := play_time(m), raw_text(m.raw, "bg_move")
	if t >= 0 && (kind == "zoom" || kind == "drift") && m.bg_image != "" {
		turn := 2 * f32(math.PI) * t / loop_of(m)
		k := 1.04 if kind == "drift" else 1.09 - 0.08 * math.cos(turn)
		at := V2{0.5, 0.5}
		if kind == "drift" do at += {0.5 * math.sin(turn), 0.4 * math.cos(turn)}
		v := push_view(page, {0, 0}, 1)
		ok := image(m.bg_image, {(PAGE_W - PAGE_W * k) * at.x, (PAGE_H - PAGE_H * k) * at.y, PAGE_W * k, PAGE_H * k})
		pop_view(v)
		if ok do return
	} else if image(m.bg_image, page) do return
	tone :: proc(c: Color, k: f32) -> Color {return {min(1, c.r * k), min(1, c.g * k), min(1, c.b * k), 1}}
	c := colour_of(m.bg_color, 0x1b2540)
	gradient(page, tone(c, 1.15), tone(c, 0.4))
}

// Snow, lights and stars, over the background and its elements. Standing still while the page does not play.
sparks_draw :: proc(m: ^Menu) {
	kind := raw_text(m.raw, "bg_move")
	n := 90 if kind == "snow" else 22 if kind == "lights" else 80 if kind == "stars" else 0
	if n == 0 do return
	seconds, turn := loop_of(m), 2 * f32(math.PI)
	u := max(0, play_time(m)) / seconds
	u -= math.floor(u)
	v := push_view({0, 0, PAGE_W, PAGE_H}, {0, 0}, 1)
	defer pop_view(v)
	tint := colour_of(m.accent, 0xffb347)
	for i in 0 ..< n {
		q: [5]f32
		for &x, k in q { // always the same numbers
			z := u64(i * 5 + k + 1) * 0x9E3779B97F4A7C15
			z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
			z = (z ~ (z >> 27)) * 0x94D049BB133111EB
			x = f32((z ~ (z >> 31)) % 10007) / 10007
		}
		switch kind {
		case "snow":
			laps := max(1, math.round(seconds / (12 - 5 * q[2])))
			y := q[1] + u * laps
			y = (y - math.floor(y)) * (PAGE_H + 20) - 10
			circle({q[0] * PAGE_W + 14 * math.sin(turn * (u * laps + q[3])), y}, 1 + q[2] * 3.4, {1, 1, 1, 0.45 + 0.4 * q[4]})
		case "lights":
			r := 14 + math.floor(q[2] * 5) * 9
			laps := max(1, math.round(seconds / 14))
			p := q[1] + u * laps
			p -= math.floor(p)
			at := V2{q[0] * PAGE_W + 30 * math.sin(turn * (u * laps + q[3])), PAGE_H + r - p * (PAGE_H + 2 * r)}
			for k in 1 ..= 4 do circle(at, r * f32(k) / 4, fade(tint, (0.05 + 0.07 * q[4]) * math.sin(math.PI * p)))
		case:
			laps := max(1, math.round(seconds / (2 + 4 * q[3])))
			circle({q[0] * PAGE_W, q[1] * PAGE_H * 0.8}, 1 + q[2] * 1.8, {1, 1, 1, 0.16 + 0.84 * (0.5 + 0.5 * math.sin(turn * (u * laps + q[4])))})
		}
	}
}

// ---------------------------------------------------------------- the window
@(private = "file")
Range :: enum {Page, Movie, All}
@(private = "file")
state: struct {
	id:     string, // the page it was opened for
	on:     Range,
	scroll: f32,
	fresh:  bool,
	small:  bool, // the short list of a right click instead of the window
	at:     V2,
	lock:   sync.Mutex,
	answer: string,
}
@(private = "file")
LIST :: "backgrounds"

backgrounds_shown :: proc() -> bool {return state.id != ""}

// movie: change all pages of the movie, until the user chooses otherwise.
backgrounds_open :: proc(id: string, movie: bool) {
	if menu_by_id(&app.p, id) == nil {
		say("This flow has no menu page yet. Auto connect makes one.")
		return
	}
	edit_end(true)
	state.id, state.on, state.scroll, state.fresh, state.small = strings.clone(id), .Movie if movie else .Page, 0, true, false
	ui.list = id_of(LIST) // nothing behind it answers now
	play_start(state.id, true)
}

// The list that a right click on a page opens.
page_menu :: proc(id: string) {
	edit_end(true)
	state.id, state.on, state.fresh, state.small, state.at = strings.clone(id), .Page, true, true, ui.mouse
	ui.list = id_of(LIST)
	ui.again = true
}

@(private = "file")
short_list :: proc(m: ^Menu) {
	p := &app.p
	f := title_by_id(p, flow_of(p, m.id))
	same := 0
	for &q in p.menus do if f != nil && flow_of(p, q.id) == f.id do same += 1
	many := len(p.menus) > 1
	W :: 330
	ROW :: 34
	names := [6]string{"Change background…", "Change background of all pages…", "Use this background on all pages", "Use this background on this movie’s pages", "Remove background", "Edit this page"}
	can := [6]bool{true, many, many, same > 1 && same < len(p.menus), m.bg_image != "" || m.bg_video != "", app.page != .Design || app.sel != m.id}
	n := 0
	for c in can do if c do n += 1
	H := f32(n) * ROW + 12
	r := Rect{clamp(state.at.x, 4, max(4, app.size.x - W - 4)), clamp(state.at.y, 4, max(4, app.size.y - H - 4)), W, H}
	if (ui.pressed || ui.right) && !inside(r, ui.mouse) && !state.fresh {
		close()
		return
	}
	state.fresh = false
	ui.cursor, ui.tip = .DEFAULT, ""
	shade(r, 10)
	box(r, PANEL, 10)
	frame(r, LINE, 1, 10)
	y := r.y + 6
	for name, i in names {
		if !can[i] do continue
		q := Rect{r.x + 6, y, W - 12, ROW}
		y += ROW
		if inside(q, ui.mouse) {
			box(q, HOVER, 6)
			ui.cursor = .POINTER
		}
		text(name, {q.x + 12, q.y + ROW / 2}, 14, FG, maxw = q.w - 20)
		if !click(id_of("bg.short", i), q) do continue
		id := strings.clone(m.id, context.temp_allocator)
		switch i {
		case 0, 1:
			backgrounds_open(id, false)
			if i == 1 do state.on = .All
			return
		case 2, 3: spread(m, "" if i == 2 else f.id)
		case 4: change({.Plain, ""})
		case 5:
			select(id)
			app.page = .Design
		}
		close()
		return
	}
}

// Gives the other pages the background of this one, with its movement. only: just the pages of that movie.
@(private = "file")
spread :: proc(m: ^Menu, only: string) {
	remember()
	p := &app.p
	from, n := m.id, 0
	for &q in p.menus {
		if q.id == from || only != "" && flow_of(p, q.id) != only do continue
		back := menu_by_id(p, from)
		q.bg_image, q.bg_video, q.bg_color = strings.clone(back.bg_image), strings.clone(back.bg_video), strings.clone(back.bg_color)
		q.raw[strings.clone("bg_move")] = json.String(strings.clone(raw_text(back.raw, "bg_move")))
		drawn(&q)
		n += 1
	}
	say(fmt.tprintf("%d more page%s now %s this background.", n, "" if n == 1 else "s", "has" if n == 1 else "have"))
	ui.again = true
}

@(private = "file")
drawn :: proc(m: ^Menu) { // a cloned DVD page had its texts in the old picture: now they are drawn
	for &b in m.buttons do if see_through(b) {
		b.raw["clear"] = json.Boolean(false)
		b.size = max(b.size, 18)
		if m.heading == "" do m.heading = m.name
	}
}

@(private = "file")
close :: proc() {
	state.id = ""
	if ui.list == id_of(LIST) do ui.list = 0
	play_end()
	ui.again = true
}

@(private = "file")
Change :: struct {what: enum {Picture, Colour, Video, Move, Plain}, value: string}

@(private = "file")
change :: proc(c: Change) {
	remember()
	p := &app.p
	f, n := flow_of(p, state.id), 0
	for &m in p.menus {
		if state.on == .Page && m.id != state.id || state.on == .Movie && flow_of(p, m.id) != f do continue
		n += 1
		if c.what == .Move {
			m.raw[strings.clone("bg_move")] = json.String(strings.clone(c.value))
			continue
		}
		m.bg_image, m.bg_video = "", ""
		switch c.what {
		case .Picture: m.bg_image = strings.clone(c.value)
		case .Video: m.bg_video = strings.clone(c.value)
		case .Colour: m.bg_color = strings.clone(c.value)
		case .Plain, .Move:
		}
		drawn(&m)
	}
	if n > 1 do say(fmt.tprintf("Changed on %d pages.", n))
	ui.again = true
}

@(private = "file")
ask :: proc(video: bool) {
	@(static) pictures := [1]sdl.DialogFileFilter{{"Pictures", "png;jpg;jpeg;bmp"}}
	@(static) videos := [1]sdl.DialogFileFilter{{"Videos and animations", "gif;mkv;mp4;m4v;mov;avi;webm;ts;m2ts;mpg;mpeg;vob;wmv;flv"}}
	sdl.ShowOpenFileDialog(proc "c" (_: rawptr, list: [^]cstring, _: i32) {
			context = runtime.default_context()
			if list == nil || list[0] == nil do return
			sync.lock(&state.lock)
			state.answer = strings.clone(string(list[0]))
			sync.unlock(&state.lock)
			wake()
		}, nil, app.win, &videos[0] if video else &pictures[0], 1, nil, false)
}

background_file :: proc(path: string) { // a file that was chosen or dropped
	switch {
	case is_image(path): change({.Picture, path})
	case is_clip(path):
		if w, _, _ := media_size(path); w > 0 do change({.Video, path})
		else do say(fmt.tprintf("%s cannot be read.", filepath.base(path)))
	case: say("Please choose a picture or a video.")
	}
}

// A sharp picture of a scene. The small one in the list is only for looking.
@(private = "file")
scene :: proc(t: ^Title, ms: int, small: string) -> string {
	dir := strings.concatenate({host.data_dir, "/scenes"}, context.temp_allocator)
	_ = os.make_directory_all(dir)
	file := fmt.tprintf("%s/%016x.jpg", dir, hash.fnv64a(transmute([]u8)fmt.tprintf("%s|%d|%d", t.path, t.duration, ms)))
	if !os.exists(file) {
		_, _, _, _ = os.process_exec({command = {"ffmpeg", "-nostdin", "-y", "-v", "error", "-ss", fmt.tprintf("%.3f", f64(ms) / 1000), "-i", t.path,
			"-frames:v", "1", "-vf", "scale=1280:-2", "-q:v", "3", file}}, context.temp_allocator)
	}
	return file if os.exists(file) else small
}

backgrounds_draw :: proc() {
	p := &app.p
	m := menu_by_id(p, state.id)
	if m == nil || ui.list != id_of(LIST) || key(sdl.K_ESCAPE) || test.on {
		close()
		clear(&ui.keys)
		return
	}
	ui.in_list = true
	defer ui.in_list = false
	sync.lock(&state.lock)
	path := state.answer
	state.answer = ""
	sync.unlock(&state.lock)
	if path != "" {
		background_file(path)
		m = menu_by_id(p, state.id)
	}

	if state.small {
		short_list(m)
		return
	}

	W, H := min(f32(960), app.size.x - 40), min(f32(620), app.size.y - 40)
	r := Rect{(app.size.x - W) / 2, (app.size.y - H) / 2, W, H}
	if ui.pressed && !inside(r, ui.mouse) && !state.fresh {
		close()
		return
	}
	state.fresh = false
	ui.cursor, ui.tip = .DEFAULT, ""
	box({0, 0, app.size.x, app.size.y}, {0, 0, 0, 0.6})
	box(r, PANEL, 12)
	frame(r, LINE, 1, 12)
	text(fmt.tprintf("Background of “%s”", m.name), {r.x + 24, r.y + 30}, 19, FG, true, W - 160)
	if button("bg.done", "Done", {r.x + W - 104, r.y + 14, 80, 34}, true) {
		close()
		return
	}

	// left: the page as it will be, and its movement
	x, y, w := r.x + 24, r.y + 64, f32(400)
	shown := Rect{x, y, w, w * PAGE_H / PAGE_W}
	v := push_view(shown, {x, y}, w / PAGE_W)
	menu_draw(m, m.buttons[0].id if len(m.buttons) > 0 else "")
	pop_view(v)
	frame(shown, LINE)
	y += shown.h + 24
	text("Change", {x, y}, 13.5, SOFT)
	f := title_by_id(p, flow_of(p, m.id))
	names := [Range]string{.Page = "This page", .Movie = "This movie", .All = "All pages"}
	if state.on == .Movie && f == nil do state.on = .Page
	bx := x + 66
	for name, k in names {
		if button(fmt.tprintf("bg.on%d", int(k)), name, {bx, y - 16, 106, 32}, state.on == k, k != .Movie || f != nil) do state.on = k
		bx += 112
	}
	y += 40
	text("Movement", {x, y}, 15, FG, true)
	y += 20
	now := raw_text(m.raw, "bg_move")
	moves := [6][2]string{{"", "None"}, {"zoom", "Zoom"}, {"drift", "Drift"}, {"snow", "Snow"}, {"lights", "Lights"}, {"stars", "Stars"}}
	for c, i in moves {
		can := i != 1 && i != 2 || m.bg_image != ""
		q := Rect{x + f32(i % 3) * 136, y + f32(i / 3) * 40, 128, 34}
		if button(fmt.tprintf("bg.m%d", i), c[1], q, now == c[0], can || now == c[0], tip = "" if can else "Needs a picture") && now != c[0] do change({.Move, c[0]})
	}
	y += 98
	text("Plain colour", {x, y}, 15, FG, true)
	y += 16
	for c, i in ([13]u32{0x1b2540, 0x3a1b40, 0x40211b, 0x1b4033, 0x33363d, 0x0c2f4a, 0x4a0c1c, 0x000000, 0x5a3a0a, 0x0a4f53, 0x6b1d5c, 0x2f4f8f, 0x8a8f99}) {
		q := Rect{x + f32(i) * 31, y, 26, 26}
		mine := m.bg_image == "" && m.bg_video == "" && strings.equal_fold(m.bg_color, hex_text(c))
		box(q, hex(c), 13)
		frame(q, FG if mine else LINE, 2 if mine else 1, 13)
		if click(id_of("bg.c", i), q) && !mine do change({.Colour, hex_text(c)})
	}
	y += 44
	if button("bg.pic", "Picture…", {x, y, 128, 34}, tip = "Your own picture") do ask(false)
	if button("bg.vid", "Moving video…", {x + 136, y, 128, 34}, tip = "A short video or GIF that repeats, in MKV, TV files and DVDs") do ask(true)
	if button("bg.none", "Remove", {x + 272, y, 128, 34}, enabled = m.bg_image != "" || m.bg_video != "", tip = "Back to the plain colour") do change({.Plain, ""})

	// right: pictures to click
	list := Rect{r.x + 448, r.y + 60, W - 448 - 12, H - 72}
	if inside(list, ui.mouse) do state.scroll -= ui.wheel.y * 60
	v = push_view(list, {0, 0}, 1)
	defer pop_view(v)
	GAP :: 10
	cw := (list.w - 12 - 2 * GAP) / 3
	ch := cw * PAGE_H / PAGE_W
	top := list.y + 4 - state.scroll
	y = top
	tile :: proc(file: string, k: int, x: f32, y: ^f32, w, h: f32, list: Rect, on: bool, tip: string) -> bool {
		q := Rect{x + f32(k % 3) * (w + GAP), y^ + f32(k / 3) * (h + GAP), w, h}
		if q.y > list.y + list.h || q.y + h < list.y do return false
		if !image(file, q, 6) do box(q, CARD, 6)
		hot := inside(q, ui.mouse) && inside(list, ui.mouse)
		frame(q, ACCENT if on else FG if hot else LINE, 3 if on else 1, 6)
		if hot && tip != "" do ui.tip = tip
		return hot && click(id_of("bg.tile", int(q.x) * 4099 + int(q.y + list.y)), q)
	}
	text("Ready-made", {list.x, y + 10}, 15, FG, true)
	y += 28
	ready := template_pictures()
	for file, i in ready do if tile(file, i, list.x, &y, cw, ch, list, m.bg_image == file, "") {
		change({.Picture, file})
		return
	}
	y += f32((len(ready) + 2) / 3) * (ch + GAP) + 14
	for &t in p.titles { // this movie first
		if f != nil && t.id != f.id && state.on != .All do continue
		text(fmt.tprintf("Scenes of %s", t.name), {list.x, y + 10}, 15, FG, true, list.w - 12)
		y += 28
		n := 0
		if t.thumb != "" {
			if tile(t.thumb, 0, list.x, &y, cw, ch, list, false, "") {
				change({.Picture, scene(&t, t.duration / 5, t.thumb)})
				return
			}
			n = 1
		}
		for c in t.chapters do if c.thumb != "" {
			if tile(c.thumb, n, list.x, &y, cw, ch, list, false, c.name) {
				change({.Picture, scene(&t, min(c.start + 2000, max(0, t.duration - 500)), c.thumb)})
				return
			}
			n += 1
		}
		y += f32((n + 2) / 3) * (ch + GAP) + 14
	}
	state.scroll = clamp(state.scroll, 0, max(0, y - top - list.h))
}

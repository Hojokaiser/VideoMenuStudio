package vms

// Templates: a whole design for a menu page. Ten and two come with this part, others are the user's own.
// Only things that both exports know are used, so a page looks the same here, in an MKV and on a DVD.

import "base:runtime"
import "core:crypto/hash"
import "core:encoding/base64"
import enc "core:encoding/hex"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:time"
import sdl "vendor:sdl3"

@(private = "file")
Spot :: struct {x, y, w, h, size: f32}
@(private = "file")
Layout :: enum {Centre, Left, Right, Row, Two, Spots}

// What is stored in a .menutemplate file.
@(private = "file")
Design_File :: struct {
	menutemplate:                                                     int, // the format, 1
	name, bg_color, accent, fg, bg_video, enter, enter_speed, bg_move, glow: string,
	heading_size, heading_y:                                          f32,
	buttons, scenes:                                                  []Spot, // plain buttons, and those with a picture
	picture_type, picture:                                            string, // the picture itself, as base64
}

@(private = "file")
Template :: struct {
	using d: Design_File,
	layout:  Layout,
	image:   string, // where the picture is on this computer
	file:    string, // only for the user's own
}

@(private = "file")
ready: []Template
@(private = "file")
state: struct {
	open, loaded, keep, sure: bool,
	own:                      [dynamic]Template,
	pick:                     int, // ready-made first, then own
	scroll:                   f32,
	name:                     string,
	undos:                    int, // before the name was edited
	dirty:                    bool,
	lock:                     sync.Mutex,
	add, share:               string, // answers of the file windows
}

@(private = "file")
LIMIT :: 40 << 20
@(private = "file")
TYPES :: [4]string{".jpg", ".jpeg", ".png", ".bmp"}

@(private = "file")
in_folder :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/templates/", name}, context.temp_allocator)}

@(private = "file")
make_ready :: proc() {
	T :: struct {name, picture, bg, accent: string, layout: Layout, move: [4]string, size, y: f32}
	list := [?]T {
		{"Classic", "", "#1b2540", "#ffb347", .Centre, {"", "", "", ""}, 54, 70},
		{"Minimal", "", "#33363d", "#ffffff", .Left, {"fade", "", "", ""}, 48, 74},
		{"Cinema", "cinema", "#3a0508", "#ffd166", .Centre, {"one", "slow", "drift", "shine"}, 58, 74},
		{"Night sky", "night", "#14264f", "#ffe9a8", .Left, {"fade", "slow", "stars", "glow"}, 54, 74},
		{"Winter", "winter", "#3f6da3", "#ffffff", .Centre, {"rise", "", "snow", "glow"}, 54, 74},
		{"Sunset", "sunset", "#8a3a6b", "#ffd98a", .Left, {"slide", "slow", "zoom", "glow"}, 54, 74},
		{"Neon", "neon", "#1a0833", "#ff5cc8", .Two, {"pop", "fast", "", "pulse"}, 58, 74},
		{"Old film", "film", "#6e5b3f", "#ffe2a0", .Row, {"fade", "", "drift", "shine"}, 60, 150},
		{"Party", "party", "#1768a8", "#ffd34d", .Two, {"pop", "fast", "lights", "pulse"}, 60, 74},
		{"Elegant", "elegant", "#0b2620", "#d4af62", .Centre, {"fade", "slow", "", "shine"}, 52, 90},
		{"Forest", "forest", "#3f6a62", "#ffe08a", .Right, {"rise", "slow", "lights", "glow"}, 54, 74},
		{"Ocean", "ocean", "#0a4f73", "#7fe3ee", .Right, {"fade", "slow", "lights", "glow"}, 54, 74},
	}
	files := [?]struct {name: string, data: []u8} {
		{"cinema", #load("pictures/cinema.jpg")}, {"night", #load("pictures/night.jpg")}, {"winter", #load("pictures/winter.jpg")},
		{"sunset", #load("pictures/sunset.jpg")}, {"neon", #load("pictures/neon.jpg")}, {"film", #load("pictures/film.jpg")},
		{"party", #load("pictures/party.jpg")}, {"elegant", #load("pictures/elegant.jpg")}, {"forest", #load("pictures/forest.jpg")},
		{"ocean", #load("pictures/ocean.jpg")},
	}
	_ = os.make_directory_all(in_folder("pictures"))
	_ = os.make_directory_all(in_folder("own"))
	ready = make([]Template, len(list))
	for t, i in list {
		q := Template{layout = t.layout}
		q.name, q.bg_color, q.accent, q.fg = t.name, t.bg, t.accent, "#ffffff"
		q.enter, q.enter_speed, q.bg_move, q.glow = t.move[0], t.move[1], t.move[2], t.move[3]
		q.heading_size, q.heading_y = t.size, t.y
		for f in files do if f.name == t.picture {
			q.image = strings.clone(in_folder(fmt.tprintf("pictures/%s.jpg", f.name)))
			if st, err := os.stat(q.image, context.temp_allocator); err != nil || int(st.size) != len(f.data) do store(q.image, f.data)
		}
		ready[i] = q
	}
}

@(private = "file")
store :: proc(path: string, data: []u8) -> bool {
	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	return os.write_entire_file(tmp, data) == nil && os.rename(tmp, path) == nil
}

@(private = "file")
is_colour :: proc(s: string) -> bool {
	if len(s) != 7 || s[0] != '#' do return false
	for ch in s[1:] do if !strings.contains_rune("0123456789abcdefABCDEF", ch) do return false
	return true
}

// Reads a template file. It may come from somebody else, so nothing in it is trusted.
@(private = "file")
read_template :: proc(path: string) -> (t: Template, ok: bool) {
	st := os.stat(path, context.temp_allocator) or_else {}
	if st.size <= 0 || st.size > LIMIT * 3 / 2 do return
	data, err := os.read_entire_file_from_path(path, context.allocator)
	if err != nil do return
	defer delete(data)
	if json.unmarshal(data, &t.d) != nil || t.menutemplate != 1 || t.name == "" do return
	if !is_colour(t.bg_color) || !is_colour(t.accent) || !is_colour(t.fg) do return
	one_of :: proc(s: string, list: []string) -> bool {
		for q in list do if q == s do return true
		return false
	}
	if !one_of(t.enter, {"", "fade", "rise", "slide", "pop", "one"}) do t.enter = ""
	if !one_of(t.enter_speed, {"", "fast", "slow"}) do t.enter_speed = ""
	if !one_of(t.bg_move, {"", "zoom", "drift", "snow", "lights", "stars"}) do t.bg_move = ""
	if !one_of(t.glow, {"", "pulse", "glow", "shine"}) do t.glow = ""
	within :: proc(v, low, high, other: f32) -> f32 {return v if v >= low && v <= high else other}
	t.heading_size, t.heading_y = within(t.heading_size, 12, 200, 54), within(t.heading_y, 0, PAGE_H, 70)
	for list in ([2][]Spot{t.buttons, t.scenes}) do for &s in list {
		s.w, s.h, s.size = within(s.w, 40, PAGE_W, 300), within(s.h, 24, PAGE_H, 54), within(s.size, 10, 120, 28)
		s.x, s.y = within(s.x, 0, PAGE_W - s.w, 0), within(s.y, 0, PAGE_H - s.h, 0)
	}
	if t.bg_video != "" && !os.exists(t.bg_video) do t.bg_video = ""
	if t.picture != "" {
		if !one_of(t.picture_type, {".jpg", ".jpeg", ".png", ".bmp"}) do return
		raw, bad := base64.decode(t.picture, allocator = context.allocator)
		if bad != nil do return
		defer delete(raw)
		sum, _ := enc.encode(hash.hash_bytes(.SHA256, raw, context.temp_allocator)[:10], context.temp_allocator)
		t.image = strings.clone(in_folder(fmt.tprintf("pictures/%s%s", string(sum), t.picture_type)))
		if !os.exists(t.image) && !store(t.image, raw) do return
		delete(t.picture)
		t.picture = ""
	}
	t.layout, t.file = .Spots, strings.clone(path)
	return t, true
}

@(private = "file")
load :: proc() {
	if state.loaded do return
	state.loaded = true
	make_ready()
	list, _ := os.read_all_directory_by_path(in_folder("own"), context.temp_allocator)
	for f in list do if strings.has_suffix(f.name, ".menutemplate") {
		if t, ok := read_template(f.fullpath); ok do append(&state.own, t)
	}
	sort_own()
}
// The ready-made pictures, for the background window.
template_pictures :: proc() -> []string {
	load()
	out := make([dynamic]string, context.temp_allocator)
	for t in ready do if t.image != "" do append(&out, t.image)
	return out[:]
}
@(private = "file")
sort_own :: proc() { // oldest first; the file names hold the time
	for i in 1 ..< len(state.own) do for k := i; k > 0 && state.own[k].file < state.own[k - 1].file; k -= 1 {
		state.own[k], state.own[k - 1] = state.own[k - 1], state.own[k]
	}
}
@(private = "file")
new_file :: proc() -> string {return in_folder(fmt.tprintf("own/%d.menutemplate", time.to_unix_nanoseconds(time.now()) / 1000))}

// ---------------------------------------------------------------- using a design
@(private = "file")
has_scenes :: proc(m: ^Menu) -> bool {
	for b in m.buttons do if b.thumb != "" do return true
	return false
}

@(private = "file")
place :: proc(m: ^Menu, t: ^Template) {
	set :: proc(b: ^Button, s: Spot) {b.x, b.y, b.w, b.h, b.size = math.round(s.x), math.round(s.y), math.round(s.w), math.round(s.h), math.round(s.size)}
	column :: proc(m: ^Menu, x, w, top, bottom: f32) {
		n := f32(len(m.buttons))
		step := min(72, (bottom - top) / n)
		h := min(54, step - 6)
		for &b, i in m.buttons do set(&b, {x, top + (bottom - top - n * step) / 2 + f32(i) * step, w, h, min(28, h * 0.62)})
	}
	grid :: proc(m: ^Menu, across: int, top, bottom, gap: f32) { // the last line is centred
		n := len(m.buttons)
		lines := (n + across - 1) / across
		w := (864 - gap * f32(across - 1)) / f32(across)
		w = min(w, 300)
		step := min(72, (bottom - top) / f32(lines))
		h := min(54, step - 6)
		y := top + (bottom - top - f32(lines) * step) / 2
		for &b, i in m.buttons {
			in_line := min(across, n - i / across * across)
			all := f32(in_line) * (w + gap) - gap
			set(&b, {(PAGE_W - all) / 2 + f32(i % across) * (w + gap), y + f32(i / across) * step, w, h, min(28, h * 0.62)})
		}
	}
	n := len(m.buttons)
	if n == 0 do return
	if has_scenes(m) || len(t.scenes) > 0 { // scene pages keep their places, unless the template was made from one
		pictures, plain := 0, 0
		for b in m.buttons do if b.thumb != "" do pictures += 1
			else do plain += 1
		if pictures == 0 || pictures > len(t.scenes) || plain > len(t.buttons) do return
		pictures, plain = 0, 0
		for &b in m.buttons do if b.thumb != "" {
			set(&b, t.scenes[pictures])
			pictures += 1
		} else {
			set(&b, t.buttons[plain])
			plain += 1
		}
		return
	}
	if n > 12 && t.layout != .Row && !(t.layout == .Spots && n <= len(t.buttons)) { // one column would get too thin
		grid(m, 2, 130, 530, 24)
		return
	}
	switch t.layout {
	case .Centre: column(m, 352, 320, 130, 530)
	case .Left: column(m, 84, 330, 130, 530)
	case .Right: column(m, 610, 330, 130, 530)
	case .Two: grid(m, 2, 140, 530, 24)
	case .Row: grid(m, clamp(n, 1, 4) if n < 5 else (n + 1) / 2 if n < 9 else 5, 520 - 72 * (1 if n < 5 else 2 if n < 11 else 4), 520, 16)
	case .Spots:
		if len(t.buttons) == 0 do return
		if n <= len(t.buttons) {
			for &b, i in m.buttons do set(&b, t.buttons[i])
			return
		}
		// more buttons than the template has places
		low, high, top := f32(PAGE_W), f32(0), f32(PAGE_H)
		for s in t.buttons do low, high, top = min(low, s.x), max(high, s.x + s.w), min(top, s.y)
		if high - low <= 460 do column(m, low, high - low, min(top, 160), 540)
		else do grid(m, 2, 140, 530, 24)
	}
}

// Gives a page this design. Its texts and links stay as they are.
@(private = "file")
give :: proc(m: ^Menu, t: ^Template, arrange_too: bool) {
	m.bg_color, m.accent, m.fg, m.bg_image, m.bg_video = t.bg_color, t.accent, t.fg, t.image, t.bg_video
	// a cloned DVD page has its texts in the old picture: now they are drawn
	for &b in m.buttons do if c, _ := b.raw["clear"].(json.Boolean); bool(c) {
		b.raw["clear"] = json.Boolean(false)
		b.size = max(b.size, 18)
		if m.heading == "" do m.heading = m.name
	}
	if !arrange_too do return
	if has_scenes(m) == (len(t.scenes) > 0) do m.heading_size, m.heading_y = t.heading_size, t.heading_y
	place(m, t)
}

@(private = "file")
Range :: enum {Page, Movie, All}

@(private = "file")
apply :: proc(t: ^Template, m: ^Menu, r: Range) {
	remember()
	id, movie, count := m.id, owner(m^), 0
	for &q in app.p.menus {
		if r == .Page && q.id != id || r == .Movie && owner(q) != movie do continue
		give(&q, t, !state.keep)
		// the project keeps its own copies: a template may be deleted later
		q.heading = strings.clone(q.heading)
		q.bg_color, q.accent, q.fg = strings.clone(q.bg_color), strings.clone(q.accent), strings.clone(q.fg)
		q.bg_image, q.bg_video = strings.clone(q.bg_image), strings.clone(q.bg_video)
		for v in ([4][2]string{{"enter", t.enter}, {"enter_speed", t.enter_speed}, {"bg_move", t.bg_move}, {"glow", t.glow}}) {
			if v[1] != "" || v[0] in q.raw do q.raw[strings.clone(v[0])] = json.String(strings.clone(v[1]))
		}
		count += 1
	}
	select(id)
	app.page = .Design
	templates_open(false)
	say(fmt.tprintf("“%s” is used on %s. Undo brings the old design back.", t.name, "this page" if count == 1 else fmt.tprintf("%d pages", count)))
}

// ---------------------------------------------------------------- the user's own
@(private = "file")
keep_design :: proc(m: ^Menu, name: string) {
	raw :: proc(m: ^Menu, k: string) -> string {
		s, _ := m.raw[k].(json.String)
		return string(s)
	}
	d := Design_File{menutemplate = 1, name = name, bg_color = m.bg_color, accent = m.accent, fg = m.fg, bg_video = m.bg_video,
		enter = raw(m, "enter"), enter_speed = raw(m, "enter_speed"), bg_move = raw(m, "bg_move"), glow = raw(m, "glow"),
		heading_size = m.heading_size, heading_y = m.heading_y}
	plain, scenes := make([dynamic]Spot, context.temp_allocator), make([dynamic]Spot, context.temp_allocator)
	for b in m.buttons do append(&scenes if b.thumb != "" else &plain, Spot{b.x, b.y, b.w, b.h, b.size})
	d.buttons, d.scenes = plain[:], scenes[:]
	if m.bg_image != "" {
		data, err := os.read_entire_file_from_path(m.bg_image, context.allocator)
		defer delete(data)
		ext := strings.to_lower(filepath.ext(m.bg_image), context.temp_allocator)
		known := false
		for e in TYPES do known |= e == ext
		if err != nil || !known || len(data) > LIMIT {
			say("The background picture of this page cannot be read, so the template was not saved.")
			return
		}
		d.picture_type = ext
		d.picture = base64.encode(data, allocator = context.allocator) or_else ""
	}
	defer delete(d.picture)
	out, _ := json.marshal(d, {}, context.allocator)
	defer delete(out)
	path := new_file()
	if !store(path, out) {
		say("The template could not be saved. Is the disk full?")
		return
	}
	t, ok := read_template(path)
	if !ok {
		_ = os.remove(path)
		say("The template could not be saved.")
		return
	}
	append(&state.own, t)
	state.pick = len(ready) + len(state.own) - 1
	state.scroll = 1e6
	state.name = ""
	say(fmt.tprintf("Saved as your template “%s”.", name))
}

// Adds a template file somebody shared.
templates_add :: proc(path: string) {
	load()
	templates_open(true)
	t, ok := read_template(path)
	to := new_file()
	if ok {
		data, err := os.read_entire_file_from_path(path, context.allocator)
		defer delete(data)
		ok = err == nil && store(to, data)
	}
	if !ok {
		say("This file is damaged, or is not a template.")
		return
	}
	t.file = strings.clone(to)
	append(&state.own, t)
	state.pick = len(ready) + len(state.own) - 1
	state.scroll = 1e6
	say(fmt.tprintf("“%s” is in your templates now.", t.name))
}

@(private = "file")
filters := [1]sdl.DialogFileFilter{{"Menu templates", "menutemplate"}}
@(private = "file")
answer :: proc(to: ^string, list: [^]cstring) {
	if list == nil || list[0] == nil do return
	sync.lock(&state.lock)
	to^ = strings.clone(string(list[0]))
	sync.unlock(&state.lock)
	wake()
}
@(private = "file")
answers :: proc(t: ^Template) {
	sync.lock(&state.lock)
	add, share := state.add, state.share
	state.add, state.share = "", ""
	sync.unlock(&state.lock)
	if add != "" do templates_add(add)
	if share != "" && t.file != "" {
		if !strings.has_suffix(share, ".menutemplate") do share = strings.concatenate({share, ".menutemplate"}, context.temp_allocator)
		data, err := os.read_entire_file_from_path(t.file, context.temp_allocator)
		d: Design_File
		bad := json.unmarshal(data, &d, allocator = context.temp_allocator)
		d.bg_video = "" // a file on this computer: its folders are nobody else's business
		out, wrong := json.marshal(d, {}, context.temp_allocator)
		say(fmt.tprintf("Saved %s", filepath.base(share)) if err == nil && bad == nil && wrong == nil && store(share, out) else "The file could not be saved there.")
	}
}

// ---------------------------------------------------------------- the page
@(private = "file")
clicked :: proc(id: u64, r: Rect) -> bool {
	if over(r) {
		ui.cursor = .POINTER
		if ui.pressed do ui.active = id
	}
	return ui.released && ui.active == id && over(r)
}

templates_shown :: proc() -> bool {return state.open}
templates_open :: proc(on: bool) {
	if on do load()
	state.open, state.sure = on, false
	ui.again = true
}

@(private = "file")
moves :: proc(t: ^Template) -> string {
	say_it :: proc(k: string) -> string {
		switch k {
		case "fade": return "fades in"
		case "rise": return "rises up"
		case "slide": return "slides in"
		case "pop": return "pops up"
		case "one": return "appears one by one"
		case "zoom": return "slow zoom"
		case "drift": return "slow drift"
		case "snow": return "snow"
		case "lights": return "floating lights"
		case "stars": return "twinkling stars"
		case "pulse": return "chosen button pulses"
		case "glow": return "chosen button glows"
		case "shine": return "chosen button shines"
		}
		return ""
	}
	out := make([dynamic]string, context.temp_allocator)
	for k in ([3]string{t.enter, t.bg_move, t.glow}) do if s := say_it(k); s != "" do append(&out, s)
	return strings.join(out[:], ", ", context.temp_allocator)
}

@(private = "file")
sample :: proc() -> Menu {
	m := Menu{heading = "Your movie"}
	m.buttons.allocator = context.temp_allocator
	for s, i in ([4]string{"Play", "Scenes", "Extras", "Quit"}) do append(&m.buttons, Button{id = fmt.tprint(i), label = s})
	return m
}

@(private = "file")
card :: proc(t: ^Template, index: int, m: ^Menu, r: Rect, visible: Rect) {
	mine := state.pick == index
	shown := Rect{r.x, r.y, r.w, r.w * PAGE_H / PAGE_W}
	if over(r) && inside(visible, ui.mouse) && clicked(id_of("t.card", index), r) do state.pick, state.sure = index, false
	if r.y > visible.y + visible.h || r.y + r.h < visible.y do return
	q := m^
	q.buttons = make([dynamic]Button, 0, len(m.buttons), context.temp_allocator)
	append(&q.buttons, ..m.buttons[:])
	for &b in q.buttons do b.raw = raw_copy(b.raw, true) // showing a design must not change the page
	give(&q, t, !state.keep)
	v := push_view(shown, {shown.x, shown.y}, shown.w / PAGE_W)
	menu_draw(&q, q.buttons[0].id if len(q.buttons) > 0 else "")
	pop_view(v)
	hot := over(r) && inside(visible, ui.mouse)
	frame(shown, ACCENT if mine else FG if hot else LINE, 3 if mine else 1)
	text(t.name, {r.x + 2, shown.y + shown.h + 16}, 14.5, FG, mine, r.w - 4)
}

templates_page :: proc(area: Rect) {
	load()
	if ui.focus == 0 && key(sdl.K_ESCAPE) {
		templates_open(false)
		return
	}
	own_name := ui.focus == id_of("t.name")
	if state.name != "" && !own_name && len(app.undo) == state.undos + 1 && state.undos >= 0 { // naming a template is not a change of the project
		delete(pop(&app.undo))
		app.dirty = state.dirty
	}
	state.undos, state.dirty = len(app.undo) if own_name else -1, app.dirty

	box(area, BG)
	m := menu_by_id(&app.p, app.sel)
	if m == nil && len(app.p.menus) > 0 do m = &app.p.menus[0]
	example := sample()
	SIDE :: 320
	all := len(ready) + len(state.own)
	state.pick = clamp(state.pick, 0, all - 1)
	at :: proc(i: int) -> ^Template {return &ready[i] if i < len(ready) else &state.own[i - len(ready)]}
	answers(at(state.pick))
	all = len(ready) + len(state.own)

	// the designs, each shown with the user's own page
	list := Rect{area.x, area.y, area.w - SIDE, area.h}
	GAP :: 20
	across := max(2, int((list.w - 32) / 270))
	w := (list.w - 40 - GAP * f32(across - 1)) / f32(across)
	h := w * PAGE_H / PAGE_W + 34
	part :: proc(n, across: int, h: f32) -> f32 {return 40 + f32((n + across - 1) / across) * (h + 10)}
	total := part(len(ready), across, h) + 16 + (part(len(state.own), across, h) if len(state.own) > 0 else 90) + 20
	if over(list) do state.scroll -= ui.wheel.y * 60
	state.scroll = clamp(state.scroll, 0, max(0, total - list.h))
	v := push_view(list, {0, 0}, 1)
	y := list.y + 12 - state.scroll
	text("Ready-made", {list.x + 20, y + 14}, 17, FG, true)
	for &t, i in ready do card(&t, i, m if m != nil else &example, {list.x + 20 + f32(i % across) * (w + GAP), y + 34 + f32(i / across) * (h + 10), w, h}, list)
	y += part(len(ready), across, h) + 16
	text("My templates", {list.x + 20, y + 14}, 17, FG, true)
	if len(state.own) == 0 do text("Design a page the way you like it, then save it here with a name.", {list.x + 20, y + 44}, 14, SOFT, maxw = list.w - 40)
	for &t, i in state.own do card(&t, len(ready) + i, m if m != nil else &example, {list.x + 20 + f32(i % across) * (w + GAP), y + 34 + f32(i / across) * (h + 10), w, h}, list)
	pop_view(v)

	// what to do with the chosen one
	s := Rect{area.x + area.w - SIDE, area.y, SIDE, area.h}
	box(s, PANEL)
	line({s.x, s.y}, {s.x, s.y + s.h}, LINE)
	x, sw := s.x + 18, s.w - 36
	y = s.y + 28
	t := at(state.pick)
	text(t.name, {x, y}, 20, FG, true, sw)
	y += 22
	about := moves(t)
	y += paragraph("No animation." if about == "" else fmt.tprintf("Animation: %s. It plays in the exported menu.", about), {x, y}, sw, 13, SOFT) + 14
	text("Use this design on", {x, y + 10}, 15, FG, true)
	y += 28
	if m == nil do y += paragraph("Add a video first. Its menu can then have this design.", {x, y}, sw, 13, SOFT) + 10
	else {
		name := m.name
		if button("t.page", fmt.tprintf("This page: %s", name), {x, y, sw, 36}, true) {apply(t, m, .Page);return}
		y += 44
		if movie := title_by_id(&app.p, owner(m^)); movie != nil && len(app.p.titles) > 1 {
			if button("t.movie", fmt.tprintf("All pages of %s", movie.name), {x, y, sw, 36}) {apply(t, m, .Movie);return}
			y += 44
		}
		if len(app.p.menus) > 1 {
			if button("t.all", fmt.tprintf("All %d pages", len(app.p.menus)), {x, y, sw, 36}) {apply(t, m, .All);return}
			y += 44
		}
	}
	tick := Rect{x, y + 4, 20, 20}
	if clicked(id_of("t.keep"), {x, y, sw, 28}) do state.keep = !state.keep
	box(tick, BG if state.keep else ACCENT, 5)
	frame(tick, LINE, 1, 5)
	if !state.keep {
		a := [3]V2{screen({x + 5, y + 14}), screen({x + 9, y + 18}), screen({x + 15.5, y + 9.5})}
		stroke(a[:], FG, 2 * gr.k)
	}
	text("Also place the buttons", {x + 30, y + 14}, 14, FG)
	y += 34
	y += paragraph("Names and links never change. Scene pages keep their pictures where they are.", {x, y}, sw, 13, SOFT) + 10
	if t.file != "" {
		if button("t.share", "Save as file…", {x, y, sw / 2 - 4, 34}, tip = "To use it on another computer") {
			sdl.ShowSaveFileDialog(proc "c" (_: rawptr, list: [^]cstring, _: i32) {
					context = runtime.default_context()
					answer(&state.share, list)
				}, nil, app.win, &filters[0], 1, nil)
		}
		if button("t.del", "Really delete?" if state.sure else "Delete", {x + sw / 2 + 4, y, sw / 2 - 4, 34}, danger = true) {
			if !state.sure do state.sure = true
			else {
				if os.remove(t.file) == nil {
					ordered_remove(&state.own, state.pick - len(ready))
					state.pick, state.sure = max(0, state.pick - 1), false
					say("The template was deleted. Pages that use its design keep it.")
				} else do say("The template could not be deleted.")
				ui.again = true
				return
			}
		}
		y += 44
	}
	line({x, y + 6}, {x + sw, y + 6}, LINE)
	y += 24
	text("Make your own", {x, y + 6}, 15, FG, true)
	y += 24
	if m != nil {
		y += paragraph(fmt.tprintf("Saves how “%s” looks: background, colours, places and animation.", m.name), {x, y}, sw, 13, SOFT) + 8
		field("t.name", &state.name, {x, y, sw, 34})
		if state.name == "" && ui.focus != id_of("t.name") do text("Name of the template", {x + 8, y + 17}, 14, SOFT)
		y += 42
		if button("t.save", "Save as template", {x, y, sw, 34}, enabled = state.name != "") {keep_design(m, state.name);ui.again = true}
		y += 42
	}
	if button("t.add", "Add from file…", {x, y, sw, 34}, tip = "A .menutemplate file somebody gave you") {
		sdl.ShowOpenFileDialog(proc "c" (_: rawptr, list: [^]cstring, _: i32) {
				context = runtime.default_context()
				answer(&state.add, list)
			}, nil, app.win, &filters[0], 1, nil, false)
	}
}

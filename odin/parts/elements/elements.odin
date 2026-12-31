package vms

// Text, images, clips and shapes on a menu page: keeping them, drawing them, and reading their files.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:hash"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import sdl "vendor:sdl3"
import stbi "vendor:stb/image"

LINE_H :: 1.25 // of the text size; the export uses the same
CLIP_FPS :: 10 // in this window; the exported menu plays at full speed

@(private = "file")
kinds := [Item_Kind]string{.Text = "text", .Image = "image", .Clip = "clip", .Shape = "shape"}

// ---------------------------------------------------------------- keeping them
items_of :: proc(m: ^Menu) -> []Item {
	list, _ := m.raw["items"].(json.Array)
	out := make([dynamic]Item, 0, len(list), context.temp_allocator)
	str :: proc(o: json.Object, k: string, other := "") -> string {
		s, ok := o[k].(json.String)
		return string(s) if ok else other
	}
	num :: proc(o: json.Object, k: string, other: f32) -> f32 {
		#partial switch v in o[k] {
		case json.Integer: return f32(v)
		case json.Float: return f32(v)
		}
		return other
	}
	for v in list {
		o := v.(json.Object) or_continue
		q := Item{raw = o, id = str(o, "id"), text = str(o, "text"), path = str(o, "path"), color = str(o, "color", "#ffffff"), align = str(o, "align", "left"),
			x = num(o, "x", 0), y = num(o, "y", 0), w = num(o, "w", 200), h = num(o, "h", 100), size = num(o, "size", 32),
			radius = num(o, "radius", 0), opacity = num(o, "opacity", 1), start = num(o, "start", 0), length = num(o, "length", 8)}
		q.bold, _ = o["bold"].(json.Boolean)
		known := false
		for name, k in kinds do if name == str(o, "type") do q.kind, known = k, true
		if known do append(&out, q)
	}
	return out[:]
}

// Replaces all elements of a page. Items got from items_of before this are no longer good.
items_set :: proc(m: ^Menu, list: []Item) {
	out := make(json.Array, 0, len(list))
	for q in list {
		o := make(json.Object, 24)
		for k, v in q.raw do o[k] = v
		put :: proc(o: ^json.Object, k: string, v: f32) {o[k] = json.Integer(v) if v == f32(int(v)) else json.Value(json.Float(v))}
		o["id"], o["type"] = json.String(q.id), json.String(kinds[q.kind])
		put(&o, "x", q.x);put(&o, "y", q.y);put(&o, "w", q.w);put(&o, "h", q.h)
		switch q.kind {
		case .Text:
			o["text"], o["color"], o["align"], o["bold"] = json.String(q.text), json.String(q.color), json.String(q.align), json.Boolean(q.bold)
			put(&o, "size", q.size)
			put(&o, "h", f32(int(f32(len(text_lines(q.text, q.size, q.bold, q.w))) * q.size * LINE_H + 0.99))) // as high as its lines
		case .Shape: o["color"] = json.String(q.color)
			put(&o, "opacity", q.opacity);put(&o, "radius", q.radius)
		case .Clip: put(&o, "start", q.start);put(&o, "length", q.length)
			fallthrough
		case .Image: o["path"] = json.String(q.path)
			put(&o, "radius", q.radius)
		}
		append(&out, o)
	}
	old, had := m.raw["items"].(json.Array)
	m.raw["items"] = out
	if had {
		for v in old do if o, ok := v.(json.Object); ok do delete(o)
		delete(old)
	}
}

item_by_id :: proc(m: ^Menu, id: string) -> (q: Item, ok: bool) {
	if m != nil && id != "" do for i in items_of(m) do if i.id == id do return i, true
	return
}

item_put :: proc(m: ^Menu, q: Item) { // changes it, or adds it on top
	list := make([dynamic]Item, context.temp_allocator)
	append(&list, ..items_of(m))
	for &i in list do if i.id == q.id {
		i = q
		items_set(m, list[:])
		return
	}
	append(&list, q)
	items_set(m, list[:])
}

// The text itself, for typing into it. Good until the elements of this page change.
item_text :: proc(m: ^Menu, id: string) -> ^string {
	list, _ := m.raw["items"].(json.Array)
	for v in list do if o, ok := v.(json.Object); ok && "text" in o {
		if s, is := o["id"].(json.String); is && string(s) == id do return (^string)(&(&o["text"]).(json.String))
	}
	return nil
}

item_remove :: proc(m: ^Menu, id: string) {
	list := make([dynamic]Item, context.temp_allocator)
	for i in items_of(m) do if i.id != id do append(&list, i)
	items_set(m, list[:])
}

item_layer :: proc(m: ^Menu, id: string, up: bool) { // to the front, or behind everything
	q := item_by_id(m, id) or_else Item{}
	if q.id == "" do return
	list := make([dynamic]Item, context.temp_allocator)
	if !up do append(&list, q)
	for i in items_of(m) do if i.id != id do append(&list, i)
	if up do append(&list, q)
	items_set(m, list[:])
}

// ---------------------------------------------------------------- text over several lines
text_lines :: proc(s: string, size: f32, bold: bool, w: f32) -> []Text_Line {
	out := make([dynamic]Text_Line, context.temp_allocator)
	a := 0
	for a <= len(s) {
		n := strings.index_byte(s[a:], '\n')
		b := a + n if n >= 0 else len(s)
		start, fits := a, a
		for i := a; i <= b; i += 1 do if i == b || s[i] == ' ' {
			if fits > start && text_width(s[start:i], size, bold) > w {
				append(&out, Text_Line{start, fits})
				start = fits + 1
			}
			fits = i
		}
		append(&out, Text_Line{min(start, b), b})
		a = b + 1
	}
	return out[:]
}

line_x :: proc(q: Item, s: string) -> f32 { // where a line begins
	switch q.align {
	case "center": return q.x + (q.w - text_width(s, q.size, q.bold)) / 2
	case "right": return q.x + q.w - text_width(s, q.size, q.bold)
	}
	return q.x
}

// ---------------------------------------------------------------- drawing
items_draw :: proc(m: ^Menu, hide: string) {
	if "items" not_in m.raw do return
	t := play_time(m)
	for q in items_of(m) {
		p := pose_of(q.raw, t, loop_of(m))
		if p.a <= 0 do continue
		r := Rect{q.x, q.y, q.w, q.h}
		v := pose_push(p, r)
		defer pop_view(v)
		empty :: proc(q: Item, r: Rect, s: string) {
			box(r, {0, 0, 0, 0.55}, q.radius)
			frame(shrink(r, 1), {1, 1, 1, 0.5}, 2, q.radius)
			text(s, {r.x + r.w / 2, r.y + r.h / 2}, clamp(r.w / 14, 12, 24), {1, 1, 1, 0.85}, maxw = r.w - 12, align = .Centre)
		}
		switch q.kind {
		case .Text:
			if q.id == hide do continue
			c := fade(colour_of(q.color, 0xffffff), p.a)
			for l, i in text_lines(q.text, q.size, q.bold, q.w) {
				s := q.text[l.from:l.to]
				x, y := line_x(q, s), q.y + (f32(i) + 0.5) * q.size * LINE_H
				text(s, {x + q.size * 0.028, y + q.size * 0.037}, q.size, {0, 0, 0, 0.66 * p.a}, q.bold)
				text(s, {x, y}, q.size, c, q.bold)
			}
		case .Shape: box(r, fade(colour_of(q.color, 0), q.opacity * p.a), q.radius)
		case .Image: if q.path == "" || (!image_faded(q.path, r, q.radius, p.a) && !gr.more) do empty(q, r, "Choose an image" if q.path == "" else "Image is missing")
		case .Clip: if clip_draw(q, r, p.a) do empty(q, r, "Choose a clip" if q.path == "" else "Reading the clip…" if clip_of(q).busy else "Clip cannot be read")
		}
	}
}

// ---------------------------------------------------------------- animation; the export computes the same
WAIT :: 0.2 // seconds before anything appears
OWN :: 0.8 // how long an element with its own animation takes

@(private = "file")
play: struct {id: string, since: u64, forever: bool}

// Plays a page from its beginning, once or until play_end.
play_start :: proc(id: string, forever: bool) {
	play.id, play.since, play.forever = strings.clone(id), sdl.GetTicks(), forever
	ui.again = true
}
play_end :: proc() {play.id = ""}

loop_of :: proc(m: ^Menu) -> f32 {
	#partial switch v in m.raw["loop"] {
	case json.Integer: return clamp(f32(v), 4, 120)
	case json.Float: return clamp(f32(v), 4, 120)
	}
	return 8
}

// Seconds since this page began to play, or -1.
play_time :: proc(m: ^Menu) -> f32 {
	if play.id == "" || play.id != m.id do return -1
	t := f32(sdl.GetTicks() - play.since) / 1000
	if !play.forever && t > loop_of(m) {
		play.id = ""
		return -1
	}
	ui.again = true
	return t
}

raw_copy :: proc(o: json.Object, temp: bool) -> json.Object {
	out := make(json.Object, len(o) + 4, context.temp_allocator if temp else context.allocator)
	for k, v in o do out[k] = v
	return out
}
raw_text :: proc(o: json.Object, k: string) -> string {
	s, _ := o[k].(json.String)
	return string(s)
}
raw_number :: proc(o: json.Object, k: string) -> f32 {
	#partial switch v in o[k] {
	case json.Integer: return f32(v)
	case json.Float: return f32(v)
	}
	return 0
}

// p: how far it has appeared, 0 to 1.
@(private = "file")
appear :: proc(kind: string, p, far: f32) -> (s: Pose) {
	u := 1 - clamp(p, 0, 1)
	q := 1 - u * u * u
	s = {{0, 0}, 1, q}
	switch kind {
	case "rise": s.d.y = far * (1 - q)
	case "slide": s.d.x = -260 * (1 - q)
	case "right": s.d.x = 260 * (1 - q)
	case "pop": s.k = max(0.05, 1 - 2.2 * u * u * u + 1.2 * u * u)
	}
	return
}

// An element or button with its own animation, t seconds after the page appeared (-1: standing still).
pose_of :: proc(o: json.Object, t, seconds: f32) -> Pose {
	s := Pose{{0, 0}, 1, 1}
	if t < 0 do return s
	if kind := raw_text(o, "appear"); kind != "" do s = appear(kind, (t - WAIT - min(raw_number(o, "delay"), seconds - WAIT - OWN - 0.2)) / OWN, 60)
	turn := 2 * f32(math.PI) * t
	slow, quick := seconds / max(1, math.round(seconds / 4)), seconds / max(1, math.round(seconds / 2))
	switch raw_text(o, "move") {
	case "float": s.d.y += 10 * math.sin(turn / slow)
	case "sway": s.d.x += 14 * math.sin(turn / slow)
	case "pulse": s.k *= 1.03 - 0.03 * math.cos(turn / quick)
	case "blink": s.a *= 0.65 + 0.35 * math.cos(turn / quick)
	}
	return s
}

// The heading (n = 0) or a button (n = 1, 2 ...) of a page: its own animation, or else the page's.
pose_part :: proc(m: ^Menu, o: json.Object, n: int, t: f32) -> Pose {
	kind := raw_text(m.raw, "enter")
	if t < 0 || kind == "" || raw_text(o, "appear") != "" do return pose_of(o, t, loop_of(m))
	total: f32 = 1.4
	switch raw_text(m.raw, "enter_speed") {
	case "fast": total = 0.8
	case "slow": total = 2.4
	}
	each := total * (1 if kind == "fade" else 0.3 if kind == "one" else 0.6)
	count, at := len(m.buttons), n - 1
	if m.heading != "" do count, at = count + 1, n
	return appear(kind, (t - WAIT - f32(at) * (total - each) / f32(max(1, count - 1))) / each, 46)
}

// Draws what follows in this pose, until pop_view. r: where the thing is.
pose_push :: proc(p: Pose, r: Rect) -> View {
	c := V2{r.x + r.w / 2, r.y + r.h / 2}
	return push_view({0, 0, PAGE_W, PAGE_H}, c + p.d - c * p.k, p.k)
}

@(private = "file")
Clip :: struct {busy: bool, dir, ext: string, path: string, start, length: f32, n, last: int}
@(private = "file")
state: struct {
	clips:     map[string]^Clip,
	seen:      u64, // when a clip was last drawn
	ticking:   bool,
	lock:      sync.Mutex,
	ask, answer: string, // element that wants a file, and the file
}

@(private = "file")
clip_of :: proc(q: Item) -> ^Clip {
	key := fmt.tprintf("%s|%v|%v", q.path, q.start, q.length)
	if c, ok := state.clips[key]; ok do return c
	c := new(Clip)
	c^ = {busy = true, path = strings.clone(q.path), start = q.start, length = q.length, ext = "png" if is_gif(q.path) else "jpg"}
	state.clips[strings.clone(key)] = c
	thread.create_and_start_with_data(c, proc(data: rawptr) {
		c := (^Clip)(data)
		defer free_all(context.temp_allocator)
		base, _ := os.user_cache_dir(context.temp_allocator)
		stamp, _ := os.last_write_time_by_name(c.path)
		key := hash.fnv64a(transmute([]u8)fmt.tprintf("%s|%d|%v|%v", c.path, time.to_unix_nanoseconds(stamp), c.start, c.length))
		dir := fmt.aprintf("%s/video-menu-studio/clip%016x", base, key)
		if !os.exists(dir) {
			part := fmt.tprintf("%s.%d", dir, os.get_pid())
			_ = os.make_directory_all(part)
			st, _, _, err := os.process_exec({command = {"ffmpeg", "-nostdin", "-y", "-v", "error", "-ss", fmt.tprintf("%.2f", c.start), "-t", fmt.tprintf("%.2f", c.length), "-i", c.path,
				"-an", "-vf", fmt.tprintf("fps=%d,scale=480:-2", CLIP_FPS), "-q:v", "4", fmt.tprintf("%s/%%03d.%s", part, c.ext)}}, context.temp_allocator)
			if err != nil || st.exit_code != 0 || os.rename(part, dir) != nil do _ = os.remove_all(part)
		}
		n := 0
		for os.exists(fmt.tprintf("%s/%03d.%s", dir, n + 1, c.ext)) do n += 1
		c.dir, c.n = dir, n
		sync.atomic_store(&c.busy, false)
		wake()
	}, self_cleanup = true)
	return c
}

// Draws the picture of this moment. True if there is none.
@(private = "file")
clip_draw :: proc(q: Item, r: Rect, alpha: f32) -> bool {
	if q.path == "" do return true
	c := clip_of(q)
	if sync.atomic_load(&c.busy) || c.n == 0 do return true
	now := int(sdl.GetTicks() * CLIP_FPS / 1000) % c.n
	for k in ([3]int{now, c.last, 0}) do if image_faded(fmt.tprintf("%s/%03d.%s", c.dir, k + 1, c.ext), r, q.radius, alpha) {
		c.last = k
		break
	}
	if .MINIMIZED in sdl.GetWindowFlags(app.win) do return false // nobody sees it move
	if c.n > 1 do sync.atomic_store(&state.seen, sdl.GetTicks())
	if c.n > 1 && !sync.atomic_load(&state.ticking) { // the window sleeps when nothing happens, so somebody has to wake it for the next picture
		sync.atomic_store(&state.ticking, true)
		thread.create_and_start(proc() { // until no clip was drawn for a while; the next one starts it again
			for sdl.GetTicks() < sync.atomic_load(&state.seen) + 400 {
				time.sleep(time.Second / CLIP_FPS)
				wake()
			}
			sync.atomic_store(&state.ticking, false)
			wake()
		}, self_cleanup = true)
	}
	return false
}

// A moving background. False while there is nothing to show yet.
clip_show :: proc(path: string, r: Rect) -> bool {return path != "" && !clip_draw({path = path, length = 8}, r, 1)}

// ---------------------------------------------------------------- files
@(private = "file")
one_of :: proc(path: string, list: []string) -> bool {
	ext := strings.to_lower(filepath.ext(path), context.temp_allocator)
	for e in list do if e == ext do return true
	return false
}
@(private = "file")
is_gif :: proc(path: string) -> bool {return one_of(path, {".gif"})}
is_image :: proc(path: string) -> bool {return one_of(path, {".png", ".jpg", ".jpeg", ".bmp"})}
is_clip :: proc(path: string) -> bool {return one_of(path, {".gif", ".mkv", ".mp4", ".m4v", ".mov", ".avi", ".webm", ".ts", ".m2ts", ".mpg", ".mpeg", ".vob", ".wmv", ".flv"})}

// Width, height and seconds (0 for an image).
media_size :: proc(path: string) -> (w, h, seconds: f32) {
	if is_image(path) {
		x, y, n: i32
		if stbi.info(strings.clone_to_cstring(path, context.temp_allocator), &x, &y, &n) != 0 do return f32(x), f32(y), 0
		return
	}
	st, out, _, err := os.process_exec({command = {"ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height:format=duration", "-of", "default=nk=1:nw=1", path}}, context.temp_allocator)
	if err != nil || st.exit_code != 0 do return
	v := strings.fields(string(out), context.temp_allocator)
	num :: proc(s: string) -> f32 {f, _ := strconv.parse_f64(s);return f32(f)}
	if len(v) > 2 do return num(v[0]), num(v[1]), num(v[2])
	if len(v) > 1 do return num(v[0]), num(v[1]), 8
	return
}

// Gives an element or a button this file. An image element becomes a clip when the file is one, and the other way round.
item_file :: proc(m: ^Menu, id, path: string) {
	if b := button_by_id(m, id); b != nil {
		if !is_image(path) do say("Please choose a picture: PNG, JPG or BMP.")
		else {
			remember()
			if b.thumb == "" do b.h = max(b.h, 150)
			b.y = min(b.y, PAGE_H - b.h)
			b.thumb = strings.clone(path)
		}
		return
	}
	q, ok := item_by_id(m, id)
	if !ok do return
	if !is_image(path) && !is_clip(path) {
		say("This kind of file cannot be used here.")
		return
	}
	w, h, seconds := media_size(path)
	if w <= 0 || h <= 0 {
		say(fmt.tprintf("%s cannot be read.", filepath.base(path)))
		return
	}
	remember()
	q.kind = .Image if is_image(path) else .Clip
	q.path = strings.clone(path)
	if !(q.x == 0 && q.y == 0 && q.w == PAGE_W && q.h == PAGE_H) { // same place, the file's own proportions
		mid := V2{q.x + q.w / 2, q.y + q.h / 2}
		q.h = q.w * h / w
		if q.h > 460 do q.w, q.h = 460 * w / h, 460
		q.w, q.h = f32(int(q.w)), f32(int(q.h))
		q.x, q.y = f32(int(clamp(mid.x - q.w / 2, 0, PAGE_W - q.w))), f32(int(clamp(mid.y - q.h / 2, 0, PAGE_H - q.h)))
	}
	if q.kind == .Clip { // of a whole movie: a piece from its beginning, after the opening titles
		q.length = 8
		q.start = f32(int(min(seconds / 5, 300))) if seconds > 40 else 0
	}
	item_put(m, q)
}

item_ask :: proc(id: string, clip: bool) { // opens a file window for an element
	@(static) pictures := [1]sdl.DialogFileFilter{{"Pictures", "png;jpg;jpeg;bmp"}}
	@(static) clips := [1]sdl.DialogFileFilter{{"Videos and animations", "gif;mkv;mp4;m4v;mov;avi;webm;ts;m2ts;mpg;mpeg;vob;wmv;flv"}}
	state.ask = strings.clone(id)
	done :: proc "c" (_: rawptr, list: [^]cstring, _: i32) {
		context = runtime.default_context()
		if list == nil || list[0] == nil do return
		sync.lock(&state.lock)
		state.answer = strings.clone(string(list[0]))
		sync.unlock(&state.lock)
		wake()
	}
	sdl.ShowOpenFileDialog(done, nil, app.win, &clips[0] if clip else &pictures[0], 1, nil, false)
}

items_poll :: proc() { // what came from the file window
	sync.lock(&state.lock)
	path := state.answer
	state.answer = ""
	sync.unlock(&state.lock)
	if path != "" do for &m in app.p.menus do if _, ok := item_by_id(&m, state.ask); ok || button_by_id(&m, state.ask) != nil {
		item_file(&m, state.ask, path)
		return
	}
}

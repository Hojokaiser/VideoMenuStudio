package vms

// The project: the same JSON file as the Python edition. Keys this program does not know (animations,
// subtitles, disc settings ...) are kept as they are when saving.

import "base:runtime"
import "core:math"
import "core:mem"
import "core:strings"
import "core:encoding/json"
import "core:fmt"
import "core:os"

// ---------------------------------------------------------------- reading
@(private = "file")
str :: proc(o: json.Object, k: string, other := "") -> string {
	s, ok := o[k].(json.String)
	return string(s) if ok else other
}

@(private = "file")
num :: proc(o: json.Object, k: string, other: f64 = 0) -> f64 {return value(o[k], other)}

@(private = "file")
value :: proc(j: json.Value, other: f64 = 0) -> f64 {
	#partial switch v in j {
	case json.Integer: return f64(v)
	case json.Float: return f64(v)
	}
	return other
}

@(private = "file")
target :: proc(o: json.Object, k: string) -> Target {
	t, ok := o[k].(json.Object)
	if !ok do return {}
	switch str(t, "type") {
	case "menu": return to_menu(str(t, "id"))
	case "title": return to_title(str(t, "id"), int(clamp(num(t, "chapter"), 0, 100000)))
	case "stop": return STOP
	}
	return {}
}

@(private = "file")
objects :: proc(o: json.Object, k: string) -> []json.Value {
	a, ok := o[k].(json.Array)
	return a[:] if ok else nil
}

// Every project that is read has memory of its own, for all its texts and lists. An older one is given back
// when this many newer ones were read, because the window may still point into the last few.
KEPT :: 24
@(private = "file")
memory: struct {old: [KEPT]^mem.Dynamic_Arena, at: int}

project_parse :: proc(data: string) -> (p: Project, ok: bool) {
	a := new(mem.Dynamic_Arena)
	mem.dynamic_arena_init(a, block_size = 32 << 10, out_band_size = 8 << 10)
	{
		context.allocator = mem.dynamic_arena_allocator(a)
		p, ok = parse(data)
	}
	if !ok {
		mem.dynamic_arena_destroy(a)
		free(a)
		return {}, false
	}
	if old := memory.old[memory.at]; old != nil {
		mem.dynamic_arena_destroy(old)
		free(old)
	}
	memory.old[memory.at] = a
	memory.at = (memory.at + 1) % KEPT
	return
}

@(private = "file")
parse :: proc(data: string) -> (p: Project, ok: bool) {
	p.pos = make(map[string]V2)
	v, err := json.parse_string(data, .JSON, true)
	if err != nil do return
	p.raw = v.(json.Object) or_return
	if "titles" not_in p.raw || "menus" not_in p.raw do return
	p.first = target(p.raw, "first")
	for mv in objects(p.raw, "menus") {
		o := mv.(json.Object) or_continue
		m := Menu {
			raw = o, id = str(o, "id"), name = str(o, "name"), heading = str(o, "heading"),
			bg_color = str(o, "bg_color", "#1b2540"), accent = str(o, "accent", "#ffb347"), fg = str(o, "fg", "#ffffff"),
			bg_image = str(o, "bg_image"), bg_video = str(o, "bg_video"),
			heading_size = f32(num(o, "heading_size", 54)), heading_y = f32(num(o, "heading_y", 70)),
			timeout = target(o, "timeout"),
		}
		m.hub, _ = o["hub"].(json.Boolean)
		for bv in objects(o, "buttons") {
			b := bv.(json.Object) or_continue
			append(&m.buttons, Button {
				raw = b, id = str(b, "id"), label = str(b, "label"), thumb = str(b, "thumb"), target = target(b, "target"),
				x = f32(num(b, "x")), y = f32(num(b, "y")), w = f32(num(b, "w", 300)), h = f32(num(b, "h", 54)), size = f32(num(b, "size", 28)),
			})
		}
		append(&p.menus, m)
	}
	for tv in objects(p.raw, "titles") {
		o := tv.(json.Object) or_continue
		t := Title {
			raw = o, id = str(o, "id"), name = str(o, "name"), path = str(o, "path"), size = str(o, "size"), thumb = str(o, "thumb"),
			duration = int(num(o, "duration")), end = target(o, "end"),
		}
		for cv in objects(o, "chapters") {
			c := cv.(json.Object) or_continue
			append(&t.chapters, Chapter{raw = c, name = str(c, "name"), thumb = str(c, "thumb"), start = int(num(c, "start"))})
		}
		append(&p.titles, t)
	}
	if pos, has := p.raw["pos"].(json.Object); has do for k, at in pos {
		if a, is := at.(json.Array); is && len(a) == 2 do p.pos[k] = {f32(value(a[0])), f32(value(a[1]))}
	}
	return p, true
}

// ---------------------------------------------------------------- writing (into temporary memory)
@(private = "file")
start_from :: proc(raw: json.Object) -> json.Object {
	o := make(json.Object, len(raw) + 16, context.temp_allocator)
	for k, v in raw do o[k] = v
	return o
}

@(private = "file")
put :: proc(o: ^json.Object, k, v: string) {o[k] = json.String(v)}

@(private = "file")
put_or_null :: proc(o: ^json.Object, k, v: string) {
	if v != "" do o[k] = json.String(v)
	else if k in o do o[k] = json.Null{}
}

@(private = "file")
number :: proc(v: f32) -> json.Value {return json.Integer(v) if v == math.floor(v) else json.Float(v)}

@(private = "file")
put_unless :: proc(o: ^json.Object, k: string, v, usual: f32) {if v != usual || k in o do o[k] = number(v)}

@(private = "file")
link :: proc(t: Target) -> json.Value {
	o := make(json.Object, 8, context.temp_allocator)
	switch t.kind {
	case .None: return json.Null{}
	case .Stop: put(&o, "type", "stop")
	case .Menu: put(&o, "type", "menu");put(&o, "id", t.id)
	case .Title: put(&o, "type", "title");put(&o, "id", t.id);o["chapter"] = json.Integer(t.chapter)
	}
	return o
}

@(private = "file")
list :: proc() -> json.Array {return make(json.Array, 0, 16, context.temp_allocator)}

project_text :: proc(p: ^Project, allocator: runtime.Allocator = context.allocator) -> string {
	o := start_from(p.raw)
	if "version" not_in o do o["version"] = json.Integer(1)
	o["first"] = link(p.first)
	menus, titles := list(), list()
	for m in p.menus {
		j := start_from(m.raw)
		put(&j, "id", m.id);put(&j, "name", m.name);put(&j, "heading", m.heading)
		put(&j, "bg_color", m.bg_color);put(&j, "accent", m.accent)
		if m.fg != "#ffffff" || "fg" in j do put(&j, "fg", m.fg)
		put_or_null(&j, "bg_image", m.bg_image);put_or_null(&j, "bg_video", m.bg_video)
		put_unless(&j, "heading_size", m.heading_size, 54);put_unless(&j, "heading_y", m.heading_y, 70)
		if "loop" not_in j do j["loop"] = json.Integer(8)
		if m.hub do j["hub"] = true
		if m.timeout.kind != .None || "timeout" in j do j["timeout"] = link(m.timeout)
		buttons := list()
		for b in m.buttons {
			q := start_from(b.raw)
			put(&q, "id", b.id);put(&q, "label", b.label);put_or_null(&q, "thumb", b.thumb)
			q["target"] = link(b.target)
			q["x"], q["y"], q["w"], q["h"] = number(b.x), number(b.y), number(b.w), number(b.h)
			put_unless(&q, "size", b.size, 28)
			append(&buttons, q)
		}
		j["buttons"] = buttons
		append(&menus, j)
	}
	for t in p.titles {
		j := start_from(t.raw)
		put(&j, "id", t.id);put(&j, "name", t.name);put(&j, "path", t.path);put(&j, "size", t.size)
		j["thumb"] = json.String(t.thumb) if t.thumb != "" else json.Value(json.Null{})
		j["duration"] = json.Integer(t.duration)
		j["end"] = link(t.end)
		chapters := list()
		for c in t.chapters {
			q := start_from(c.raw)
			put(&q, "name", c.name)
			q["start"] = json.Integer(c.start)
			q["thumb"] = json.String(c.thumb) if c.thumb != "" else json.Value(json.Null{})
			append(&chapters, q)
		}
		j["chapters"] = chapters
		append(&titles, j)
	}
	o["menus"], o["titles"] = menus, titles
	pos := make(json.Object, len(p.pos), context.temp_allocator)
	for k, v in p.pos {
		a := list()
		append(&a, json.Float(v.x), json.Float(v.y))
		pos[k] = a
	}
	o["pos"] = pos
	b, _ := json.marshal(json.Value(o), {pretty = true, use_spaces = true, spaces = 1, sort_maps_by_key = true}, allocator)
	return string(b)
}

project_save :: proc(p: ^Project, path: string) -> bool {
	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if os.write_entire_file(tmp, project_text(p, context.temp_allocator)) != nil do return false
	return os.rename(tmp, path) == nil
}

// ---------------------------------------------------------------- looking things up
menu_by_id :: proc(p: ^Project, id: string) -> ^Menu {
	for &m in p.menus do if m.id == id do return &m
	return nil
}

title_by_id :: proc(p: ^Project, id: string) -> ^Title {
	for &t in p.titles do if t.id == id do return &t
	return nil
}

button_by_id :: proc(m: ^Menu, id: string) -> ^Button {
	if m != nil do for &b in m.buttons do if b.id == id do return &b
	return nil
}

exists :: proc(p: ^Project, t: Target) -> bool {
	switch t.kind {
	case .None: return false
	case .Stop: return true
	case .Menu:
		m := menu_by_id(p, t.id)
		return m != nil && len(m.buttons) > 0
	case .Title:
		v := title_by_id(p, t.id)
		return v != nil && t.chapter < max(1, len(v.chapters))
	}
	return false
}

describe :: proc(p: ^Project, t: Target, short := false) -> string {
	switch t.kind {
	case .None: return "Not connected"
	case .Stop: return "Quit"
	case .Menu:
		m := menu_by_id(p, t.id)
		return m.name if m != nil else "Missing"
	case .Title:
		v := title_by_id(p, t.id)
		if v == nil do return "Missing"
		if t.chapter <= 0 || t.chapter >= len(v.chapters) do return v.name
		c := v.chapters[t.chapter].name
		return c if short else fmt.tprintf("%s › %s", v.name, c)
	}
	return ""
}

clock :: proc(ms: int) -> string {
	s := ms / 1000
	return fmt.tprintf("%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) if s >= 3600 else fmt.tprintf("%d:%02d", s / 60, s % 60)
}

// What would stop an export.
problems :: proc(p: ^Project) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	if len(p.titles) == 0 do append(&out, "Add a video first.")
	for t in p.titles {
		if !is_here(t.path) do append(&out, fmt.tprintf("Video file is missing: %s", t.path))
		if !exists(p, t.end) do append(&out, fmt.tprintf("“%s”: choose what happens when it ends.", t.name))
	}
	for m in p.menus {
		if len(m.buttons) == 0 do append(&out, fmt.tprintf("Menu “%s” has no buttons.", m.name))
		if len(m.buttons) > MAX_BUTTONS do append(&out, fmt.tprintf("Menu “%s” has more than %d buttons.", m.name, MAX_BUTTONS))
		for v in objects(m.raw, "items") {
			q := v.(json.Object) or_continue
			kind, path := str(q, "type"), str(q, "path")
			if kind != "image" && kind != "clip" do continue
			if path == "" do append(&out, fmt.tprintf("Menu “%s”: choose a file for the empty %s, or delete it.", m.name, kind))
			else if !is_here(path) do append(&out, fmt.tprintf("Menu “%s”: file is missing: %s", m.name, path))
		}
		for b in m.buttons do if !exists(p, b.target) do append(&out, fmt.tprintf("Menu “%s”: button “%s” leads nowhere.", m.name, b.label))
	}
	if len(p.titles) > 0 && !exists(p, p.first) do append(&out, "Choose what plays first.")
	return out[:]
}

// The one video a page is about, or "" for pages that serve several.
owner :: proc(m: Menu) -> string {
	id := ""
	for b in m.buttons do if b.target.kind == .Title {
		if id != "" && id != b.target.id do return ""
		id = b.target.id
	}
	return id
}

// Removes a menu or video and every link to it.
forget :: proc(p: ^Project, id: string) {
	for i := len(p.menus) - 1; i >= 0; i -= 1 do if p.menus[i].id == id do ordered_remove(&p.menus, i)
	for i := len(p.titles) - 1; i >= 0; i -= 1 do if p.titles[i].id == id do ordered_remove(&p.titles, i)
	delete_key(&p.pos, id)
	if p.first.id == id do p.first = {}
	for &t in p.titles do if t.end.id == id do t.end = {}
	for &m in p.menus {
		if m.timeout.id == id do m.timeout = {}
		for &b in m.buttons do if b.target.id == id do b.target = {}
	}
}

// ---------------------------------------------------------------- flow layout
menu_height :: proc(m: Menu) -> f32 {return f32(HEAD + THUMB + ROW * (len(m.buttons) + int(m.timeout.kind != .None)) + 8)}

title_height :: proc(t: Title) -> f32 {return f32(HEAD + THUMB + ROW * (max(1, len(t.chapters)) + 1) + 8)}

node_box :: proc(p: ^Project, id: string) -> Rect {
	at, ok := p.pos[id]
	if !ok do at = {40, 40}
	if id == "start" || id == "stop" do return {at.x, at.y, 110, 44}
	if m := menu_by_id(p, id); m != nil do return {at.x, at.y, NODE_W, menu_height(m^)}
	if t := title_by_id(p, id); t != nil do return {at.x, at.y, NODE_W, title_height(t^)}
	return {}
}

target_of :: proc(p: ^Project, q: Port) -> ^Target {
	switch q.kind {
	case .None:
	case .Start: return &p.first
	case .Button: if b := button_by_id(menu_by_id(p, q.node), q.button); b != nil do return &b.target
	case .Timeout: if m := menu_by_id(p, q.node); m != nil do return &m.timeout
	case .End: if t := title_by_id(p, q.node); t != nil do return &t.end
	}
	return nil
}

node_of :: proc(t: Target) -> string {return "stop" if t.kind == .Stop else t.id}

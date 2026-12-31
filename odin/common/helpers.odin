package vms

// Tiny helpers that are built into every part.

import "core:math"
import "core:math/rand"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:time"
import "core:encoding/json"

hex :: proc(h: u32, a: f32 = 1) -> Color {
	return {f32(h >> 16 & 255) / 255, f32(h >> 8 & 255) / 255, f32(h & 255) / 255, a}
}

fade :: proc(c: Color, a: f32) -> Color {return {c.r, c.g, c.b, c.a * a}}

inside :: proc(r: Rect, p: V2) -> bool {return p.x >= r.x && p.x < r.x + r.w && p.y >= r.y && p.y < r.y + r.h}

shrink :: proc(r: Rect, d: f32) -> Rect {return {r.x + d, r.y + d, r.w - 2 * d, r.h - 2 * d}}

BG :: Color{0.1137, 0.1176, 0.1333, 1} // #1d1e22
PANEL :: Color{0.1490, 0.1569, 0.1765, 1} // #26282d
CARD :: Color{0.1843, 0.1961, 0.2196, 1} // #2f3238
HOVER :: Color{0.2314, 0.2471, 0.2784, 1} // #3b3f47
LINE :: Color{0.2588, 0.2745, 0.3098, 1} // #42464f
FG :: Color{0.9490, 0.9490, 0.9490, 1} // #f2f2f2
SOFT :: Color{0.6392, 0.6549, 0.6902, 1} // #a3a7b0
ACCENT :: Color{0.2471, 0.6078, 0.9412, 1} // #3f9bf0
BAD :: Color{0.9490, 0.4078, 0.4196, 1} // #f2686b
DARK :: Color{0.0863, 0.0941, 0.1098, 1} // #16181c

K_MENU :: Color{0.9098, 0.6392, 0.2392, 1} // #e8a33d
K_TITLE :: Color{0.2471, 0.6078, 0.9412, 1} // #3f9bf0
K_STOP :: Color{0.7529, 0.3804, 0.7961, 1} // #c061cb
K_START :: Color{0.2000, 0.6980, 0.4824, 1} // #33b27b
K_BAD :: Color{0.8980, 0.2824, 0.3020, 1} // #e5484d

to_menu :: proc(id: string) -> Target {return {.Menu, id, 0}}

to_title :: proc(id: string, chapter := 0) -> Target {return {.Title, id, chapter}}

// The page's picture shows this button, as on a cloned DVD.
see_through :: proc(b: Button) -> bool {
	is, _ := b.raw["clear"].(json.Boolean)
	return bool(is)
}

new_id :: proc() -> string {return fmt.aprintf("%08x", rand.uint32())}

id_of :: proc(s: string, n := 0) -> u64 {return hash.fnv64a(transmute([]u8)s) + u64(n) * 0x9E3779B97F4A7C15}

snap_to :: proc(v, step: f32) -> f32 {return math.round(v / step) * step}

// Runs a program and gives back what it wrote (in temporary memory). The code is -1 if it could not be started.
// It sleeps while it waits; Odin's own process_exec keeps a processor core busy.
run_text :: proc(cmd: []string) -> (out: string, code: int) {
	r, w, e := os.pipe()
	if e != nil do return "", -1
	defer os.close(r)
	p, bad := os.process_start({command = cmd, stdout = w})
	os.close(w)
	if bad != nil do return "", -1
	b := make([dynamic]u8, context.temp_allocator)
	buf: [4096]u8
	for {
		n, err := os.read(r, buf[:])
		if n > 0 do append(&b, ..buf[:n])
		if err != nil || n <= 0 do break
	}
	st, werr := os.process_wait(p)
	return string(b[:]), st.exit_code if werr == nil else -1
}

// Is this file there? Asked anew every two seconds, not for every picture of the window. For the window's thread only.
is_here :: proc(path: string) -> bool {
	Seen :: struct {yes: bool, at: time.Tick}
	@(static) seen: map[u64]Seen
	k := id_of(path)
	if s, ok := seen[k]; ok && time.tick_since(s.at) < 2 * time.Second do return s.yes
	if len(seen) > 2000 do clear(&seen)
	s := Seen{os.exists(path), time.tick_now()}
	seen[k] = s
	return s.yes
}

// How a JPEG photo has to be turned to be upright (EXIF): 1 is not at all, from 5 on width and height change places.
photo_turn :: proc(path: string) -> int {
	if len(path) < 5 do return 1
	switch path[len(path) - 4:] {
	case ".jpg", ".JPG", ".Jpg", "jpeg", "JPEG":
	case: return 1
	}
	f, err := os.open(path)
	if err != nil do return 1
	defer os.close(f)
	d := make([]u8, 64 << 10, context.temp_allocator)
	n, _ := os.read_full(f, d)
	d = d[:max(n, 0)]
	if len(d) < 4 || d[0] != 0xFF || d[1] != 0xD8 do return 1
	for i := 2; i + 10 < len(d) && d[i] == 0xFF && d[i + 1] != 0xDA; i += 2 + (int(d[i + 2]) << 8 | int(d[i + 3])) {
		if d[i + 1] != 0xE1 || string(d[i + 4:i + 8]) != "Exif" do continue
		t := d[i + 10:]
		if len(t) < 14 do return 1
		big := t[0] == 'M'
		two :: proc(t: []u8, at: int, big: bool) -> int {
			if at < 0 || at + 2 > len(t) do return 0
			return int(t[at]) << 8 | int(t[at + 1]) if big else int(t[at + 1]) << 8 | int(t[at])
		}
		at := two(t, 6, big) | two(t, 4, big) << 16 if big else two(t, 4, big) | two(t, 6, big) << 16
		for k in 0 ..< min(two(t, at, big), 100) do if e := at + 2 + 12 * k; two(t, e, big) == 0x112 {
			v := two(t, e + 8, big)
			return v if v > 1 && v < 9 else 1
		}
		return 1
	}
	return 1
}

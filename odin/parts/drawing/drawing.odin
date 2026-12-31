package vms

// Drawing: smooth shapes, sharp text at every zoom, and pictures. Everything becomes triangles in one
// list. At the end of a frame it is compared with the frame before, and only the area that differs is drawn
// again. So a PC without a good graphics card has little to do, and none has work when nothing changes.

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strings"
import "core:unicode/utf8"
import sdl "vendor:sdl3"
import stbi "vendor:stb/image"
import stbtt "vendor:stb/truetype"

draw_init :: proc(ren: ^sdl.Renderer) -> bool {
	gr.ren = ren
	if ram := sdl.GetSystemRAM(); ram > 0 && ram < 5000 do room = 48 << 20
	names := [Face]string{.Regular = "Lato-Regular.ttf", .Bold = "Lato-Bold.ttf", .Fallback = "DejaVuSans.ttf"} // the last has arrows and signs Lato does not have
	for &f, i in gr.fonts {
		data, err := os.read_entire_file_from_path(strings.concatenate({host.app_dir, "/fonts/", names[i]}, context.temp_allocator), context.allocator)
		if err != nil do return false
		gr.faces[i] = data
		stbtt.InitFont(&f, raw_data(data), 0)
	}
	atlas_new()
	return true
}

@(private = "file")
atlas_new :: proc() {
	gr.atlas = sdl.CreateTexture(gr.ren, .RGBA32, .STATIC, ATLAS, ATLAS)
	sdl.SetTextureBlendMode(gr.atlas, sdl.BLENDMODE_BLEND)
	atlas_reset()
}

@(private = "file")
atlas_reset :: proc() {
	clear(&gr.glyphs)
	empty := make([]u8, ATLAS * ATLAS * 4)
	defer delete(empty)
	for &b in empty[:16] do b = 255
	for y in 0 ..< 4 do for &b in empty[y * ATLAS * 4:][:16] do b = 255 // white corner, for plain shapes
	sdl.UpdateTexture(gr.atlas, nil, raw_data(empty), ATLAS * 4)
	gr.shelf = {8, 0, 8}
}

WHITE :: sdl.FPoint{2.0 / ATLAS, 2.0 / ATLAS}

flush :: proc() {
	if len(gr.idx) > 0 {
		b := Batch{gr.tex, clip_px(), len(now.verts), len(now.idx), 0, 0}
		append(&now.verts, ..gr.verts[:])
		append(&now.idx, ..gr.idx[:])
		b.verts, b.idx = len(gr.verts), len(gr.idx)
		append(&now.batches, b)
	}
	clear(&gr.verts)
	clear(&gr.idx)
}

// ---------------------------------------------------------------- only what changed
@(private = "file")
Batch :: struct {tex: ^sdl.Texture, clip: sdl.Rect, v0, i0, verts, idx: int}
@(private = "file")
Frame :: struct {verts: [dynamic]sdl.Vertex, idx: [dynamic]i32, batches: [dynamic]Batch}
@(private = "file")
now, before: Frame
@(private = "file")
canvas: ^sdl.Texture // the finished picture of the window
@(private = "file")
canvas_size: [2]i32
@(private = "file")
whole := true // draw everything: the frame before says nothing
@(private = "file")
begun: bool // a part of this frame is on the canvas already

@(private = "file")
clip_px :: proc() -> sdl.Rect {
	r := gr.clip
	return {i32(r.x), i32(r.y), i32(math.ceil(r.w)), i32(math.ceil(r.h))}
}

// Paints what was collected, cut off at `cut`.
@(private = "file")
paint :: proc(cut: sdl.Rect) {
	for b in now.batches {
		c := sdl.Rect{max(b.clip.x, cut.x), max(b.clip.y, cut.y), 0, 0}
		c.w = min(b.clip.x + b.clip.w, cut.x + cut.w) - c.x
		c.h = min(b.clip.y + b.clip.h, cut.y + cut.h) - c.y
		if c.w <= 0 || c.h <= 0 do continue
		sdl.SetRenderClipRect(gr.ren, &c)
		sdl.RenderGeometry(gr.ren, b.tex, raw_data(now.verts[b.v0:]), i32(b.verts), raw_data(now.idx[b.i0:]), i32(b.idx))
	}
	sdl.SetRenderClipRect(gr.ren, nil)
}

@(private = "file")
clear_frame :: proc(f: ^Frame) {
	clear(&f.verts)
	clear(&f.idx)
	clear(&f.batches)
}

// Around all triangles that are not in both frames. Empty (low > high) if they are the same.
@(private = "file")
changed :: proc() -> (low, high: V2) {
	low, high = {max(f32), max(f32)}, {min(f32), min(f32)}
	add :: proc(f: ^Frame, b: Batch, from, to: int, low, high: ^V2) {
		a, z := V2{max(f32), max(f32)}, V2{min(f32), min(f32)}
		for i in f.idx[b.i0 + from:b.i0 + to] {
			p := f.verts[b.v0 + int(i)].position
			a, z = {min(a.x, p.x), min(a.y, p.y)}, {max(z.x, p.x), max(z.y, p.y)}
		}
		if a.x > z.x do return
		c := b.clip
		a, z = {max(a.x, f32(c.x)), max(a.y, f32(c.y))}, {min(z.x, f32(c.x + c.w)), min(z.y, f32(c.y + c.h))}
		if a.x > z.x || a.y > z.y do return
		low^, high^ = {min(low.x, a.x), min(low.y, a.y)}, {max(high.x, z.x), max(high.y, z.y)}
	}
	alike :: proc(a, b: Batch) -> bool {
		return a.tex == b.tex && a.clip == b.clip && a.verts == b.verts && a.idx == b.idx &&
			slice.equal(now.idx[a.i0:][:a.idx], before.idx[b.i0:][:b.idx]) && slice.equal(now.verts[a.v0:][:a.verts], before.verts[b.v0:][:b.verts])
	}
	n, m, from := len(now.batches), len(before.batches), 0
	for from < min(n, m) && alike(now.batches[from], before.batches[from]) do from += 1
	for n > from && m > from && alike(now.batches[n - 1], before.batches[m - 1]) do n, m = n - 1, m - 1
	for k in from ..< max(n, m) {
		if k < n && k < m && now.batches[k].tex == before.batches[k].tex && now.batches[k].clip == before.batches[k].clip {
			a, b := now.batches[k], before.batches[k]
			same :: proc(a, b: Batch, i, j: int) -> bool { // one triangle
				for q in 0 ..< 3 do if now.verts[a.v0 + int(now.idx[a.i0 + i + q])] != before.verts[b.v0 + int(before.idx[b.i0 + j + q])] do return false
				return true
			}
			if a.idx == b.idx {
				for i := 0; i < a.idx; i += 3 do if !same(a, b, i, i) {
					add(&now, a, i, i + 3, &low, &high)
					add(&before, b, i, i + 3, &low, &high)
				}
				continue
			}
			i, x, y := 0, a.idx, b.idx
			for i < min(x, y) && same(a, b, i, i) do i += 3
			for x > i && y > i && same(a, b, x - 3, y - 3) do x, y = x - 3, y - 3
			add(&now, a, i, x, &low, &high)
			add(&before, b, i, y, &low, &high)
			continue
		}
		if k < n do add(&now, now.batches[k], 0, now.batches[k].idx, &low, &high)
		if k < m do add(&before, before.batches[k], 0, before.batches[k].idx, &low, &high)
	}
	return
}

// Ends a frame. False if it looks like the one before, so there is nothing to show. again: show it anyway.
frame_draw :: proc(again: bool) -> bool {
	flush()
	w, h: i32
	sdl.GetRenderOutputSize(gr.ren, &w, &h)
	all := sdl.Rect{0, 0, w, h}
	if canvas_size != {w, h} && !begun {
		if canvas != nil do sdl.DestroyTexture(canvas)
		canvas = sdl.CreateTexture(gr.ren, .ARGB8888, .TARGET, w, h)
		if canvas != nil do sdl.SetTextureBlendMode(canvas, sdl.BLENDMODE_NONE)
		canvas_size, whole = {w, h}, true
	}
	cut := all
	if !whole {
		low, high := changed()
		if low.x > high.x {
			if !again {
				clear_frame(&now)
				return false
			}
			cut = {}
		} else if canvas != nil {
			x, y := max(0, i32(low.x) - 1), max(0, i32(low.y) - 1)
			cut = {x, y, min(w, i32(high.x) + 2) - x, min(h, i32(high.y) + 2) - y}
		}
	}
	if canvas == nil do cut = all // a very old graphics card: straight to the window
	if cut.w > 0 && cut.h > 0 {
		if canvas != nil do sdl.SetRenderTarget(gr.ren, canvas)
		if !begun do blank(cut)
		paint(cut)
		if canvas != nil do sdl.SetRenderTarget(gr.ren, nil)
	}
	if canvas != nil do sdl.RenderTexture(gr.ren, canvas, nil, nil)
	now, before = before, now
	clear_frame(&now)
	whole, begun = begun, false // begun: the lists hold only a part of this frame
	return true
}

@(private = "file")
blank :: proc(cut: sdl.Rect) {
	r := sdl.FRect{f32(cut.x), f32(cut.y), f32(cut.w), f32(cut.h)}
	sdl.SetRenderDrawColor(gr.ren, 0, 0, 0, 255)
	sdl.RenderFillRect(gr.ren, &r)
}

// The graphics card lost what it held. pictures: also the pictures and the letters, so they are made again.
draw_again :: proc(pictures: bool) {
	whole = true
	if !pictures do return
	if canvas != nil do sdl.DestroyTexture(canvas)
	canvas, canvas_size = nil, {}
	for name, p in gr.pictures {
		if p.tex != nil do sdl.DestroyTexture(p.tex)
		delete(name)
	}
	clear(&gr.pictures)
	clear(&shown)
	sdl.DestroyTexture(gr.atlas)
	gr.tex = nil
	atlas_new()
}

use_texture :: proc(t: ^sdl.Texture) {
	if gr.tex != t {
		flush()
		gr.tex = t
	}
}

frame_begin :: proc(w, h, scale: f32) {
	gr.k, gr.o, gr.loads, gr.more = scale, {0, 0}, 0, false
	round += 1
	make_room()
	gr.clip = {0, 0, w, h}
}

// Everything until pop_view is drawn at `at`, `zoom` times larger, and cut off at `cut`.
push_view :: proc(cut: Rect, at: V2, zoom: f32) -> View {
	old := View{gr.k, gr.o, gr.clip}
	a, b := screen({cut.x, cut.y}), screen({cut.x + cut.w, cut.y + cut.h})
	x, y := max(a.x, gr.clip.x), max(a.y, gr.clip.y)
	set_clip({x, y, max(0, min(b.x, gr.clip.x + gr.clip.w) - x), max(0, min(b.y, gr.clip.y + gr.clip.h) - y)})
	gr.o = screen(at)
	gr.k *= zoom
	return old
}

pop_view :: proc(v: View) {
	gr.k, gr.o = v.k, v.o
	set_clip(v.clip)
}

@(private = "file")
set_clip :: proc(r: Rect) {
	flush()
	gr.clip = r
}

screen :: proc(p: V2) -> V2 {return p * gr.k + gr.o}

@(private = "file")
vert :: proc(p: V2, c: Color, uv := WHITE) {append(&gr.verts, sdl.Vertex{{p.x, p.y}, sdl.FColor(c), uv})}

@(private = "file")
tri :: proc(a, b, c: int) {append(&gr.idx, i32(a), i32(b), i32(c))}

// A filled convex shape (screen pixels, clockwise) with a soft edge. pic: a picture to fill it with.
fill :: proc(pts: []V2, c: Color, pic: ^sdl.Texture = nil, at := Rect{}, src := Rect{0, 0, 1, 1}) {
	n := len(pts)
	if n < 3 || c.a <= 0 do return
	use_texture(pic if pic != nil else gr.atlas)
	base := len(gr.verts)
	for p, i in pts {
		a := linalg.normalize0(p - pts[(i + n - 1) % n])
		b := linalg.normalize0(pts[(i + 1) % n] - p)
		out := linalg.normalize0(V2{a.y + b.y, -a.x - b.x}) * 0.5
		uv := WHITE
		if pic != nil do uv = {src.x + (p.x - at.x) / at.w * src.w, src.y + (p.y - at.y) / at.h * src.h}
		vert(p - out, c, uv)
		vert(p + out, {c.r, c.g, c.b, 0}, uv)
	}
	for i in 1 ..< n - 1 do tri(base, base + 2 * i, base + 2 * i + 2)
	for i in 0 ..< n {
		a, b := base + 2 * i, base + 2 * ((i + 1) % n)
		tri(a, a + 1, b + 1)
		tri(a, b + 1, b)
	}
}

@(private = "file")
corners :: proc(r: Rect, radius: f32, out: ^[36]V2) -> []V2 {
	a, b := screen({r.x, r.y}), screen({r.x + r.w, r.y + r.h})
	q := min(radius * gr.k, (b.x - a.x) / 2, (b.y - a.y) / 2)
	if q < 0.6 {
		out[0], out[1], out[2], out[3] = a, {b.x, a.y}, b, {a.x, b.y}
		return out[:4]
	}
	mid := [4]V2{{b.x - q, a.y + q}, {b.x - q, b.y - q}, {a.x + q, b.y - q}, {a.x + q, a.y + q}}
	for m, i in mid do for j in 0 ..< 9 {
		t := (f32(i) - 1 + f32(j) / 8) * math.PI / 2
		out[i * 9 + j] = m + {math.cos(t), math.sin(t)} * q
	}
	return out[:]
}

box :: proc(r: Rect, c: Color, radius: f32 = 0) {
	buf: [36]V2 = ---
	fill(corners(r, radius, &buf), c)
}

frame :: proc(r: Rect, c: Color, width: f32 = 1, radius: f32 = 0) {
	buf: [36]V2 = ---
	stroke(corners(r, radius, &buf), c, width * gr.k, true)
}

circle :: proc(p: V2, r: f32, c: Color) {box({p.x - r, p.y - r, 2 * r, 2 * r}, c, r)}

shade :: proc(r: Rect, radius: f32) { // soft shadow under a card
	for i in 0 ..< 5 do box({r.x - f32(i) * 2, r.y + 3 - f32(i), r.w + f32(i) * 4, r.h + f32(i) * 3}, {0, 0, 0, 0.07}, radius + f32(i) * 2)
}

gradient :: proc(r: Rect, top, bottom: Color) {
	use_texture(gr.atlas)
	a, b := screen({r.x, r.y}), screen({r.x + r.w, r.y + r.h})
	n := len(gr.verts)
	vert(a, top);vert({b.x, a.y}, top);vert(b, bottom);vert({a.x, b.y}, bottom)
	tri(n, n + 1, n + 2);tri(n, n + 2, n + 3)
}

// A line through points in screen pixels.
stroke :: proc(pts: []V2, c: Color, width: f32, closed := false) {
	use_texture(gr.atlas)
	n, base := len(pts), len(gr.verts)
	if n < 2 do return
	half := max(width, 1) / 2
	c := c
	if width < 1 do c.a *= width
	for p, i in pts {
		prev := pts[(i + n - 1) % n] if closed || i > 0 else p
		next := pts[(i + 1) % n] if closed || i < n - 1 else p
		d := linalg.normalize0(linalg.normalize0(p - prev) + linalg.normalize0(next - p))
		o := V2{d.y, -d.x}
		vert(p + o * (half + 0.5), {c.r, c.g, c.b, 0})
		vert(p + o * (half - 0.5), c)
		vert(p - o * (half - 0.5), c)
		vert(p - o * (half + 0.5), {c.r, c.g, c.b, 0})
	}
	for i in 0 ..< (n if closed else n - 1) {
		a, b := base + 4 * i, base + 4 * ((i + 1) % n)
		for j in 0 ..< 3 {
			tri(a + j, b + j, b + j + 1)
			tri(a + j, b + j + 1, a + j + 1)
		}
	}
}

line :: proc(a, b: V2, c: Color, width: f32 = 1) {
	p := [2]V2{screen(a), screen(b)}
	stroke(p[:], c, width * gr.k)
}

// ---------------------------------------------------------------- text
@(private = "file")
face_of :: proc(ch: rune, bold: bool) -> Face {
	f: Face = .Bold if bold else .Regular
	return f if stbtt.FindGlyphIndex(&gr.fonts[f], ch) != 0 else .Fallback
}

@(private = "file")
glyph :: proc(ch: rune, bold: bool, px: f32) -> Glyph {
	key := Glyph_Key{face_of(ch, bold), u16(clamp(px, 1, 400) * 4), ch}
	if g, ok := gr.glyphs[key]; ok do return g
	f := &gr.fonts[key.face]
	s := stbtt.ScaleForMappingEmToPixels(f, f32(key.px) / 4)
	adv, lsb, x0, y0, x1, y1: i32
	stbtt.GetCodepointHMetrics(f, ch, &adv, &lsb)
	stbtt.GetCodepointBitmapBox(f, ch, s, s, &x0, &y0, &x1, &y1)
	w, h := x1 - x0, y1 - y0
	g := Glyph{off = {f32(x0), f32(y0)}, size = {f32(w), f32(h)}, adv = f32(adv) * s}
	if w > 0 && h > 0 {
		if gr.shelf.x + w + 1 > ATLAS do gr.shelf = {0, gr.shelf.y + gr.shelf.h + 1, 0}
		if gr.shelf.y + h + 1 > ATLAS {
			flush() // what was collected needs the old letters, so it is painted now
			if canvas != nil do sdl.SetRenderTarget(gr.ren, canvas)
			all := sdl.Rect{0, 0, canvas_size.x, canvas_size.y}
			if !begun do blank(all)
			paint(all)
			if canvas != nil do sdl.SetRenderTarget(gr.ren, nil)
			clear_frame(&now)
			begun, whole = true, true
			atlas_reset()
		}
		grey := make([]u8, w * h, context.temp_allocator)
		stbtt.MakeCodepointBitmap(f, raw_data(grey), w, h, w, s, s, ch)
		rgba := make([]u8, w * h * 4, context.temp_allocator)
		for v, i in grey do rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = 255, 255, 255, v
		r := sdl.Rect{gr.shelf.x, gr.shelf.y, w, h}
		sdl.UpdateTexture(gr.atlas, &r, raw_data(rgba), w * 4)
		g.uv = {f32(r.x) / ATLAS, f32(r.y) / ATLAS, f32(w) / ATLAS, f32(h) / ATLAS}
		gr.shelf.x += w + 1
		gr.shelf.h = max(gr.shelf.h, h)
	}
	gr.glyphs[key] = g
	return g
}

text_width :: proc(s: string, size: f32, bold := false) -> f32 {
	w: f32
	for ch in s do w += glyph(ch, bold, size * gr.k).adv
	return w / gr.k
}

// One line, vertically centred on p.y. Longer than maxw: cut off with "…". Returns the width.
text :: proc(s: string, p: V2, size: f32, c: Color, bold := false, maxw: f32 = 0, align := Align.Left) -> f32 {
	s, tail := s, ""
	w := text_width(s, size, bold)
	if maxw > 0 && w > maxw {
		room, at := maxw - text_width("…", size, bold), f32(0)
		for ch, i in s {
			at += glyph(ch, bold, size * gr.k).adv / gr.k
			if at > room {
				s, tail = strings.trim_right_space(s[:i]), "…"
				break
			}
		}
		w = text_width(s, size, bold) + text_width(tail, size, bold)
	}
	at := screen({p.x - (w / 2 if align == .Centre else w if align == .Right else 0), p.y + size * 0.355})
	at = {math.round(at.x), math.round(at.y)}
	x := at.x
	for part in ([2]string{s, tail}) do for ch in part {
		g := glyph(ch, bold, size * gr.k) // may empty the atlas, so before the vertices
		if g.size.x > 0 {
			use_texture(gr.atlas)
			a := V2{(math.round(x) if size * gr.k > 11 else x) + g.off.x, at.y + g.off.y}
			n := len(gr.verts)
			for q in ([4]V2{{0, 0}, {1, 0}, {1, 1}, {0, 1}}) do vert(a + q * g.size, c, {g.uv.x + q.x * g.uv.w, g.uv.y + q.y * g.uv.h})
			tri(n, n + 1, n + 2);tri(n, n + 2, n + 3)
		}
		x += g.adv
	}
	return w
}

// Text over several lines, returns the height.
paragraph :: proc(s: string, p: V2, w, size: f32, c: Color) -> f32 {
	y := p.y + size * 0.7
	rest := s
	for para in strings.split_lines_iterator(&rest) {
		line, words := "", para
		for next in strings.split_iterator(&words, " ") {
			word := next
			if text_width(word, size) > w { // a long folder name: it goes on in the next line
				if line != "" {
					text(line, {p.x, y}, size, c)
					y += size * 1.4
					line = ""
				}
				for text_width(word, size) > w {
					n := 0
					for r, i in word {
						if i > 0 && text_width(word[:i + utf8.rune_size(r)], size) > w do break
						n = i + utf8.rune_size(r)
					}
					if n >= len(word) do break
					text(word[:n], {p.x, y}, size, c)
					y += size * 1.4
					word = word[n:]
				}
			}
			longer := word if line == "" else strings.concatenate({line, " ", word}, context.temp_allocator)
			if line != "" && text_width(longer, size) > w {
				text(line, {p.x, y}, size, c)
				y += size * 1.4
				line = word
			} else do line = longer
		}
		text(line, {p.x, y}, size, c, maxw = w)
		y += size * 1.4
	}
	return y - p.y - size * 0.7
}

// ---------------------------------------------------------------- pictures
// Pictures stay in memory while there is room. Beyond that, those that were not shown for the longest time go.
@(private = "file")
room := 128 << 20 // less on a PC with little memory
@(private = "file")
round: int
@(private = "file")
shown: map[string]int // when a picture was last drawn; its names are those of gr.pictures

@(private = "file")
make_room :: proc() {
	size: int
	for _, p in gr.pictures do size += int(p.w * p.h) * 4
	for size > room {
		oldest, when_ := "", max(int)
		for name, p in gr.pictures do if at := shown[name]; p.tex != nil && at < when_ do oldest, when_ = name, at
		if oldest == "" || when_ >= round - 1 do return // all of them are on screen
		p := gr.pictures[oldest]
		sdl.DestroyTexture(p.tex)
		whole = true // a new picture may get the same address
		size -= int(p.w * p.h) * 4
		delete_key(&gr.pictures, oldest)
		delete_key(&shown, oldest)
		delete(oldest)
	}
}

@(private = "file")
failed: map[u64]u64 // when it could not be read

picture :: proc(path: string) -> (Picture, bool) {
	if path == "" do return {}, false
	if p, ok := gr.pictures[path]; ok && p.tex == nil && sdl.GetTicks() > failed[id_of(path)] + 2000 { // it may be there by now
		name, _ := delete_key(&gr.pictures, path)
		delete_key(&shown, path)
		delete(name)
	}
	if p, ok := gr.pictures[path]; ok {
		if at, known := &shown[path]; known do at^ = round
		return p, p.tex != nil
	}
	if gr.loads >= 3 { // a few at a time, so the window never waits
		gr.more = true
		return {}, false
	}
	gr.loads += 1
	p: Picture
	w, h, n: i32
	if px := stbi.load(strings.clone_to_cstring(path, context.temp_allocator), &w, &h, &n, 4); px != nil {
		defer stbi.image_free(px)
		data, nw, nh := px, w, h
		if w > 1280 {
			nw, nh = 1280, max(1, h * 1280 / w)
			data = make([^]u8, nw * nh * 4)
			stbi.resize_uint8_linear(px, i64(w), i64(h), 0, data, i64(nw), i64(nh), 0, .RGBA)
		}
		if turn := photo_turn(path); turn > 1 { // a photo that was taken with the camera on its side
			old, ow, oh := ([^]u32)(data), nw, nh
			if turn > 4 do nw, nh = nh, nw
			new := make([^]u32, nw * nh)
			for y in 0 ..< nh do for x in 0 ..< nw {
				a, b := x, y
				switch turn {
				case 2: a = nw - 1 - x
				case 3: a, b = nw - 1 - x, nh - 1 - y
				case 4: b = nh - 1 - y
				case 5: a, b = y, x
				case 6: a, b = y, nw - 1 - x
				case 7: a, b = nh - 1 - y, nw - 1 - x
				case 8: a, b = nh - 1 - y, x
				}
				new[y * nw + x] = old[b * ow + a]
			}
			_ = oh
			if data != px do free(data)
			data = ([^]u8)(new)
		}
		p.tex = sdl.CreateTexture(gr.ren, .RGBA32, .STATIC, nw, nh)
		sdl.UpdateTexture(p.tex, nil, data, nw * 4)
		sdl.SetTextureBlendMode(p.tex, sdl.BLENDMODE_BLEND)
		p.w, p.h = f32(nw), f32(nh)
		if data != px do free(data)
	}
	if p.tex == nil do failed[id_of(path)] = sdl.GetTicks()
	else do delete_key(&failed, id_of(path))
	name := strings.clone(path)
	gr.pictures[name], shown[name] = p, round
	return p, p.tex != nil
}

// Fills the area with the picture, cutting off what does not fit. False if there is no picture.
image :: proc(path: string, r: Rect, radius: f32 = 0) -> bool {return image_faded(path, r, radius, 1)}

image_faded :: proc(path: string, r: Rect, radius, alpha: f32) -> bool {
	p, ok := picture(path)
	if !ok do return false
	src := Rect{0, 0, 1, 1}
	if p.w / p.h > r.w / r.h {
		src.w = r.w / r.h * p.h / p.w
		src.x = (1 - src.w) / 2
	} else {
		src.h = r.h / r.w * p.w / p.h
		src.y = (1 - src.h) / 2
	}
	buf: [36]V2 = ---
	a := screen({r.x, r.y})
	fill(corners(r, radius, &buf), {1, 1, 1, alpha}, p.tex, {a.x, a.y, r.w * gr.k, r.h * gr.k}, src)
	return true
}

package vms

// Drawing: smooth shapes, sharp text at every zoom, and pictures. Everything becomes triangles in one
// list, which goes to the graphics card when the picture or the clip area changes.

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"
import stbi "vendor:stb/image"
import stbtt "vendor:stb/truetype"

draw_init :: proc(ren: ^sdl.Renderer) -> bool {
	gr.ren = ren
	names := [Face]string{.Regular = "Lato-Regular.ttf", .Bold = "Lato-Bold.ttf", .Fallback = "DejaVuSans.ttf"} // the last has arrows and signs Lato does not have
	for &f, i in gr.fonts {
		data, err := os.read_entire_file_from_path(strings.concatenate({host.app_dir, "/fonts/", names[i]}, context.temp_allocator), context.allocator)
		if err != nil do return false
		gr.faces[i] = data
		stbtt.InitFont(&f, raw_data(data), 0)
	}
	gr.atlas = sdl.CreateTexture(ren, .RGBA32, .STATIC, ATLAS, ATLAS)
	sdl.SetTextureBlendMode(gr.atlas, sdl.BLENDMODE_BLEND)
	atlas_reset()
	return true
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
		sdl.RenderGeometry(gr.ren, gr.tex, raw_data(gr.verts), i32(len(gr.verts)), raw_data(gr.idx), i32(len(gr.idx)))
	}
	clear(&gr.verts)
	clear(&gr.idx)
}

use_texture :: proc(t: ^sdl.Texture) {
	if gr.tex != t {
		flush()
		gr.tex = t
	}
}

frame_begin :: proc(w, h, scale: f32) {
	gr.k, gr.o, gr.loads, gr.more = scale, {0, 0}, 0, false
	gr.clip = {0, 0, w, h}
	sdl.SetRenderClipRect(gr.ren, nil)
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
	c := sdl.Rect{i32(r.x), i32(r.y), i32(math.ceil(r.w)), i32(math.ceil(r.h))}
	sdl.SetRenderClipRect(gr.ren, &c)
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
			flush()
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
		for word in strings.split_iterator(&words, " ") {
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
picture :: proc(path: string) -> (Picture, bool) {
	if path == "" do return {}, false
	if p, ok := gr.pictures[path]; ok do return p, p.tex != nil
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
		p.tex = sdl.CreateTexture(gr.ren, .RGBA32, .STATIC, nw, nh)
		sdl.UpdateTexture(p.tex, nil, data, nw * 4)
		sdl.SetTextureBlendMode(p.tex, sdl.BLENDMODE_BLEND)
		p.w, p.h = f32(nw), f32(nh)
		if data != px do free(data)
	}
	gr.pictures[strings.clone(path)] = p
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

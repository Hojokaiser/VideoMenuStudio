package vms

// How a menu page looks, also while it is appearing.

import "core:math"


fit_size :: proc(s: string, size: f32, bold: bool, maxw: f32) -> f32 {
	w := text_width(s, size, bold)
	return size if w <= maxw else max(10, size * maxw / w)
}

// Draws a page in its own coordinates (1024 x 576). hide: this text is being edited, "-" is the heading.
menu_draw :: proc(m: ^Menu, selected: string, hide := "") {
	accent, fg := colour_of(m.accent, 0xffb347), colour_of(m.fg, 0xffffff)
	background_draw(m)
	items_draw(m, hide)
	sparks_draw(m)
	t := play_time(m)
	if m.heading != "" && hide != "-" {
		p := pose_part(m, nil, 0, t)
		v := pose_push(p, {0, m.heading_y - 30, PAGE_W, 60})
		s := fit_size(m.heading, m.heading_size, true, PAGE_W - 80)
		text(m.heading, {PAGE_W / 2 + 1.5, m.heading_y + 2}, s, {0, 0, 0, 0.66 * p.a}, true, align = .Centre)
		text(m.heading, {PAGE_W / 2, m.heading_y}, s, fade(fg, p.a), true, align = .Centre)
		pop_view(v)
	}
	for b, i in m.buttons {
		on := b.id == selected
		r := Rect{b.x, b.y, b.w, b.h}
		p := pose_part(m, b.raw, i + 1, t)
		if p.a <= 0 do continue
		if on && t >= 0 && raw_text(m.raw, "glow") == "pulse" do p.k *= 1.025 - 0.025 * math.cos(f32(math.PI) * t)
		v := pose_push(p, r)
		defer pop_view(v)
		if see_through(b) { // the page's picture shows it; only the choice is drawn
			if on {
				box(r, fade(accent, 0.18 * p.a), 6)
				frame(shrink(r, 2), fade(accent, p.a), 4, 6)
			}
		} else if b.thumb != "" {
			cap := min(34, b.h / 3)
			r.h -= cap
			if !image_faded(b.thumb, r, 10, p.a) do box(r, {0, 0, 0, 0.47 * p.a}, 10)
			frame(shrink(r, 2 if on else 0.5), fade(accent, p.a) if on else fade(fg, 0.35 * p.a), 5 if on else 1, 10)
			if hide != b.id do text(b.label, {b.x + b.w / 2, b.y + b.h - cap / 2 + 1}, fit_size(b.label, min(b.size, 20), on, b.w), fade(accent if on else fg, p.a), on, align = .Centre)
		} else {
			box(r, fade(accent, p.a) if on else {0, 0, 0, 0.45 * p.a}, 10)
			frame(shrink(r, 1), fade(accent, p.a) if on else fade(fg, 0.27 * p.a), 2, 10)
			light := 0.3 * accent.r + 0.59 * accent.g + 0.11 * accent.b > 0.47
			if hide != b.id do text(b.label, {b.x + b.w / 2, b.y + b.h / 2}, fit_size(b.label, b.size, true, b.w - 24), fade((hex(0x141414) if light else hex(0xffffff)) if on else fg, p.a), true, align = .Centre)
		}
	}
}

// Places a page in the area as large as fits.
page_view :: proc(r: Rect) -> (at: V2, k: f32) {
	k = min((r.w - 60) / PAGE_W, (r.h - 60) / PAGE_H)
	return {r.x + (r.w - PAGE_W * k) / 2, r.y + (r.h - PAGE_H * k) / 2}, k
}

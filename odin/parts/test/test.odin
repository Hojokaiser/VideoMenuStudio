package vms

// Trying the menus out, with the mouse or the keys.

import "core:fmt"
import "core:slice"
import sdl "vendor:sdl3"

// ---------------------------------------------------------------- keys on a menu page
// Up and Down walk through all buttons in reading order, Left and Right stay on the row.
neighbour :: proc(m: ^Menu, i: int, dx, dy: int) -> int {
	n := len(m.buttons)
	if n == 0 do return 0
	order := make([]int, n, context.temp_allocator)
	for &o, k in order do o = k
	context.user_ptr = m
	mid :: proc(b: Button) -> V2 {return {b.x + b.w / 2, b.y + b.h / 2}}
	slice.stable_sort_by(order, proc(a, b: int) -> bool {
		m := (^Menu)(context.user_ptr)
		return mid(m.buttons[a]).y < mid(m.buttons[b]).y
	})
	row := make([]int, n, context.temp_allocator)
	first := 0
	for k in 1 ..< n {
		a, b := m.buttons[order[k]], m.buttons[order[first]]
		same := mid(a).y - mid(b).y < min(a.h, b.h) / 2
		if !same do first = k
		row[k] = row[k - 1] + (0 if same else 1)
	}
	for s := 0; s < n; {
		e := s
		for e < n && row[e] == row[s] do e += 1
		slice.stable_sort_by(order[s:e], proc(a, b: int) -> bool {
			m := (^Menu)(context.user_ptr)
			return mid(m.buttons[a]).x < mid(m.buttons[b]).x
		})
		s = e
	}
	k, _ := slice.linear_search(order, i)
	if dy != 0 do return order[(k + dy + n) % n]
	s, e := k, k
	for s > 0 && row[s - 1] == row[k] do s -= 1
	for e < n && row[e] == row[k] do e += 1
	return order[s + (k - s + dx + e - s) % (e - s)]
}

test_start :: proc(at: Target) {
	if !exists(&app.p, at) {
		say("Nothing to test yet: connect Start to a menu first.")
		return
	}
	test.on = true
	for s in test.path do delete(s)
	clear(&test.path)
	test_go(at)
}

@(private = "file")
test_go :: proc(to: Target) {
	append(&test.path, fmt.aprintf("%s", describe(&app.p, to)))
	test.at, test.sel = to, 0
	if to.kind == .Menu do play_start(to.id, true)
	else do play_end()
	ui.again = true
}

test_page :: proc(area: Rect) {
	box(area, hex(0x0c0d0f))
	side := Rect{area.x + area.w - 250, area.y, 250, area.h}
	r := Rect{area.x, area.y, area.w - 250, area.h}
	at, k := page_view(r)
	mouse := (ui.mouse - at) / k
	m := menu_by_id(&app.p, test.at.id) if test.at.kind == .Menu else nil
	v := push_view({at.x, at.y, PAGE_W * k, PAGE_H * k}, at, k)
	next: Target
	go := false
	if m != nil {
		for b, i in m.buttons do if inside({b.x, b.y, b.w, b.h}, mouse) && over(r) {
			test.sel = i
			ui.cursor = .POINTER
			if ui.pressed do next, go = b.target, true
		}
		dx, dy := int(key(sdl.K_RIGHT)) - int(key(sdl.K_LEFT)), int(key(sdl.K_DOWN)) - int(key(sdl.K_UP))
		test.sel = clamp(test.sel, 0, max(0, len(m.buttons) - 1))
		if dx != 0 || dy != 0 do test.sel = neighbour(m, test.sel, dx, dy)
		if (key(sdl.K_RETURN) || key(sdl.K_KP_ENTER)) && len(m.buttons) > 0 do next, go = m.buttons[test.sel].target, true
		menu_draw(m, m.buttons[test.sel].id if len(m.buttons) > 0 else "")
	} else {
		box({0, 0, PAGE_W, PAGE_H}, {0, 0, 0, 1})
		title := "The disc stops here"
		hint := "Click or press Enter to begin again"
		next = app.p.first
		if t := title_by_id(&app.p, test.at.id); t != nil {
			c := t.chapters[test.at.chapter] if test.at.chapter < len(t.chapters) else Chapter{thumb = t.thumb}
			image(c.thumb if c.thumb != "" else t.thumb, {0, 0, PAGE_W, PAGE_H})
			box({0, PAGE_H - 110, PAGE_W, 110}, {0, 0, 0, 0.7})
			title = fmt.tprintf("▶  %s, from %s", describe(&app.p, test.at), clock(c.start))
			hint = "Click or press Enter to skip to the end of the video"
			next = t.end
		}
		text(title, {PAGE_W / 2, PAGE_H - 72}, 26, FG, true, PAGE_W - 60, .Centre)
		text(hint, {PAGE_W / 2, PAGE_H - 34}, 18, SOFT, align = .Centre)
		go = (ui.pressed && inside({0, 0, PAGE_W, PAGE_H}, mouse) && over(r)) || key(sdl.K_RETURN)
	}
	pop_view(v)
	box(side, PANEL)
	text("Your path", {side.x + 18, side.y + 28}, 16, FG, true)
	n := len(test.path)
	for s, i in test.path[max(0, n - 18):] do text(fmt.tprintf("%d.  %s", max(0, n - 18) + i + 1, s), {side.x + 18, side.y + 60 + f32(i) * 26}, 13.5, FG if i == min(n, 18) - 1 else SOFT, maxw = 214)
	if button("t.stop", "Close test (Esc)", {side.x + 18, side.y + side.h - 50, 214, 34}) || key(sdl.K_ESCAPE) {
		test.on = false
		play_end()
		clear(&ui.keys)
		ui.again = true
		return
	}
	if go {
		if exists(&app.p, next) || next.kind == .Stop do test_go(next)
		else do say("This button leads nowhere yet.")
	}
}

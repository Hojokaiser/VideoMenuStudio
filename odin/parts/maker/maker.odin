package vms

// Makes menus for new videos, and arranges the cards.

import "core:strings"
import "core:fmt"

// ---------------------------------------------------------------- building menus
@(private = "file")
Row :: struct {label: string, to: Target}

new_button :: proc(label: string, to: Target, x, y: f32, w: f32 = 300, h: f32 = 54, size: f32 = 28, thumb := "") -> Button {
	return {id = new_id(), label = label, target = to, x = x, y = y, w = w, h = h, size = size, thumb = thumb}
}

new_menu :: proc(name: string, heading := "") -> Menu {
	return {id = new_id(), name = name, heading = heading if heading != "" else name, bg_color = "#1b2540", accent = "#ffb347",
		fg = "#ffffff", heading_size = 54, heading_y = 70}
}

@(private = "file")
slot :: proc(i, n: int) -> (y, h: f32) { // place in a vertical list under the heading
	step := min(72, 400 / max(1, n))
	return f32(130 + (400 - n * step) / 2 + i * step), f32(min(54, step - 8))
}

@(private = "file")
letters :: proc(h: f32) -> f32 {return min(28, f32(int(h * 0.62)))} // low buttons need smaller ones

@(private = "file")
stack :: proc(rows: []Row) -> (out: [dynamic]Button) {
	for r, i in rows {
		y, h := slot(i, len(rows))
		append(&out, new_button(r.label, r.to, 362, y, h = h, size = letters(h)))
	}
	return
}

// Adds a button above Quit, keeping a hand-made layout as it is.
add_row :: proc(m: ^Menu, label: string, to: Target) {
	if len(m.buttons) >= MAX_BUTTONS do return
	plain := stacked(m)
	at := len(m.buttons)
	for b, i in m.buttons do if b.target.kind == .Stop do at = min(at, i)
	inject_at(&m.buttons, at, new_button(label, to, 40, 500, 220, 44))
	if plain do stack_again(m)
}

// Adds a movie to a shared page. When that is full, a page with more movies follows it.
add_movie :: proc(p: ^Project, id, label: string, to: Target) {
	MORE :: "More movies ▶"
	FULL :: 12 // more would be too small to read
	id := id
	for _ in 0 ..< 100 {
		m := menu_by_id(p, id)
		if m == nil do return
		next := ""
		for b in m.buttons do if b.label == MORE && b.target.kind == .Menu && menu_by_id(p, b.target.id) != nil do next = b.target.id
		if next == "" && len(m.buttons) < FULL - 1 {
			add_row(m, label, to)
			return
		}
		if next == "" {
			more := new_menu(strings.concatenate({m.name, " +"}), m.heading)
			more.hub, more.bg_color, more.accent, more.fg, more.bg_image, more.bg_video = m.hub, m.bg_color, m.accent, m.fg, m.bg_image, m.bg_video
			more.buttons = stack({{"◀ Back", to_menu(id)}, {"Quit", STOP}})
			next = more.id
			add_row(m, MORE, to_menu(next))
			append(&p.menus, more)
		}
		id = next
	}
}

// Are the buttons still one simple list, as this program makes it?
stacked :: proc(m: ^Menu) -> bool {
	for b in m.buttons do if b.x != 362 || b.thumb != "" do return false
	return true
}
stack_again :: proc(m: ^Menu) {
	for &b, i in m.buttons {
		b.x, b.w = 362, 300
		b.y, b.h = slot(i, len(m.buttons))
		b.size = min(b.size, letters(b.h))
	}
}

add_title :: proc(p: ^Project, t: Title) {
	append(&p.titles, t)
	t := &p.titles[len(p.titles) - 1]
	if len(p.menus) == 0 || len(t.chapters) > 1 do own_flow(p, t)
	else {
		main := menu_by_id(p, p.first.id)
		if main == nil do main = &p.menus[0]
		t.end = to_menu(main.id)
		add_movie(p, main.id, t.name, to_title(t.id))
	}
}

// Gives a video its own menu and scene pages, reached from a shared first page.
own_flow :: proc(p: ^Project, t: ^Title) {
	alone := len(p.menus) == 0
	hub := ""
	for m in p.menus do if m.hub && hub == "" do hub = m.id
	if !alone && hub == "" {
		h := new_menu("All movies")
		h.hub = true
		hub = h.id
		rows := make([dynamic]Row, context.temp_allocator)
		if old := menu_by_id(p, p.first.id); old != nil {
			own := owner(old^)
			if v := title_by_id(p, own); v != nil {
				if old.name == "Main menu" do old.name = v.name
				for &m in p.menus do if strings.has_prefix(m.name, "Scenes") && owner(m) == own do m.name = fmt.aprintf("%s – %s", v.name, m.name)
			}
			append(&rows, Row{old.name, to_menu(old.id)})
			add_row(old, "All movies", to_menu(hub))
		}
		append(&rows, Row{"Quit", STOP})
		h.buttons = stack(rows[:])
		inject_at(&p.menus, 0, h)
		p.first = to_menu(hub)
	}
	menu := new_menu("Main menu" if alone else t.name, t.name)
	pages := scene_menus(t, menu.id, "" if alone else fmt.tprintf("%s – ", t.name))
	rows := make([dynamic]Row, context.temp_allocator)
	append(&rows, Row{"Play", to_title(t.id)})
	if len(pages) > 0 do append(&rows, Row{"Scenes", to_menu(pages[0].id)})
	append(&rows, Row{"All movies", to_menu(hub)} if hub != "" else Row{"Quit", STOP})
	menu.buttons = stack(rows[:])
	append(&p.menus, menu)
	append(&p.menus, ..pages)
	t.end = to_menu(menu.id)
	if hub != "" do add_movie(p, hub, t.name, to_menu(menu.id))
	else do p.first = to_menu(menu.id)
}

// Scene selection pages with six pictures each.
@(private = "file")
scene_menus :: proc(t: ^Title, back, prefix: string) -> []Menu {
	if len(t.chapters) < 2 do return nil
	pages := make([]Menu, (len(t.chapters) + 5) / 6, context.temp_allocator)
	for &m, i in pages {
		m = new_menu(fmt.aprintf("%sScenes", prefix) if len(pages) == 1 else fmt.aprintf("%sScenes %d", prefix, i + 1), "Scenes")
		m.heading_size, m.heading_y = 40, 44
	}
	for &m, pi in pages {
		for k in 0 ..< min(6, len(t.chapters) - pi * 6) {
			c := t.chapters[pi * 6 + k]
			append(&m.buttons, new_button(c.name, to_title(t.id, pi * 6 + k), f32(112 + k % 3 * 280), f32(84 + k / 3 * 200), 240, 176, thumb = c.thumb))
		}
		if pi > 0 do append(&m.buttons, new_button("◀ Previous", to_menu(pages[pi - 1].id), 152, 508, 200, 42, 22))
		append(&m.buttons, new_button("Main menu", to_menu(back), 412, 508, 200, 42, 22))
		if pi + 1 < len(pages) do append(&m.buttons, new_button("Next ▶", to_menu(pages[pi + 1].id), 672, 508, 200, 42, 22))
	}
	return pages
}

// Shared pages first, then one lane per video: menu, scene pages, video.
arrange :: proc(p: ^Project) {
	put_at :: proc(p: ^Project, id: string, x, y: f32) {p.pos[id] = {x, y}}
	clear(&p.pos)
	put_at(p, "start", 40, TOP + 40)
	x0, y: f32 = 240, TOP
	step :: NODE_W + 110
	shared := false
	for m in p.menus do if flow_of(p, m.id) == "" {
		put_at(p, m.id, x0, y)
		y += menu_height(m) + 40
		shared = true
	}
	if shared do x0 += step
	put_at(p, "stop", x0 if shared else x0 + step, 40)
	Spot :: struct {id: string, col: int, h: f32}
	lanes := make([][dynamic]Spot, len(p.titles), context.temp_allocator)
	wide := 0
	for t, i in p.titles {
		lanes[i].allocator = context.temp_allocator
		pages, ends := 0, 0
		for pass in 0 ..< 2 do for m in p.menus do if flow_of(p, m.id) == t.id {
			plays, scenes := false, false
			for b in m.buttons {
				if b.target == to_title(t.id) do plays = true
				if b.thumb != "" do scenes = true
			}
			if (plays && !scenes) != (pass == 0) do continue
			if pass == 0 {
				append(&lanes[i], Spot{m.id, 0, menu_height(m)})
				ends = 1
			} else {
				append(&lanes[i], Spot{m.id, ends + pages / 3, menu_height(m)})
				pages += 1
			}
		}
		for s in lanes[i] do wide = max(wide, s.col + 1)
	}
	y = TOP
	for t, i in p.titles {
		low, cy, col := y, y, 0
		for s in lanes[i] {
			if s.col != col do cy, col = y, s.col
			put_at(p, s.id, x0 + f32(s.col) * step, cy)
			cy += s.h + 40
			low = max(low, cy)
		}
		put_at(p, t.id, x0 + f32(wide) * step, y)
		y = max(low, y + title_height(t) + 40) + 60
	}
}

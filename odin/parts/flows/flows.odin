package vms

// A flow is one video with its own pages. Here whole flows are moved, deleted and connected.

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:strconv"

// The video a card belongs to, or "" for pages that serve several videos.
flow_of :: proc(p: ^Project, id: string) -> string {
	if title_by_id(p, id) != nil do return id
	m := menu_by_id(p, id)
	if m == nil || m.hub do return ""
	if o := owner(m^); title_by_id(p, o) != nil do return o
	for b in m.buttons do if b.target.kind == .Title do return "" // several videos
	// a page without a link to a video: whom do its neighbours belong to?
	found := ""
	same :: proc(found: ^string, id: string) -> bool {
		if found^ != "" && found^ != id do return false
		found^ = id
		return true
	}
	for t in p.titles do if t.end.kind == .Menu && t.end.id == id && !same(&found, t.id) do return ""
	for &q in p.menus {
		if q.id == id || q.hub do continue
		o := owner(q)
		if title_by_id(p, o) == nil do continue
		near := false
		for b in q.buttons do near |= b.target.kind == .Menu && b.target.id == id
		for b in m.buttons do near |= b.target.kind == .Menu && b.target.id == q.id
		if near && !same(&found, o) do return ""
	}
	return found
}

// All cards of a flow, the video too.
flow_cards :: proc(p: ^Project, id: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	for m in p.menus do if flow_of(p, m.id) == id do append(&out, m.id)
	append(&out, id)
	return out[:]
}

// The page of a flow that plays the video.
flow_main :: proc(p: ^Project, id: string) -> string {
	some, any_page := "", ""
	for m in p.menus do if flow_of(p, m.id) == id {
		scenes := false
		for b in m.buttons do scenes |= b.thumb != ""
		if !scenes do for b in m.buttons do if b.target == to_title(id) do return m.id
		if !scenes && some == "" do some = m.id
		if any_page == "" do any_page = m.id
	}
	return some if some != "" else any_page
}

flow_area :: proc(p: ^Project, id: string) -> Rect { // the band behind its cards
	lo, hi := V2{1e9, 1e9}, V2{-1e9, -1e9}
	for c in flow_cards(p, id) {
		b := node_box(p, c)
		lo, hi = {min(lo.x, b.x), min(lo.y, b.y)}, {max(hi.x, b.x + b.w), max(hi.y, b.y + b.h)}
	}
	return {lo.x - 26, lo.y - 40, hi.x - lo.x + 52, hi.y - lo.y + 58}
}

@(private = "file")
index_of :: proc(p: ^Project, id: string) -> int {
	for t, i in p.titles do if t.id == id do return i
	return -1
}

@(private = "file")
hub_of :: proc(p: ^Project) -> string {
	for m in p.menus do if m.hub do return m.id
	for m in p.menus { // an unmarked page that leads to several videos
		first := ""
		for b in m.buttons do if f := flow_of(p, b.target.id); f != "" {
			if first != "" && first != f && flow_of(p, m.id) == "" do return m.id
			first = f
		}
	}
	return ""
}

// ---------------------------------------------------------------- order
// Flows under each other, in their order. Each keeps its own arrangement.
@(private = "file")
restack :: proc(p: ^Project) {
	at := V2{1e9, 1e9}
	for t in p.titles {
		a := flow_area(p, t.id)
		at = {min(at.x, a.x), min(at.y, a.y)}
	}
	for t in p.titles {
		a := flow_area(p, t.id)
		for c in flow_cards(p, t.id) do p.pos[c] = p.pos[c] + at - {a.x, a.y}
		at.y += a.h + 42
	}
}

// The buttons of shared pages follow the order of the videos. Places on the page stay.
@(private = "file")
buttons_follow :: proc(p: ^Project) {
	for &m in p.menus {
		if flow_of(p, m.id) != "" do continue
		at := make([dynamic]int, context.temp_allocator)
		order := make([dynamic][2]int, context.temp_allocator) // video, button
		fine := true
		for b, i in m.buttons {
			k := index_of(p, flow_of(p, b.target.id))
			if b.target.kind == .None || k < 0 do continue
			for o in order do fine &= o[0] != k
			fine &= !see_through(b) // its text is in the picture
			append(&at, i)
			append(&order, [2]int{k, i})
		}
		if !fine do continue
		slice.sort_by(order[:], proc(a, b: [2]int) -> bool {return a[0] < b[0]})
		old := make([]Button, len(m.buttons), context.temp_allocator)
		copy(old, m.buttons[:])
		for o, i in order {
			b, from := &m.buttons[at[i]], old[o[1]]
			b.id, b.label, b.thumb, b.target = from.id, from.label, from.thumb, from.target
		}
	}
}

@(private = "file")
put_in :: proc(p: ^Project, id: string, index: int) -> bool {
	i := index_of(p, id)
	to := clamp(index, 0, len(p.titles) - 1)
	if i < 0 || i == to do return false
	t := p.titles[i]
	ordered_remove(&p.titles, i)
	inject_at(&p.titles, to, t)
	buttons_follow(p)
	return true
}

flow_move :: proc(p: ^Project, id: string, by: int) { // -1 earlier, 1 later
	i := index_of(p, id)
	if i < 0 || i + by < 0 || i + by >= len(p.titles) do return
	remember()
	put_in(p, id, i + by)
	restack(p)
	flow.fitted = false
}

@(private = "file")
overlaps :: proc(a, b: Rect) -> bool {return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h}

// Where a flow would come if it was dropped now. on: it lies on another one.
flow_place :: proc(p: ^Project, id: string, mouse: V2) -> (index: int, on: bool) {
	mine := flow_area(p, id)
	for t in p.titles do if t.id != id do on |= overlaps(mine, flow_area(p, t.id))
	for t in p.titles do if t.id != id {
		a := flow_area(p, t.id)
		if on do index += int(a.y + a.h / 2 < mouse.y)
		else if a.y + a.h <= mine.y || (a.y < mine.y + mine.h && a.x < mine.x) do index += 1
	}
	return
}

// The flow was dragged here. On top of another one it takes a place in the row, anywhere else it stays.
flow_drop :: proc(p: ^Project, id: string, mouse: V2) {
	index, on := flow_place(p, id, mouse)
	changed := put_in(p, id, index)
	if on do restack(p)
	if changed do say(fmt.tprintf("“%s” is number %d now.", title_by_id(p, id).name, index + 1))
}

flows_sort :: proc(p: ^Project) {
	remember()
	slice.stable_sort_by(p.titles[:], proc(a, b: Title) -> bool {return name_before(a.name, b.name)})
	buttons_follow(p)
	restack(p)
	flow.fitted = false
}

// "Iron Man (2008)" before "Iron Man 2" before "Iron Man 10".
name_before :: proc(a, b: string) -> bool {
	Word :: struct {rank, n: int, s: string} // end 0, year or picture size 1, number 2, text 3
	next :: proc(s: ^string) -> (w: Word) {
		for len(s^) > 0 && strings.index_byte(" ._-()[]", s^[0]) >= 0 do s^ = s^[1:]
		if len(s^) == 0 do return
		digit :: proc(c: u8) -> bool {return c >= '0' && c <= '9'}
		n := 0
		for n < len(s^) && digit(s^[n]) == digit(s^[0]) && strings.index_byte(" ._-()[]", s^[n]) < 0 do n += 1
		w.s, w.rank = s^[:n], 3
		if digit(s^[0]) {
			w.n, _ = strconv.parse_int(w.s, 10)
			w.rank = 2
			switch w.n {
			case 1900 ..= 2099, 480, 576, 720, 1080, 2160: w.rank = 1
			}
		}
		s^ = s^[n:]
		return
	}
	x, y := strings.to_lower(a, context.temp_allocator), strings.to_lower(b, context.temp_allocator)
	for {
		q, r := next(&x), next(&y)
		if q.rank != r.rank do return q.rank < r.rank
		if q.rank == 0 do return false
		if q.n != r.n do return q.n < r.n
		if q.rank == 3 && q.s != r.s do return q.s < r.s
	}
}

// ---------------------------------------------------------------- deleting
@(private = "file")
among :: proc(list: []string, id: string) -> bool {
	for s in list do if s == id do return true
	return false
}

flow_delete :: proc(p: ^Project, id: string) {
	t := title_by_id(p, id)
	if t == nil do return
	remember()
	name := t.name
	cards := flow_cards(p, id)
	for &m in p.menus do if !among(cards, m.id) { // the buttons that led to it go too
		n, list := len(m.buttons), stacked(&m)
		for i := n - 1; i >= 0; i -= 1 do if m.buttons[i].target.kind != .None && among(cards, m.buttons[i].target.id) do ordered_remove(&m.buttons, i)
		if list && len(m.buttons) != n do stack_again(&m)
	}
	for c in cards do forget(p, c)
	if len(p.titles) == 0 do for i := len(p.menus) - 1; i >= 0; i -= 1 do if p.menus[i].hub do forget(p, p.menus[i].id)
	ends(p, "")
	if len(p.titles) > 0 do restack(p)
	select("")
	flow.fitted = false
	say(fmt.tprintf("“%s” and its pages were deleted. Undo brings them back.", name))
}

// One card. What led to it is red afterwards.
card_delete :: proc(p: ^Project, id: string) {
	if menu_by_id(p, id) == nil && title_by_id(p, id) == nil do return
	remember()
	forget(p, id)
	select("")
	say("Deleted. Auto connect finds new places for the red links, Undo brings the card back.")
}

// ---------------------------------------------------------------- connecting
@(private = "file")
ends :: proc(p: ^Project, only: string) { // what plays first, and what comes after each video
	hub := hub_of(p)
	for &t in p.titles do if (only == "" || t.id == only) && !exists(p, t.end) {
		to := flow_main(p, t.id)
		if to == "" do to = hub
		if to == "" && len(p.menus) > 0 do to = p.menus[0].id
		t.end = to_menu(to) if to != "" else STOP
	}
	if !exists(p, p.first) {
		to := hub
		for t in p.titles do if to == "" do to = flow_main(p, t.id)
		if to == "" && len(p.menus) > 0 do to = p.menus[0].id
		p.first = to_menu(to) if to != "" else to_title(p.titles[0].id) if len(p.titles) > 0 else {}
	}
}

@(private = "file")
broken :: proc(p: ^Project) -> (n: int) {
	n += int(!exists(p, p.first))
	for t in p.titles do n += int(!exists(p, t.end))
	for m in p.menus {
		for b in m.buttons do n += int(!exists(p, b.target))
		n += int(m.timeout.kind != .None && !exists(p, m.timeout))
	}
	return n + len(unreached(p))
}

// Videos nobody can get to from the start.
@(private = "file")
unreached :: proc(p: ^Project) -> []string {
	seen := make(map[string]bool, context.temp_allocator)
	todo := make([dynamic]string, context.temp_allocator)
	visit :: proc(p: ^Project, t: Target, seen: ^map[string]bool, todo: ^[dynamic]string) {
		if (t.kind != .Menu && t.kind != .Title) || !exists(p, t) || t.id in seen^ do return
		seen[t.id] = true
		append(todo, t.id)
	}
	visit(p, p.first, &seen, &todo)
	for len(todo) > 0 {
		id := pop(&todo)
		if m := menu_by_id(p, id); m != nil {
			for b in m.buttons do visit(p, b.target, &seen, &todo)
			visit(p, m.timeout, &seen, &todo)
		}
		if t := title_by_id(p, id); t != nil do visit(p, t.end, &seen, &todo)
	}
	out := make([dynamic]string, context.temp_allocator)
	for t in p.titles do if t.id not_in seen do append(&out, t.id)
	return out[:]
}

// Whom a page is about, also when all its links are gone.
@(private = "file")
about :: proc(p: ^Project, m: ^Menu) -> string {
	if m.hub do return ""
	if f := flow_of(p, m.id); f != "" do return f
	for b in m.buttons do if exists(p, b.target) && b.target.kind != .Stop && flow_of(p, b.target.id) != "" do return "" // shared
	best := ""
	size := 0
	for t in p.titles do if len(t.name) > size && (strings.has_prefix(m.name, t.name) || m.heading == t.name) do best, size = t.id, len(t.name)
	return best if best != "" || len(p.titles) != 1 else p.titles[0].id
}

@(private = "file")
is_scenes :: proc(m: Menu) -> bool {
	for b in m.buttons do if b.thumb != "" do return true
	return false
}

// Where a button most likely belongs, by its text and its page.
@(private = "file")
guess :: proc(p: ^Project, m: ^Menu, b: Button, f, hub: string) -> Target {
	low :: proc(s: string) -> string {return strings.to_lower(strings.trim(s, " ▶◀←→<>«»"), context.temp_allocator)}
	starts :: proc(s: string, list: []string) -> bool {
		for w in list do if strings.has_prefix(s, w) do return true
		return false
	}
	s := low(b.label)
	t := title_by_id(p, f)
	if t != nil do for c, k in t.chapters do if (b.thumb != "" && b.thumb == c.thumb) || low(c.name) == s do return to_title(f, k)
	pages := make([dynamic]string, context.temp_allocator) // scene pages of this flow, in order
	here := -1
	if f != "" do for &q in p.menus do if is_scenes(q) && about(p, &q) == f {
		if q.id == m.id do here = len(pages)
		append(&pages, q.id)
	}
	main := ""
	if f != "" {
		main = flow_main(p, f)
		if main == "" || main == m.id do for &q in p.menus do if q.id != m.id && !is_scenes(q) && about(p, &q) == f do main = q.id
	}
	named := false // “Exit Through the Gift Shop” is a movie
	for q in p.titles do named |= low(q.name) == s
	switch {
	case starts(s, {"quit", "exit", "stop"}) && !named: return STOP
	case starts(s, {"next"}) && here >= 0 && here + 1 < len(pages): return to_menu(pages[here + 1])
	case starts(s, {"previous", "prev"}) && here > 0: return to_menu(pages[here - 1])
	case starts(s, {"main menu", "back", "menu", "top menu"}):
		if main != "" && main != m.id do return to_menu(main)
		if hub != "" && hub != m.id do return to_menu(hub)
	case starts(s, {"all movies", "all films", "movies"}) && hub != "" && hub != m.id: return to_menu(hub)
	case starts(s, {"scene", "chapter"}) && len(pages) > 0 && pages[0] != m.id: return to_menu(pages[0])
	case starts(s, {"play", "start", "watch"}) && f != "": return to_title(f)
	}
	for q in p.menus do if q.id != m.id && low(q.name) == s do return to_menu(q.id)
	best := ""
	for pass in 0 ..< 2 do for q in p.titles {
		n := low(q.name)
		if best == "" && (n == s || (pass == 1 && len(s) > 3 && (strings.contains(n, s) || strings.contains(s, n)))) do best = q.id
	}
	if best == "" && f == "" do for q in p.titles { // a shared page: the first video it does not lead to yet
		linked := false
		for o in m.buttons do linked |= o.target.kind != .None && flow_of(p, o.target.id) == q.id
		if !linked && best == "" do best = q.id
	}
	if best != "" && best != f {
		page := flow_main(p, best)
		return to_menu(page) if page != "" && page != m.id else to_title(best)
	}
	if f != "" { // the page has no way to its video yet
		for o in m.buttons do if exists(p, o.target) && o.target.id == f do return {}
		return to_title(f)
	}
	return {}
}

// Connects everything that leads nowhere, in one flow or ("") in all of them. Working links are left alone.
flow_connect :: proc(p: ^Project, only: string) {
	before, was := broken(p), app.dirty
	redo := app.redo
	app.redo = {}
	remember()
	tidy := join(p, only)
	if tidy do arrange(p)
	flow.fitted &= !tidy
	defer {
		for s in redo do delete(s)
		delete(redo)
	}
	after := broken(p)
	switch {
	case before == 0 && !tidy:
		delete(pop(&app.undo)) // nothing was changed
		app.dirty = was
		app.redo, redo = redo, {}
		say("Everything is connected already.")
	case after == 0: say("Everything is connected now.")
	case after < before: say(fmt.tprintf("Connected. %d still need you: drag their red dots to a card.", after))
	case: say("No fitting place was found. Drag the red dots to a card.")
	}
}

// A video whose card was deleted comes back: its old pages take it again. False if there are none.
flow_return :: proc(p: ^Project, t: Title) -> bool {
	append(&p.titles, t)
	for &m in p.menus {
		open := false
		for b in m.buttons do open |= b.target.kind == .None
		if open && !m.hub && about(p, &m) == t.id {
			join(p, t.id)
			buttons_follow(p)
			return true
		}
	}
	pop(&p.titles)
	return false
}

@(private = "file")
join :: proc(p: ^Project, only: string) -> (tidy: bool) { // true when there are new pages
	ids := make([dynamic]string, context.temp_allocator)
	for t in p.titles do if only == "" || t.id == only do append(&ids, t.id)
	for id in ids { // a video without any page or button gets its own
		alone := flow_main(p, id) == ""
		for &m in p.menus {
			alone &= about(p, &m) != id
			for b in m.buttons do alone &= !(b.target.kind == .Title && b.target.id == id)
		}
		if alone {
			own_flow(p, title_by_id(p, id))
			tidy = true
		}
	}
	hub := hub_of(p)
	for pass in 0 ..< 2 do for &m in p.menus {
		f := about(p, &m)
		if only != "" && f != only && f != "" do continue
		for &b in m.buttons do if !exists(p, b.target) {
			to := guess(p, &m, b, f, hub)
			if exists(p, to) && (only == "" || f == only || flow_of(p, to.id) == only) do b.target = to
		}
		if m.timeout.kind != .None && !exists(p, m.timeout) do m.timeout = {}
	}
	ends(p, only)
	lost := unreached(p)
	if len(lost) > 0 {
		if hub == "" {
			h := new_menu("All movies")
			h.hub = true
			hub = h.id
			inject_at(&p.menus, 0, h)
			add_row(&p.menus[0], "Quit", STOP)
			for t in p.titles {
				page := flow_main(p, t.id)
				add_movie(p, hub, t.name, to_menu(page) if page != "" else to_title(t.id))
				if page != "" do add_row(menu_by_id(p, page), "All movies", to_menu(hub))
			}
			p.first = to_menu(hub)
			tidy = true
		} else do for id in lost do if only == "" || id == only {
			page := flow_main(p, id)
			add_movie(p, hub, title_by_id(p, id).name, to_menu(page) if page != "" else to_title(id))
		}
		buttons_follow(p)
	}
	return
}

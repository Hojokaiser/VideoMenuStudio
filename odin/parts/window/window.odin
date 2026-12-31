package vms

// The window: its toolbar, the pages in it, mouse and keys.

import "core:strings"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import sdl "vendor:sdl3"

@(private = "file")
go :: proc(to: Page) {
	app.page, test.on = to, false
	templates_open(false)
	export_open(false)
	dvd_open(false)
}

toolbar :: proc(r: Rect) {
	box(r, PANEL)
	line({0, r.h}, {r.w, r.h}, LINE)
	x: f32 = 12
	tool :: proc(x: ^f32, name, label: string, w: f32, enabled := true, tip := "") -> bool {
		hit := button(name, label, {x^, 9, w, 34}, enabled = enabled, tip = tip)
		x^ += w + 8
		return hit
	}
	if tool(&x, "open", "Open…", 72, tip = "Open a project (Ctrl+O)") && may_leave() do ask_files(.Open)
	if tool(&x, "save", "Save", 62, tip = "Save the project (Ctrl+S)") do save()
	if tool(&x, "video", "+ Video", 76, tip = "Add a video. Its menu is made for you") do ask_files(.Video)
	if tool(&x, "dvd", "+ DVD", 64, tip = "Clone a DVD and change its menus") {
		go(app.page)
		dvd_open(true)
	}
	if tool(&x, "undo", "↶", 36, len(app.undo) > 0, "Undo (Ctrl+Z)") do step_back(&app.undo, &app.redo)
	if tool(&x, "redo", "↷", 36, len(app.redo) > 0, "Redo (Ctrl+Shift+Z)") do step_back(&app.redo, &app.undo)
	mid := max(x + 4, r.w / 2 - 160)
	plain := !test.on && !templates_shown() && !export_shown() && !dvd_shown()
	if button("p.flow", "Flow", {mid, 9, 100, 34}, app.page == .Flow && plain) do go(.Flow)
	if button("p.design", "Menu design", {mid + 106, 9, 124, 34}, app.page == .Design && plain) do go(.Design)
	if button("p.templates", "Templates", {mid + 236, 9, 86, 34}, templates_shown() && !test.on, tip = "Ready-made designs, and your own") {
		test.on = false
		export_open(false)
		dvd_open(false)
		templates_open(!templates_shown())
	}
	right := r.w - 12
	if button("parts", "Components", {right - 282, 9, 102, 34}, app.page == .Components && plain, tip = "The parts of this program, and their updates" if registry.news == 0 else "Updates are waiting") do go(.Components)
	if registry.news > 0 { // a small dot, and never more than that
		circle({right - 183, 12}, 8, {0.93, 0.6, 0.2, 1})
		text(fmt.tprint(registry.news), {right - 183, 12}, 11, DARK, true, align = .Centre)
	}
	if button("test", "▶ Test", {right - 172, 9, 78, 34}, test.on, tip = "Try the menus from the start") {
		templates_open(false)
		export_open(false)
		dvd_open(false)
		test_start(app.p.first)
	}
	if button("export", "Export", {right - 86, 9, 86, 34}, !test.on, tip = "Make an MKV or a DVD with this menu") {
		test.on = false
		templates_open(false)
		dvd_open(false)
		export_open(true)
	}
	if app.page == .Flow && plain && button("fit", "Show all", {right - 366, 9, 76, 34}) do flow.fitted = false
}

draw :: proc() {
	W, H := app.size.x, app.size.y
	ui.cursor, ui.tip = .DEFAULT, ""
	area := Rect{0, 52, W - 320, H - 52}
	if test.on do test_page({0, 52, W, H - 52})
	else if dvd_shown() do dvd_page({0, 52, W, H - 52})
	else if export_shown() do export_page({0, 52, W, H - 52})
	else if templates_shown() do templates_page({0, 52, W, H - 52})
	else {
		if app.page == .Components do components_page({0, 52, W, H - 52})
		else if app.page == .Flow && len(app.p.titles) + len(app.p.menus) == 0 do box(area, BG)
		else if app.page == .Flow do flow_page(area)
		else do design_page(area)
		if app.page != .Components do panel({W - 320, 52, 320, H - 52})
		if len(app.p.titles) + len(app.p.menus) == 0 && inbox.busy == 0 && app.page == .Flow {
			c := V2{area.w / 2, 52 + area.h / 2}
			text("Add a video to begin", {c.x, c.y - 24}, 26, FG, true, align = .Centre)
			text("You get a working menu, with a scene page if the video has chapters. Or drop a video, DVD image or project here.", {c.x, c.y + 14}, 15, SOFT, maxw = area.w - 40, align = .Centre)
			thanks_draw(area)
		}
	}
	toolbar({0, 0, W, 52})
	if backgrounds_shown() do backgrounds_draw()
	else do draw_list()
	s := fmt.tprintf("Reading %d video%s…", inbox.busy, "" if inbox.busy == 1 else "s") if inbox.busy > 0 else app.message if sdl.GetTicks() < app.message_till else ""
	if s != "" {
		w := min(text_width(s, 14) + 36, W - 40)
		low: f32 = 194 if app.page == .Design && !test.on && !templates_shown() && !export_shown() && !dvd_shown() else 56 // not over the cards one may be dragging to
		q := Rect{(W - w) / 2, H - low, w, 36}
		shade(q, 18)
		box(q, HOVER, 18)
		text(s, {W / 2, q.y + 18}, 14, FG, maxw = w - 24, align = .Centre)
	}
	if ui.tip != "" && !ui.down {
		w := text_width(ui.tip, 13) + 20
		q := Rect{clamp(ui.mouse.x, 6, W - w - 6), ui.mouse.y + 22, w, 26}
		box(q, DARK, 6)
		text(ui.tip, {q.x + 10, q.y + 13}, 13, FG)
	}
}

shortcuts :: proc() {
	if ui.focus != 0 || ui.list != 0 do return
	if ui.ctrl {
		if key(sdl.K_Z) {
			if ui.shift do step_back(&app.redo, &app.undo)
			else do step_back(&app.undo, &app.redo)
		}
		if key(sdl.K_Y) do step_back(&app.redo, &app.undo)
		if key(sdl.K_S) do save()
		if key(sdl.K_O) && may_leave() do ask_files(.Open)
	} else if key(sdl.K_DELETE) && !test.on && !backgrounds_shown() && !templates_shown() && !export_shown() && !dvd_shown() && app.page == .Design {
		if m := menu_by_id(&app.p, app.sel); m != nil do for b, i in m.buttons do if b.id == app.button {
			remember()
			ordered_remove(&m.buttons, i)
			app.button = ""
			break
		}
	}
}

// The window shows itself again although nothing in it changed: it was covered, resized, or came back.
@(private = "file")
redraw := true
// Screens smaller than the smallest layout get everything a little smaller. 1 on all others.
@(private = "file")
small: f32 = 1
@(private = "file")
SMALLEST :: V2{1120, 600}

@(private = "file")
closing: bool

handle :: proc(e: ^sdl.Event) {
	if e.type >= .WINDOW_FIRST && e.type <= .WINDOW_LAST do redraw = true
	if e.type == .RENDER_TARGETS_RESET || e.type == .RENDER_DEVICE_RESET do draw_again(e.type == .RENDER_DEVICE_RESET)
	if e.type == .DROP_FILE && !credit_genuine() do return
	#partial switch e.type {
	case .QUIT:
		if ui.focus != 0 { // what is being typed is taken over first
			edit_end(true)
			closing = true
		} else if may_stop() && may_leave() do app.quit = true
	case .MOUSE_MOTION: ui.mouse = V2{e.motion.x, e.motion.y} / small
	case .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
		ui.mouse = V2{e.button.x, e.button.y} / small
		if e.button.button == 1 {
			if e.type == .MOUSE_BUTTON_DOWN do ui.down, ui.pressed, ui.double, ui.active = true, true, e.button.clicks == 2, 0
			else do ui.down, ui.released = false, true
		}
		if e.button.button == 3 && e.type == .MOUSE_BUTTON_DOWN do ui.right = true
	case .MOUSE_WHEEL: ui.wheel += {e.wheel.x, e.wheel.y}
	case .KEY_DOWN: append(&ui.keys, e.key.key)
	case .TEXT_INPUT: strings.write_string(&ui.typed, string(e.text.text))
	case .DROP_FILE:
		edit_end(true)
		path := string(e.drop.data)
		if strings.has_suffix(path, ".menustudio") || strings.has_suffix(path, ".json") {
			if may_leave() do open_project(path)
		} else if dvd_file(path) {
			go(app.page)
			dvd_read(path)
		} else if backgrounds_shown() do background_file(path)
		else if design_drop(path, V2{e.drop.x, e.drop.y} / small) {
		} else if strings.has_suffix(path, ".vmspart") do install_parts({path})
		else if strings.has_suffix(path, ".menutemplate") do templates_add(path)
		else do add_videos({path})
	}
	if e.type == .KEY_DOWN || e.type == .KEY_UP {
		mod := sdl.GetModState()
		ui.ctrl, ui.shift = mod & sdl.KMOD_CTRL != {}, mod & sdl.KMOD_SHIFT != {}
	}
}

one_frame :: proc(ren: ^sdl.Renderer) {
	w, h, pw, ph: i32
	sdl.GetWindowSize(app.win, &w, &h)
	sdl.GetRenderOutputSize(ren, &pw, &ph)
	small = clamp(min(f32(w) / SMALLEST.x, f32(h) / SMALLEST.y), 0.5, 1)
	app.size = V2{f32(w), f32(h)} / small
	frame_begin(f32(pw), f32(ph), f32(pw) / f32(max(1, w)) * small)
	if !credit_genuine() {
		changed_draw()
		flush()
		sdl.SetWindowTitle(app.win, "Video Menu Studio")
		return
	}
	take_answers()
	components_poll()
	edit_keys()
	shortcuts()
	draw()
	flush()
	@(static) waiting: int
	waiting = waiting + 1 if app.picked.id != 0 else 0
	if waiting > 3 do app.picked.id = 0 // the control it was for is gone
	ui.again |= gr.more || app.picked.id != 0
	title := fmt.ctprintf("%s%s – Video Menu Studio", "• " if app.dirty else "", filepath.base(app.path) if app.path != "" else "New project")
	@(static) last: string
	if last != string(title) {
		delete(last)
		last = strings.clone(string(title))
		sdl.SetWindowTitle(app.win, title)
	}
	@(static) cursors: map[sdl.SystemCursor]^sdl.Cursor
	if ui.cursor not_in cursors do cursors[ui.cursor] = sdl.CreateSystemCursor(ui.cursor)
	_ = sdl.SetCursor(cursors[ui.cursor])
}

end_input :: proc() {
	ui.pressed, ui.released, ui.double, ui.right, ui.wheel = false, false, false, false, {}
	if !ui.down do ui.active = 0
	clear(&ui.keys)
	strings.builder_reset(&ui.typed)
}

// GNOME shows an icon only for programs in its app grid, so the first start adds this one, for this user only.
// Not in the Flatpak, which does it itself. Taken out with install.sh --remove, it stays out.
@(private = "file")
into_app_grid :: proc() {
	when ODIN_OS == .Linux {
		if os.exists("/.flatpak-info") do return
		program := os.get_env("APPIMAGE", context.temp_allocator)
		if program == "" do program = strings.concatenate({host.app_dir, "/video-menu-studio"}, context.temp_allocator)
		note := strings.concatenate({host.data_dir, "/app-grid.txt"}, context.temp_allocator)
		was, err := os.read_entire_file_from_path(note, context.temp_allocator)
		if err == nil && (string(was) == program || os.exists(string(was))) do return // done before, and not moved since
		for place in ([2]string{"/install.sh", "/../install.sh"}) {
			file := strings.concatenate({host.app_dir, place}, context.temp_allocator)
			if !os.exists(file) do continue
			if _, code := run_text({"sh", file}); code == 0 {
				_ = os.make_directory_all(host.data_dir)
				_ = os.write_entire_file(note, program)
			}
			return
		}
	}
}

@(private = "file")
absolute :: proc(path: string) -> string {
	full, err := filepath.abs(path, context.temp_allocator)
	return full if err == nil else path
}

window_start :: proc(h: ^Host) -> bool {
	args := h.args
	genuine := credit_genuine() // a changed copy opens nothing: it only says so
	if !genuine && (len(args) == 0 || args[0] != "--script") do args = nil
	flow.zoom = 1
	design.grid, design.snap, design.step = true, true, 32
	if len(args) == 3 && args[0] == "--convert" { // for tests: open and save again
		open_project(args[1])
		app.code = 0 if len(app.p.menus) > 0 && project_save(&app.p, args[2]) else 1
		app.quit = true
		return true
	}
	if genuine do into_app_grid()
	_ = sdl.SetAppMetadata("Video Menu Studio", "2.0", "io.github.hojokaiser.VideoMenuStudio")
	ren: ^sdl.Renderer
	started := sdl.Init({.VIDEO})
	ww, wh: i32 = 1360, 820
	if room: sdl.Rect; started && sdl.GetDisplayUsableBounds(sdl.GetPrimaryDisplay(), &room) && room.w > 0 { // the title bar needs its place too
		ww, wh = clamp(room.w - 16, 640, ww), clamp(room.h - 48, 400, wh)
	}
	if !started || !sdl.CreateWindowAndRenderer("Video Menu Studio", ww, wh, {.RESIZABLE, .HIGH_PIXEL_DENSITY}, &app.win, &ren) {
		fmt.eprintln("Could not open a window:", sdl.GetError())
		return false
	}
	sdl.SetWindowMinimumSize(app.win, min(i32(SMALLEST.x), ww), min(i32(SMALLEST.y), wh))
	when ODIN_OS != .Windows { // Windows takes it from the program file; GNOME needs an entry in the app grid (install.sh)
		icon := #load("icon/icon.rgba")
		if s := sdl.CreateSurfaceFrom(128, 128, .RGBA32, raw_data(icon), 512); s != nil {
			sdl.SetWindowIcon(app.win, s)
			sdl.DestroySurface(s)
		}
	}
	sdl.SetRenderVSync(ren, 1)
	if !draw_init(ren) {
		fmt.eprintln("The fonts folder is missing. Please download the program again.")
		return false
	}
	for i := 0; i < len(args); i += 1 {
		if args[i] == "--script" && i + 1 < len(args) {
			script_open(args[i + 1])
			i += 1
		} else if !genuine do continue
		else if args[i] == "--play" && i + 1 < len(args) {
			play_menu(args[i + 1])
			i += 1
		} else if file := absolute(args[i]); strings.has_suffix(file, ".menustudio") || strings.has_suffix(file, ".json") do open_project(file)
		else do add_videos({file})
	}
	if h.crashed do restore()
	if h.problem != "" do say(h.problem)
	app.more = 2
	return true
}

// One round: wait for something to happen, then draw. False when the program should end.
window_step :: proc() -> bool {
	if app.quit do return false
	ren := gr.ren
	e: sdl.Event
	if script.on do script_step(ren)
	else if app.more > 0 { // something changes by itself: draw again right away
		app.more -= 1
	} else { // nothing to do: sleep until something happens
		wait := i32(app.message_till - sdl.GetTicks()) + 20 if app.message_till > sdl.GetTicks() else -1
		if host.unproven do wait = 1000
		got := sdl.WaitEventTimeout(&e, wait) if wait > 0 else sdl.WaitEvent(&e)
		if got do handle(&e)
	}
	// one press or release per frame, so that quick clicks are not lost
	for !ui.pressed && !ui.released && !ui.right && sdl.PollEvent(&e) do handle(&e)
	if ui.pressed || ui.released || ui.right do app.more = max(app.more, 1)
	one_frame(ren)
	if frame_draw(redraw || script.shot != "") {
		if script.shot != "" do script_shot(ren)
		sdl.RenderPresent(ren)
	} else do sdl.Delay(5) // nothing to show, so the screen sets no pace
	redraw = false
	if closing {
		closing = false
		q: sdl.Event
		q.type = .QUIT
		_ = sdl.PushEvent(&q)
	}
	if ui.again do app.more = max(app.more, 2)
	ui.again = false
	end_input()
	free_all(context.temp_allocator)
	return true
}

// Asks before closing ends an export or the copy of a disc.
@(private = "file")
may_stop :: proc() -> bool {
	if script.on || (!export_busy() && !dvd_busy()) do return true
	buttons := [2]sdl.MessageBoxButtonData{{{.RETURNKEY_DEFAULT, .ESCAPEKEY_DEFAULT}, 0, "Keep going"}, {{}, 1, "Stop it and close"}}
	box := sdl.MessageBoxData{window = app.win, title = "Still working", message = "Your export or disc copy is not finished yet. Closing stops it, and removes the unfinished files.", numbuttons = 2, buttons = &buttons[0]}
	hit: i32
	return sdl.ShowMessageBox(box, &hit) && hit == 1
}

// Nothing goes on after the window is closed: exports end first, then the small helpers. The export code
// also watches this program and ends with it, whatever happens.
window_end :: proc() -> int {
	if app.win != nil do sdl.HideWindow(app.win)
	if export_busy() || dvd_busy() {
		for name in ([2]string{"stop", "stop-dvd"}) do _ = os.write_entire_file(fmt.tprintf("%s/engine/%s-%d", host.data_dir, name, os.get_pid()), "")
		for i := 0; i < 160 && (export_busy() || dvd_busy()); i += 1 do sdl.Delay(50)
		for name in ([2]string{"stop", "stop-dvd"}) do _ = os.remove(fmt.tprintf("%s/engine/%s-%d", host.data_dir, name, os.get_pid()))
	}
	for i := 0; i < 10 && end_helpers() > 0; i += 1 do sdl.Delay(40) // they tidy up when their helper is gone
	sdl.Quit()
	return app.code
}

script_open :: proc(path: string) {
	data, _ := os.read_entire_file_from_path(path, context.allocator)
	script.on = true
	for l in strings.split_lines(string(data)) {
		w := strings.fields(l, context.temp_allocator)
		if len(w) == 0 do continue
		switch w[0] {
		case "click": append(&script.lines, fmt.aprintf("move %s %s", w[1], w[2]), "down", "up", "wait 30")
		case "double": append(&script.lines, fmt.aprintf("move %s %s", w[1], w[2]), "down", "up", "down2", "up", "wait 30")
		case "drag":
			a, _ := strconv.parse_f64(w[1]);b, _ := strconv.parse_f64(w[2]);c, _ := strconv.parse_f64(w[3]);d, _ := strconv.parse_f64(w[4])
			append(&script.lines, fmt.aprintf("move %v %v", a, b), "down")
			for i in 1 ..= 8 do append(&script.lines, fmt.aprintf("move %v %v", a + (c - a) * f64(i) / 8, b + (d - b) * f64(i) / 8))
			if len(w) < 6 do append(&script.lines, "up", "wait 30")
		case: append(&script.lines, strings.clone(l))
		}
	}
}

script_step :: proc(ren: ^sdl.Renderer) {
	if sdl.GetTicks() < script.wait || inbox.busy > 0 || gr.more || ((export_busy() || dvd_busy()) && !strings.has_prefix(script.lines[0] if len(script.lines) > 0 else "", "!")) {
		sdl.Delay(5)
		return
	}
	if len(script.lines) == 0 {
		app.quit = true
		return
	}
	l := strings.trim_prefix(script.lines[0], "!") // "!": even while an export runs
	ordered_remove(&script.lines, 0)
	w := strings.fields(l, context.temp_allocator)
	n :: proc(s: string) -> f32 {v, _ := strconv.parse_f64(s);return f32(v)}
	switch w[0] {
	case "move": ui.mouse = {n(w[1]), n(w[2])}
	case "down", "down2": ui.down, ui.pressed, ui.double, ui.active = true, true, w[0] == "down2", 0
	case "up": ui.down, ui.released = false, true
	case "right": ui.right = true
	case "ctrl": ui.ctrl = w[1] == "1"
	case "shift": ui.shift = w[1] == "1"
	case "key": append(&ui.keys, sdl.GetKeyFromName(strings.clone_to_cstring(l[4:], context.temp_allocator)))
	case "type": strings.write_string(&ui.typed, l[5:])
	case "wheel": ui.wheel.y = n(w[1])
	case "wait": script.wait = sdl.GetTicks() + u64(n(w[1]))
	case "shot": script.shot = l[5:]
	case "size": sdl.SetWindowSize(app.win, i32(n(w[1])), i32(n(w[2])))
	case "save": project_save(&app.p, l[5:])
	case "quit": app.quit = true
	case "part": install_parts(strings.split(l[5:], "|", context.temp_allocator))
	case "template": templates_add(l[9:])
	case "drop": if !design_drop(strings.join(w[3:], " ", context.temp_allocator), {n(w[1]), n(w[2])}) do fmt.println("not dropped")
	case "background": background_file(l[11:])
	case "lost": draw_again(true)
	case "undo": step_back(&app.undo, &app.redo)
	case "page": app.page = .Components if w[1] == "components" else .Flow
	case "say": fmt.println(app.message)
	case "mkv", "dvd":
		export_open(true)
		export_to(l[4:], w[0] == "dvd")
	case "watch": play_menu(l[6:])
	case "dvdopen":
		go(app.page)
		dvd_read(l[8:])
	case "dvdclone": dvd_clone(l[9:])
	case "dvdproject": dvd_open_project()
	case "dvdresult": fmt.println(dvd_result())
	case "result": fmt.println(export_result())
	case "check": check_updates()
	case "update": update_all()
	case "back": say(host.go_back(w[1]))
	}
}

script_shot :: proc(ren: ^sdl.Renderer) {
	if s := sdl.RenderReadPixels(ren, nil); s != nil do sdl.SavePNG(s, strings.clone_to_cstring(script.shot, context.temp_allocator))
	script.shot = ""
}

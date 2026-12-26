package vms

// The Export page. The work is done by a second program, the export code in engine.zip, so this window stays quick.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:thread"
import sdl "vendor:sdl3"

@(private = "file")
Work :: enum {None, Plan, Export}

@(private = "file")
Job :: struct {cmd: []string, what: Work, turn: int}

@(private = "file")
ex: struct {
	open, loaded, dvd, ntsc, large: bool,
	tv:          bool, // a DVD image for VLC on a TV: dvd is on too, and no disc limits its size
	lock:        sync.Mutex, // for everything below
	busy:        Work, // Export while an export runs
	turn:        int, // which question about the quality is the latest
	plan:        string,
	plan_ok:     bool,
	asked:       string, // the project the latest plan was made for
	at:          f32,
	doing:       string,
	dest, stop:  string,
	answer:      string, // from the file window
	done, stopping: bool,
	problem:     string,
	notes:       [dynamic]string,
}

@(private = "file")
in_data :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/", name}, context.temp_allocator)}

export_shown :: proc() -> bool {return ex.open}
export_open :: proc(on: bool) {
	if on && !ex.loaded {
		ex.loaded = true
		s, _ := os.read_entire_file_from_path(in_data("export.txt"), context.temp_allocator)
		ex.dvd, ex.ntsc, ex.large = strings.contains(string(s), "dvd"), strings.contains(string(s), "ntsc"), strings.contains(string(s), "large")
		ex.tv = ex.dvd && strings.contains(string(s), "tv")
	}
	if on && !ex.open {
		edit_end(true)
		if ex.busy != .Export do ex.done, ex.problem = false, ""
		ex.asked = ""
	}
	ex.open = on
}

// Python and its pictures library come with the packages; a program from the source folder uses the system's.
@(private = "file")
python :: proc() -> string {
	for name in ([3]string{"tools/bin/python.exe", "tools/bin/python3.14", "tools/bin/python3"}) {
		p := strings.concatenate({host.app_dir, "/", name}, context.temp_allocator)
		if os.exists(p) do return p
	}
	return "python3"
}

// Starts the export code. Its answers arrive in listen.
@(private = "file")
engine :: proc(what: Work, args: []string) -> bool {
	files := [3]string{"export", "export-mkv", "export-dvd"}
	_ = os.make_directory_all(in_data("engine"))
	cmd := make([dynamic]string)
	append(&cmd, strings.clone(python()), "-I", "-B")
	for data, i in ([3][]u8{#load("engine/engine.zip"), export_mkv_engine(), export_dvd_engine()}) {
		path := strings.clone(in_data(fmt.tprintf("engine/%s.zip", files[i])))
		old, _ := os.read_entire_file_from_path(path, context.temp_allocator)
		if string(old) != string(data) {
			tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
			if os.write_entire_file(tmp, data) != nil || os.rename(tmp, path) != nil do return false
		}
		append(&cmd, path)
		if i == 0 do append(&cmd, strings.clone(host.app_dir))
	}
	for a in args do append(&cmd, strings.clone(a))
	j := new(Job)
	j^ = {cmd[:], what, ex.turn}
	thread.create_and_start_with_data(j, listen, self_cleanup = true)
	return true
}

@(private = "file")
listen :: proc(data: rawptr) {
	j := (^Job)(data)
	last: string
	defer free_all(context.temp_allocator)
	start: {
		r, w, err := os.pipe()
		if err != nil do break start
		p, perr := os.process_start({command = j.cmd, stdout = w})
		os.close(w)
		defer os.close(r)
		if perr != nil {
			last = strings.clone(`{"ok": false, "text": "Python was not found. Install it, or use a packaged version of this program.", "notes": []}`)
			break start
		}
		rest := make([dynamic]u8)
		buf: [4096]u8
		for {
			n, e := os.read(r, buf[:])
			if n > 0 do append(&rest, ..buf[:n])
			for {
				k := strings.index_byte(string(rest[:]), '\n')
				if k < 0 do break
				delete(last)
				last = strings.clone(string(rest[:k]))
				remove_range(&rest, 0, k + 1)
				if j.what == .Export do hear(j, last, false)
			}
			if e != nil || n <= 0 do break
		}
		_, _ = os.process_wait(p)
	}
	hear(j, last, true)
}

@(private = "file")
hear :: proc(j: ^Job, s: string, end: bool) {
	v, err := json.parse(transmute([]u8)s, .JSON, false, context.temp_allocator)
	o, is := v.(json.Object)
	said, _ := o["text"].(json.String)
	ok, answered := o["ok"].(json.Boolean)
	sync.lock(&ex.lock)
	defer {
		sync.unlock(&ex.lock)
		wake()
	}
	if j.what == .Plan {
		if end && j.turn == ex.turn {
			ex.plan, ex.plan_ok, ex.busy = strings.clone(string(said)), bool(ok), .None if ex.busy == .Plan else ex.busy
			if err != nil || !answered do ex.plan = "The quality could not be worked out."
		}
		return
	}
	if !end {
		#partial switch a in o["at"] {
		case json.Float: ex.at = f32(a)
		case json.Integer: ex.at = f32(a)
		}
		if d, has := o["doing"].(json.String); has do ex.doing = strings.clone(string(d))
		return
	}
	ex.busy = .None
	_ = os.remove(ex.stop)
	clear(&ex.notes)
	notes, _ := o["notes"].(json.Array)
	for n in notes do if t, has := n.(json.String); has do append(&ex.notes, strings.clone(string(t)))
	ex.done = is && bool(ok)
	if !ex.done && !ex.stopping do ex.problem = strings.clone(string(said)) if said != "" else "The export stopped unexpectedly. Please try again."
	ex.stopping = false
}

@(private = "file")
begin :: proc(dest: string) { // the lock is held
	end := ".iso" if ex.dvd else ".mkv"
	delete(ex.dest)
	ex.dest = strings.clone(dest) if strings.equal_fold(filepath.ext(dest), end) else strings.concatenate({dest, end})
	for t in app.p.titles do if t.path == ex.dest {
		ex.problem = "Choose a new file name. The original video is never overwritten."
		return
	}
	project := strings.clone(in_data("engine/project.json"), context.temp_allocator)
	ex.stop = strings.clone(in_data(fmt.tprintf("engine/stop-%d", os.get_pid())))
	_ = os.remove(ex.stop)
	ex.done, ex.problem, ex.stopping, ex.at, ex.doing = false, "", false, 0, "Starting"
	_ = os.make_directory_all(in_data("engine"))
	if project_save(&app.p, project) && engine(.Export, {"dvd" if ex.dvd else "mkv", project, ex.dest, ex.stop, "ntsc" if ex.ntsc else "pal", disc_name()}) {
		ex.busy = .Export
	} else do ex.problem = "The export could not be started. Is the disk full?"
}

@(private = "file")
disc_name :: proc() -> string {return "tv" if ex.tv else "dvd9" if ex.large else "dvd5"}

// For scripts: export without a file window.
export_to :: proc(path: string, dvd: bool) {
	sync.lock(&ex.lock)
	defer sync.unlock(&ex.lock)
	ex.dvd = dvd
	ex.tv = ex.tv && dvd
	begin(path)
}
export_busy :: proc() -> bool {
	sync.lock(&ex.lock)
	defer sync.unlock(&ex.lock)
	return ex.busy == .Export
}
export_result :: proc() -> string {
	sync.lock(&ex.lock)
	defer sync.unlock(&ex.lock)
	return fmt.tprintf("export done=%v problem=%s notes=%v at=%.2f", ex.done, ex.problem, len(ex.notes), ex.at)
}

@(private = "file")
ask_where :: proc() {
	@(static) mkv := [1]sdl.DialogFileFilter{{"MKV video", "mkv"}}
	@(static) iso := [1]sdl.DialogFileFilter{{"DVD image", "iso"}}
	first := app.p.titles[0]
	name := fmt.tprintf("%s%s", first.name, " (TV).iso" if ex.tv else ".iso" if ex.dvd else " (menu).mkv")
	path, _ := filepath.join({filepath.dir(first.path), name}, context.temp_allocator)
	sdl.ShowSaveFileDialog(proc "c" (_: rawptr, list: [^]cstring, _: i32) {
			if list == nil || list[0] == nil do return
			context = runtime.default_context()
			sync.lock(&ex.lock)
			ex.answer = strings.clone(string(list[0]))
			sync.unlock(&ex.lock)
			wake()
		}, nil, app.win, &iso[0] if ex.dvd else &mkv[0], 1, strings.clone_to_cstring(path))
}

@(private = "file")
keep_choice :: proc() {
	s := fmt.tprintf("%s %s %s %s", "tv" if ex.tv else "file", "dvd" if ex.dvd else "mkv", "ntsc" if ex.ntsc else "pal", "large" if ex.large else "normal")
	_ = os.write_entire_file(in_data("export.txt"), s)
	ex.asked = ""
	ui.again = true
}

export_page :: proc(area: Rect) {
	box(area, BG)
	if ui.focus == 0 && key(sdl.K_ESCAPE) do export_open(false)
	sync.lock(&ex.lock)
	defer sync.unlock(&ex.lock)
	if ex.answer != "" {
		s := ex.answer
		ex.answer = ""
		begin(s)
	}
	w := min(area.w - 60, 680)
	x, y := area.x + (area.w - w) / 2, area.y + 44
	text("Export", {x, y}, 28, FG, true)
	y += 40
	if ex.busy == .Export {
		y += paragraph(fmt.tprintf("Writing %s", filepath.base(ex.dest)), {x, y}, w, 16, FG) + 18
		box({x, y, w, 14}, CARD, 7)
		if ex.at > 0 do box({x, y, max(14, w * ex.at), 14}, ACCENT, 7)
		y += 34
		text("Stopping…" if ex.stopping else ex.doing, {x, y}, 14, SOFT, maxw = w - 70)
		text(fmt.tprintf("%d %%", int(ex.at * 100)), {x + w, y}, 14, SOFT, align = .Right)
		y += 26
		if button("x.stop", "Cancel", {x, y, 110, 36}, enabled = !ex.stopping) {
			ex.stopping = true
			_ = os.write_entire_file(ex.stop, "stop")
		}
		paragraph("You can go on working. The export uses the project as it was when you started.", {x, y + 54}, w, 13, SOFT)
		return
	}
	if ex.done {
		y += paragraph(fmt.tprintf("✓  %s is ready.", filepath.base(ex.dest)), {x, y}, w, 18, FG) + 6
		y += paragraph(ex.dest, {x, y}, w, 13, SOFT) + 16
		if button("x.play", "▶ Play in VLC", {x, y, 150, 38}, true) do play_file(ex.dest)
		if button("x.dir", "Show folder", {x + 160, y, 130, 38}) do open_path(filepath.dir(ex.dest))
		if button("x.again", "Export again", {x + 300, y, 130, 38}) do ex.done = false
		y += 62
		if len(ex.notes) > 0 {
			text("Good to know about this disc", {x, y}, 15, FG, true)
			y += 20
			for n in ex.notes do y += paragraph(strings.concatenate({"•  ", n}, context.temp_allocator), {x, y}, w, 14, SOFT) + 6
		}
		return
	}
	if ex.problem != "" do y += paragraph(ex.problem, {x, y}, w, 15, BAD) + 18
	if bad := problems(&app.p); len(bad) > 0 {
		y += paragraph("Not ready yet:", {x, y}, w, 16, FG) + 8
		for s in bad do y += paragraph(strings.concatenate({"•  ", s}, context.temp_allocator), {x, y}, w, 14, SOFT) + 8
		return
	}
	Kind :: struct {name, about: string, dvd, tv: bool}
	kinds := [3]Kind {
		{"MKV file", "Menus for VLC on a computer. Videos stay in full quality.", false, false},
		{"TV file", "A DVD image for VLC on a TV. The remote works the menus.", true, true},
		{"DVD disc", "An ISO to burn, with menus for any DVD player.", true, false},
	}
	wide := (w - 28) / 3
	for k, i in kinds {
		r := Rect{x + f32(i) * (wide + 14), y, wide, 112}
		on := ex.dvd == k.dvd && ex.tv == k.tv
		hot := over(r)
		box(r, HOVER if hot else CARD, 10)
		frame(r, ACCENT if on else LINE, 2.5 if on else 1, 10)
		text(k.name, {r.x + 16, r.y + 24}, 18, FG, true)
		paragraph(k.about, {r.x + 16, r.y + 42}, wide - 30, 13, SOFT)
		if hot {
			ui.cursor = .POINTER
			if ui.pressed && !on {
				ex.dvd, ex.tv = k.dvd, k.tv
				keep_choice()
			}
		}
	}
	y += 134
	ready := true
	if ex.dvd {
		text("TV system", {x, y + 17}, 14, SOFT)
		if button("x.pal", "PAL", {x + 110, y, 110, 34}, !ex.ntsc, tip = "Europe, Africa, Australia, most of Asia") && ex.ntsc {ex.ntsc = false;keep_choice()}
		if button("x.ntsc", "NTSC", {x + 226, y, 110, 34}, ex.ntsc, tip = "North America, Japan") && !ex.ntsc {ex.ntsc = true;keep_choice()}
		y += 44
		if !ex.tv {
			text("Disc", {x, y + 17}, 14, SOFT)
			if button("x.d5", "4.7 GB", {x + 110, y, 110, 34}, !ex.large, tip = "The normal disc") && ex.large {ex.large = false;keep_choice()}
			if button("x.d9", "8.5 GB", {x + 226, y, 110, 34}, ex.large, tip = "The dual layer disc") && !ex.large {ex.large = true;keep_choice()}
			y += 44
		}
		y += 8
		if ex.asked == "" { // work out the quality in the background
			ex.asked = "yes"
			ex.turn += 1
			ex.plan, ex.plan_ok, ex.busy = "", false, .Plan
			project := strings.clone(in_data("engine/plan.json"), context.temp_allocator)
			_ = os.make_directory_all(in_data("engine"))
			if !project_save(&app.p, project) || !engine(.Plan, {"plan", project, "ntsc" if ex.ntsc else "pal", disc_name()}) do ex.plan, ex.busy = "The quality could not be worked out.", .None
		}
		y += paragraph(ex.plan if ex.busy != .Plan else "Working out the quality…", {x, y}, w, 14, SOFT if ex.plan_ok || ex.busy == .Plan else BAD) + 16
		ready = ex.plan_ok && ex.busy == .None
	} else do y += paragraph("The videos are copied without any loss. The menus need VLC on a computer. VLC on a TV and most other players do not support menus in an MKV: there, use a TV file.", {x, y}, w, 14, SOFT) + 16
	if button("x.go", "Choose where to save…", {x, y, 220, 42}, true, ready) do ask_where()
}

@(private = "file")
open_path :: proc(path: string) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "file://" if strings.has_prefix(path, "/") else "file:///")
	for i in 0 ..< len(path) {
		switch c := path[i]; c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '/', '-', '_', '.', '~', ':': strings.write_byte(&b, c)
		case '\\': strings.write_byte(&b, '/')
		case: fmt.sbprintf(&b, "%%%02X", c)
		}
	}
	if !sdl.OpenURL(strings.clone_to_cstring(strings.to_string(b), context.temp_allocator)) do say(fmt.tprintf("Could not open %s", path))
}

@(private = "file")
play_file :: proc(path: string) { // VLC if it can be found, else the usual program for this file
	files := [3]string{"export", "export-mkv", "export-dvd"}
	cmd := make([dynamic]string, context.temp_allocator)
	append(&cmd, python(), "-I", "-B", in_data("engine/export.zip"), host.app_dir)
	for f in files[1:] do append(&cmd, in_data(fmt.tprintf("engine/%s.zip", f)))
	append(&cmd, "play", path)
	_, out, _, err := os.process_exec({command = cmd[:]}, context.temp_allocator)
	if err != nil || !strings.contains(string(out), `"ok": true`) do open_path(path)
}

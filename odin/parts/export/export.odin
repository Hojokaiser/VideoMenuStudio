package vms

// The Export page. It knows no format by itself: it shows what the format.json of each installed format says, and
// starts the makers named there. The work is done by a second program, so this window stays quick.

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
Work :: enum {None, Plan, Export, Watch}

@(private = "file")
Job :: struct {cmd: []string, what: Work, turn: int}

// What a format.json says.
@(private = "file")
Option :: struct {id, name, tip, suffix: string}
@(private = "file")
Setting :: struct {id, name: string, options: []Option}
@(private = "file")
Rule :: struct {count: string, most: int, say: string} // count: films, pages, or buttons on one page
@(private = "file")
Format :: struct {
	id, name, about, file, file_kind, suffix, play, start, note: string,
	order:                                                       int,
	plan:                                                        bool,
	needs:                                                       map[string]string, // component: lowest version
	encoders:                                                    []string,
	rules:                                                       []Rule,
	choices:                                                     []Setting,
}

@(private = "file")
ex: struct {
	open, loaded: bool,
	formats:     []Format,
	made_from:   string, // the versions of the formats in that list
	format:      string, // the chosen one
	chosen:      map[string]string, // setting: option, for all formats together
	name_end:    string, // of the export that runs or was made last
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
	watch:       string, // from the file window: a film to play with its menu
	notes:       [dynamic]string,
}

@(private = "file")
in_data :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/", name}, context.temp_allocator)}

export_shown :: proc() -> bool {return ex.open}
export_open :: proc(on: bool) {
	if on && !ex.loaded {
		ex.loaded = true
		read_choice()
	}
	if on && !ex.open {
		edit_end(true)
		if ex.busy != .Export do ex.done, ex.problem = false, ""
		ex.asked = ""
	}
	ex.open = on
}

// Starts the export code with all makers that are here. Its answers arrive in listen.
@(private = "file")
engine :: proc(what: Work, args: []string) -> bool {
	cmd, ok := engine_command()
	if !ok do return false
	for a in args do append(&cmd, strings.clone(a))
	j := new(Job)
	j^ = {cmd[:], what, ex.turn}
	thread.create_and_start_with_data(j, listen, self_cleanup = true)
	return true
}

@(private = "file")
engine_command :: proc() -> (cmd: [dynamic]string, ok: bool) {
	write :: proc(id: string, data: []u8) -> (path: string, ok: bool) {
		path = strings.clone(in_data(fmt.tprintf("engine/%s.zip", id)))
		old, _ := os.read_entire_file_from_path(path, context.temp_allocator)
		if string(old) == string(data) do return path, true
		tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
		return path, os.write_entire_file(tmp, data) == nil && os.rename(tmp, path) == nil
	}
	_ = os.make_directory_all(in_data("engine"))
	append(&cmd, strings.clone(python_program()), "-I", "-B", "-X", "utf8", write("export", #load("engine/engine.zip")) or_return, strings.clone(host.app_dir))
	count := len(cmd)
	append(&cmd, "", write("player", player_engine()) or_return)
	for c in registry.list do if len(c.engine) > 0 && component_version(c.id) == c.version do append(&cmd, write(c.id, c.engine) or_return)
	cmd[count] = fmt.aprint(len(cmd) - count - 1)
	return cmd, true
}

// The formats that are installed. Read again when one was updated.
@(private = "file")
formats :: proc() -> []Format {
	b := strings.builder_make(context.temp_allocator)
	for c in registry.list do if c.kind == "format" && component_version(c.id) == c.version do fmt.sbprintf(&b, "%s-%s ", c.id, c.version)
	if now := strings.to_string(b); now != ex.made_from {
		list: [dynamic]Format
		for c in registry.list do if c.kind == "format" && component_version(c.id) == c.version {
			f: Format
			if json.unmarshal(transmute([]u8)c.json, &f) != nil do continue
			f.id = c.id
			at := 0
			for at < len(list) && list[at].order <= f.order do at += 1
			inject_at(&list, at, f)
		}
		ex.made_from, ex.formats, ex.asked = strings.clone(now), list[:], ""
	}
	return ex.formats
}
@(private = "file")
format :: proc() -> ^Format {
	all := formats()
	for &f in all do if f.id == ex.format do return &f
	return &all[0] if len(all) > 0 else nil
}
@(private = "file")
chosen :: proc(c: Setting) -> Option { // the first option is the usual one
	for o in c.options do if o.id == ex.chosen[c.id] do return o
	return c.options[0] if len(c.options) > 0 else {}
}
@(private = "file")
choose :: proc(setting, option: string) {
	if setting in ex.chosen do ex.chosen[setting] = strings.clone(option)
	else do ex.chosen[strings.clone(setting)] = strings.clone(option)
}
@(private = "file")
choice_args :: proc(f: ^Format, args: ^[dynamic]string) {
	for c in f.choices do append(args, fmt.tprintf("%s=%s", c.id, chosen(c).id))
}
// What the project has too much of for this format, or "".
@(private = "file")
too_much :: proc(f: ^Format) -> string {
	for r in f.rules {
		n := 0
		switch r.count {
		case "films": n = len(app.p.titles)
		case "pages": n = len(app.p.menus)
		case "buttons": for m in app.p.menus do n = max(n, len(m.buttons))
		}
		if n > r.most do return r.say
	}
	return ""
}

@(private = "file")
read_choice :: proc() {
	kept: struct {format: string, choices: map[string]string}
	if data, err := os.read_entire_file_from_path(in_data("export.json"), context.allocator); err == nil && json.unmarshal(data, &kept) == nil {
		ex.format = kept.format
		for k, v in kept.choices do choose(k, v)
		return
	}
	data, _ := os.read_entire_file_from_path(in_data("export.txt"), context.temp_allocator) // from before version 1.4
	old := string(data)
	ex.format = "format-dvd" if strings.contains(old, "dvd") else "format-mkv"
	choose("system", "ntsc" if strings.contains(old, "ntsc") else "pal")
	choose("disc", "tv" if strings.contains(old, "tv") else "dvd9" if strings.contains(old, "large") else "dvd5")
}

@(private = "file")
listen :: proc(data: rawptr) {
	j := (^Job)(data)
	last: string
	defer {
		delete(last)
		delete(j.cmd) // some of its texts are constants
		free(j)
		free_all(context.temp_allocator)
	}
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
		defer delete(rest)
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
				if j.what == .Watch do watch_hear(last)
				free_all(context.temp_allocator)
			}
			if e != nil || n <= 0 do break
		}
		_, _ = os.process_wait(p)
	}
	if j.what != .Watch do hear(j, last, true)
	else if !strings.contains(last, `"ok": true`) && !strings.contains(last, `"ok": false`) do watch_hear("")
}

// Opens an MKV with its menu in the web browser. The player ends by itself when that page is closed.
play_menu :: proc(path: string) {
	if engine(.Watch, {"watch", path}) do say("Opening the menu in your web browser…")
	else do say("The menu player could not be started. Is the disk full?")
}

@(private = "file")
watch_hear :: proc(s: string) { // on the thread that listens; windows and messages belong to the main one
	v, _ := json.parse(transmute([]u8)s, .JSON, false, context.temp_allocator)
	o, _ := v.(json.Object)
	said, _ := o["text"].(json.String)
	ok, _ := o["ok"].(json.Boolean)
	show :: proc "c" (data: rawptr) {
		context = runtime.default_context()
		t := cstring(data)
		if strings.has_prefix(string(t), "http://127.0.0.1:") {
			if !sdl.OpenURL(t) do say("Your web browser could not be opened.")
		} else do say(string(t))
		delete(t)
	}
	text := string(said) if said != "" else "The menu player stopped unexpectedly."
	if !bool(ok) && strings.has_prefix(text, "http") do text = "The menu player stopped unexpectedly."
	_ = sdl.RunOnMainThread(show, rawptr(strings.clone_to_cstring(text)), false)
	wake()
}

@(private = "file")
ask_which :: proc() {
	@(static) mkv := [1]sdl.DialogFileFilter{{"MKV video", "mkv"}}
	sdl.ShowOpenFileDialog(proc "c" (_: rawptr, list: [^]cstring, _: i32) {
			if list == nil || list[0] == nil do return
			context = runtime.default_context()
			sync.lock(&ex.lock)
			ex.watch = strings.clone(string(list[0]))
			sync.unlock(&ex.lock)
			wake()
		}, nil, app.win, &mkv[0], 1, nil, false)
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
	if ex.done && said != "" { // the MKV export makes a folder and answers with the menu file in it
		delete(ex.dest)
		ex.dest = strings.clone(string(said))
	}
	if !ex.done && !ex.stopping do ex.problem = strings.clone(string(said)) if said != "" else "The export stopped unexpectedly. Please try again."
	ex.stopping = false
}

@(private = "file")
begin :: proc(dest: string) { // the lock is held
	f := format()
	if f == nil || ex.busy == .Export do return
	if bad := components_missing(f.needs, f.encoders); bad != "" {
		ex.problem = strings.clone(bad)
		return
	}
	delete(ex.dest)
	ex.dest = strings.clone(dest) if strings.equal_fold(filepath.ext(dest), f.file) else strings.concatenate({dest, f.file})
	ex.name_end = f.play
	if len(ex.dest) != len(dest) && os.exists(ex.dest) { // the file window asked about the name without its ending
		ex.done, ex.problem = false, fmt.aprintf("%s exists already. Choose it in the list, or type another name.", filepath.base(ex.dest))
		return
	}
	for t in app.p.titles do if t.path == ex.dest {
		ex.problem = "Choose a new file name. The original video is never overwritten."
		return
	}
	project := strings.clone(in_data("engine/project.json"), context.temp_allocator)
	ex.stop = strings.clone(in_data(fmt.tprintf("engine/stop-%d", os.get_pid())))
	_ = os.remove(ex.stop)
	ex.done, ex.problem, ex.stopping, ex.at, ex.doing = false, "", false, 0, "Starting"
	_ = os.make_directory_all(in_data("engine"))
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "make", f.start, project, ex.dest, ex.stop)
	choice_args(f, &args)
	if project_save(&app.p, project) && engine(.Export, args[:]) {
		ex.busy = .Export
	} else do ex.problem = "The export could not be started. Is the disk full?"
}

// For scripts: export without a file window.
export_to :: proc(path: string, dvd: bool) {
	sync.lock(&ex.lock)
	defer sync.unlock(&ex.lock)
	ex.format = "format-dvd" if dvd else "format-mkv"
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
	f := format()
	@(static) kind: [1]sdl.DialogFileFilter // the window outlives this function
	kind[0] = {strings.clone_to_cstring(f.file_kind), strings.clone_to_cstring(strings.trim_prefix(f.file, "."))}
	first := app.p.titles[0]
	end := f.suffix
	for c in f.choices do if o := chosen(c); o.suffix != "" do end = o.suffix
	name := strings.concatenate({first.name, end, f.file}, context.temp_allocator)
	path, _ := filepath.join({filepath.dir(first.path), name}, context.temp_allocator)
	sdl.ShowSaveFileDialog(proc "c" (_: rawptr, list: [^]cstring, _: i32) {
			if list == nil || list[0] == nil do return
			context = runtime.default_context()
			sync.lock(&ex.lock)
			ex.answer = strings.clone(string(list[0]))
			sync.unlock(&ex.lock)
			wake()
		}, nil, app.win, &kind[0], 1, strings.clone_to_cstring(path))
}

@(private = "file")
keep_choice :: proc() {
	Kept :: struct {format: string, choices: map[string]string}
	if data, err := json.marshal(Kept{ex.format, ex.chosen}, allocator = context.temp_allocator); err == nil do _ = os.write_entire_file(in_data("export.json"), data)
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
	if ex.watch != "" {
		play_menu(ex.watch)
		ex.watch = ""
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
		menu := ex.name_end == "menu"
		if menu {
			if button("x.menu", "▶ Play with menu", {x, y, 170, 38}, true, tip = "In your web browser, with a hand pointer and arrow keys") do play_menu(ex.dest)
			x += 180
		}
		if button("x.play", "Play in VLC" if menu else "▶ Play in VLC", {x, y, 130, 38}, !menu) do play_file(ex.dest)
		if button("x.dir", "Show folder", {x + 140, y, 120, 38}) do open_path(filepath.dir(ex.dest))
		if button("x.again", "Export again", {x + 270, y, 120, 38}) do ex.done = false
		if menu do x -= 180
		y += 62
		if len(ex.notes) > 0 {
			text("Good to know about this disc", {x, y}, 15, FG, true)
			y += 20
			for n in ex.notes do y += paragraph(strings.concatenate({"•  ", n}, context.temp_allocator), {x, y}, w, 14, SOFT) + 6
		}
		return
	}
	if button("x.watch", "▶ Play a menu MKV…", {x + w - 180, area.y + 26, 180, 34}, tip = "Open a film made with this app, with its menu") do ask_which()
	if ex.problem != "" do y += paragraph(ex.problem, {x, y}, w, 15, BAD) + 18
	if bad := problems(&app.p); len(bad) > 0 {
		y += paragraph("Not ready yet:", {x, y}, w, 16, FG) + 8
		for s in bad do y += paragraph(strings.concatenate({"•  ", s}, context.temp_allocator), {x, y}, w, 14, SOFT) + 8
		return
	}
	all := formats()
	if len(all) == 0 {
		paragraph("No format is installed. Open Components and check for updates.", {x, y}, w, 15, BAD)
		return
	}
	f := format()
	per_row := min(len(all), 3)
	wide := (w - f32(per_row - 1) * 14) / f32(per_row)
	for &k, i in all {
		r := Rect{x + f32(i % per_row) * (wide + 14), y + f32(i / per_row) * 110, wide, 96}
		on := f.id == k.id
		hot := over(r)
		box(r, HOVER if hot else CARD, 10)
		frame(r, ACCENT if on else LINE, 2.5 if on else 1, 10)
		text(k.name, {r.x + 16, r.y + 24}, 18, FG, true)
		paragraph(k.about, {r.x + 16, r.y + 42}, wide - 30, 13, SOFT)
		if hot {
			ui.cursor = .POINTER
			if ui.pressed && !on {
				ex.format = strings.clone(k.id)
				keep_choice()
			}
		}
	}
	y += f32((len(all) + per_row - 1) / per_row) * 110 + 8
	bad := components_missing(f.needs, f.encoders)
	if bad != "" {
		y += paragraph(bad, {x, y}, w, 15, BAD) + 12
		if button("x.parts", "Open Components", {x, y, 170, 36}, true) {
			ex.open = false
			app.page = .Components
		}
		return
	}
	for c in f.choices {
		text(c.name, {x, y + 17}, 14, SOFT)
		bx := x + 110
		now := chosen(c).id
		for o in c.options {
			bw := max(110, text_width(o.name, 14) + 32)
			if button(fmt.tprintf("x.%s.%s", c.id, o.id), o.name, {bx, y, bw, 34}, now == o.id, tip = o.tip) && now != o.id {
				choose(c.id, o.id)
				keep_choice()
			}
			bx += bw + 6
		}
		y += 44
	}
	if len(f.choices) > 0 do y += 8
	ready := true
	if much := too_much(f); much != "" {
		y += paragraph(much, {x, y}, w, 14, BAD) + 16
		ready = false
	} else if f.plan {
		if ex.asked == "" { // work out the quality in the background
			ex.asked = "yes"
			ex.turn += 1
			ex.plan, ex.plan_ok, ex.busy = "", false, .Plan
			project := strings.clone(in_data("engine/plan.json"), context.temp_allocator)
			_ = os.make_directory_all(in_data("engine"))
			args := make([dynamic]string, context.temp_allocator)
			append(&args, "plan", f.start, project)
			choice_args(f, &args)
			if !project_save(&app.p, project) || !engine(.Plan, args[:]) do ex.plan, ex.busy = "The quality could not be worked out.", .None
		}
		y += paragraph(ex.plan if ex.busy != .Plan else "Working out the quality…", {x, y}, w, 14, SOFT if ex.plan_ok || ex.busy == .Plan else BAD) + 16
		ready = ex.plan_ok && ex.busy == .None
	}
	if f.note != "" do y += paragraph(f.note, {x, y}, w, 14, SOFT) + 16
	y += paragraph("The first menu page gets a small “Made with free open source app” line in a free corner. Your films stay as they are.", {x, y}, w, 13, SOFT) + 16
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
	cmd, _ := engine_command()
	append(&cmd, "play", path)
	out, _ := run_text(cmd[:])
	if !strings.contains(out, `"ok": true`) do open_path(path)
}

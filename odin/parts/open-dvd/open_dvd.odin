package vms

// The Open DVD page. A second program, the code in engine.zip, reads the disc and writes the project.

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
Stage :: enum {Choose, Reading, Ready, Copying, Done}

@(private = "file")
Film :: struct {id, name, time: string, mb, chapters: int, skip: bool}

@(private = "file")
Shot :: struct {name, picture: string, buttons: int}

@(private = "file")
Job :: struct {cmd: []string, turn: int}

@(private = "file")
od: struct {
	open:         bool,
	fresh:        bool, // a new look instead of the disc's pictures
	scroll, most: f32,
	lock:         sync.Mutex, // for everything below
	stage:        Stage,
	turn:         int, // answers to older questions are ignored
	disc, name:   string,
	count:        int, // pages
	shots:        [dynamic]Shot,
	films:        [dynamic]Film,
	at:           f32,
	doing, stop:  string,
	stopping:     bool,
	problem:      string,
	project:      string,
	notes:        [dynamic]string,
	answer:       string, // from a file window
	answer_disc:  bool,
}

@(private = "file")
in_data :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/", name}, context.temp_allocator)}

dvd_shown :: proc() -> bool {return od.open}
dvd_open :: proc(on: bool) {
	if on do edit_end(true)
	od.open = on
	sync.lock(&od.lock)
	defer sync.unlock(&od.lock)
	if !on && od.stage == .Done do od.stage = .Choose
}
dvd_busy :: proc() -> bool {
	sync.lock(&od.lock)
	defer sync.unlock(&od.lock)
	return od.stage == .Reading || od.stage == .Copying
}

// Is this a disc image? A video file in a DVD folder also counts, but only its table (IFO).
dvd_file :: proc(path: string) -> bool {
	e := strings.to_lower(filepath.ext(path), context.temp_allocator)
	return e == ".iso" || e == ".ifo"
}

@(private = "file")
python :: proc() -> string {
	for name in ([3]string{"tools/bin/python.exe", "tools/bin/python3.14", "tools/bin/python3"}) {
		p := strings.concatenate({host.app_dir, "/", name}, context.temp_allocator)
		if os.exists(p) do return p
	}
	return "python3"
}

@(private = "file")
engine :: proc(args: []string) -> bool { // the lock is held
	_ = os.make_directory_all(in_data("engine"))
	path := in_data("engine/open-dvd.zip")
	data := #load("engine/engine.zip")
	old, _ := os.read_entire_file_from_path(path, context.temp_allocator)
	if string(old) != string(data) {
		tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
		if os.write_entire_file(tmp, data) != nil || os.rename(tmp, path) != nil do return false
	}
	cmd := make([dynamic]string)
	for a in ([7]string{python(), "-I", "-B", "-X", "utf8", path, host.app_dir}) do append(&cmd, strings.clone(a))
	for a in args do append(&cmd, strings.clone(a))
	od.turn += 1
	j := new(Job)
	j^ = {cmd[:], od.turn}
	thread.create_and_start_with_data(j, listen, self_cleanup = true)
	return true
}

@(private = "file")
listen :: proc(data: rawptr) {
	j := (^Job)(data)
	last: string
	defer {
		delete(last)
		for s in j.cmd do delete(s)
		delete(j.cmd)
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
			last = strings.clone(`{"ok": false, "text": "Python was not found. Install it, or use a packaged version of this program."}`)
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
				hear(j, last, false)
				free_all(context.temp_allocator)
			}
			if e != nil || n <= 0 do break
		}
		_, _ = os.process_wait(p)
	}
	hear(j, last, true)
}

@(private = "file")
whole :: proc(o: json.Object, k: string) -> int {
	#partial switch v in o[k] {
	case json.Integer: return int(v)
	case json.Float: return int(v)
	}
	return 0
}
@(private = "file")
words :: proc(o: json.Object, k: string) -> string {
	s, _ := o[k].(json.String)
	return strings.clone(string(s))
}

@(private = "file")
hear :: proc(j: ^Job, s: string, end: bool) {
	v, _ := json.parse(transmute([]u8)s, .JSON, false, context.temp_allocator)
	o, _ := v.(json.Object)
	sync.lock(&od.lock)
	defer {
		sync.unlock(&od.lock)
		wake()
	}
	if j.turn != od.turn do return
	if !end {
		#partial switch a in o["at"] {
		case json.Float: od.at = f32(a)
		case json.Integer: od.at = f32(a)
		}
		if _, has := o["doing"]; has do od.doing = words(o, "doing")
		return
	}
	ok, _ := o["ok"].(json.Boolean)
	was := od.stage
	if !ok {
		od.problem = words(o, "text")
		if od.problem == "" && !od.stopping do od.problem = "The disc could not be read."
		od.stage = .Ready if was == .Copying else .Choose
	} else if was == .Reading {
		clear(&od.shots)
		clear(&od.films)
		od.name, od.count = words(o, "name"), whole(o, "count")
		pages, _ := o["pages"].(json.Array)
		for p in pages do if q, is := p.(json.Object); is do append(&od.shots, Shot{words(q, "name"), words(q, "picture"), whole(q, "buttons")})
		films, _ := o["titles"].(json.Array)
		for p in films do if q, is := p.(json.Object); is do append(&od.films, Film{words(q, "id"), words(q, "name"), words(q, "time"), whole(q, "mb"), whole(q, "chapters"), false})
		od.stage = .Ready
	} else {
		od.project = words(o, "project")
		clear(&od.notes)
		notes, _ := o["notes"].(json.Array)
		for n in notes do if t, has := n.(json.String); has do append(&od.notes, strings.clone(string(t)))
		od.stage = .Done
	}
	if od.stop != "" do _ = os.remove(od.stop)
	od.stopping = false
}

// Start reading a disc.
dvd_read :: proc(path: string) {
	dvd_open(true)
	sync.lock(&od.lock)
	defer sync.unlock(&od.lock)
	if od.stage == .Reading || od.stage == .Copying do return
	od.disc, od.problem, od.scroll, od.stage, od.stopping = strings.clone(path), "", 0, .Reading, false
	od.stop = strings.clone(in_data(fmt.tprintf("engine/stop-dvd-%d", os.get_pid())))
	_ = os.remove(od.stop)
	if !engine({"look", path, in_data("dvd"), od.stop}) do od.stage, od.problem = .Choose, "The disc could not be read. Is this computer's disk full?"
}

// Write the project into this folder.
dvd_clone :: proc(folder: string) {
	sync.lock(&od.lock)
	defer sync.unlock(&od.lock)
	if od.stage != .Ready do return
	od.stop = strings.clone(in_data(fmt.tprintf("engine/stop-dvd-%d", os.get_pid())))
	_ = os.remove(od.stop)
	skip := make([dynamic]string, context.temp_allocator)
	for f in od.films do if f.skip do append(&skip, f.id)
	od.stage, od.at, od.doing, od.problem, od.stopping = .Copying, 0, "Starting", "", false
	if !engine({"make", od.disc, folder, od.stop, "new" if od.fresh else "old", strings.join(skip[:], ",", context.temp_allocator)}) {
		od.stage, od.problem = .Ready, "The copy could not be started. Is the disk full?"
	}
}

dvd_result :: proc() -> string { // for scripts
	sync.lock(&od.lock)
	defer sync.unlock(&od.lock)
	return fmt.tprintf("dvd stage=%v pages=%d videos=%d problem=%s project=%s", od.stage, od.count, len(od.films), od.problem, od.project)
}

dvd_open_project :: proc() {
	sync.lock(&od.lock)
	path := od.project
	sync.unlock(&od.lock)
	if path == "" || !may_leave() do return
	open_project(path)
	app.page, test.on = .Flow, false
	dvd_open(false)
}

@(private = "file")
heard :: proc "c" (tag: rawptr, list: [^]cstring, _: i32) {
	if list == nil || list[0] == nil do return
	context = runtime.default_context()
	sync.lock(&od.lock)
	od.answer, od.answer_disc = strings.clone(string(list[0])), tag == nil
	sync.unlock(&od.lock)
	wake()
}

dvd_page :: proc(area: Rect) {
	box(area, BG)
	if ui.focus == 0 && key(sdl.K_ESCAPE) do dvd_open(false)
	sync.lock(&od.lock)
	answer, for_disc := od.answer, od.answer_disc
	od.answer = ""
	sync.unlock(&od.lock)
	if answer != "" {
		if for_disc do dvd_read(answer)
		else do dvd_clone(answer)
	}
	project := false
	page_body(area, &project)
	if project do dvd_open_project()
}

@(private = "file")
page_body :: proc(area: Rect, project: ^bool) {
	sync.lock(&od.lock)
	defer sync.unlock(&od.lock)
	w := min(area.w - 60, 900)
	if over(area) && ui.wheel.y != 0 do od.scroll -= ui.wheel.y * 50
	od.scroll = clamp(od.scroll, 0, max(0, od.most - area.h))
	v := push_view(area, {0, -od.scroll}, 1)
	defer pop_view(v)
	x, top := area.x + (area.w - w) / 2, area.y + 44
	y := top
	defer od.most = y - area.y + 40
	text("Open a DVD", {x, y}, 28, FG, true)
	y += 40
	switch od.stage {
	case .Choose:
		y += paragraph("Clones a DVD's menus into a project that you can edit. The pages, the buttons in their places and all links are taken from the disc, and the movies are copied without loss.", {x, y}, w, 16, FG) + 18
		if od.problem != "" do y += paragraph(od.problem, {x, y}, w, 15, BAD) + 18
		if button("d.iso", "Disc image (ISO)…", {x, y, 210, 42}, true) {
			@(static) kinds := [1]sdl.DialogFileFilter{{"DVD image", "iso;ifo"}}
			sdl.ShowOpenFileDialog(heard, nil, app.win, &kinds[0], 1, nil, false)
		}
		if button("d.dir", "DVD in a drive, or a folder…", {x + 222, y, 260, 42}, tip = "Choose the disc, or a folder with VIDEO_TS in it") do sdl.ShowOpenFolderDialog(heard, nil, app.win, nil, false)
		y += 62
		y += paragraph("For discs without copy protection, such as your own recordings. Movies from a shop are usually protected, and the app does not remove that.", {x, y}, w, 14, SOFT)
	case .Reading:
		text("Stopping…" if od.stopping else "Reading the menus…", {x, y + 6}, 16, SOFT)
		y += 40
		if button("d.halt", "Cancel", {x, y, 110, 36}, enabled = !od.stopping) {
			od.stopping = true
			_ = os.write_entire_file(od.stop, "stop")
		}
		y += 40
	case .Copying:
		y += paragraph(fmt.tprintf("Cloning “%s”", od.name), {x, y}, w, 16, FG) + 18
		box({x, y, w, 14}, CARD, 7)
		if od.at > 0 do box({x, y, max(14, w * od.at), 14}, ACCENT, 7)
		y += 34
		text("Stopping…" if od.stopping else od.doing, {x, y}, 14, SOFT, maxw = w - 70)
		text(fmt.tprintf("%d %%", int(od.at * 100)), {x + w, y}, 14, SOFT, align = .Right)
		y += 26
		if button("d.stop", "Cancel", {x, y, 110, 36}, enabled = !od.stopping) {
			od.stopping = true
			_ = os.write_entire_file(od.stop, "stop")
		}
		y += 40
	case .Done:
		y += paragraph(fmt.tprintf("✓  “%s” is ready to edit.", od.name), {x, y}, w, 18, FG) + 6
		y += paragraph(od.project, {x, y}, w, 13, SOFT) + 16
		if button("d.go", "Open the project", {x, y, 180, 40}, true) do project^ = true
		if button("d.again", "Another DVD", {x + 192, y, 140, 40}) do od.stage = .Choose
		y += 64
		y += paragraph("To keep the old pictures, just change what you like: move buttons, or add text and images. For a modern look, choose one of the Templates: it uses the same buttons and links.", {x, y}, w, 14, FG) + 26
		if len(od.notes) > 0 {
			text("Good to know", {x, y}, 15, FG, true)
			y += 20
			for n in od.notes do y += paragraph(strings.concatenate({"•  ", n}, context.temp_allocator), {x, y}, w, 14, SOFT) + 6
		}
	case .Ready:
		if od.problem != "" do y += paragraph(od.problem, {x, y}, w, 15, BAD) + 18
		text(od.name, {x, y}, 18, FG, true, maxw = w)
		y += 24
		text(fmt.tprintf("%d menu page%s, %d video%s", od.count, "" if od.count == 1 else "s", len(od.films), "" if len(od.films) == 1 else "s"), {x, y}, 14, SOFT)
		y += 24
		gap: f32 = 12
		cw := (w - 3 * gap) / 4
		shown := min(len(od.shots), 8)
		for s, i in od.shots[:shown] {
			r := Rect{x + f32(i % 4) * (cw + gap), y + f32(i / 4) * (cw * 9 / 16 + 34), cw, cw * 9 / 16}
			box(r, CARD, 8)
			if s.picture != "" do image(s.picture, r, 8)
			text(fmt.tprintf("%s, %d button%s", s.name, s.buttons, "" if s.buttons == 1 else "s"), {r.x + 2, r.y + r.h + 13}, 13, SOFT, maxw = cw - 4)
		}
		y += f32((shown + 3) / 4) * (cw * 9 / 16 + 34)
		if od.count > shown {
			text(fmt.tprintf("and %d more", od.count - shown), {x, y + 4}, 13, SOFT)
			y += 24
		}
		y += 14
		text("Videos to copy", {x, y}, 16, FG, true)
		y += 18
		chosen, mb := 0, 0
		for &f in od.films {
			r := Rect{x, y, w, 34}
			hot := over(r)
			if hot {
				box(r, CARD, 6)
				ui.cursor = .POINTER
				if ui.pressed do f.skip = !f.skip
			}
			c := Rect{x + 8, y + 8, 18, 18}
			box(c, CARD if f.skip else ACCENT, 5)
			frame(c, LINE if f.skip else ACCENT, 1, 5)
			if !f.skip {
				line({c.x + 4, c.y + 9}, {c.x + 8, c.y + 13}, BG, 2.5)
				line({c.x + 8, c.y + 13}, {c.x + 14, c.y + 5}, BG, 2.5)
				chosen += 1
				mb += f.mb
			}
			text(f.name, {x + 38, y + 17}, 14, SOFT if f.skip else FG, maxw = w - 330)
			text(fmt.tprintf("%d chapter%s", f.chapters, "" if f.chapters == 1 else "s"), {x + w - 190, y + 17}, 13, SOFT, align = .Right)
			text(f.time, {x + w - 100, y + 17}, 13, SOFT, align = .Right)
			text(fmt.tprintf("%.1f GB", f32(f.mb) / 1000) if f.mb >= 1000 else fmt.tprintf("%d MB", f.mb), {x + w - 8, y + 17}, 13, SOFT, align = .Right)
			y += 36
		}
		y += 16
		half := (w - 14) / 2
		for new_look, i in ([2]bool{false, true}) {
			r := Rect{x + f32(i) * (half + 14), y, half, 92}
			on := od.fresh == new_look
			hot := over(r)
			box(r, HOVER if hot else CARD, 10)
			frame(r, ACCENT if on else LINE, 2.5 if on else 1, 10)
			text("Start with a clean look" if new_look else "Keep the disc's look", {r.x + 18, r.y + 24}, 16, FG, true)
			paragraph("New buttons in the old places, on a plain page" if new_look else "The old pictures stay behind the buttons. A template can replace them later.", {r.x + 18, r.y + 42}, half - 36, 13.5, SOFT)
			if hot {
				ui.cursor = .POINTER
				if ui.pressed do od.fresh = new_look
			}
		}
		y += 112
		if button("d.make", "Choose where to save…", {x, y, 220, 42}, true, chosen > 0) do sdl.ShowOpenFolderDialog(heard, rawptr(uintptr(1)), app.win, nil, false)
		if button("d.back", "Another DVD", {x + 232, y, 140, 42}) do od.stage, od.problem = .Choose, ""
		text(fmt.tprintf("Needs about %.1f GB of disk space", f32(mb) / 1000 + 0.2), {x + 392, y + 21}, 13.5, SOFT)
		y += 42
	}
}

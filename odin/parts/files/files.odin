package vms

// Opening, saving, undo, and the answers of file windows.

import "core:strings"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:sync"
import "base:runtime"
import sdl "vendor:sdl3"

wake :: proc() {
	e: sdl.Event
	e.type = .USER
	_ = sdl.PushEvent(&e)
}

say :: proc(s: string) {
	old := app.message
	app.message = strings.clone(s) // s may be the old one
	delete(old)
	app.message_till = sdl.GetTicks() + 6000
}

select :: proc(id: string) {
	if app.sel != id do app.button = ""
	app.sel = strings.clone(id)
}

// What is chosen outlives the project it came from, so its name moves into memory that stays.
@(private = "file")
hold :: proc() {
	keep :: proc(s: ^string, room: ^[64]u8) {
		if len(s) <= len(room) && raw_data(s^) != raw_data(room[:]) do s^ = string(room[:copy(room[:], s^)])
	}
	@(static) room: [5][64]u8
	keep(&app.button, &room[0])
	keep(&test.at.id, &room[1])
	keep(&app.picked.to.id, &room[2])
	keep(&flow.port.node, &room[3])
	keep(&flow.port.button, &room[4])
}

@(private = "file")
forget_steps :: proc(list: ^[dynamic]string) {
	for s in list do delete(s)
	clear(list)
}

// Call before every change, so that it can be undone.
remember :: proc() {
	append(&app.undo, project_text(&app.p))
	forget_steps(&app.redo)
	if len(app.undo) > 100 {
		delete(app.undo[0])
		ordered_remove(&app.undo, 0)
	}
	app.dirty = true
}

step_back :: proc(from, to: ^[dynamic]string) {
	if len(from) == 0 do return
	edit_end(false)
	append(to, project_text(&app.p))
	s := pop(from)
	hold()
	if p, ok := project_parse(s); ok {
		if len(p.titles) != len(app.p.titles) do flow.fitted = false // a whole flow came or went
		app.p = p
	}
	delete(s)
	app.dirty = true
	ui.again = true
}

open_project :: proc(path: string) {
	data, err := os.read_entire_file_from_path(path, context.allocator)
	if err != nil {
		say(fmt.tprintf("%s cannot be opened.", filepath.base(path)))
		return
	}
	defer delete(data)
	hold()
	p, ok := project_parse(string(data))
	if !ok {
		say(fmt.tprintf("%s is not a menu project.", filepath.base(path)))
		return
	}
	app.p, app.path, app.dirty = p, strings.clone(path), false
	forget_steps(&app.undo)
	forget_steps(&app.redo)
	select("")
	if len(p.pos) == 0 do arrange(&app.p)
	flow.fitted = false
}

save :: proc() -> bool {
	edit_end(true)
	if app.path == "" {
		ask_files(.Save)
		return false
	}
	if !project_save(&app.p, app.path) {
		say("Could not save here. Choose another folder.")
		return false
	}
	app.dirty = false
	say(fmt.tprintf("Saved %s", filepath.base(app.path)))
	return true
}

ask_files :: proc(what: Ask) {
	@(static) project := [1]sdl.DialogFileFilter{{"Menu projects", "menustudio;json"}}
	@(static) video := [1]sdl.DialogFileFilter{{"Videos", "mkv;mp4;m4v;mov;avi;webm;ts;m2ts;mpg;mpeg;vob;wmv;flv"}}
	@(static) part := [1]sdl.DialogFileFilter{{"Parts of this program", "vmspart"}}
	@(static) picture := [1]sdl.DialogFileFilter{{"Pictures", "png;jpg;jpeg;bmp"}}
	done :: proc "c" (data: rawptr, list: [^]cstring, _: i32) {
		context = runtime.default_context()
		if list == nil || list[0] == nil do return
		sync.lock(&app.files.lock)
		app.files.what = Ask(uintptr(data))
		for i := 0; list[i] != nil; i += 1 do append(&app.files.paths, strings.clone(string(list[i])))
		sync.unlock(&app.files.lock)
		wake()
	}
	tag := rawptr(uintptr(what))
	switch what {
	case .Open: sdl.ShowOpenFileDialog(done, tag, app.win, &project[0], 1, nil, false)
	case .Video: sdl.ShowOpenFileDialog(done, tag, app.win, &video[0], 1, nil, true)
	case .Picture: sdl.ShowOpenFileDialog(done, tag, app.win, &picture[0], 1, nil, false)
	case .Part: sdl.ShowOpenFileDialog(done, tag, app.win, &part[0], 1, nil, true)
	case .Save: sdl.ShowSaveFileDialog(done, tag, app.win, &project[0], 1, nil)
	}
}

// What arrived from file windows and from reading videos.
take_answers :: proc() {
	sync.lock(&app.files.lock)
	paths := app.files.paths[:]
	if len(paths) > 0 do edit_end(true)
	if len(paths) > 0 do switch app.files.what {
	case .Open: open_project(paths[0])
	case .Video: add_videos(paths)
	case .Part: install_parts(paths)
	case .Picture: if m := menu_by_id(&app.p, app.sel); m != nil {
			remember()
			m.bg_image, m.bg_video = strings.clone(paths[0]), "" // a moving background would hide it
		}
	case .Save:
		q := paths[0]
		if !strings.has_suffix(q, ".menustudio") && !strings.has_suffix(q, ".json") {
			q = strings.concatenate({q, ".menustudio"}, context.temp_allocator)
			if os.exists(q) { // the file window asked about another name
				say(fmt.tprintf("%s exists already. Choose it in the list, or type another name.", filepath.base(q)))
				break
			}
		}
		app.path = strings.clone(q)
		save()
	}
	for s in paths do delete(s)
	clear(&app.files.paths)
	sync.unlock(&app.files.lock)
	sync.lock(&inbox.lock)
	all_here := inbox.busy == 0 // videos added together wait for each other and come in order: part 1 first
	if all_here && len(inbox.titles) > 0 do edit_end(true) // the lists move, and a text being edited is in them
	if all_here do slice.stable_sort_by(inbox.titles[:], proc(a, b: Title) -> bool {return name_before(a.name, b.name)})
	if all_here do for t in inbox.titles {
		remember()
		if !flow_return(&app.p, t) do add_title(&app.p, t)
		arrange(&app.p)
		flow.fitted = false
	}
	for e in inbox.errors {
		say(e)
		delete(e)
	}
	if all_here do clear(&inbox.titles)
	clear(&inbox.errors)
	sync.unlock(&inbox.lock)
}

// Asks about unsaved changes. True if it is fine to go on.
may_leave :: proc() -> bool {
	edit_end(true)
	if !app.dirty || script.on do return true
	buttons := [3]sdl.MessageBoxButtonData{{{}, 0, "Cancel"}, {{}, 1, "Discard changes"}, {{.RETURNKEY_DEFAULT}, 2, "Save"}}
	box := sdl.MessageBoxData{window = app.win, title = "Save your project?", message = "Your latest changes are not saved yet.", numbuttons = 3, buttons = &buttons[0]}
	hit: i32
	if !sdl.ShowMessageBox(box, &hit) do return false
	return hit == 1 || (hit == 2 && save())
}

// Before a part is changed while the program runs: remembers the open project and puts unsaved work aside.
@(private = "file")
aside :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/", name}, context.temp_allocator)}
backup :: proc() {
	_ = os.remove(aside("unsaved.menustudio"))
	_ = os.write_entire_file(aside("reopen.txt"), app.path)
	if app.dirty do project_save(&app.p, aside("unsaved.menustudio"))
}
restore :: proc() {
	data, err := os.read_entire_file_from_path(aside("reopen.txt"), context.temp_allocator)
	if err != nil do return
	path := strings.clone(string(data))
	if os.exists(aside("unsaved.menustudio")) {
		open_project(aside("unsaved.menustudio"))
		app.path, app.dirty = path, true
	} else if path != "" do open_project(path)
	_ = os.remove(aside("unsaved.menustudio"))
	_ = os.remove(aside("reopen.txt"))
}

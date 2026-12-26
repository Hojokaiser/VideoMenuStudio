package vms

// The parts of this program: what is installed, adding new versions, and going back.

import "core:bytes"
import "core:compress/deflate"
import "core:crypto/hash"
import "core:encoding/hex"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"

PLATFORM :: "windows-x64" when ODIN_OS == .Windows else "linux-x64"
EXT :: ".dll" when ODIN_OS == .Windows else ".so"
LIMIT :: 64 << 20

// A .vmspart file: this as one line of JSON, then the library, compressed.
Part_File :: struct {id, name, version, platform, sha256: string, contract, size: int}
// One line of the list on the web.
Offer :: struct {id, name, version, platform, file, sha256, notes: string, contract, size: int}

@(private = "file")
state: struct {
	lock:          sync.Mutex,
	busy, checked: bool,
	offers:        []Offer, // newer than what is here
	files:         []string, // downloaded, ready to use
	message:       string,
	scroll:        f32,
}

@(private = "file")
safe :: proc(s, allowed: string) -> bool {
	for ch in s do if !strings.contains_rune(allowed, ch) do return false
	return len(s) > 0 && len(s) < 40
}
@(private = "file")
sum :: proc(data: []u8) -> string {
	d := hash.hash_bytes(.SHA256, data, context.temp_allocator)
	h, _ := hex.encode(d, context.temp_allocator)
	return string(h)
}
@(private = "file")
installed :: proc(id: string) -> string {
	for p in host.parts do if p.id == id do return p.version
	return ""
}
@(private = "file")
size_text :: proc(n: int) -> string {return fmt.tprintf("%d KB", (n + 1023) / 1024)}

// Checks a part file and puts its library into the user's folder.
@(private = "file")
unpack :: proc(path: string) -> (lib, problem: string) {
	BROKEN :: "This file is damaged, or is not a part of Video Menu Studio."
	data, err := os.read_entire_file_from_path(path, context.temp_allocator)
	if err != nil do return "", "This file cannot be read."
	at := bytes.index_byte(data, '\n')
	if at < 2 || at > 4000 do return "", BROKEN
	p: Part_File
	if json.unmarshal(data[:at], &p, allocator = context.temp_allocator) != nil do return "", BROKEN
	if !safe(p.id, "abcdefghijklmnopqrstuvwxyz-") || !safe(p.version, "0123456789.") || p.size <= 0 || p.size > LIMIT do return "", BROKEN
	if p.platform != PLATFORM do return "", fmt.aprintf("“%s” is for another system (%s).", p.name, p.platform)
	if p.contract != host.contract do return "", fmt.aprintf("“%s” %s belongs to another version of the program. Please get the full download.", p.name, p.version)
	if have := installed(p.id); have != "" && !newer(p.version, have) do return "", fmt.aprintf("“%s” %s is already as new or newer.", p.name, have)
	out: [dynamic]u8
	defer delete(out)
	if deflate.decompress_zlib(&out, data[at + 1:], p.size) != nil do return "", BROKEN
	if len(out) != p.size || sum(out[:]) != p.sha256 do return "", BROKEN
	lib = fmt.aprintf("%s/parts/%s-%s%s", host.data_dir, p.id, p.version, EXT)
	tmp := strings.concatenate({lib, ".tmp"}, context.temp_allocator)
	if os.write_entire_file(tmp, out[:]) != nil || os.rename(tmp, lib) != nil do return "", "The part could not be saved. Is the disk full?"
	return lib, ""
}

// Adds part files together and uses them at once.
install_parts :: proc(paths: []string) {
	libs := make([dynamic]string, context.temp_allocator)
	problem := ""
	for p in paths {
		lib, bad := unpack(p)
		if bad != "" {
			problem = bad
			break
		}
		append(&libs, lib)
	}
	if problem == "" {
		backup()
		problem = host.swap(libs[:])
	}
	if problem != "" {
		for l in libs do _ = os.remove(l)
		say(fmt.tprintf("%s Nothing was changed.", problem))
		return
	}
	say("The new part is in use now." if len(libs) == 1 else fmt.tprintf("%d new parts are in use now.", len(libs)))
	ui.again = true
}

// ---------------------------------------------------------------- updates from the web
@(private = "file")
address :: proc() -> string {
	if s, ok := os.lookup_env("VMS_UPDATES", context.temp_allocator); ok do return s
	data, _ := os.read_entire_file_from_path(strings.concatenate({host.app_dir, "/updates.txt"}, context.temp_allocator), context.temp_allocator)
	return strings.trim_space(string(data))
}
@(private = "file")
allowed :: proc(url: string) -> bool {
	return strings.has_prefix(url, "https://") || strings.has_prefix(url, "http://127.0.0.1:")
}
@(private = "file")
fetch :: proc(url, to: string) -> bool {
	st, _, _, err := os.process_exec({command = {"curl", "-sSfL", "--proto-redir", "=https", "--max-time", "60", "--max-filesize", "67108864", "-A", "part-update", "-o", to, "--", url}}, context.temp_allocator)
	return err == nil && st.exit_code == 0
}
@(private = "file")
finish :: proc(message: string, offers: []Offer = nil, files: []string = nil) {
	sync.lock(&state.lock)
	state.busy, state.message = false, strings.clone(message)
	if files == nil do state.offers = offers
	state.files = files
	sync.unlock(&state.lock)
	wake()
}
@(private = "file")
in_data :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/", name}, context.temp_allocator)}

check_updates :: proc() {
	if state.busy || !allowed(address()) do return
	state.busy, state.checked = true, true
	thread.create_and_start(proc() {
		defer free_all(context.temp_allocator)
		file := in_data("index.json")
		if !fetch(address(), file) {
			finish("The update list could not be read. Are you online?")
			return
		}
		data, _ := os.read_entire_file_from_path(file, context.temp_allocator)
		list: struct {parts: []Offer}
		if json.unmarshal(data, &list) != nil {
			finish("The update list is damaged.")
			return
		}
		out: [dynamic]Offer
		for o in list.parts {
			if o.platform != PLATFORM || o.contract != host.contract || !safe(o.version, "0123456789.") do continue
			if have := installed(o.id); have == "" || newer(o.version, have) do append(&out, o)
		}
		finish("Everything is up to date." if len(out) == 0 else "", out[:])
	}, self_cleanup = true)
}

update_all :: proc() {
	if state.busy || len(state.offers) == 0 do return
	state.busy = true
	thread.create_and_start(proc() {
		defer free_all(context.temp_allocator)
		url := address()
		base := url[:strings.last_index_byte(url, '/') + 1]
		files: [dynamic]string
		for o in state.offers {
			if !safe(strings.trim_suffix(o.file, ".vmspart"), "abcdefghijklmnopqrstuvwxyz0123456789-.") {
				finish("The update list is damaged.")
				return
			}
			to := strings.clone(in_data(o.file))
			ok := fetch(strings.concatenate({base, o.file}, context.temp_allocator), to)
			data, _ := os.read_entire_file_from_path(to, context.temp_allocator)
			if !ok || sum(data) != o.sha256 {
				_ = os.remove(to)
				finish(fmt.tprintf("The download of “%s” is incomplete or was changed. Nothing was installed.", o.name))
				return
			}
			append(&files, to)
		}
		finish("", files = files[:])
	}, self_cleanup = true)
}

// Takes what the background work has finished. Called once per frame.
components_poll :: proc() {
	sync.lock(&state.lock)
	message, files := state.message, state.files
	state.message, state.files = "", nil
	if files != nil do state.offers = nil
	sync.unlock(&state.lock)
	if message != "" do say(message)
	if files != nil {
		install_parts(files)
		for f in files do _ = os.remove(f)
	}
}

components_page :: proc(area: Rect) {
	box(area, BG)
	w := min(area.w - 40, 900)
	x, y := area.x + (area.w - w) / 2, area.y + 26
	text("Components", {x, y}, 22, FG, true)
	total: i64
	for p in host.parts do total += p.size
	text(fmt.tprintf("%d parts, %s in all. Each can be updated on its own, without a restart.", len(host.parts), size_text(int(total))), {x, y + 28}, 14, SOFT)
	if button("c.add", "Add part files…", {x + w - 150, y - 8, 150, 34}, tip = "Use .vmspart files you downloaded") do ask_files(.Part)
	online := allowed(address())
	if online {
		if !state.checked do check_updates()
		size := 0
		for o in state.offers do size += o.size
		if len(state.offers) > 0 {
			if button("c.get", fmt.tprintf("Update %d part%s, %s", len(state.offers), "" if len(state.offers) == 1 else "s", size_text(size)), {x + w - 380, y - 8, 222, 34}, true, !state.busy) do update_all()
		} else if button("c.check", "Working…" if state.busy else "Check for updates", {x + w - 318, y - 8, 160, 34}, enabled = !state.busy) do check_updates()
	}
	list := Rect{area.x, y + 54, area.w, area.h - 90}
	ROW_H :: 50
	if over(list) do state.scroll -= ui.wheel.y * 60
	state.scroll = clamp(state.scroll, 0, max(0, f32(len(host.parts)) * ROW_H + 20 - list.h))
	v := push_view(list, {0, 0}, 1)
	defer pop_view(v)
	for p, i in host.parts {
		r := Rect{x, list.y + 4 + f32(i) * ROW_H - state.scroll, w, ROW_H - 6}
		box(r, PANEL, 8)
		text(p.name, {r.x + 16, r.y + r.h / 2}, 15, FG, true, 190)
		text(p.notes if p.added && p.notes != "" else p.about, {r.x + 214, r.y + r.h / 2}, 13.5, SOFT, maxw = w - 214 - 300)
		text(p.version, {r.x + w - 250, r.y + r.h / 2}, 14, FG, align = .Right)
		text(size_text(int(p.size)), {r.x + w - 170, r.y + r.h / 2}, 13.5, SOFT, align = .Right)
		new := ""
		for o in state.offers do if o.id == p.id do new = o.version
		if new != "" do text(fmt.tprintf("%s available", new), {r.x + w - 16, r.y + r.h / 2}, 14, ACCENT, true, align = .Right)
		else if p.added {
			if button(fmt.tprintf("c.back.%s", p.id), "Go back", {r.x + w - 104, r.y + 7, 92, 30}, tip = "Use the version that came with the program") {
				backup()
				problem := host.go_back(p.id)
				say(problem if problem != "" else "The original part is in use again.")
				ui.again = true
				return // the list has changed
			}
		} else do text("Original", {r.x + w - 16, r.y + r.h / 2}, 13.5, SOFT, align = .Right)
	}
}

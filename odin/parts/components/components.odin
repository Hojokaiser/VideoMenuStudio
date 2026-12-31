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
import "core:time"
import sdl "vendor:sdl3"

PLATFORM :: "windows-x64" when ODIN_OS == .Windows else "linux-x64"
EXT :: ".dll" when ODIN_OS == .Windows else ".so"
LIMIT :: 64 << 20

// A .vmspart file: this as one line of JSON, then the library, compressed.
Part_File :: struct {id, name, version, platform, sha256: string, contract, size: int}
// One line of the list on the web.
Offer :: struct {id, name, version, platform, file, sha256, notes, kind, of, about: string, contract, size: int}

@(private = "file")
state: struct {
	lock:          sync.Mutex,
	busy, checked: bool,
	offers:        []Offer, // newer than what is here
	files:         []string, // downloaded, ready to use
	only:          string, // the one part to get, "" for all
	tool:          Offer, // a newer FFmpeg
	tool_busy:     bool,
	looked:        bool,
	unfolded:      bool, // the parts of the app itself are listed
	found:         bool, // the three below are fresh
	version, from, encoders: string,
	message:       string,
	scroll:        f32,
	quiet:         bool, // this look at the list was not asked for, so it says nothing
	started:       bool,
	full:          string, // a version of the whole program that brings what single parts cannot
	silent:        enum {Unknown, No, Yes}, // the user wants no daily look
}

// ---------------------------------------------------------------- the daily look
// At most once a day, when the program starts. It only gets the public list; nothing is sent along.
@(private = "file")
DAY :: 24 * time.Hour
@(private = "file")
daily :: proc() -> bool {
	if state.silent == .Unknown do state.silent = .Yes if os.exists(in_data("no-update-check.txt")) else .No
	return state.silent == .No
}
@(private = "file")
set_daily :: proc(on: bool) {
	if on do _ = os.remove(in_data("no-update-check.txt"))
	else if os.write_entire_file(in_data("no-update-check.txt"), "") != nil {
		say("This choice could not be saved. Is the disk full?")
		return
	}
	state.silent = .No if on else .Yes
}
// Where the whole program can be downloaded: beside the update list on GitHub.
@(private = "file")
full_page :: proc() -> string {
	url := address()
	at := strings.index(url, "/releases/download/")
	return strings.concatenate({url[:at], "/releases/latest"}, context.temp_allocator) if at > 0 && strings.has_prefix(url, "https://") else ""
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
	if old, e := os.read_entire_file_from_path(lib, context.temp_allocator); e == nil && sum(old) == p.sha256 do return lib, "" // Windows cannot replace one that was in use
	tmp := strings.concatenate({lib, ".tmp"}, context.temp_allocator)
	if os.write_entire_file(tmp, out[:]) != nil || os.rename(tmp, lib) != nil do return "", "The part could not be saved. Is the disk full?"
	return lib, ""
}

// Adds part files together and uses them at once.
install_parts :: proc(paths: []string) {
	if export_busy() || dvd_busy() {
		say("Parts can be added when the export or disc copy is finished.")
		return
	}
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
fetch :: proc(url, to: string, seconds := "60", most := "67108864") -> bool {
	_, code := run_text({"curl", "-sSfL", "--proto-redir", "=https", "--max-time", seconds, "--max-filesize", most, "-A", "part-update", "-o", to, "--", url})
	return code == 0
}
@(private = "file")
finish :: proc(message: string, offers: []Offer = nil, files: []string = nil, keep := false) {
	sync.lock(&state.lock)
	state.busy, state.message = false, strings.clone(message)
	if files == nil && !keep do state.offers = offers
	state.files = files
	sync.unlock(&state.lock)
	wake()
}
@(private = "file")
in_data :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/", name}, context.temp_allocator)}

check_updates :: proc() {look(false)}

@(private = "file")
look :: proc(quiet: bool) {
	if state.busy || !allowed(address()) do return
	state.busy, state.checked, state.quiet = true, true, quiet
	thread.create_and_start(proc() {
		defer free_all(context.temp_allocator)
		file := in_data("index.json")
		read, _ := os.last_write_time_by_name(file)
		fresh := state.quiet && time.since(read) >= 0 && time.since(read) < DAY // today's list is here already
		if !fresh && !fetch(address(), file) {
			finish("" if state.quiet else "The update list could not be read. Are you online?")
			return
		}
		data, _ := os.read_entire_file_from_path(file, context.temp_allocator)
		list: struct {parts, tools: []Offer, app: struct {version: string}}
		if json.unmarshal(data, &list) != nil {
			_ = os.remove(file)
			finish("" if state.quiet else "The update list is damaged.")
			return
		}
		mine, _ := os.read_entire_file_from_path(strings.concatenate({host.app_dir, "/VERSION"}, context.temp_allocator), context.temp_allocator)
		own := strings.trim_space(string(mine))
		full := strings.clone(list.app.version) if safe(own, "0123456789.") && safe(list.app.version, "0123456789.") && newer(list.app.version, own) && full_page() != "" else ""
		out: [dynamic]Offer
		for o in list.parts {
			if o.platform != PLATFORM || o.contract != host.contract || !safe(o.version, "0123456789.") do continue
			if have := installed(o.id); have == "" || newer(o.version, have) do append(&out, o)
		}
		tool: Offer
		for o in list.tools do if o.id == "ffmpeg" && o.platform == PLATFORM && safe(o.version, "0123456789.") && own_ffmpeg() && newer(o.version, registry.ffmpeg) do tool = o
		sync.lock(&state.lock)
		state.tool, state.full = tool, full
		sync.unlock(&state.lock)
		finish("Everything is up to date." if len(out) == 0 && tool.id == "" && full == "" && !state.quiet else "", out[:])
	}, self_cleanup = true)
}

update_all :: proc() {update("")}

// Gets one part, or all of them. A new part may need others: then nothing changes and the message says so.
@(private = "file")
update :: proc(only: string) {
	if state.busy || len(state.offers) == 0 do return
	state.busy = true
	delete(state.only)
	state.only = strings.clone(only)
	thread.create_and_start(proc() {
		defer free_all(context.temp_allocator)
		url := address()
		base := url[:strings.last_index_byte(url, '/') + 1]
		files: [dynamic]string
		for o in state.offers {
			if state.only != "" && !together(o, state.only) do continue
			if !safe(strings.trim_suffix(o.file, ".vmspart"), "abcdefghijklmnopqrstuvwxyz0123456789-.") {
				finish("The update list is damaged.", keep = true)
				return
			}
			to := strings.clone(in_data(o.file))
			ok := fetch(strings.concatenate({base, o.file}, context.temp_allocator), to)
			data, _ := os.read_entire_file_from_path(to, context.temp_allocator)
			if !ok || sum(data) != o.sha256 {
				_ = os.remove(to)
				finish(fmt.tprintf("The download of “%s” is incomplete or was changed. Nothing was installed.", o.name), keep = true)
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
	if state.found {
		state.found = false
		registry.ffmpeg, registry.ffmpeg_from, registry.encoders = state.version, state.from, state.encoders
		ui.again = true
	}
	registry.news = len(state.offers) + int(state.tool.version != "") + int(state.full != "")
	sync.unlock(&state.lock)
	if !state.started && registry.ffmpeg != "" { // its version is needed to compare
		state.started = true
		_, test := os.lookup_env("VMS_UPDATES", context.temp_allocator)
		if (!script.on || test) && daily() do look(true)
	}
	if !state.looked {
		state.looked = true
		use_ffmpeg()
		look_at_ffmpeg()
	}
	if message != "" do say(message)
	if files != nil {
		install_parts(files)
		for f in files do _ = os.remove(f)
		sync.lock(&state.lock)
		left := make([dynamic]Offer)
		for o in state.offers do if installed(o.id) != o.version do append(&left, o) // what could not be added stays on offer
		state.offers = left[:]
		sync.unlock(&state.lock)
	}
}

// Python and its pictures library come with the packages; a program from the source folder uses the system's.
python_program :: proc() -> string {
	for name in ([3]string{"tools/bin/python.exe", "tools/bin/python3.14", "tools/bin/python3"}) {
		p := strings.concatenate({host.app_dir, "/", name}, context.temp_allocator)
		if os.exists(p) do return p
	}
	return "python3"
}

// ---------------------------------------------------------------- what formats need
component_version :: proc(id: string) -> string {return installed(id)}

// What is missing or too old for a format, as a sentence, or "".
components_missing :: proc(needs: map[string]string, encoders: []string) -> string {
	for id, least in needs {
		if id == "ffmpeg" {
			if registry.ffmpeg == "" do continue // still being looked up
			if registry.ffmpeg == "none" do return "FFmpeg was not found. Install it, or use a packaged version of this program."
			if newer(least, registry.ffmpeg) do return fmt.tprintf("This format needs FFmpeg %s or newer; here is %s.", least, registry.ffmpeg)
			continue
		}
		have := installed(id)
		if have != "" && !newer(least, have) do continue
		name := id
		for p in host.parts do if p.id == id do name = p.name
		for o in state.offers do if o.id == id do name = o.name
		return fmt.tprintf("This format needs the component “%s” %s or newer.", name, least)
	}
	if registry.encoders != "" do for e in encoders do if !strings.contains(registry.encoders, fmt.tprintf(" %s ", e)) do return fmt.tprintf("The FFmpeg on this PC cannot write %s, which this format needs.", e)
	return ""
}

// A format and the components inside it go together.
@(private = "file")
together :: proc(o: Offer, id: string) -> bool {return o.id == id || o.of == id}

// ---------------------------------------------------------------- FFmpeg, the one component that is a program of its own
@(private = "file")
SEP :: ";" when ODIN_OS == .Windows else ":"
@(private = "file")
FFMPEG :: "ffmpeg.exe" when ODIN_OS == .Windows else "ffmpeg"

// An updated FFmpeg lives in tools/ffmpeg-<version> in the user's folder; tools/use.txt names the one in use.
@(private = "file")
use_ffmpeg :: proc() {
	if registry.path == "" do registry.path = os.get_env("PATH", context.allocator)
	path := registry.path
	name, _ := os.read_entire_file_from_path(in_data("tools/use.txt"), context.temp_allocator)
	if safe(string(name), "fmpeg0123456789.-") {
		bin := in_data(fmt.tprintf("tools/%s/bin", string(name)))
		if os.exists(fmt.tprintf("%s/%s", bin, FFMPEG)) do path = strings.concatenate({bin, SEP, path}, context.temp_allocator)
	}
	_ = os.set_env("PATH", path)
}

@(private = "file")
number_of :: proc(s: string) -> string { // "n8.0.1-3ubuntu2" is 8.0.1
	t := strings.trim_prefix(s, "n")
	for ch, i in t do if (ch < '0' || ch > '9') && ch != '.' do return strings.trim_right(t[:i], ".")
	return t
}

// Asks FFmpeg for its version and what it can write.
@(private = "file")
ask_ffmpeg :: proc(program: string) -> (version, encoders: string, ok: bool) {
	out, code := run_text({program, "-hide_banner", "-version"})
	words := strings.fields(out, context.temp_allocator)
	if code != 0 || len(words) < 3 do return
	list, bad := run_text({program, "-hide_banner", "-encoders"})
	if bad != 0 do return
	version = number_of(words[2])
	return "999" if version == "" else version, list, true // a version without a number is a daily build
}

@(private = "file")
look_at_ffmpeg :: proc() {
	thread.create_and_start(proc() {
		defer free_all(context.temp_allocator)
		version, encoders, ok := ask_ffmpeg("ffmpeg")
		from := "system"
		for dir in strings.split(os.get_env("PATH", context.temp_allocator), SEP, context.temp_allocator) do if os.exists(fmt.tprintf("%s/%s", dir, FFMPEG)) {
			if strings.has_prefix(dir, in_data("tools")) do from = "updated"
			else if strings.has_prefix(dir, host.app_dir) do from = "app"
			break
		}
		if os.exists("/.flatpak-info") do from = "flatpak"
		sync.lock(&state.lock)
		state.version, state.from, state.encoders, state.found = strings.clone(version if ok else "none"), strings.clone(from), strings.clone(encoders), true
		sync.unlock(&state.lock)
		wake()
	}, self_cleanup = true)
}
@(private = "file")
own_ffmpeg :: proc() -> bool {return registry.ffmpeg_from == "app" || registry.ffmpeg_from == "updated"} // else the system updates it

@(private = "file")
UNPACK :: `import os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
z.extractall(sys.argv[2])
for n in os.listdir(os.path.join(sys.argv[2], "bin")):
    os.chmod(os.path.join(sys.argv[2], "bin", n), 0o755)
`

@(private = "file")
update_ffmpeg :: proc() {
	if state.busy || state.tool.id == "" do return
	state.busy, state.tool_busy = true, true
	thread.create_and_start(proc() {
		defer free_all(context.temp_allocator)
		problem := get_ffmpeg()
		sync.lock(&state.lock)
		state.busy, state.tool_busy = false, false
		state.message = strings.clone(fmt.tprintf("%s The FFmpeg you had stays in use.", problem) if problem != "" else "The new FFmpeg is in use now.")
		if problem == "" do state.tool, state.looked = {}, false // look again
		sync.unlock(&state.lock)
		wake()
	}, self_cleanup = true)
}
@(private = "file")
get_ffmpeg :: proc() -> (problem: string) {
	o := state.tool
	if !safe(strings.trim_suffix(o.file, ".zip"), "abcdefghijklmnopqrstuvwxyz0123456789-.") || o.size <= 0 || o.size > 400 << 20 do return "The update list is damaged."
	url := address()
	_ = os.make_directory_all(in_data("tools"))
	name := fmt.tprintf("ffmpeg-%s", o.version)
	zip, dir := in_data("tools/download.zip"), in_data(fmt.tprintf("tools/%s", name))
	defer os.remove(zip)
	if !fetch(strings.concatenate({url[:strings.last_index_byte(url, '/') + 1], o.file}, context.temp_allocator), zip, "3600", fmt.tprint(o.size)) do return "FFmpeg could not be downloaded."
	data, err := os.read_entire_file_from_path(zip, context.allocator)
	defer delete(data)
	if err != nil || sum(data) != o.sha256 do return "The download of FFmpeg is incomplete or was changed."
	if _, code := run_text({python_program(), "-I", "-B", "-X", "utf8", "-c", UNPACK, zip, dir}); code != 0 do return "FFmpeg could not be unpacked. Is the disk full?"
	version, encoders, ok := ask_ffmpeg(fmt.tprintf("%s/bin/%s", dir, FFMPEG))
	if !ok || version == "" do return "The new FFmpeg does not run on this PC."
	for e in ([4]string{" libx264 ", " aac ", " mpeg2video ", " ac3 "}) do if !strings.contains(encoders, e) do return "The new FFmpeg lacks something this program needs."
	if os.write_entire_file(in_data("tools/use.txt"), name) != nil do return "FFmpeg could not be saved. Is the disk full?"
	if old, e := os.read_all_directory_by_path(in_data("tools"), context.temp_allocator); e == nil do for f in old { // earlier updates are not needed any more
		if strings.has_prefix(f.name, "ffmpeg-") && f.name != name do _ = os.remove_all(f.fullpath)
	}
	return ""
}
@(private = "file")
ffmpeg_back :: proc() {
	_ = os.remove(in_data("tools/use.txt"))
	state.looked = false
	say("The original FFmpeg is in use again.")
}

// ---------------------------------------------------------------- the page
@(private = "file")
Row :: struct {
	kind:              enum {Part, Head, Tool, Offer, Fold},
	id, name, about, version, right: string,
	size:              int,
	deep:              f32, // how far it is moved in: components inside a format
	added:             bool,
}

@(private = "file")
row_of :: proc(p: Loaded, deep: f32) -> Row {
	return {.Part, p.id, p.name, p.notes if p.added && p.notes != "" else p.about, p.version, "", int(p.size), deep, p.added}
}

// Core with FFmpeg first, then each format with the components it names.
@(private = "file")
rows_of :: proc() -> []Row {
	Format :: struct {order: int, components: []string}
	rows := make([dynamic]Row, context.temp_allocator)
	inside_format := make(map[string]bool, context.temp_allocator)
	formats := make([dynamic]struct {id: string, using f: Format}, context.temp_allocator)
	for c in registry.list do if c.kind == "format" && installed(c.id) == c.version {
		f: Format
		if json.unmarshal(transmute([]u8)c.json, &f, allocator = context.temp_allocator) != nil do continue
		inside_format[c.id] = true
		for m in f.components do inside_format[m] = true
		at := 0
		for at < len(formats) && formats[at].order <= f.order do at += 1
		inject_at(&formats, at, struct {id: string, using f: Format}{c.id, f})
	}
	offers_in :: proc(rows: ^[dynamic]Row, of: string, deep: f32) { // new ones that are not here yet
		for o in state.offers do if installed(o.id) == "" && o.of == of do append(rows, Row{.Offer, o.id, o.name, o.about, o.version, "", o.size, deep, false})
	}
	append(&rows, Row{kind = .Head, name = "Core", right = "Always needed, and shared by all formats"})
	from := "Looking…"
	switch registry.ffmpeg_from {
	case "app": from = "Reads and makes all video. Came with the app"
	case "updated": from = "Reads and makes all video. Updated"
	case "flatpak": from = "Reads and makes all video. Your system updates it, with the GNOME runtime"
	case "system": from = "Reads and makes all video. Your system updates it"
	}
	append(&rows, Row{.Tool, "ffmpeg", "FFmpeg", from, "not found" if registry.ffmpeg == "none" else registry.ffmpeg, "", 0, 0, registry.ffmpeg_from == "updated"})
	for p in host.parts do if p.id == "menu-video" do append(&rows, row_of(p, 0))
	own := make([dynamic]Row, context.temp_allocator)
	size, news := 0, 0
	for p in host.parts do if p.id != "menu-video" && !inside_format[p.id] {
		append(&own, row_of(p, 26))
		size += int(p.size)
		if p.added do news += 1
		else do for o in state.offers do if o.id == p.id do news += 1
	}
	about := fmt.tprintf("Window, Flow, Menu design and more: %d parts", len(own))
	if news > 0 do about = fmt.tprintf("%d parts, %d of them new or updated", len(own), news)
	append(&rows, Row{.Fold, "", "The app itself", about, "", "", size, 0, false})
	if state.unfolded do append(&rows, ..own[:])
	for o in state.offers do if installed(o.id) == "" && o.of == "" && o.kind != "format" do append(&rows, Row{.Offer, o.id, o.name, o.about, o.version, "", o.size, 0, false})
	append(&rows, Row{kind = .Head, name = "Formats", right = "What you can export, each with its own components"})
	for f in formats {
		for p in host.parts do if p.id == f.id do append(&rows, row_of(p, 0))
		for m in f.components do for p in host.parts do if p.id == m do append(&rows, row_of(p, 26))
		offers_in(&rows, f.id, 26)
	}
	for o in state.offers do if o.kind == "format" && installed(o.id) == "" {
		append(&rows, Row{.Offer, o.id, o.name, o.about, o.version, "", o.size, 0, false})
	}
	return rows[:]
}

components_page :: proc(area: Rect) {
	box(area, BG)
	w := min(area.w - 40, 900)
	x, y := area.x + (area.w - w) / 2, area.y + 26
	text("Components", {x, y}, 22, FG, true)
	total: i64
	for p in host.parts do total += p.size
	text(fmt.tprintf("FFmpeg and %d parts, %s. Each is updated on its own, without a restart.", len(host.parts), size_text(int(total))), {x, y + 28}, 14, SOFT)
	if button("c.add", "Add part files…", {x + w - 150, y - 8, 150, 34}, tip = "Use .vmspart files you downloaded") do ask_files(.Part)
	if allowed(address()) {
		text("Looks for updates once a day. It only reads the public list on GitHub.", {x, y + 56}, 14, SOFT)
		if button("c.daily", "On" if daily() else "Off", {x + w - 60, y + 41, 60, 30}, daily(), tip = "The daily look for updates") do set_daily(!daily())
		if state.full != "" && full_page() != "" {
			if button("c.full", fmt.tprintf("New full version %s…", state.full), {x + w - 330, y + 41, 262, 30}, tip = "Opens the download page. It also brings what single parts cannot") {
				if !sdl.OpenURL(strings.clone_to_cstring(full_page(), context.temp_allocator)) do say(fmt.tprintf("Could not open the browser. The page is %s", full_page()))
			}
		}
		size := 0
		for o in state.offers do size += o.size
		if len(state.offers) > 0 {
			if button("c.get", fmt.tprintf("Update %d part%s, %s", len(state.offers), "" if len(state.offers) == 1 else "s", size_text(size)), {x + w - 380, y - 8, 222, 34}, true, !state.busy && !export_busy() && !dvd_busy()) do update_all()
		} else if button("c.check", "Working…" if state.busy else "Check for updates", {x + w - 318, y - 8, 160, 34}, enabled = !state.busy) do check_updates()
	}
	rows := rows_of()
	ROW_H :: 46
	HEAD_H :: 48
	tall: f32 = 20
	for r in rows do tall += HEAD_H if r.kind == .Head else ROW_H
	top: f32 = 80 if allowed(address()) else 48
	list := Rect{area.x, y + top, area.w, area.h - 30 - top}
	if over(list) do state.scroll -= ui.wheel.y * 60
	state.scroll = clamp(state.scroll, 0, max(0, tall - list.h))
	v := push_view(list, {0, 0}, 1)
	defer pop_view(v)
	at := list.y + 4 - state.scroll
	for row in rows {
		if row.kind == .Head {
			text(row.name, {x, at + 28}, 17, FG, true)
			text(row.right, {x + w, at + 28}, 13, SOFT, align = .Right)
			at += HEAD_H
			continue
		}
		r := Rect{x + row.deep, at, w - row.deep, ROW_H - 6}
		at += ROW_H
		if r.y > list.y + list.h || r.y + r.h < list.y do continue
		mid, end := r.y + r.h / 2, x + w
		box(r, PANEL, 8)
		if row.deep > 0 do line({x + 10, r.y - 6}, {x + 10, mid}, LINE)
		if row.deep > 0 do line({x + 10, mid}, {r.x, mid}, LINE)
		text(row.name, {r.x + 16, mid}, 15, SOFT if row.kind == .Offer else FG, true, 200)
		text(row.about, {x + 240, mid}, 13.5, SOFT, maxw = w - 240 - 310)
		text(row.version, {end - 225, mid}, 14, FG, align = .Right)
		if row.size > 0 do text(size_text(row.size), {end - 150, mid}, 13.5, SOFT, align = .Right)
		if row.kind == .Fold {
			if button("c.fold", "Hide parts" if state.unfolded else "Show parts", {end - 138, r.y + 5, 130, 30}) {
				state.unfolded = !state.unfolded
				ui.again = true
			}
			continue
		}
		new := ""
		if row.kind == .Tool do new = state.tool.version
		else do for o in state.offers do if o.id == row.id do new = o.version
		b := Rect{end - 138, r.y + 5, 130, 30}
		if new != "" {
			label := fmt.tprintf("Get %s", new)
			if row.kind == .Tool do label = "Downloading…" if state.tool_busy else fmt.tprintf("%s · %d MB", new, (state.tool.size + (1 << 20) - 1) >> 20)
			if button(fmt.tprintf("c.one.%s", row.id), label, b, true, !state.busy && !export_busy() && !dvd_busy(), tip = "Downloads and uses only this one") {
				if row.kind == .Tool do update_ffmpeg()
				else do update(row.id)
			}
		} else if row.kind == .Part && row.added && !os.exists(fmt.tprintf("%s/parts/%s%s", host.app_dir, row.id, EXT)) {
			text("New", {end - 16, mid}, 13.5, SOFT, align = .Right) // came as an update, so there is nothing to go back to
		} else if row.added {
			if button(fmt.tprintf("c.back.%s", row.id), "Go back", b, enabled = !state.busy && !export_busy() && !dvd_busy(), tip = "Use the version that came with the program") {
				if row.kind == .Tool do ffmpeg_back()
				else {
					backup()
					problem := host.go_back(row.id)
					say(problem if problem != "" else "The original part is in use again.")
				}
				ui.again = true
				return // the list has changed
			}
		} else do text("Original" if row.kind == .Part || registry.ffmpeg_from == "app" else "", {end - 16, mid}, 13.5, SOFT, align = .Right)
	}
}

package vms

// The starter: finds the parts, checks that they fit together, and runs them. New versions of single
// parts live in the user's data folder. When a new part stops the program, the one before it is used again.

import "core:dynlib"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

EXT :: ".dll" when ODIN_OS == .Windows else ".so"

Lib :: struct {info: ^Part_Info, path: string, size: i64, added: bool}

host: ^Host
built_in, in_use: map[string]Lib
tried_since: time.Tick

in_data :: proc(name: string) -> string {return strings.concatenate({host.data_dir, "/", name}, context.temp_allocator)}
key_of :: proc(l: Lib) -> string {return fmt.tprintf("%s-%s", l.info.id, l.info.version)}

lines_of :: proc(name: string) -> []string {
	data, err := os.read_entire_file_from_path(in_data(name), context.allocator)
	if err != nil do return nil
	return strings.split_lines(strings.trim_space(string(data)))
}
write_lines :: proc(name: string, lines: []string) {
	if len(lines) == 0 do _ = os.remove(in_data(name))
	else do _ = os.write_entire_file(in_data(name), strings.join(lines, "\n", context.temp_allocator))
}
has :: proc(lines: []string, s: string) -> bool {
	for l in lines do if l == s do return true
	return false
}
mark :: proc(name, s: string, on: bool) { // adds or removes a line
	out := make([dynamic]string, context.temp_allocator)
	for l in lines_of(name) do if l != s && l != "" do append(&out, l)
	if on do append(&out, s)
	write_lines(name, out[:])
}

read_lib :: proc(path: string, added: bool) -> (l: Lib, ok: bool) {
	lib := dynlib.load_library(path) or_return
	s := dynlib.symbol_address(lib, "vms_part") or_return
	l = {(proc "c" () -> ^Part_Info)(s)(), strings.clone(path), 0, added}
	if st, err := os.stat(path, context.temp_allocator); err == nil do l.size = st.size
	return l, l.info != nil // never closed: its texts and functions may still be in use
}

// The first part that misses something the others do not give, or "".
unmet :: proc(set: map[string]Lib) -> string {
	given := make([]bool, FUNCTIONS, context.temp_allocator)
	for _, l in set do for f in l.info.gives do given[f] = true
	for id, l in set do for f in l.info.needs do if !given[f] do return id
	return ""
}
copy_of :: proc(set: map[string]Lib) -> (out: map[string]Lib) {
	for k, v in set do out[k] = v
	return
}

use :: proc(set: map[string]Lib, only_new: bool) {
	for id, l in set do if !only_new || in_use[id].info != l.info do l.info.start(host)
	in_use = set
	clear(&host.parts)
	order := [?]string{"flow", "design", "test", "panel", "look", "maker", "project", "reading", "files", "controls", "drawing", "window", "components"}
	for known in ([2]bool{true, false}) do for id in (order[:] if known else ids(set)) {
		if !known && has(order[:], id) do continue
		if l, ok := set[id]; ok do append(&host.parts, Loaded{id, l.info.name, l.info.version, l.info.about, l.info.notes, l.path, l.size, l.added})
	}
	// parts that have not yet run for a while
	good := lines_of("good.txt")
	trying := make([dynamic]string, context.temp_allocator)
	append(&trying, fmt.tprint(os.get_pid()))
	for _, l in set do if l.added && !has(good, key_of(l)) do append(&trying, key_of(l))
	host.unproven = len(trying) > 1
	write_lines("trying.txt", trying[:] if host.unproven else nil)
	tried_since = time.tick_now()
}
ids :: proc(set: map[string]Lib) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	for id in set do append(&out, id)
	return out[:]
}

proven :: proc() {
	if !host.unproven do return
	if l := lines_of("trying.txt"); len(l) > 1 do for s in l[1:] do mark("good.txt", s, true)
	write_lines("trying.txt", nil)
	host.unproven = false
}

swap :: proc(paths: []string) -> string {
	set := copy_of(in_use)
	for p in paths {
		l, ok := read_lib(p, true)
		if !ok do return "This part cannot be used on this computer."
		if l.info.contract != host.contract do return fmt.aprintf("“%s” %s belongs to a newer program. Please get the full new version.", l.info.name, l.info.version)
		set[l.info.id] = l
	}
	if bad := unmet(set); bad != "" do return fmt.aprintf("“%s” %s needs newer versions of other parts. Add them together.", set[bad].info.name, set[bad].info.version)
	for _, l in set do if l.added do mark("off.txt", key_of(l), false)
	use(set, true)
	return ""
}
go_back :: proc(id: string) -> string {
	if id not_in built_in || !in_use[id].added do return "This part is already the original one."
	set := copy_of(in_use)
	old := set[id]
	set[id] = built_in[id]
	if bad := unmet(set); bad != "" do return fmt.aprintf("“%s” still needs the new version. Go back with that one first.", set[bad].info.name)
	mark("off.txt", key_of(old), true)
	use(set, true)
	return ""
}

find_parts :: proc() -> bool {
	list, err := os.read_all_directory_by_path(strings.concatenate({host.app_dir, "/parts"}, context.temp_allocator), context.allocator)
	if err != nil do return false
	for f in list do if strings.has_suffix(f.name, EXT) {
		l := read_lib(f.fullpath, false) or_continue
		built_in[l.info.id] = l
		host.contract = l.info.contract
	}
	// a new part that ended the last run is not used again
	if tried := lines_of("trying.txt"); len(tried) > 1 && !alive(tried[0]) {
		for s in tried[1:] do mark("off.txt", s, true)
		host.crashed = true
		host.problem = fmt.aprintf("The update %s stopped the program, so the version before it is in use again.", strings.join(tried[1:], ", "))
		write_lines("trying.txt", nil)
	}
	set := copy_of(built_in)
	off := lines_of("off.txt")
	added, _ := os.read_all_directory_by_path(in_data("parts"), context.allocator)
	split :: proc(file: string) -> (id, version: string) {
		s := strings.trim_suffix(file, EXT)
		i := strings.last_index_byte(s, '-')
		return (s[:i] if i > 0 else s), (s[i + 1:] if i > 0 else "")
	}
	for &f in added do if strings.has_suffix(f.name, EXT) { // old downloads go: older than the program's own, or two newer ones are here
		id, version := split(f.name)
		later := 0
		for g in added do if strings.has_suffix(g.name, EXT) {
			if other, v := split(g.name); other == id && newer(v, version) do later += 1
		}
		if own, ok := built_in[id]; later > 1 || (ok && !newer(version, own.info.version)) {
			_ = os.remove(f.fullpath)
			f.name = ""
		}
	}
	for f in added do if strings.has_suffix(f.name, EXT) && !has(off, strings.trim_suffix(f.name, EXT)) {
		l, ok := read_lib(f.fullpath, true)
		if !ok || l.info.contract != host.contract || key_of(l) != strings.trim_suffix(f.name, EXT) do continue
		if old, there := set[l.info.id]; !there || newer(l.info.version, old.info.version) do set[l.info.id] = l
	}
	for bad := unmet(set); bad != ""; bad = unmet(set) {
		if !set[bad].added {
			set = copy_of(built_in)
			break
		}
		if b, ok := built_in[bad]; ok do set[bad] = b
		else do delete_key(&set, bad)
	}
	if unmet(set) != "" do return false
	use(set, false)
	return true
}
alive :: proc(pid: string) -> bool {
	when ODIN_OS == .Linux do return pid != fmt.tprint(os.get_pid()) && os.exists(fmt.tprintf("/proc/%s", pid))
	else do return false
}

myself :: proc() -> string {
	s, err := os.get_executable_path(context.allocator)
	return s if err == nil else os.args[0]
}

// The program runs in a second process, so that it can come back when a new part breaks it.
watch :: proc() -> int {
	for _ in 0 ..< 5 {
		cmd := make([dynamic]string)
		append(&cmd, myself() if ODIN_OS == .Windows else "/proc/self/exe", "--parts-run")
		append(&cmd, ..os.args[1:])
		p, err := os.process_start({command = cmd[:], stdin = os.stdin, stdout = os.stdout, stderr = os.stderr})
		if err != nil do break
		st, _ := os.process_wait(p)
		if st.exit_code == 0 || len(lines_of("trying.txt")) < 2 do return st.exit_code
	}
	return 1
}

main :: proc() {
	host = new(Host)
	host.swap, host.go_back = swap, go_back
	for &b in host.blocks do b = raw_data(make([]u8, BLOCK_SIZE))
	host.app_dir, _ = os.get_executable_directory(context.allocator)
	if own, _ := filepath.join({host.app_dir, "tools", "bin"}, context.allocator); os.exists(own) do _ = os.set_env("PATH", strings.concatenate({own, ";" if ODIN_OS == .Windows else ":", os.get_env("PATH", context.allocator)}))
	base, _ := os.user_data_dir(context.allocator)
	host.data_dir, _ = filepath.join({base, "video-menu-studio", "odin"}, context.allocator)
	if own := os.get_env("VIDEO_MENU_STUDIO_DATA", context.allocator); own != "" do host.data_dir = own // the portable app keeps it beside itself
	_ = os.make_directory_all(in_data("parts"))
	if len(os.args) < 2 || os.args[1] != "--parts-run" do os.exit(watch())
	host.args = os.args[2:]
	end_with_watcher()
	if !find_parts() {
		fmt.eprintln("Parts of the program are missing. Please download it again.")
		os.exit(1)
	}
	if !(proc(h: ^Host) -> bool)(host.fns[0])(host) do os.exit(1)
	for (proc() -> bool)(host.fns[1])() do if host.unproven && time.tick_since(tried_since) > 10 * time.Second do proven()
	code := (proc() -> int)(host.fns[2])()
	proven()
	os.exit(code)
}

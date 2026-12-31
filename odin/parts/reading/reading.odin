package vms

// Reading videos with FFmpeg, in the background.

import "core:strings"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:hash"
import "core:path/filepath"
import "core:strconv"
import "core:sync"
import "core:thread"
import "core:time"
import "core:unicode/utf8"
import sdl "vendor:sdl3"

@(private = "file")
turn: sync.Mutex // one video at a time: each needs several FFmpegs

add_videos :: proc(paths: []string) {
	job :: proc(data: rawptr) {
		paths := (^[]string)(data)
		for path in paths {
			sync.lock(&turn)
			t, err := read_title(path)
			sync.unlock(&turn)
			sync.lock(&inbox.lock)
			if err == "" do append(&inbox.titles, t)
			else do append(&inbox.errors, err)
			inbox.busy -= 1
			sync.unlock(&inbox.lock)
			wake()
			free_all(context.temp_allocator)
			delete(path)
		}
		delete(paths^)
		free(data)
	}
	list := new([]string)
	list^ = make([]string, len(paths))
	for p, i in paths do list[i] = strings.clone(p)
	sync.lock(&inbox.lock)
	inbox.busy += len(paths)
	sync.unlock(&inbox.lock)
	thread.create_and_start_with_data(list, job, self_cleanup = true)
}

@(private = "file")
seconds :: proc(v: json.Value) -> int { // "12.5" -> 12500
	s, _ := v.(json.String)
	f, _ := strconv.parse_f64(string(s))
	return int(f * 1000)
}

read_title :: proc(path: string) -> (t: Title, problem: string) {
	name := filepath.base(path)
	if !utf8.valid_string(path) do return {}, strings.clone("The name of this file or its folder has damaged letters. Please rename it first.")
	out, code := run_text({"ffprobe", "-v", "error", "-show_format", "-show_chapters", "-show_streams", "-of", "json", path})
	if code == -1 do return {}, strings.clone("FFmpeg was not found. Install it, or start the packaged version.")
	v, perr := json.parse(transmute([]u8)out, .JSON, true, context.temp_allocator)
	o, is := v.(json.Object)
	if code != 0 || perr != nil || !is do return {}, fmt.aprintf("%s cannot be read.", name)
	t = {id = new_id(), path = strings.clone(path), name = strings.clone(strings.trim_suffix(name, filepath.ext(name)))}
	streams, _ := o["streams"].(json.Array)
	for sv in streams {
		s := sv.(json.Object) or_continue
		if k, _ := s["codec_type"].(json.String); k != "video" do continue
		d, _ := s["disposition"].(json.Object)
		if n, _ := d["attached_pic"].(json.Integer); n == 1 do continue
		t.size = fmt.aprintf("%v×%v", s["width"], s["height"])
		break
	}
	if t.size == "" do return {}, fmt.aprintf("%s has no video.", name)
	f, _ := o["format"].(json.Object)
	t.duration = seconds(f["duration"])
	chapters, _ := o["chapters"].(json.Array)
	for cv, i in chapters {
		c := cv.(json.Object) or_continue
		tags, _ := c["tags"].(json.Object)
		title, _ := tags["title"].(json.String)
		append(&t.chapters, Chapter{name = strings.clone(string(title)) if title != "" else fmt.aprintf("Chapter %d", i + 1), start = seconds(c["start_time"])})
	}
	// pictures, four at a time
	Still :: struct {out: ^string, ms: int}
	want := make([dynamic]Still, context.temp_allocator)
	append(&want, Still{&t.thumb, t.duration / 5})
	for &c in t.chapters do append(&want, Still{&c.thumb, min(c.start + 2000, max(0, t.duration - 500))})
	base, _ := os.user_cache_dir(context.temp_allocator)
	dir, _ := filepath.join({base, "video-menu-studio"}, context.temp_allocator)
	_ = os.make_directory_all(dir)
	stamp, _ := os.last_write_time_by_name(path)
	at_once := clamp(int(sdl.GetNumLogicalCPUCores()), 1, 4)
	for i := 0; i < len(want); i += at_once {
		running: [4]os.Process
		group := want[i:min(i + at_once, len(want))]
		for w, j in group {
			key := hash.fnv64a(transmute([]u8)fmt.tprintf("%s|%d|%d", path, time.to_unix_nanoseconds(stamp), w.ms))
			file := fmt.aprintf("%s/o%016x.jpg", dir, key)
			w.out^ = file
			if !os.exists(file) do running[j], _ = os.process_start({command = {"ffmpeg", "-nostdin", "-y", "-v", "error", "-ss", fmt.tprintf("%.3f", f64(w.ms) / 1000), "-i", path, "-frames:v", "1", "-vf", "scale=640:-2", file}})
		}
		for r in running do if r.pid != 0 do _, _ = os.process_wait(r)
		for w in group do if !os.exists(w.out^) do w.out^ = ""
	}
	return t, ""
}

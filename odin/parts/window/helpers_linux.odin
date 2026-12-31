package vms

// Ends FFmpeg, ffprobe and curl when this program started them. Other programs, such as VLC or a web browser, stay open.

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"

end_helpers :: proc() -> (n: int) {
	me := os.get_pid()
	list, _ := os.read_all_directory_by_path("/proc", context.temp_allocator)
	for f in list {
		pid := strconv.parse_int(f.name, 10) or_continue
		data, err := os.read_entire_file_from_path(fmt.tprintf("/proc/%d/stat", pid), context.temp_allocator)
		if err != nil do continue
		s := string(data) // "123 (ffmpeg) S 100 ...": state and parent
		a, b := strings.index_byte(s, '('), strings.last_index_byte(s, ')')
		if a < 0 || b < a do continue
		rest := strings.fields(s[b + 1:], context.temp_allocator)
		if len(rest) < 2 || rest[0] == "Z" do continue
		parent := strconv.parse_int(rest[1], 10) or_continue
		switch s[a + 1:b] {
		case "ffmpeg", "ffprobe", "curl":
			if parent != me do continue
			_ = linux.kill(linux.Pid(pid), .SIGKILL)
			n += 1
		}
	}
	return
}

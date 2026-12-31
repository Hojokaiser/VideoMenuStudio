package vms

// Ends FFmpeg, ffprobe and curl when this program started them. Other programs, such as VLC or a web browser, stay open.

import "core:os"
import "core:strings"
import win "core:sys/windows"

end_helpers :: proc() -> (n: int) {
	all := win.CreateToolhelp32Snapshot(win.TH32CS_SNAPPROCESS, 0)
	if all == win.INVALID_HANDLE_VALUE do return
	defer win.CloseHandle(all)
	e := win.PROCESSENTRY32W{dwSize = size_of(win.PROCESSENTRY32W)}
	for ok := win.Process32FirstW(all, &e); ok; ok = win.Process32NextW(all, &e) {
		if int(e.th32ParentProcessID) != os.get_pid() do continue
		name, _ := win.wstring_to_utf8(win.wstring(&e.szExeFile[0]), -1, context.temp_allocator)
		switch strings.to_lower(name, context.temp_allocator) {
		case "ffmpeg.exe", "ffprobe.exe", "curl.exe":
			p := win.OpenProcess(win.PROCESS_TERMINATE, false, e.th32ProcessID)
			if p == nil do continue
			win.TerminateProcess(p, 1)
			win.CloseHandle(p)
			n += 1
		}
	}
	return
}

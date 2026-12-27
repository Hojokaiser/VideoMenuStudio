package vms

// The way to the web page, in the bottom left corner of the start screen: scan the code with a phone, or click.
// It must never ask for attention: small, soft colours, no filled buttons.

import sdl "vendor:sdl3"

@(private = "file")
SITE :: "https://hojokaiser.github.io/VideoMenuStudio/"

// The QR code of SITE + "#coffee". One number per row, the highest bit is on the left.
@(private = "file", rodata)
code := [33]u64 {
	0x1fc9fb27f, 0x1048f9441, 0x175c9cf5d, 0x17535235d,
	0x175c24b5d, 0x1059f1841, 0x1fd55557f, 0x1525e00,
	0x17cce877c, 0xf0407a6d, 0x8f435016, 0xb3c53ede,
	0x11cb0478a, 0x4ac7b2cb, 0x1a43c58ca, 0x150b95dcc,
	0x45c887b5, 0x1299dbe6d, 0x144ef81b6, 0xaa66ff3c,
	0x1cf5279a, 0x1b3aa7ac9, 0x16d0f017e, 0x129623c1c,
	0x1a4ea85f2, 0x14d6115, 0x1fc9a4756, 0x105e92f1e,
	0x175b445f9, 0x175b73a9f, 0x17588ce6c, 0x104d97c9c,
	0x1fd34d7a2,
}

thanks_draw :: proc(area: Rect) {
	n :: len(code)
	whole := proc(v: f32) -> f32 {return f32(int(v * gr.k + 0.5)) / gr.k} // whole dots stay sharp
	dot := whole(3)
	side := dot * (n + 8) // a white edge of four dots, which phones need
	q := Rect{whole(area.x + 20), whole(area.y + area.h - 20 - side), side, side}
	if area.w < side + 260 || area.h < side + 150 do return
	hot := over(q)
	box(q, {1, 1, 1, 1} if hot else {0.72, 0.73, 0.76, 1}, 8) // soft until somebody wants it
	for row, y in code {
		for x := 0; x < n; {
			if row >> uint(n - 1 - x) & 1 == 0 {
				x += 1
				continue
			}
			from := x
			for x < n && row >> uint(n - 1 - x) & 1 == 1 do x += 1
			box({q.x + dot * f32(from + 4), q.y + dot * f32(y + 4), dot * f32(x - from), dot}, {0.05, 0.05, 0.08, 1})
		}
	}
	if hot {
		ui.cursor, ui.tip = .POINTER, "Opens the web page"
		if ui.pressed do web("#coffee")
	}
	x, y := q.x + side + 16, q.y + side - 40
	if quiet_link("Downloads", {x, y}) do web("#download")
	if quiet_link("Buy me a coffee", {x, y + 26}) do web("#coffee")
}

@(private = "file")
quiet_link :: proc(label: string, p: V2) -> bool {
	r := Rect{p.x - 4, p.y - 12, text_width(label, 13) + 8, 24}
	hot := over(r)
	text(label, p, 13, FG if hot else SOFT)
	if hot do ui.cursor = .POINTER
	return hot && ui.pressed
}

@(private = "file")
web :: proc(place: string) {
	if !sdl.OpenURL(cstring(SITE + "#coffee") if place == "#coffee" else cstring(SITE + "#download")) do say("Could not open the browser. The page is " + SITE)
}

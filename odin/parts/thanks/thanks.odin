package vms

// The way to the web page, in the bottom left corner of the start screen: scan the code with a phone, or click.
// It must never ask for attention: small, soft colours, no filled buttons.

// The addresses and the code come only from credit/credit.txt, which is built in. Its first line is a seal (RSA-4096 with SHA-512) that
// only the maker's private key can make; the public half is built in too. In a changed copy the window shows changed_draw and nothing else.

import "core:crypto/rsa"
import "core:encoding/hex"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import sdl "vendor:sdl3"

@(private = "file")
Credit :: struct {
	app, maker, page, coffee: string,
	words, code:              []string, // the code leads to the page: one text per row, 1 is a dark dot
}

// tools/parts.py puts the folder credit/ here. Without it the program can be built, but it does not start.
@(private = "file")
FILE := #load("credit/credit.txt", string) or_else ""
@(private = "file")
KEY := #load("credit/credit.key", string) or_else ""

@(private = "file")
SIGN :: 1024 // hex digits
@(private = "file")
state: enum {New, Changed, Genuine}
@(private = "file")
says: Credit

// Whether the credit is as its maker sealed it.
credit_genuine :: proc() -> bool {
	if state == .New do state = check() ? .Genuine : .Changed
	return state == .Genuine
}

@(private = "file")
check :: proc() -> bool {
	if len(FILE) < SIGN + 5 || len(KEY) < SIGN || FILE[:3] != "// " || FILE[SIGN + 3] != '\n' do return false
	sign, a := hex.decode(transmute([]u8)FILE[3:][:SIGN], context.temp_allocator)
	n, b := hex.decode(transmute([]u8)KEY[:SIGN], context.temp_allocator)
	if a != nil || b != nil do return false
	body := transmute([]u8)FILE[SIGN + 4:]
	key: rsa.Public_Key
	if !rsa.public_key_set_bytes(&key, n, {1, 0, 1}) || !rsa.verify_pkcs1(&key, .SHA512, body, sign) do return false
	return json.unmarshal(body, &says) == nil && says.page != ""
}

// All that a changed copy shows. The address is written here, because the changed file cannot be trusted.
changed_draw :: proc() {
	REAL :: "https://hojokaiser.github.io/VideoMenuStudio/"
	W, H := app.size.x, app.size.y
	ui.cursor, ui.tip = .DEFAULT, ""
	box({0, 0, W, H}, BG)
	text("This copy was changed", {W / 2, H / 2 - 40}, 26, FG, true, align = .Centre)
	text("The real Video Menu Studio is free, for everyone:", {W / 2, H / 2}, 15, SOFT, align = .Centre)
	if quiet_link(REAL, {(W - text_width(REAL, 13)) / 2, H / 2 + 30}) do _ = sdl.OpenURL(REAL)
}

thanks_draw :: proc(area: Rect) {
	if !credit_genuine() do return
	n := len(says.code)
	whole := proc(v: f32) -> f32 {return f32(int(v * gr.k + 0.5)) / gr.k} // whole dots stay sharp
	dot := whole(3)
	side := dot * f32(n + 8) // a white edge of four dots, which phones need
	q := Rect{whole(area.x + 20), whole(area.y + area.h - 20 - side), side, side}
	if area.w < side + 260 || area.h < side + 150 do return
	hot := over(q)
	box(q, {1, 1, 1, 1} if hot else {0.72, 0.73, 0.76, 1}, 8) // soft until somebody wants it
	for row, y in says.code {
		for x := 0; x < n; {
			if row[x] != '1' {
				x += 1
				continue
			}
			from := x
			for x < n && row[x] == '1' do x += 1
			box({q.x + dot * f32(from + 4), q.y + dot * f32(y + 4), dot * f32(x - from), dot}, {0.05, 0.05, 0.08, 1})
		}
	}
	if hot {
		ui.cursor, ui.tip = .POINTER, "Opens the web page"
		if ui.pressed do web(says.page)
	}
	x, y := q.x + side + 16, q.y + side - 40
	if quiet_link("Downloads", {x, y}) do web(strings.concatenate({says.page, "#download"}, context.temp_allocator))
	if quiet_link("Buy me a coffee", {x, y + 26}) do web(says.coffee)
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
web :: proc(address: string) {
	if !sdl.OpenURL(strings.clone_to_cstring(address, context.temp_allocator)) do say(fmt.tprintf("Could not open the browser. The page is %s", address))
}

package vms

// What all parts share. Parts of different ages use this together: add new fields only at the END of
// Gr, Ui, Flow, Design, Test, Inbox, App, Script and Registry. Any other change needs a new "contract" in functions.json.

import "core:strings"
import "core:encoding/json"
import "core:sync"
import sdl "vendor:sdl3"
import stbtt "vendor:stb/truetype"

V2 :: [2]f32

Rect :: struct {x, y, w, h: f32}

Color :: [4]f32

ATLAS :: 2048

Face :: enum u8 {Regular, Bold, Fallback}

Glyph_Key :: struct {face: Face, px: u16, ch: rune}

Glyph :: struct {uv: Rect, off, size: V2, adv: f32}

Picture :: struct {tex: ^sdl.Texture, w, h: f32}

View :: struct {k: f32, o: V2, clip: Rect}

Align :: enum {Left, Centre, Right}

Gr :: struct {
	ren:        ^sdl.Renderer,
	faces:      [Face][]u8, // the font files
	k:          f32, // screen = point * k + o
	o:          V2,
	clip:       Rect, // in screen pixels
	verts:      [dynamic]sdl.Vertex,
	idx:        [dynamic]i32,
	tex, atlas: ^sdl.Texture,
	shelf:      struct {x, y, h: i32},
	fonts:      [Face]stbtt.fontinfo,
	glyphs:     map[Glyph_Key]Glyph,
	pictures:   map[string]Picture,
	loads:      int, // pictures read during this frame
	more:       bool, // something is still missing: draw again
}
gr: ^Gr

PAGE_W :: 1024

PAGE_H :: 576

MAX_BUTTONS :: 18

NODE_W :: 290

HEAD :: 34

THUMB :: 160

ROW :: 28

TOP :: 140

Kind :: enum {None, Menu, Title, Stop}

Target :: struct {kind: Kind, id: string, chapter: int}

Button :: struct {
	raw:              json.Object,
	id, label, thumb: string,
	target:           Target,
	x, y, w, h, size: f32,
}

// Something on a page that is not a button. It lives in the page's raw data, under "items", lowest first.
Item_Kind :: enum {Text, Image, Clip, Shape}

Item :: struct {
	raw:                         json.Object,
	kind:                        Item_Kind,
	id, text, path, color, align: string,
	x, y, w, h, size:            f32,
	radius, opacity:             f32,
	start, length:               f32, // seconds, which part of the clip plays
	bold:                        bool,
}

// How something is shown at a moment of its animation.
Pose :: struct {d: V2, k, a: f32} // moved by, size, visible 0 to 1

Text_Line :: struct {from, to: int} // bytes of a text

Menu :: struct {
	raw:                                                       json.Object,
	id, name, heading, bg_color, accent, fg, bg_image, bg_video: string,
	heading_size, heading_y:                                   f32,
	hub:                                                       bool,
	timeout:                                                   Target,
	buttons:                                                   [dynamic]Button,
}

Chapter :: struct {raw: json.Object, name, thumb: string, start: int}

Title :: struct {
	raw:                         json.Object,
	id, name, path, size, thumb: string,
	duration:                    int,
	chapters:                    [dynamic]Chapter,
	end:                         Target,
}

Project :: struct {
	raw:    json.Object,
	first:  Target,
	menus:  [dynamic]Menu,
	titles: [dynamic]Title,
	pos:    map[string]V2,
}

STOP :: Target{kind = .Stop}

Choice :: struct {name: string, to: Target}

Ui :: struct {
	mouse, press_at:                      V2,
	down, pressed, released, double, right: bool,
	wheel:                                V2,
	ctrl, shift:                          bool,
	keys:                                 [dynamic]sdl.Keycode,
	typed:                                strings.Builder,
	active:                               u64, // control being pressed
	cursor:                               sdl.SystemCursor,
	// text being edited
	focus:                                u64,
	text:                                 ^string,
	buf:                                  [dynamic]rune,
	caret, mark:                          int,
	field:                                Rect,
	// open list
	list:                                 u64,
	list_at:                              Rect,
	list_scroll:                          f32,
	in_list:                              bool,
	tip:                                  string,
	again:                                bool, // draw one more frame
}
ui: ^Ui

Port_Kind :: enum {None, Start, Button, Timeout, End}

Port :: struct {kind: Port_Kind, node, button: string}

Edge :: struct {port: Port, to: Target, a, b: V2, linked: bool}

Drag :: enum {None, Pan, Card, Link, Chip}

Flow :: struct {
	at:       V2,
	zoom:     f32,
	fitted:   bool,
	drag:     Drag,
	from:     V2, // where the view or the card was
	mouse0:   V2,
	moved:    bool,
	port:     Port,
	port_at:  V2,
	edges:    [dynamic]Edge,
}
flow: ^Flow

Design :: struct {
	drag:       enum {None, Move, Size},
	grab, was:  V2,
	moved:      bool,
	grid, snap: bool,
	step:       f32,
	lines:      [dynamic]f32, // guides: x as is, y + 10000
}
design: ^Design

// ---------------------------------------------------------------- trying the menus
Test :: struct {
	on: bool,
	at: Target,
	sel: int,
	path: [dynamic]string,
}
test: ^Test

Inbox :: struct {
	lock: sync.Mutex,
	titles: [dynamic]Title,
	errors: [dynamic]string,
	busy: int,
}
inbox: ^Inbox

Page :: enum {Flow, Design, Components}

Ask :: enum {Open, Save, Video, Picture, Part}

App :: struct {
	win:          ^sdl.Window,
	size:         V2, // in points
	p:            Project,
	path:         string,
	undo, redo:   [dynamic]string,
	dirty:        bool,
	page:         Page,
	sel, button:  string,
	picked:       struct {id: u64, to: Target},
	message:      string,
	message_till: u64,
	quit:         bool,
	files:        struct {lock: sync.Mutex, what: Ask, paths: [dynamic]string}, // answers of file windows
	more:         int, // frames to draw without waiting
	code:         int, // exit code
}
app: ^App

// ---------------------------------------------------------------- tests without a screen
// --script FILE: move X Y | down | up | click X Y | double X Y | drag X Y X Y | key NAME | type TEXT | wheel N | wait MS | shot FILE | size W H | save FILE | quit
Script :: struct {
	on: bool,
	lines: [dynamic]string,
	wait: u64,
	shot: string,
}
script: ^Script

// ---------------------------------------------------------------- formats and makers
// A format is described by its format.json; a maker brings Python code that writes something. Each puts itself in this list.
Component :: struct {id, version, kind, json: string, engine: []u8}

Registry :: struct {
	list:                        [dynamic]Component,
	path:                        string, // PATH as the program was started with
	ffmpeg, ffmpeg_from, encoders: string, // "" until it was looked up; version "none" when there is no FFmpeg
	news:                        int, // updates that wait on the Components page
}
registry: ^Registry

package vms

// The agreement between the starter program and the parts. It must stay as it is: the starter is not a part.

BLOCKS :: 32 // shared state, one block for each kind
BLOCK_SIZE :: 65536
FUNCTIONS :: 2048

Loaded :: struct {id, name, version, about, notes, path: string, size: i64, added: bool}

Host :: struct {
	blocks:            [BLOCKS]rawptr,
	fns:               [FUNCTIONS]rawptr, // every function that parts call in each other, see functions.json
	parts:             [dynamic]Loaded,
	args:              []string,
	app_dir, data_dir: string,
	problem:           string, // told to the user once
	crashed:           bool, // the last run was ended by a new part
	unproven:          bool, // a new part is being tried out
	contract:          int,
	swap:              proc(paths: []string) -> string, // uses these part files from now on; returns what is wrong
	go_back:           proc(id: string) -> string, // back to the part that came with the program
}

Part_Info :: struct {
	id, name, version, about, notes: string,
	contract:                        int,
	needs, gives:                    []u16, // numbers of functions
	start:                           proc "c" (h: ^Host),
}

newer :: proc(a, b: string) -> bool { // is version a newer than b? "1.10" is newer than "1.9"
	next :: proc(s: ^string) -> (n: int) {
		i := 0
		for i < len(s) && s[i] != '.' {
			n = n * 10 + int(s[i] - '0')
			i += 1
		}
		s^ = s[min(i + 1, len(s)):]
		return
	}
	a, b := a, b
	for len(a) > 0 || len(b) > 0 {
		x, y := next(&a), next(&b)
		if x != y do return x > y
	}
	return false
}

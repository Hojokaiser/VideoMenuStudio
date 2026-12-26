package vms

// The code that writes an MKV with its menu; see tools/engine.py.

export_mkv_engine :: proc() -> []u8 {return #load("engine/engine.zip")}

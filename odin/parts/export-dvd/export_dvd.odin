package vms

// The code that writes a DVD image; see tools/engine.py.

export_dvd_engine :: proc() -> []u8 {return #load("engine/engine.zip")}

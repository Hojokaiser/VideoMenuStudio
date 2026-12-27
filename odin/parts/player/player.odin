package vms

// The code that plays an MKV with its menu in the web browser; see tools/engine.py.

player_engine :: proc() -> []u8 {return #load("engine/engine.zip")}

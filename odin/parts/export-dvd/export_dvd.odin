package vms

// The maker of DVD menus is engine.zip; see tools/engine.py. This is for people who go back to an Export page before 1.4.

export_dvd_engine :: proc() -> []u8 {return #load("engine/old.zip")}

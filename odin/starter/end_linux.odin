package vms

import "core:sys/linux"

// If the watching process is ended from outside, this one is asked to close too.
end_with_watcher :: proc() {_ = linux.prctl(1, uint(linux.Signal.SIGTERM), 0, 0, 0)} // PR_SET_PDEATHSIG

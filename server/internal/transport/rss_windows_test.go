//go:build noctload && windows

package transport

import (
	"syscall"
	"unsafe"
)

func peakMiB() float64 {
	var counters struct {
		Size, Faults     uint32
		Peak, WorkingSet uintptr
		Quotas           [6]uintptr
	}
	counters.Size = uint32(unsafe.Sizeof(counters))
	proc := syscall.NewLazyDLL("kernel32.dll").NewProc("K32GetProcessMemoryInfo")
	result, _, err := proc.Call(^uintptr(0), uintptr(unsafe.Pointer(&counters)), uintptr(counters.Size))
	if result == 0 {
		panic(err)
	}
	return float64(counters.Peak) / (1 << 20)
}

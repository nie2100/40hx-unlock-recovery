//go:build nogui

package main

func pcieTarget(gen2 bool) uint32 {
	if gen2 {
		return 2
	}
	return 3
}

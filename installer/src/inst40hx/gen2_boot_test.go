package main

import (
	"encoding/binary"
	"testing"
)

func TestGen2PolicySupportNeedsPathAndLogger(t *testing.T) {
	var path []byte
	for _, c := range "\\EFI\\40HX\\GEN2.CFG\x00" {
		path = binary.LittleEndian.AppendUint16(path, uint16(c))
	}
	if gen2PolicySupported(path) {
		t.Fatal("path alone must not count as Gen2 policy support")
	}
	image := append(append([]byte(nil), path...), []byte("CMPUNLOCKER-GEN2: POLICY file=")...)
	if !gen2PolicySupported(image) {
		t.Fatal("path and policy logger must identify Gen2 support")
	}
}

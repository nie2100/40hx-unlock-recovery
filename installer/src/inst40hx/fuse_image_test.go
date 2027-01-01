package main

import (
	"bytes"
	"testing"
)

func TestEmbeddedRustEfiSupportsFuseStage(t *testing.T) {
	data, err := embedded.ReadFile("embed/" + efiFile)
	if err != nil {
		t.Fatal(err)
	}
	if !fuseStageSupported(data) {
		t.Fatal("embedded Rust FULL EFI must include the mandatory Fuse stage")
	}
	zero := bytes.ReplaceAll(data, []byte("FULL=true GPU_WRITES=0"), []byte("FULL=false GPU_WRITES=0"))
	if fuseStageSupported(zero) || fuseStageSupported(append(data, zero...)) {
		t.Fatal("ZERO and ambiguous image markers must be rejected")
	}
	if !gen2PolicySupported(data) {
		t.Fatal("embedded EFI must support GEN2.CFG compatibility policy")
	}
	if fuseStageSupported([]byte("not an EFI image")) {
		t.Fatal("arbitrary bytes must not pass fuseStageSupported")
	}
}

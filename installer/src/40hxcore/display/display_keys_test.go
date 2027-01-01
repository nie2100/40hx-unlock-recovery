// SPDX-License-Identifier: MIT
package display

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func bundledRetailOptionROM(t *testing.T) []byte {
	t.Helper()
	if path := os.Getenv("CMP40HX_TEST_RTX2070_ROM"); path != "" {
		raw, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		image, err := PrepareRTX2070(raw)
		if err != nil {
			t.Fatal(err)
		}
		return image
	}
	path := filepath.Join("..", "..", "..", "..", "oneclick", "payload", "gen3", "files", "RTX2070-222744.optrom")
	raw, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			t.Skip("bundled RTX 2070 Option ROM not present")
		}
		t.Fatal(err)
	}
	image, err := PrepareRTX2070(raw)
	if err != nil {
		t.Fatal(err)
	}
	return image
}

func TestRTX2070DisplayKeysProfileAndRollback(t *testing.T) {
	image := bundledRetailOptionROM(t)
	if len(image) != RTX2070Size || !ValidRTX2070Image(image) {
		t.Fatalf("unexpected Option ROM size=%d valid=%v", len(image), ValidRTX2070Image(image))
	}
	for _, dev := range []Device{Stock, RTX2060S, RTX2070} {
		t.Run(string(dev), func(t *testing.T) {
			store := testStore()
			orig := make(map[string][]byte, len(store.values))
			for k, v := range store.values {
				orig[k] = bytes.Clone(v)
			}
			policySet := false
			if err := dev.Install(store, image, RTX2070DisplayKeys, func(enabled bool) error {
				policySet = enabled
				return nil
			}); err != nil {
				t.Fatal(err)
			}
			if !policySet {
				t.Fatal("ESP policy was not enabled")
			}
			for name, want := range profile {
				got := store.values[name]
				if (want == nil) != (got == nil) || (want != nil && !bytes.Equal(got, want)) {
					t.Fatalf("%s = %x, want %x", name, got, want)
				}
			}
			if !bytes.Equal(store.values["Other"], dword(7)) {
				t.Fatal("display-key profile touched an unrelated registry value")
			}
			var backup map[string][]byte
			if err := json.Unmarshal(store.values[Backup], &backup); err != nil {
				t.Fatal(err)
			}
			if string(backup["$profile"]) != "rtx2070-display-keys" {
				t.Fatalf("$profile = %q", backup["$profile"])
			}
			if got, err := dev.RegistryMode(store); err != nil || got != RTX2070DisplayKeys {
				t.Fatalf("RegistryMode: got (%v, %v), want %v", got, err, RTX2070DisplayKeys)
			}
			if err := dev.Restore(store); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(store.values, orig) {
				t.Fatalf("restore mismatch: got %v, want %v", store.values, orig)
			}
		})
	}
}

func TestRTX2070DisplayKeysConflictsAndBackup(t *testing.T) {
	image := bundledRetailOptionROM(t)
	for _, name := range []string{"RmDisableGsp", "RmDisableDisplay", "EdidLock"} {
		store := testStore()
		store.values[name] = dword(1)
		if err := RTX2070.Install(store, image, RTX2070DisplayKeys, func(bool) error { return nil }); err == nil || store.writes != 0 {
			t.Fatalf("accepted existing %s", name)
		}
	}
	for _, fields := range []map[string][]byte{
		{"$profile": []byte("rtx2070-display-keys")},
		{"$profile": []byte("rtx2070-display-keys"), "$gsp": dword(1)},
		{"$profile": []byte("rtx2070-display-keys"), "EnableGpuFirmware": nil},
	} {
		fields["$vbios"] = []byte(rtx2070SHA256)
		data, err := json.Marshal(fields)
		if err != nil {
			t.Fatal(err)
		}
		store := testStore()
		store.values[Backup] = data
		if err := Stock.Restore(store); err == nil || store.writes != 0 {
			t.Fatal("accepted an incomplete or conflicting display-key backup")
		}
	}
}

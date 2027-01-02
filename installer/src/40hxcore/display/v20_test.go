// SPDX-License-Identifier: MIT
package display

import (
	"bytes"
	"errors"
	"os"
	"reflect"
	"testing"
)

func syntheticV20Base(t *testing.T) []byte {
	t.Helper()
	base := make([]byte, V19Size)
	for _, edit := range v20Edits {
		copy(base[edit.offset:], []byte(edit.before))
	}
	for _, segment := range v19Segments {
		var sum byte
		for _, b := range base[segment.start : segment.end-1] {
			sum += b
		}
		base[segment.end-1] = -sum
	}
	return base
}

func TestV20EditsAndDetection(t *testing.T) {
	base := syntheticV20Base(t)
	originalKnown, originalFresh := knownV19, freshV19
	t.Cleanup(func() { knownV19, freshV19 = originalKnown, originalFresh })
	baseDigest := imageDigest(base)
	knownV19 = func(digest string) bool { return digest == baseDigest }
	freshV19 = func(digest string) bool { return digest == baseDigest }

	image := bytes.Clone(base)
	if err := applyEdits(image, v20Edits[:], true); err != nil {
		t.Fatal(err)
	}
	changed := 0
	for i, b := range image {
		if b != base[i] {
			changed++
		}
	}
	if changed != 8 || !bytes.Equal(image[0x53ef:0x53f7], []byte("\x62\x0f\x80\x02\x20\x00\x02\x00")) ||
		!bytes.Equal(image[0x55ca:0x55ce], []byte("\x46\x80\x02\x00")) {
		t.Fatal("unexpected V20 edit")
	}
	if got, ok := v20BaseDigest(image); !ok || got != baseDigest {
		t.Fatal("V20 image was not recognized")
	}
	if _, ok := v20BaseDigest(base); ok {
		t.Fatal("plain V19 recognized as V20")
	}
	if _, err := PrepareV20(image); err != nil {
		t.Fatal(err)
	}
	if _, err := PrepareV20(base); err == nil {
		t.Fatal("accepted V19 input as V20")
	}
	bad := bytes.Clone(image)
	bad[0xf3ff] ^= 1
	if _, ok := v20BaseDigest(bad); ok {
		t.Fatal("accepted V20 image with a bad checksum")
	}
	bad = bytes.Clone(image)
	bad[0x55cb] = 0
	if _, ok := v20BaseDigest(bad); ok {
		t.Fatal("accepted V20 image without the connector edit")
	}
	if _, err := Stock.validateImage(base, V20); err == nil {
		t.Fatal("accepted plain V19 as V20")
	}
	if _, err := Stock.validateImage(image, V19); err == nil {
		t.Fatal("accepted V20 image as V19")
	}
	if _, err := Stock.validateImage(image, DPPlus); err == nil {
		t.Fatal("accepted V20 image as DP++")
	}
	if digest, err := Stock.validateImage(image, V20); err != nil || digest != baseDigest {
		t.Fatal("rejected V20 image", digest, err)
	}
}

func TestV20RegistryLifecycle(t *testing.T) {
	base := syntheticV20Base(t)
	originalKnown, originalFresh := knownV19, freshV19
	t.Cleanup(func() { knownV19, freshV19 = originalKnown, originalFresh })
	baseDigest := imageDigest(base)
	knownV19 = func(digest string) bool { return digest == baseDigest }
	freshV19 = func(digest string) bool { return digest == baseDigest }
	image := bytes.Clone(base)
	if err := applyEdits(image, v20Edits[:], true); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		dev  Device
		mode Mode
	}{
		{Stock, V20}, {RTX2060S, V20}, {RTX2070, V20}, {RTX2060S, V20GSP}, {RTX2070, V20GSP},
	} {
		dev, want := tc.dev, tc.mode
		m := testStore()
		if err := dev.Install(m, image, want, func(enabled bool) error {
			if !enabled || !bytes.Equal(m.values["vbios"], image) {
				t.Fatal("unexpected policy commit")
			}
			return nil
		}); err != nil {
			t.Fatal(tc, err)
		}
		mode, err := dev.RegistryMode(m)
		if err != nil || mode != want || !mode.IsV20() || mode.GSPEnabled() != want.GSPEnabled() {
			t.Fatal(tc, mode, err)
		}
		plain := V19
		if want.GSPEnabled() {
			plain = V19GSP
		}
		if err := dev.SwitchDPPlus(m, base, plain); err != nil {
			t.Fatal("switch to V19 failed", tc, err)
		}
		if mode, err := dev.RegistryMode(m); err != nil || mode != plain || mode.IsV20() {
			t.Fatal("V19 mode not detected after switch", tc, mode, err)
		}
		if err := dev.SwitchDPPlus(m, image, want); err != nil {
			t.Fatal("switch back to V20 failed", tc, err)
		}
		mismatch := V20GSP
		if want == V20GSP {
			mismatch = V20
		}
		if err := dev.SwitchDPPlus(m, image, mismatch); !errors.Is(err, ErrRestoreRequired) {
			t.Fatal("changed the GSP policy without restoring first", tc, err)
		}
		if err := dev.Restore(m); err != nil || !reflect.DeepEqual(m.values, testStore().values) {
			t.Fatal("restore did not recover previous settings", tc, err)
		}
	}
	m := testStore()
	if Stock.Install(m, base, V20, nil) == nil || Stock.Install(m, image, V20GSP, nil) == nil || m.writes != 0 {
		t.Fatal("accepted mismatched V20 selection")
	}
}

func TestV20LegacyUpgrade(t *testing.T) {
	base := syntheticV20Base(t)
	for i := 0; i < 5; i++ {
		base[0x2DC50+i*12+8] = 0xFB
	}
	segment := v19Segments[3]
	var sum byte
	for _, b := range base[segment.start : segment.end-1] {
		sum += b
	}
	base[segment.end-1] = -sum

	originalKnown, originalFresh := knownV19, freshV19
	t.Cleanup(func() { knownV19, freshV19 = originalKnown, originalFresh })
	legacyDigest := imageDigest(base)
	image := bytes.Clone(base)
	if err := applyEdits(image, v20Edits[:], true); err != nil {
		t.Fatal(err)
	}
	legacy, err := revertV20(image)
	if err != nil {
		t.Fatal(err)
	}
	upgradedV19, err := upgradeLegacyV19(legacy)
	if err != nil {
		t.Fatal(err)
	}
	newDigest := imageDigest(upgradedV19)
	knownV19 = func(digest string) bool { return digest == legacyDigest || digest == newDigest }
	freshV19 = func(digest string) bool { return digest == newDigest }
	upgraded, err := PrepareV20(image)
	if err != nil {
		t.Fatal(err)
	}
	if digest, ok := v20BaseDigest(upgraded); !ok || digest != newDigest {
		t.Fatal("legacy V20 was not upgraded to the LPWR_PCIE base")
	}
	if _, err := Stock.validateImage(image, V20); err == nil {
		t.Fatal("accepted legacy V20 for installation")
	}
	if _, err := Stock.validateImage(upgraded, V20); err != nil {
		t.Fatal(err)
	}
}

func TestV20RealV19Fixture(t *testing.T) {
	path := os.Getenv("CMP40HX_TEST_V19_ROM")
	if path == "" {
		t.Skip("set CMP40HX_TEST_V19_ROM to a local V19 image")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	image, err := PrepareV20(data)
	if err != nil {
		t.Fatal(err)
	}
	want := imageDigest(data)
	switch want {
	case v19LegacySHA256:
		want = v19SHA256
	case v19LegacyIssue51SHA256:
		want = v19Issue51SHA256
	}
	if base, ok := v20BaseDigest(image); !ok || base != want {
		t.Fatal("V20 fixture does not revert to the supplied V19 image")
	}
	if _, err := Stock.validateImage(image, V20); err != nil {
		t.Fatal(err)
	}
}

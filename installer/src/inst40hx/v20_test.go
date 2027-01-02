// SPDX-License-Identifier: MIT
package main

import (
	"testing"

	"40hxcore/display"
)

func TestV20Selection(t *testing.T) {
	cmd, index, err := installerCommand([]string{"-lang", "zh", "-display-enable-v20", "stock image.rom", "-elevated"})
	if err != nil || cmd != displayV20 || index != 3 {
		t.Fatal(cmd, index, err)
	}
	cmd, index, err = installerCommand([]string{"-display-enable-v20-gsp", "v20.rom", "-lang=zh"})
	if err != nil || cmd != displayV20GSP || index != 1 {
		t.Fatal(cmd, index, err)
	}
	for _, args := range [][]string{
		{displayV20}, {displayV20, "-silent"}, {displayV20, "a.bin", "-devid-swap"},
		{displayV20, "a.bin", displayGSP, "b.bin"}, {displayV20, "a.bin", displayDPPlus, "b.bin"},
		{displayV20, "a.bin", displayOff}, {displayV20, "a.bin", displayStatus},
		{displayV20GSP}, {displayV20GSP, "-silent"}, {displayV20GSP, "a.bin", "-devid-swap"},
		{displayV20GSP, "a.bin", displayV20, "b.bin"}, {displayGSP, "a.bin", displayV20GSP, "b.bin"},
	} {
		if _, _, err := installerCommand(args); err == nil {
			t.Fatal("accepted conflicting command", args)
		}
	}
	for _, tc := range []struct {
		action string
		device display.Device
		want   display.Mode
	}{
		{displayV20, display.Stock, display.V20},
		{displayV20, display.RTX2060S, display.V20},
		{displayV20, display.RTX2070, display.V20},
		{displayV20GSP, display.RTX2060S, display.V20GSP},
		{displayV20GSP, display.RTX2070, display.V20GSP},
	} {
		if got, err := displayMode(tc.action, tc.device); err != nil || got != tc.want {
			t.Fatal(tc, got, err)
		}
	}
	for _, tc := range []struct {
		action string
		device display.Device
	}{
		{displayV20GSP, display.Stock}, {displayV20GSP, ""}, {displayV20GSP, "FFFF"},
		{displayV20, "FFFF"}, {displayV20, ""},
	} {
		if _, err := displayMode(tc.action, tc.device); err == nil {
			t.Fatal("accepted mismatched device", tc)
		}
	}
}

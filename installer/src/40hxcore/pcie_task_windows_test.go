package hxcore

import "testing"

func TestPCITaskTargetDecodesSystemANSI(t *testing.T) {
	exe := `C:\ProgramData\CMP40HXGen3\app\40HXInstaller.exe`
	// The author bytes are GBK for two Chinese characters while the XML
	// declaration still says UTF-16, matching schtasks output on a
	// Chinese-locale Windows system.
	task := `<?xml version="1.0" encoding="UTF-16"?><Task><Author>` +
		"\xb2\xe2\xca\xd4" +
		`</Author><Settings><Enabled>true</Enabled></Settings><Actions><Exec><Command>` +
		exe +
		`</Command><Arguments>-gen3 -silent</Arguments></Exec></Actions></Task>`
	if got := PCITaskTarget(task, exe); got != 3 {
		t.Fatalf("PCITaskTarget() = %d, want 3", got)
	}
}

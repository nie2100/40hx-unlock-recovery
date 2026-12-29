//go:build nogui

package main

import "os"

func noArgHelpText() string {
	return tr("print this help (CLI-only build)", "показать эту справку (сборка только CLI)", "打印本帮助（CLI-only 构建）")
}

func runGUI() {
	printHelp()
	os.Exit(2)
}

#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SRC="$ROOT/installer/src/inst40hx"
OUT="$ROOT/oneclick/payload/gen3/40HXInstaller.exe"
GO_BIN=${GO:-go}

if ! command -v "$GO_BIN" >/dev/null 2>&1; then
  echo "找不到 Go 命令: $GO_BIN" >&2
  exit 1
fi
if [ ! -d "$SRC" ]; then
  echo "找不到安装器源码: $SRC" >&2
  exit 1
fi

go_version=$("$GO_BIN" version)
echo "Go: $go_version"
case "$go_version" in
  *" go1.26.5 "*) ;;
  *)
    echo "警告: 已验证的工具链是 Go 1.26.5；其他版本可能生成不同哈希。" >&2
    ;;
esac

# CLI-only 构建：nogui 标签去掉 GUI/对话框实现，控制台子系统不设置 -H=windowsgui。
(
  cd "$SRC"
  CGO_ENABLED=0 GOOS=windows GOARCH=amd64 GOTOOLCHAIN="${GOTOOLCHAIN:-local}" \
    "$GO_BIN" build -a -trimpath -buildvcs=false -tags nogui -ldflags='-s -w' -o "$OUT" .
)

built=$(sha256sum "$OUT" | awk '{print $1}')
echo "built: $built"

expected=$(sed -n "s/^[[:space:]]*Installer[[:space:]]*=[[:space:]]*'\([0-9a-fA-F]\{64\}\)'.*/\1/p" \
  "$ROOT/oneclick/scripts/一键解锁40HX.ps1" | head -1)
if [ -n "$expected" ] && [ "$built" != "$expected" ]; then
  echo "注意: 新构建哈希与包内预期不一致，需同步 README.md 列出的哈希位置。" >&2
  echo "  当前包内预期: $expected" >&2
fi

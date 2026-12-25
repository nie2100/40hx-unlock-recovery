# 移出一键包-20261225

2026-12-25 升级 `payload\gen3-custom\40HXUNLK.EFI` 时移出的旧版：

- `gen3-custom-20261224b/40HXUNLK.EFI` —— 旧合并 EFI，sha256
  `e80d4e9fdc3426c2bbf8ca14e3b1193f261f81a65b3b3709940d8bd2221bada5`，459,776 B
  （v3.0.0 + ReBAR hook + 3-gate Gen3；不含 +2 SM / RT core / 7-Gate 显示）。
- `gen3-custom-20261224b/SHA256.txt`、`gen3-custom-20261224b/source/` —— 对应的旧哈希与改后源码。
- `gen3-custom-20261224b/copy_efi_verified.ps1` —— 与现包相同的复制脚本，留档。

现行版本：`oneclick/payload/gen3-custom/40HXUNLK.EFI`，sha256
`2fb5a8a3f4850b55920a26856d4e384dc86aff4d90ba448927b778a6840397a1`，510,464 B。
见 `oneclick/payload/gen3-custom/source/README.txt`。仅作历史/回滚留档，新装机器不要用本目录的旧 EFI。

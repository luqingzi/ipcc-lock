# IPCCLock — 有锁机 5G 运营商配置锁定工具

用 Luqingzi 的 x80 基带数据包（iOS 27.3 / 24C69，CMCC_cn / Unicom_cn / ChinaTelecom_USIM_cn / CBN_cn 四个 bundle），
在「美版有锁 iPhone」上把对应卡槽的 Carrier Bundle 换成 / 指向这份数据，并改写 Overlay 的 IMS 注册域，最后把
`/private/var/mobile/Library/Carrier Bundles` 整棵目录设为只读。

- 沙盒逃逸来自 hotd0g（© 2026 Simon Münch / lostfnm，GPL-3.0）。
- 锁定流程复刻 LockIPCC27。

## 两种锁定方式

| 模式 | 行为 |
|---|---|
| 一键锁定 | 自动检测 MCCMNC（或手选运营商）→ 复制 x80 内置 bundle 到 `Carrier Bundles/iPhone/<bundle>` → `BundleLinks/Carrier{1,2}Bundle.bundle` 指向它 → 改写 Overlay → 锁定权限 |
| 手动替换 | 选 `.bundle` 文件夹整包替换，或选单文件（carrier.plist / overrides_*.plist / .der.pri …）覆盖进目标 bundle → 同样的 symlink + Overlay + 锁定 |

另有「解锁」「刷新状态」按钮。

## 构建

推送 `main` 触发 `.github/workflows/build.yml`（macos-latest）：解 x80.tar.xz.b64 → 拉 pinned hotd0g shim → xcodegen → xcodebuild（无签名）→ `artifacts/IPCCLock.ipa` 提交回仓库。

## 安装

用全能签 / lcsign 自签后安装。

## 注意

- hotd0g 支持 iOS 15.0 – 27.3 RC。
- 会改系统 Carrier 配置，先备份；「解锁」可恢复权限与原始 symlink。
- x80 的 signatures/ 是原厂签名，改 plist 后哈希已不匹配；真机若校验可尝试删掉 signatures/。
- 改 Overlay 后需重启 / 重插 SIM。

## 许可

GPL-3.0（含 hotd0g 代码）。

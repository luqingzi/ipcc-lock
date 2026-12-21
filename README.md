# IPCCLock — 有锁机 5G 运营商配置锁定工具

用 Luqingzi 的 x80 基带数据包（iOS 27.3 / 24C69，CMCC_cn / Unicom_cn / ChinaTelecom_USIM_cn / CBN_cn 四个 bundle，已打开 5G SA / VoNR 开关），
在「美版有锁 iPhone」上把对应卡槽的 Carrier Bundle 换成 / 指向这份数据，并改写 Overlay 的 IMS 注册域，最后把
`/private/var/mobile/Library/Carrier Bundles` 整棵目录设为只读，实现“锁定”。

- 沙盒逃逸来自 [hotd0g](https://github.com/lostfnm/hotd0g)（© 2026 Simon Münch / lostfnm，GPL-3.0），构建时从该仓库按 commit 拉取。
- 锁定流程复刻 LockIPCC27（Carrier Bundles / BundleLinks / Overlay / QPE/Default.bundle 的用法）。

## 两种锁定方式

| 模式 | 行为 |
|---|---|
| 一键锁定 | 自动检测当前 SIM 的 MCCMNC（或手动选运营商）→ 确定 bundle → 把 x80 内置的对应 bundle 复制到 `Carrier Bundles/iPhone/<bundle>` → `BundleLinks/Carrier{1,2}Bundle.bundle` 符号链接指向它 → 改写 Overlay → 锁定权限 |
| 手动替换 | 从“文件”里选择 `.bundle` 文件夹（整包替换），或选若干单文件（`carrier.plist` / `overrides_*.plist` / `.der.pri` …）覆盖进目标 bundle → 再走同样的 symlink + Overlay + 锁定 |

还有「解锁（恢复写入权限）」和「刷新状态」两个按钮。

## 和卡贴模式（MEP / QPE）的关系

卡贴（内置或外置）解决的是「网络锁验证」——让 iOS 接受这张国内 SIM；IPCCLock 只改 iOS 认出 SIM 之后使用的运营商配置（Carrier Bundle / Overlay / 5G SA / VoNR）。两者互不冲突，MEP 和 QPE 两种模式都能用：

- **MEP**（插卡即用，单卡）：进入桌面后直接「一键锁定」即可。
- **QPE**（实体卡 + 小白卡 eSIM 双卡）：选实体卡所在的卡槽（一般是卡 1）再锁定。此时 Overlay 里还会有小白卡（海外运营商）的文件，本工具只改 460 开头的国内 overlay，自动检测也会优先挑 460 的。
- 锁定（0555 + uchg）后，重启 / 重插卡不会再掉 IPCC。

## 写入流程（与 LockIPCC27 一致）

```
/private/var/mobile/Library/Carrier Bundles
├── BundleLinks/Carrier1Bundle.bundle  ->  .·. 指向 iPhone/<bundle>
├── Overlay/device+carrier+<mccmnc>+….plist   （IMSConfig.SIM 的 CarrierDomain / impiFormat / impuFormat）
├── iPhone/<bundle>                            （x80 或手动替换进来的）
├── Library/Preferences/
└── Library/
```

1. hotd0g 取得 `/private/var/mobile/Library` 的读写权限
2. 确保上述目录存在（mkdir 0755）
3. 复制 / 替换 bundle
4. `Carrier{slot}Bundle.bundle` 符号链接 → 目标 bundle
5. 改写 Overlay 里 `device+carrier+<mccmnc>…` 的：
   - `IMSConfig → SIM → CarrierDomain` = `ims.mnc<NNN>.mcc<MCC>.3gppnetwork.org`
   - `impiFormat` = `imsi@carrierDomain`
   - `impuFormat [0]` = `imsi@carrierDomain`
6. 锁定：整棵目录 chmod 0555 + uchg（不可变标志）

## 构建

推送到 `main` 即触发 `.github/workflows/build.yml`（macos-latest）：

1. 解 `Resources/x80.tar.xz.b64`（lzma + base64）→ `Resources/x80/`
2. 按 pinned commit `7419636` 从 lostfnm/hotd0g 拉 `Hotd0gShim.h/.m` 到 `IPCCLock/`
3. `xcodegen generate` → `xcodebuild -scheme IPCCLock -sdk iphoneos CODE_SIGNING_ALLOWED=NO`
4. 打包 `Payload/IPCCLock.app` → `artifacts/IPCCLock.ipa` 并提交回仓库

产物在 `artifacts/IPCCLock.ipa`。

## 安装

用全能签 / lcsign 自签后安装（如果报 entitlement 问题，换带 App Group 的全能签证书再签一次）。

## 注意

- hotd0g 支持 iOS 15.0 – 27.3 RC；更新的系统请自行验证。
- 会修改系统 Carrier 配置，请先备份原状态（`解锁` 可恢复权限与原始 symlink）。
- x80 里的 `signatures/` 是原厂签名，改过 plist 后哈希已不匹配（LockIPCC27 也一样）。真机若校验，可以尝试删掉 `signatures/`。
- 修改 Overlay 后需要重启/重插 SIM 才能生效。

## 许可

GPL-3.0（包含 hotd0g 的代码）。

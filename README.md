# IPCCLock v2.12 — 有锁机 5G 运营商配置锁定工具

用 Luqingzi 的 x80 基带数据包（iOS 27.3 / 24C69，CMCC_cn / Unicom_cn / ChinaTelecom_USIM_cn / CBN_cn 四个 bundle，已打开 5G SA / VoNR 开关），
在「美版有锁 iPhone」上把对应卡槽的 Carrier Bundle 换成 / 指向这份数据，并改写 Overlay 的 IMS 注册域，最后把
`/private/var/mobile/Library/Carrier Bundles` 整棵目录设为只读，实现“锁定”。

- 沙盒逃逸来自 [hotd0g](https://github.com/lostfnm/hotd0g)（© 2026 Simon Münch / lostfnm，GPL-3.0）。**v2.0 起把打过补丁的 `Hotd0gShim.{h,m}` 直接放进本仓库**（`IPCCLock/`），构建时不再从上游拉取。
- 锁定流程按 LockIPCC27 的 7 步对齐（Carrier Bundles / BundleLinks / Overlay / QPE/Default.bundle）。
- 图标：v2.0 新增 App 图标（`IPCCLock/Assets.xcassets`，1024×1024 PNG，无透明、无圆角）。
- v2.12：v2.11 真机实测「一键锁定」全部写入报 EPERM（`You don't have permission to save the file … in the folder …`）：fid 授权只回了只读 scope。`grant()` 现在读回 `writable` / `tokenClass`，不可写就继续走 photos / bookmark，并在 `prepare()` 里对 `base` 做 `isWritable` 检查、必要时先授父目录 `/private/var/mobile/Library` 再授一遍；`unlockTree` 用 `chflags(2)` 直接清 uchg、失败会打日志，并打印 5 个顶层目录的 mode / immutable / writable。日志会多一行 `写权限: 可写/不可写`。
- v2.11：修 `findOverlayFile`（之前按字典序取到 72.0.1，现改为取版本号最高的那份，如 74.0.2）；Overlay 写完把 `Show5GStandaloneSwitch` / `ShowVoNRSwitch` 的当前值打进日志。起因：v2.10 诊断看到当前 74.0.2 的 overlay 里 `Show5GStandaloneSwitch=0`、`ShowVoNRSwitch=0`，而 73.0 那份是 1。
- v2.10：Overlay 里再加两个「绕开 entitlement」的键 —— `Show5GStandaloneSwitchOnlyWhenEntitled=false`、`Enable5GOnlyWhenEntitled=false`（CommCenter 里有 "5G Standalone disabled by entitlement" 的日志）；「读 CommCenter 偏好」诊断新增 Overlay 现状小结（目录列表 + 上面这些键现在的值 + IMSConfig.SIM）。
- v2.9：新增「换 bundle」开关（关掉 = symlink 恢复系统原版 bundle，不碰 x80 副本）；「写 Overlay」这一步顺带把 5G 四键（Show5GStandaloneSwitch / SupportsVoNR 等）写进 `Overlay/device+carrier+<mccmnc>*.plist`。原因：v2.8 实测「全关」（只把 symlink 指到 x80 副本）也空信号 + 4G→LTE —— 改过的 bundle 过不了签名校验，只能走 Overlay。
- v2.8：把「一键锁定」拆成 5 个可勾选步骤（overrides 四键 / der.pri / Overlay / QPE / 锁目录），分步排查「信号格空、不能打电话」是哪一步引起的；全关 = 只把 symlink 换到 x80 副本。
- v2.7：v2.6 证实 wireless 的 lasd*.db 能直接 open 读（SQLite 头）→ 恢复 SQLite dump（表名、行数、前 10 行）。
- v2.6：修 v2.5 诊断在试读 wireless 时闪退（去掉了这段里的 SQLite 打开）；诊断结果同时写进「日志」，诊断标题改为显示版本号。
- v2.5：wireless 的 grant 失败后仍直接 `open()` 试读那几个文件并打 errno（lstat 过得去，看看 read 行不行）。
- v2.4：wireless 目录改走 photos 穿越（fid 的 token 能 grant 但列不了目录）→ 列 `/private/var/wireless/Library` 并试读 CommCenter 点名的 `LASD/lasdnr.db` 等 6 个 sqlite 库与 `CommCenter.KeepAlive.Enabled`；偏好筛选加上 lasd / regulatory / baseband；锁树前先清 uchg（修「chmod 0555 failed」导致的一键锁定失败）。
- v2.3：`hd_photos_grant` 的穿越放开到任意 `/private/var/` 路径（mobile 上 5 层、其它上 6 层）；「读 CommCenter 偏好」改成把 `com.apple.commcenter.shared.plist` / `com.apple.TelephonyUtilities.plist` 的全部键值 dump 出来，并试读 `/private/var/wireless/Library(/Preferences)`。
- v2.2.1：hotd0g 的 `hd_photos_grant` 加 `/private/var/mobile/Library` 分支（与 Media 一样上 5 层穿越，`../../../../../Library`），修 Preferences 授权 errno 1；「读 CommCenter 偏好」直授失败时会改授父目录 `/private/var/mobile/Library` 再读。
- v2.2：新增「诊断」区——① 借 hotd0g 的授权读 `/private/var/mobile/Library/Preferences` 里 CommCenter 的偏好（挑 5G/SA/standalone 相关键）；② 探测 CommCenter 的 XPC 服务（`com.apple.commcenter.mobile-helper-rest` 等）沙盒是否能连。纯只读，不改任何配置。
- v2.1：首页顶部新增「5G 类型（SA / NSA）」——用 CoreTelephony 读当前每条线路的无线接入技术，「5G SA（独立组网 · 真 5G）」/「5G NSA（非独立组网 · 假 5G）」/「4G LTE」等，每 2 秒自动刷新。

## 两种锁定方式

| 模式 | 行为 |
|---|---|
| 一键锁定 | 自动检测当前 SIM 的 MCCMNC（或手动选运营商）→ 确定 bundle → 把 x80 内置的对应 bundle 复制到 `Carrier Bundles/iPhone/<bundle>` → 给 overrides 打四键 + der.pri 补丁 → `BundleLinks/Carrier{1,2}Bundle.bundle` 指向它 → 建 QPE/Default.bundle → `Overlay/com.apple.carrier_N.plist` 指向 `device+carrier+<mccmnc>…` → 改 IMSConfig.SIM → 锁定权限 |
| 手动替换 | 从“文件”里选 `.bundle` 文件夹（整包替换），或选若干单文件（`carrier.plist` / `overrides_*.plist` / `.der.pri` …）覆盖进目标 bundle → 再走同样的补丁 + symlink + Overlay + 锁定 |

还有「解锁（恢复写入权限）」和「刷新状态」两个按钮。

## 和卡贴模式（MEP / QPE）的关系

卡贴（内置或外置）解决的是「网络锁验证」——让 iOS 接受这张国内 SIM；IPCCLock 只改 iOS 认出 SIM 之后使用的运营商配置（Carrier Bundle / Overlay / 5G SA / VoNR）。两者互不冲突，MEP 和 QPE 两种模式都能用：

- **MEP**（插卡即用，单卡）：进入桌面后直接「一键锁定」即可。
- **QPE**（实体卡 + 小白卡 eSIM 双卡）：选实体卡所在的卡槽（一般是卡 1）再锁定。Overlay 里还会有小白卡（海外运营商）的文件，本工具只改目标 460 的 overlay，自动检测优先挑 460 的。
- 锁定（0555 + uchg）后，重启 / 重插卡不会再掉 IPCC。

## 写入流程（v2.0，对齐 LockIPCC27 的 7 步）

```
/private/var/mobile/Library/Carrier Bundles
├── BundleLinks/Carrier1Bundle.bundle  ->  iPhone/<bundle>
├── BundleLinks/CarrierDefault.bundle  ->  QPE/Default.bundle
├── Overlay/device+carrier+<mccmnc>+….plist   （IMSConfig.SIM 的 CarrierDomain / impiFormat / impuFormat）
├── Overlay/com.apple.carrier_1.plist  ->  device+carrier+<mccmnc>+….plist
├── QPE/Default.bundle
├── iPhone/<bundle>                            （x80 或手动替换进来的）
├── Library/Preferences/
└── Library/
```

1. slot = `1` / `2`；mccmnc 5 位、460 开头 → 4 个 bundle 之一
   （46000/02/07/08→CMCC_cn，46001/09→Unicom_cn，46011→ChinaTelecom_USIM_cn，46015→CBN_cn）
2. 5 个顶层目录 `[base, BundleLinks, Library/Preferences, Library, Overlay]`：授权 → mkdir → chmod 0755
3. `BundleLinks/Carrier{slot}Bundle.bundle` → `iPhone/<bundle>`（**与原版唯一必须不同的地方**：原版指回系统 bundle，那样 x80 白写）
4. App 自带 `Default.bundle` 拷到 `QPE/Default.bundle`，`BundleLinks/CarrierDefault.bundle` → 它
5. `Overlay/com.apple.carrier_N.plist` → `device+carrier+<mccmnc>….plist`
6. 改写这个 overlay 的：
   - `IMSConfig → SIM → CarrierDomain` = `ims.mnc<NNN>.mcc<MCC>.3gppnetwork.org`
   - `impiFormat` = `imsi@carrierDomain`
   - `impuFormat [0]` = `imsi@carrierDomain`
7. 整棵目录 chmod 0555 + chflags uchg（不可变）

### 两处「能力」补丁（写入 bundle 后自动做）

- `overrides_*.plist`：5G 四键置 True（`Enable5GStandaloneByDefault` / `Show5GStandaloneSwitch` / `SupportsVoNR` / `ShowVoNRSwitch`），
  以及 `Enable5GAutoByDefault` / `Enable5GAutoAfterUpgrade` / `Show5GSwitch` / `ShowHighDataModeSwitch` / `SupportsNRNSAInboundRoaming` 置 True，
  `Show5GWarningUnsupportedCarrier` / `ShowVoNRWarningUnsupportedCarrier` 置 False。
- `overrides_*.der.pri`：`dyn_cps.op_features.hplmn_band_restriction.enable_nr_hplmn_band_restriction` 置 0
  （名字后紧跟 `9f ae 73 04 <4字节LE>` 的 uint32；x80 里已经是 0，手动换进来的文件可能不是）。

## 构建

推送到 `main` 即触发 `.github/workflows/build.yml`（macos-latest）：

1. 解 `Resources/x80.tar.xz.b64` → `Resources/x80/`
2. 解 `Resources/default.tar.xz.b64` → `Resources/Default.bundle/`
3. `xcodegen generate` → `xcodebuild -scheme IPCCLock -sdk iphoneos CODE_SIGNING_ALLOWED=NO`
4. 打包 `Payload/IPCCLock.app` → `artifacts/IPCCLock.ipa` 并提交回仓库

产物在 `artifacts/IPCCLock.ipa`；失败时把 `build.log` / `ci/errors.txt` 提交回仓库。

## 安装

用全能签 / lcsign 自签后安装（如果报 entitlement 问题，换带 App Group 的全能签证书再签一次）。
装好后先看「状态」里 Carrier Bundles 是否「可见」，日志里是否有 `hotd0g connected` 和 `carrier: …`。

## 注意

- hotd0g 支持 iOS 15.0 – 27.3 RC；更新的系统请自行验证。
- 会修改系统 Carrier 配置，请先备份原状态（`解锁` 可恢复权限与原始 symlink）。
- x80 里的 `signatures/` 是原厂签名，改过 plist 后哈希已不匹配（LockIPCC27 也一样）。真机若校验，可以尝试删掉 `signatures/`。
- 写入后需要重启手机让 CommCenter 重新加载配置。

## 许可

GPL-3.0（包含 hotd0g 的代码）。

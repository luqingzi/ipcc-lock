//
//  LockEngine.swift
//  IPCCLock
//
//  v2.0：按 LockIPCC27 的 7 步写入流程重写（Swift + hotd0g 授权）：
//
//    /private/var/mobile/Library/Carrier Bundles
//      ├── BundleLinks/   Carrier1Bundle.bundle / Carrier2Bundle.bundle（符号链接）
//      │                  CarrierDefault.bundle → QPE/Default.bundle
//      ├── Overlay/       device+carrier+<mccmnc>+….plist（每 SIM 的 IMS 配置）
//      │                  com.apple.carrier_1.plist / _2.plist → 上面那个
//      ├── QPE/           Default.bundle
//      ├── iPhone/        我们自己写入的运营商 bundle 副本（x80 或手动选的文件）
//      ├── Library/Preferences/
//      └── Library/
//
//  步骤：
//   1. slot 1/2 + mccmnc → 4 个国内 bundle 之一（46000/2/7/8 移动，46001/9 联通，
//      46011 电信，46015 广电）
//   2. 5 个目录 = [base, BundleLinks, Library/Preferences, Library, Overlay]
//      → 授权 → mkdir → chmod 0755
//   3. BundleLinks/CarrierN Bundle.bundle → 我们写入的 x80 副本（这是与原版唯一
//      必须不同的点：原版指回系统 bundle，那样 x80 就白写了）
//   4. App 里的 Default.bundle → QPE/Default.bundle，
//      BundleLinks/CarrierDefault.bundle → 它
//   5. Overlay/com.apple.carrier_N.plist → device+carrier+<mccmnc>….plist
//   6. 改这个 overlay 的 IMSConfig.SIM 三字段（CarrierDomain / impiFormat / impuFormat）
//   7. 整棵目录树 chmod 0555 + chflags uchg
//
//  另外两处「能力」补丁（x80 本来就有，手动换的 bundle 可能没有）：
//   · overrides_*.plist：5G 四键 + 相关开关置 True
//   · overrides_*.der.pri：op_features.hplmn_band_restriction.enable_nr_hplmn_band_restriction
//     置 0（按 HPLMN 的频段限制开关）
//

import Foundation

enum LockEngine {

    static let base = "/private/var/mobile/Library/Carrier Bundles"
    static let bundleLinks = base + "/BundleLinks"
    static let overlayDir = base + "/Overlay"
    static let iphoneDir = base + "/iPhone"
    static let libraryDir = base + "/Library"
    static let prefsDir = base + "/Library/Preferences"
    static let qpeDir = base + "/QPE"
    static let defaultBundlePath = base + "/QPE/Default.bundle"
    static let systemBundleRoot = "/System/Library/Carrier Bundles/iPhone"

    /// 原版第 2 步的那 5 个顶层目录
    static let topDirs = [base, bundleLinks, libraryDir, prefsDir, overlayDir]

    static let bundleByMCCMNC: [String: String] = [
        "46000": "CMCC_cn.bundle",
        "46002": "CMCC_cn.bundle",
        "46007": "CMCC_cn.bundle",
        "46008": "CMCC_cn.bundle",
        "46001": "Unicom_cn.bundle",
        "46009": "Unicom_cn.bundle",
        "46011": "ChinaTelecom_USIM_cn.bundle",
        "46015": "CBN_cn.bundle",
    ]

    static let carrierOptions: [(title: String, mccmnc: String)] = [
        ("中国移动", "46000"),
        ("中国联通", "46001"),
        ("中国电信", "46011"),
        ("中国广电", "46015"),
    ]

    /// v2.8：分步开关（排查用）—— 每一项控制「一键锁定」流程里的一个步骤
    struct Options {
        var overrides = true   // 改 overrides 四键
        var derPri = true      // 改 der.pri
        var overlay = true     // 写 Overlay（carrier_N 链接 + IMS 三字段 + 5G 四键）
        var qpe = true         // QPE: Default.bundle + CarrierDefault 链接
        var lock = true        // 锁目录 0555 + uchg
        var bundle = true      // v2.9: 换 bundle（symlink → x80 副本）；关 = 用系统原版 bundle
    }

    /// 5G 四键
    static let switchKeys = [
        "Enable5GStandaloneByDefault",
        "Show5GStandaloneSwitch",
        "SupportsVoNR",
        "ShowVoNRSwitch",
    ]
    /// 跟着一起开的
    static let extraTrueKeys = [
        "Enable5GAutoByDefault",
        "Enable5GAutoAfterUpgrade",
        "Show5GSwitch",
        "ShowHighDataModeSwitch",
        "SupportsNRNSAInboundRoaming",
    ]
    /// 跟着一起关的（关掉「不支持」的警告）
    static let extraFalseKeys = [
        "Show5GWarningUnsupportedCarrier",
        "ShowVoNRWarningUnsupportedCarrier",
    ]
    /// v2.10：绕开「5G / 独立 5G 要运营商 entitlement」的门
    /// （CommCenter 里有 "5G Standalone disabled by entitlement" 的日志，
    ///   以及 Show5GStandaloneSwitchOnlyWhenEntitled / Enable5GOnlyWhenEntitled 两个键）
    static let entFalseKeys = [
        "Show5GStandaloneSwitchOnlyWhenEntitled",
        "Enable5GOnlyWhenEntitled",
    ]

    // MARK: - 小工具

    private static func okDict(_ v: Any?) -> Bool {
        guard let d = v as? [AnyHashable: Any] else { return false }
        return (d["ok"] as? Bool) ?? false
    }

    /// v2.12：把一次授权的结果拆开看——「拿到授权」不等于「能写」
    /// （v2.11 的日志显示 fid 授权后 symlink / plist 全部 EPERM）
    private struct GrantResult {
        var ok = false
        var writable = false
        var cls = "none"
    }

    private static func readGrant(_ v: Any?) -> GrantResult {
        guard let d = v as? [AnyHashable: Any] else { return GrantResult() }
        var r = GrantResult()
        r.ok = (d["ok"] as? Bool) ?? false
        r.cls = (d["tokenClass"] as? String) ?? "none"
        if let w = d["writable"] as? Bool {
            r.writable = w
        } else if let after = d["after"] as? [AnyHashable: Any], let w = after["writable"] as? Bool {
            r.writable = w
        }
        return r
    }

    static func isWritable(_ path: String) -> Bool {
        FileManager.default.isWritableFile(atPath: path)
    }

    static func grant(_ path: String, log: (String) -> Void) -> Bool {
        var anyOK = false
        var gotWritable = false
        let fid = readGrant(hd_fid_grant(path))
        if fid.ok {
            anyOK = true
            log("grant(fid) ok: \(path) class=\(fid.cls) writable=\(fid.writable)")
            if fid.writable { gotWritable = true }
        }
        if !gotWritable {
            let ph = readGrant(hd_photos_grant(path))
            if ph.ok {
                anyOK = true
                log("grant(photos) ok: \(path) writable=\(ph.writable)")
                if ph.writable { gotWritable = true }
            }
        }
        if !gotWritable {
            let bm = readGrant(hd_grant(path))
            if bm.ok {
                anyOK = true
                log("grant(bookmark) ok: \(path) class=\(bm.cls) writable=\(bm.writable)")
                if bm.writable { gotWritable = true }
            }
        }
        if gotWritable {
            log("  → 可写授权: \(path)")
            return true
        }
        if anyOK {
            // 能拿到授权但写不进：返回 true，让调用方继续按「可写吗」自己判断
            log("grant 只回只读: \(path)（isWritable=\(isWritable(path))）")
            return true
        }
        log("grant failed: \(path)")
        return false
    }

    /// 只走 photos 穿越（v2.4：fid 的 token 能读单文件但列不了目录时用）
    static func grantPhotos(_ path: String, log: (String) -> Void) -> Bool {
        if okDict(hd_photos_grant(path)) { log("grant(photos) ok: \(path)"); return true }
        log("grant(photos) failed: \(path)")
        return false
    }

    static func connect(log: (String) -> Void) -> Bool {
        if okDict(hd_connect()) { log("hotd0g connected"); return true }
        log("hotd0g connect failed")
        return false
    }

    static func carrierDescription() -> String {
        guard let info = hd_carrier_info() as? [AnyHashable: Any],
              (info["ok"] as? Bool) == true else {
            return "未找到（Documents / iCloud Drive 都没有可用书签）"
        }
        return "\(info["source"] ?? "?") (blob \(info["blobChars"] ?? 0))"
    }

    static func prepare(log: (String) -> Void) -> Bool {
        guard connect(log: log) else { return false }
        log("carrier: " + carrierDescription())
        var ok = grant(base, log: log)
        // carrier 可能还没就绪（iCloud Drive 刚登录 / Documents 第一次还没落盘）→ 重试一次
        if !ok {
            if hd_carrier_retry() {
                log("carrier 重试: " + carrierDescription())
                ok = grant(base, log: log)
            }
        }
        if !ok {
            _ = grant("/private/var/mobile/Library", log: log)
            ok = grant(base, log: log)
        }
        // v2.12：能读但不可写（v2.11 的 EPERM）→ 走父目录 + bookmark 再授一遍，直到 isWritable 为真
        if ok && !isWritable(base) {
            log("授权了但 base 不可写 → 授父目录 + bookmark 重试")
            _ = grant("/private/var/mobile/Library", log: log)
            _ = grant(base, log: log)
        }
        log("写权限: \(isWritable(base) ? "可写" : "不可写")  \(base)")
        return ok
    }

    // MARK: - 状态

    static func detectMCCMNC() -> String? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: overlayDir) else { return nil }
        var candidates: [String] = []
        for n in names.sorted() where n.hasPrefix("device+carrier+") && !n.hasPrefix("device+carrier+Default") {
            let rest = n.dropFirst("device+carrier+".count)
            let p = String(rest.prefix(5))
            if p.count == 5 && p.allSatisfy({ $0.isNumber }) && bundleByMCCMNC[p] != nil {
                candidates.append(p)
            }
        }
        // QPE 双卡时 Overlay 里还会有小白卡(eSIM)的海外运营商文件，优先选 460 开头的国内卡
        if let cn = candidates.first(where: { $0.hasPrefix("460") }) { return cn }
        return candidates.first
    }

    static func stateLines() -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        out.append("Carrier Bundles 目录: \(fm.fileExists(atPath: base) ? "可见" : "不可见（未授权）")")
        out.append("carrier: \(carrierDescription())")
        for s in 1...2 {
            let link = bundleLinks + "/Carrier\(s)Bundle.bundle"
            if let t = try? fm.destinationOfSymbolicLink(atPath: link) {
                let exists = fm.fileExists(atPath: t) ? "" : "  (目标不存在)"
                out.append("槽\(s): \(t)\(exists)")
            } else {
                out.append("槽\(s): 无 symlink")
            }
        }
        if let m = detectMCCMNC() {
            out.append("Overlay MCCMNC: \(m) → \(bundleByMCCMNC[m] ?? "未知")")
        } else {
            out.append("Overlay: 未检测到 device+carrier+ 文件")
        }
        out.append("QPE/Default.bundle: \(fm.fileExists(atPath: defaultBundlePath) ? "有" : "无")")
        return out
    }

    // MARK: - 目录 / 文件

    static func ensureDirs(log: (String) -> Void) {
        let fm = FileManager.default
        for d in [base, bundleLinks, overlayDir, iphoneDir, libraryDir, prefsDir] {
            if !fm.fileExists(atPath: d) {
                do { try fm.createDirectory(atPath: d, withIntermediateDirectories: true) }
                catch { log("mkdir failed: \(d): \(error.localizedDescription)") }
            }
        }
        // 原版第 2 步：5 个顶层目录 chmod 0755
        for d in topDirs {
            try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: d)
        }
        log("5 个目录已 chmod 0755")
    }

    static func installBundle(named bundle: String, log: (String) -> Void) -> String? {
        guard let res = Bundle.main.resourceURL else { log("no resourceURL"); return nil }
        let src = res.appendingPathComponent("x80").appendingPathComponent(bundle).path
        let dst = iphoneDir + "/" + bundle
        let fm = FileManager.default
        if !fm.fileExists(atPath: src) { log("x80 资源缺失: \(bundle)"); return nil }
        if fm.fileExists(atPath: dst) { try? fm.removeItem(atPath: dst) }
        do { try fm.copyItem(atPath: src, toPath: dst) }
        catch { log("copy x80 failed: \(error.localizedDescription)"); return nil }
        log("x80 已写入 \(dst)")
        return dst
    }

    static func replaceSymlink(link: String, target: String, log: (String) -> Void) -> Bool {
        let fm = FileManager.default
        if let old = try? fm.destinationOfSymbolicLink(atPath: link) {
            if old == target { return true }
            try? fm.removeItem(atPath: link)
        } else if fm.fileExists(atPath: link) {
            try? fm.removeItem(atPath: link)
        }
        do {
            try fm.createSymbolicLink(atPath: link, withDestinationPath: target)
            log("symlink \(link) → \(target)")
            return true
        } catch {
            log("symlink failed: \(error.localizedDescription)")
            return false
        }
    }

    static func saveOriginal(slot: Int) {
        let link = bundleLinks + "/Carrier\(slot)Bundle.bundle"
        let key = "origTarget\(slot)"
        if UserDefaults.standard.string(forKey: key) != nil { return }
        if let old = try? FileManager.default.destinationOfSymbolicLink(atPath: link) {
            UserDefaults.standard.set(old, forKey: key)
        }
    }

    static func restoreOriginal(slot: Int, log: (String) -> Void) {
        let key = "origTarget\(slot)"
        guard let old = UserDefaults.standard.string(forKey: key), !old.isEmpty else { return }
        let link = bundleLinks + "/Carrier\(slot)Bundle.bundle"
        if replaceSymlink(link: link, target: old, log: log) {
            UserDefaults.standard.removeObject(forKey: key)
            log("槽\(slot) symlink 已恢复 → \(old)")
        }
    }

    // MARK: - 第 4 步：QPE/Default.bundle + CarrierDefault.bundle

    @discardableResult
    static func installDefaultBundle(log: (String) -> Void) -> Bool {
        let fm = FileManager.default
        guard let res = Bundle.main.resourceURL else { return false }
        let src = res.appendingPathComponent("Default.bundle").path
        guard fm.fileExists(atPath: src) else { log("App 资源缺少 Default.bundle"); return false }
        if fm.fileExists(atPath: defaultBundlePath) {
            log("QPE: Default.bundle 已存在，跳过拷贝")
        } else {
            do {
                try fm.createDirectory(atPath: qpeDir, withIntermediateDirectories: true)
                try fm.copyItem(atPath: src, toPath: defaultBundlePath)
                log("QPE: Default.bundle 已拷贝")
            } catch {
                log("copy Default.bundle failed: \(error.localizedDescription)")
                return false
            }
        }
        let link = bundleLinks + "/CarrierDefault.bundle"
        return replaceSymlink(link: link, target: defaultBundlePath, log: log)
    }

    // MARK: - 第 5 步：Overlay/com.apple.carrier_N.plist

    static func carrierPlistName(slot: Int) -> String {
        slot == 1 ? "com.apple.carrier_1.plist" : "com.apple.carrier_2.plist"
    }

    /// "device+carrier+46011+V64+74.0.2.plist" → [74, 0, 2]
    static func overlayVersion(_ name: String) -> [Int] {
        var s = name
        if s.hasSuffix(".plist") { s = String(s.dropLast(6)) }
        guard let i = s.lastIndex(of: "+") else { return [] }
        return s[s.index(after: i)...].split(separator: ".").compactMap { Int($0) }
    }

    /// v2.11：取版本号最高的那份（之前按字典序取到 72.0.1，错了）
    static func findOverlayFile(mccmnc: String) -> String? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: overlayDir) else { return nil }
        let prefix = "device+carrier+" + mccmnc
        var best: String? = nil
        var bestV: [Int] = []
        for n in names.sorted() where n.hasPrefix(prefix) {
            let next = n.dropFirst(prefix.count).first
            guard next == nil || next == "+" else { continue }
            let v = overlayVersion(n)
            if best == nil || bestV.lexicographicallyPrecedes(v) {
                best = overlayDir + "/" + n
                bestV = v
            }
        }
        return best
    }

    // MARK: - 第六步：Overlay 的 IMSConfig.SIM

    @discardableResult
    static func updateOverlays(mccmnc: String, log: (String) -> Void) -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: overlayDir) else {
            log("cannot list Overlay"); return 0
        }
        let prefix = "device+carrier+" + mccmnc
        var changed = 0
        for n in names where n.hasPrefix(prefix) {
            let next = n.dropFirst(prefix.count).first
            guard next == nil || next == "+" else { continue }
            let path = overlayDir + "/" + n
            guard let data = fm.contents(atPath: path),
                  let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  var plist = obj as? [String: Any] else {
                log("cannot read \(n)"); continue
            }
            var ims = plist["IMSConfig"] as? [String: Any] ?? [:]
            var sim = ims["SIM"] as? [String: Any] ?? [:]
            let mcc = String(mccmnc.prefix(3))
            let mnc = String(mccmnc.dropFirst(2))
            sim["CarrierDomain"] = "ims.mnc\(mnc).mcc\(mcc).3gppnetwork.org"
            sim["impiFormat"] = "imsi@carrierDomain"
            sim["impuFormat"] = ["imsi@carrierDomain"]
            ims["SIM"] = sim
            plist["IMSConfig"] = ims
            // v2.9：Overlay 这份 plist 也是 overrides 结构，把 5G 四键一起写进去
            var swHit = 0
            for k in switchKeys + extraTrueKeys where (plist[k] as? Bool) != true {
                plist[k] = true; swHit += 1
            }
            for k in extraFalseKeys where (plist[k] as? Bool) != false {
                plist[k] = false; swHit += 1
            }
            for k in entFalseKeys where (plist[k] as? Bool) != false {
                plist[k] = false; swHit += 1
            }
            guard let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) else { continue }
            do {
                try out.write(to: URL(fileURLWithPath: path), options: .atomic)
                changed += 1
                log("overlay updated: \(n)（5G 四键 \(swHit) 项）")
                let saNow = (plist["Show5GStandaloneSwitch"] as? Bool) ?? false
                let vonrNow = (plist["ShowVoNRSwitch"] as? Bool) ?? false
                log("  → Show5GStandaloneSwitch=\(saNow) ShowVoNRSwitch=\(vonrNow)")
            } catch {
                log("write \(n) failed: \(error.localizedDescription)")
            }
        }
        return changed
    }

    // MARK: - 四键 / 能力组补丁

    /// overrides_*.plist：5G 四键 + 相关开关
    @discardableResult
    static func patchOverrides(bundlePath: String, log: (String) -> Void) -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: bundlePath) else { return 0 }
        var changed = 0
        for n in names where n.hasPrefix("overrides_") && n.hasSuffix(".plist") {
            let p = bundlePath + "/" + n
            guard let data = fm.contents(atPath: p),
                  let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  var plist = obj as? [String: Any] else { continue }
            var hit = 0
            for k in switchKeys + extraTrueKeys where (plist[k] as? Bool) != true {
                plist[k] = true; hit += 1
            }
            for k in extraFalseKeys where (plist[k] as? Bool) != false {
                plist[k] = false; hit += 1
            }
            for k in entFalseKeys where (plist[k] as? Bool) != false {
                plist[k] = false; hit += 1
            }
            guard hit > 0 else { continue }
            guard let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) else { continue }
            do {
                try out.write(to: URL(fileURLWithPath: p), options: .atomic)
                changed += 1
                log("四键: \(n) 已改 \(hit) 项")
            } catch {
                log("write \(n) failed: \(error.localizedDescription)")
            }
        }
        return changed
    }

    /// der.pri：把 enable_nr_hplmn_band_restriction 置 0（uint32 值，紧跟名字后面的
    /// `9f ae 73 04 <4 字节 LE>`；x80 里本来就是 0，手动换的 bundle 不一定）
    @discardableResult
    static func patchDerPri(bundlePath: String, log: (String) -> Void) -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: bundlePath) else { return 0 }
        let needle = Array("enable_nr_hplmn_band_restriction".utf8)
        var changed = 0
        for n in names where n.hasSuffix(".der.pri") {
            let p = bundlePath + "/" + n
            guard let data = fm.contents(atPath: p) else { continue }
            var bytes = [UInt8](data)
            var pos = 0
            var hits = 0
            while pos + needle.count + 8 <= bytes.count {
                var found = -1
                var i = pos
                while i + needle.count <= bytes.count {
                    if bytes[i] == needle[0] && Array(bytes[i..<(i + needle.count)]) == needle {
                        found = i; break
                    }
                    i += 1
                }
                if found < 0 { break }
                let v = found + needle.count
                if v + 8 <= bytes.count && bytes[v] == 0x9F && bytes[v + 1] == 0xAE &&
                   bytes[v + 2] == 0x73 && bytes[v + 3] == 0x04 {
                    if bytes[v + 4] != 0 || bytes[v + 5] != 0 || bytes[v + 6] != 0 || bytes[v + 7] != 0 {
                        bytes[v + 4] = 0; bytes[v + 5] = 0; bytes[v + 6] = 0; bytes[v + 7] = 0
                        hits += 1
                    }
                }
                pos = found + needle.count
            }
            if hits > 0 {
                do {
                    try Data(bytes).write(to: URL(fileURLWithPath: p), options: .atomic)
                    changed += hits
                    log("der.pri: \(n) enable_nr_hplmn_band_restriction → 0")
                } catch {
                    log("der.pri write failed: \(error.localizedDescription)")
                }
            }
        }
        return changed
    }

    // MARK: - 锁定 / 解锁

    static func allPaths() -> [String] {
        let fm = FileManager.default
        var out = [base]
        if let e = fm.enumerator(atPath: base) {
            for case let p as String in e { out.append(base + "/" + p) }
        }
        return out
    }

    @discardableResult
    static func lockTree(log: (String) -> Void) -> Bool {
        let fm = FileManager.default
        let paths = allPaths()
        var ok = true
        for p in paths.reversed() {
            try? fm.setAttributes([.immutable: false], ofItemAtPath: p)
            do {
                try fm.setAttributes([.posixPermissions: NSNumber(value: 0o555)], ofItemAtPath: p)
            } catch { ok = false; log("chmod 0555 failed: \(p)") }
            do {
                try fm.setAttributes([.immutable: true], ofItemAtPath: p)
            } catch { log("uchg failed: \(p)") }
        }
        log("已锁定 \(paths.count) 个路径（0555 + uchg）")
        return ok
    }

    @discardableResult
    static func unlockTree(log: (String) -> Void) -> Bool {
        let fm = FileManager.default
        let paths = allPaths()
        var bad = 0
        for p in paths {
            // v2.12：uchg 用 chflags(2) 直接清（Cocoa 的 .immutable 失败是静默的）
            _ = chflags(p, 0)
            do { try fm.setAttributes([.immutable: false], ofItemAtPath: p) } catch { bad += 1 }
        }
        for p in paths {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: p, isDirectory: &isDir)
            let mode: mode_t = isDir.boolValue ? 0o755 : 0o644
            do { try fm.setAttributes([.posixPermissions: NSNumber(value: Int(mode))], ofItemAtPath: p) } catch {
                bad += 1
                if bad <= 6 { log("unlock 失败: \(p): \(error.localizedDescription)") }
            }
            _ = chmod(p, mode)
        }
        log("已解锁 \(paths.count) 个路径（0755 / 0644）" + (bad > 0 ? "，失败 \(bad)" : ""))
        // v2.12：把顶层目录的权限/不可变标志打出来，方便定位写不进去的原因
        for d in topDirs {
            if let a = try? fm.attributesOfItem(atPath: d) {
                let m = (a[.posixPermissions] as? NSNumber)?.intValue ?? -1
                let im = (a[.immutable] as? NSNumber)?.boolValue ?? false
                log("  \(d): mode=\(String(m, radix: 8)) immutable=\(im) writable=\(isWritable(d))")
            } else {
                log("  \(d): 属性读取失败")
            }
        }
        return bad == 0
    }

    // MARK: - 写入的公共后半段：改链 + QPE + overlay + 锁定

    private static func commit(slot: Int, mccmnc: String, bundlePath: String?, options: Options, log: (String) -> Void) -> Bool {
        if let bp = bundlePath {
            saveOriginal(slot: slot)
            let link = bundleLinks + "/Carrier\(slot)Bundle.bundle"
            guard replaceSymlink(link: link, target: bp, log: log) else { return false }
        } else {
            log("不换 bundle：symlink 恢复系统原版")
            restoreOriginal(slot: slot, log: log)
        }

        if options.qpe {
            _ = installDefaultBundle(log: log)
        } else {
            log("跳过 QPE（Default.bundle / CarrierDefault）")
        }

        if mccmnc.isEmpty {
            log("跳过 Overlay（未知 MCCMNC）")
        } else if options.overlay {
            if let ov = findOverlayFile(mccmnc: mccmnc) {
                let plistLink = overlayDir + "/" + carrierPlistName(slot: slot)
                _ = replaceSymlink(link: plistLink, target: ov, log: log)
            } else {
                log("未找到 \(mccmnc) 的 Overlay 文件")
            }
            _ = updateOverlays(mccmnc: mccmnc, log: log)
        } else {
            log("跳过 Overlay（步骤开关已关）")
        }

        if options.lock { return lockTree(log: log) }
        log("跳过锁目录（步骤开关已关）")
        return true
    }

    // MARK: - 一键锁定

    static func autoLock(slot: Int, carrierIndex: Int, options: Options = Options(), log: (String) -> Void) -> Bool {
        guard prepare(log: log) else { return false }
        _ = unlockTree(log: log)
        ensureDirs(log: log)

        var mccmnc: String?
        if carrierIndex == 0 {
            mccmnc = detectMCCMNC()
            if mccmnc == nil { log("无法自动检测 MCCMNC，请手动选择运营商") }
        } else {
            mccmnc = carrierOptions[carrierIndex - 1].mccmnc
        }
        guard let m = mccmnc, let bundle = bundleByMCCMNC[m] else {
            log("未知 MCCMNC"); return false
        }
        log("目标: \(bundle) (mccmnc \(m))")

        if options.bundle {
            guard let dst = installBundle(named: bundle, log: log) else { return false }
            if options.overrides { _ = patchOverrides(bundlePath: dst, log: log) } else { log("跳过 overrides 四键（步骤开关已关）") }
            if options.derPri { _ = patchDerPri(bundlePath: dst, log: log) } else { log("跳过 der.pri（步骤开关已关）") }
            return commit(slot: slot, mccmnc: m, bundlePath: dst, options: options, log: log)
        } else {
            log("跳过换 bundle（用系统原版 bundle）")
            return commit(slot: slot, mccmnc: m, bundlePath: nil, options: options, log: log)
        }
    }

    // MARK: - 手动替换

    static func manualLock(slot: Int, carrierIndex: Int, options: Options = Options(), urls: [URL], log: (String) -> Void) -> Bool {
        guard prepare(log: log) else { return false }
        _ = unlockTree(log: log)
        ensureDirs(log: log)
        guard !urls.isEmpty else { log("未选择文件"); return false }

        var bundleName: String?
        if carrierIndex > 0 {
            bundleName = bundleByMCCMNC[carrierOptions[carrierIndex - 1].mccmnc]
        } else if let m = detectMCCMNC() {
            bundleName = bundleByMCCMNC[m]
        }
        guard var bn = bundleName else { log("未能确定目标 bundle（请选择运营商）"); return false }

        var mccmnc: String
        if carrierIndex > 0 {
            mccmnc = carrierOptions[carrierIndex - 1].mccmnc
        } else {
            mccmnc = detectMCCMNC() ?? ""
        }

        let fm = FileManager.default
        // 先处理 .bundle 文件夹（整包替换）
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue, name.hasSuffix(".bundle") {
                let dst = iphoneDir + "/" + name
                if fm.fileExists(atPath: dst) { try? fm.removeItem(atPath: dst) }
                do {
                    try fm.copyItem(atPath: url.path, toPath: dst)
                    bn = name
                    log("已替换 bundle: \(name)")
                } catch { log("复制文件夹失败: \(name): \(error.localizedDescription)") }
            }
        }

        let bundlePath = iphoneDir + "/" + bn
        if !fm.fileExists(atPath: bundlePath) {
            // 没有现成 bundle → 用 x80 铺底
            guard installBundle(named: bn, log: log) != nil else { return false }
        }

        // 再处理单文件（覆盖进 bundle）
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                let dst = bundlePath + "/" + name
                try? fm.removeItem(atPath: dst)
                do {
                    try fm.copyItem(atPath: url.path, toPath: dst)
                    log("已替换文件: \(name) → \(bn)/")
                } catch { log("复制文件失败: \(name): \(error.localizedDescription)") }
            }
        }

        if options.overrides { _ = patchOverrides(bundlePath: bundlePath, log: log) } else { log("跳过 overrides 四键（步骤开关已关）") }
        if options.derPri { _ = patchDerPri(bundlePath: bundlePath, log: log) } else { log("跳过 der.pri（步骤开关已关）") }

        if mccmnc.isEmpty { log("warning: 未确定 MCCMNC，Overlay 那步会跳过") }
        return commit(slot: slot, mccmnc: mccmnc, bundlePath: bundlePath, options: options, log: log)
    }

    // MARK: - 解锁

    static func unlock(slot: Int, log: (String) -> Void) {
        guard prepare(log: log) else { log("授权失败，无法解锁"); return }
        _ = unlockTree(log: log)
        restoreOriginal(slot: slot, log: log)
    }
}

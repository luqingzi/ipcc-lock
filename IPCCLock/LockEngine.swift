//
//  LockEngine.swift
//  IPCCLock
//
//  复刻 LockIPCC27 的 IPCC 锁定逻辑（Swift 版 + hotd0g 授权）：
//    /private/var/mobile/Library/Carrier Bundles
//      ├── BundleLinks/   Carrier1Bundle.bundle / Carrier2Bundle.bundle（符号链接）
//      ├── Overlay/       device+carrier+<mccmnc>+….plist（每 SIM 的 IMS 配置）
//      ├── iPhone/        我们自己写入的运营商 bundle 副本（x80 或手动选的文件）
//      ├── Library/Preferences/
//      └── Library/
//

import Foundation

enum LockEngine {

    static let base = "/private/var/mobile/Library/Carrier Bundles"
    static let bundleLinks = base + "/BundleLinks"
    static let overlayDir = base + "/Overlay"
    static let iphoneDir = base + "/iPhone"
    static let libraryDir = base + "/Library"
    static let prefsDir = base + "/Library/Preferences"
    static let systemBundleRoot = "/System/Library/Carrier Bundles/iPhone"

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

    // MARK: - 小工具

    private static func okDict(_ v: Any?) -> Bool {
        guard let d = v as? [AnyHashable: Any] else { return false }
        return (d["ok"] as? Bool) ?? false
    }

    static func grant(_ path: String, log: (String) -> Void) -> Bool {
        if okDict(hd_fid_grant(path)) { log("grant(fid) ok: \(path)"); return true }
        if okDict(hd_photos_grant(path)) { log("grant(photos) ok: \(path)"); return true }
        if okDict(hd_grant(path)) { log("grant(bookmark) ok: \(path)"); return true }
        log("grant failed: \(path)")
        return false
    }

    static func connect(log: (String) -> Void) -> Bool {
        if okDict(hd_connect()) { log("hotd0g connected"); return true }
        log("hotd0g connect failed")
        return false
    }

    static func prepare(log: (String) -> Void) -> Bool {
        guard connect(log: log) else { return false }
        if grant(base, log: log) { return true }
        _ = grant("/private/var/mobile/Library", log: log)
        return grant(base, log: log)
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
        return out
    }

    // MARK: - 目录 / 文件

    static func ensureDirs(log: (String) -> Void) {
        let fm = FileManager.default
        for d in [base, bundleLinks, overlayDir, iphoneDir, libraryDir, prefsDir] {
            if fm.fileExists(atPath: d) { continue }
            do { try fm.createDirectory(atPath: d, withIntermediateDirectories: true) }
            catch { log("mkdir failed: \(d): \(error.localizedDescription)") }
        }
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

    // MARK: - Overlay（IMS 注册代码）

    @discardableResult
    static func updateOverlays(log: (String) -> Void) -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: overlayDir) else {
            log("cannot list Overlay"); return 0
        }
        var changed = 0
        for n in names where n.hasPrefix("device+carrier+") && !n.hasPrefix("device+carrier+Default") {
            let rest = String(n.dropFirst("device+carrier+".count))
            guard rest.count >= 5 else { continue }
            let mccmnc = String(rest.prefix(5))
            // 只改国内运营商的 overlay（QPE 双卡时小白卡的海外 overlay 不动）
            guard mccmnc.allSatisfy({ $0.isNumber }), bundleByMCCMNC[mccmnc] != nil else { continue }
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
            guard let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) else { continue }
            do {
                try out.write(to: URL(fileURLWithPath: path), options: .atomic)
                changed += 1
                log("overlay updated: \(n)")
            } catch {
                log("write \(n) failed: \(error.localizedDescription)")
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
        for p in paths { try? fm.setAttributes([.immutable: false], ofItemAtPath: p) }
        for p in paths {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: p, isDirectory: &isDir)
            let perm = NSNumber(value: isDir.boolValue ? 0o755 : 0o644)
            try? fm.setAttributes([.posixPermissions: perm], ofItemAtPath: p)
        }
        log("已解锁 \(paths.count) 个路径（0755 / 0644）")
        return true
    }

    // MARK: - 一键锁定

    static func autoLock(slot: Int, carrierIndex: Int, log: (String) -> Void) -> Bool {
        guard prepare(log: log) else { return false }
        ensureDirs(log: log)
        _ = unlockTree(log: log)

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

        guard let dst = installBundle(named: bundle, log: log) else { return false }

        saveOriginal(slot: slot)
        let link = bundleLinks + "/Carrier\(slot)Bundle.bundle"
        guard replaceSymlink(link: link, target: dst, log: log) else { return false }

        _ = updateOverlays(log: log)
        return lockTree(log: log)
    }

    // MARK: - 手动替换

    static func manualLock(slot: Int, carrierIndex: Int, urls: [URL], log: (String) -> Void) -> Bool {
        guard prepare(log: log) else { return false }
        ensureDirs(log: log)
        _ = unlockTree(log: log)
        guard !urls.isEmpty else { log("未选择文件"); return false }

        var bundleName: String?
        if carrierIndex > 0 {
            bundleName = bundleByMCCMNC[carrierOptions[carrierIndex - 1].mccmnc]
        } else if let m = detectMCCMNC() {
            bundleName = bundleByMCCMNC[m]
        }
        guard var bn = bundleName else { log("未能确定目标 bundle（请选择运营商）"); return false }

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

        saveOriginal(slot: slot)
        let link = bundleLinks + "/Carrier\(slot)Bundle.bundle"
        guard replaceSymlink(link: link, target: bundlePath, log: log) else { return false }

        _ = updateOverlays(log: log)
        return lockTree(log: log)
    }

    // MARK: - 解锁

    static func unlock(slot: Int, log: (String) -> Void) {
        guard prepare(log: log) else { log("授权失败，无法解锁"); return }
        _ = unlockTree(log: log)
        restoreOriginal(slot: slot, log: log)
    }
}

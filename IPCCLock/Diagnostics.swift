//
//  Diagnostics.swift
//  IPCCLock
//
//  v2.2 只读诊断：
//  1) 借 hotd0g 的授权读 /private/var/mobile/Library/Preferences，看 CommCenter 偏好里 5G / SA 相关的键；
//  2) 试连 CommCenter 的 XPC 服务（mobile-helper-rest 等），看沙盒是否允许 mach-lookup。
//

import Foundation
import SQLite3

enum Diagnostics {

    static let prefsDir = "/private/var/mobile/Library/Preferences"

    // MARK: - CommCenter 偏好

    static func commCenterPrefs(log: (String) -> Void) -> [String] {
        var out: [String] = []
        if !LockEngine.connect(log: log) {
            out.append("hotd0g 连接失败（先看别的日志）")
            return out
        }

        var ok = LockEngine.grant(prefsDir, log: log)
        if !ok {
            out.append("直授 Preferences 失败 → 改授父目录 /private/var/mobile/Library")
            ok = LockEngine.grant("/private/var/mobile/Library", log: log)
        }
        out.append("grant(Preferences) → \(ok)")

        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: prefsDir) else {
            out.append("列 Preferences 失败（errno \(errno)）")
            return out
        }
        let hit = names.filter {
            let l = $0.lowercased()
            return l.contains("commcenter") || l.contains("cellular") || l.contains("telephony")
                || l.contains("lasd") || l.contains("regulatory") || l.contains("baseband")
        }.sorted()
        out.append("Preferences 里 commcenter/cellular/telephony 相关：\(hit.count) 个")
        for n in hit.prefix(24) { out.append("  " + n) }

        for n in hit {
            let l = n.lowercased()
            if l.contains("commcenter") || l.contains("telephonyutilities") || l.contains("lasd")
                || l.contains("regulatory") || l.contains("baseband") {
                dump(prefsDir + "/" + n, tag: n, out: &out)
            }
        }

        // v2.10：看 Overlay 里写进去的 5G / entitlement 键
        overlaySummary(out: &out)

        // v2.4：v2.3 用 grant(fid) 拿到了但列不了目录 → 改走 photos 穿越再试
        for w in ["/private/var/wireless/Library/Preferences", "/private/var/wireless/Library"] {
            let g = LockEngine.grant(w, log: log)
            var names: [String]? = g ? (try? fm.contentsOfDirectory(atPath: w)) : nil
            if names == nil {
                let p = LockEngine.grantPhotos(w, log: log)
                out.append("grant-photos(\(w)) → \(p)")
                if p { names = try? fm.contentsOfDirectory(atPath: w) }
            }
            out.append("grant(\(w)) → \(g)")
            guard let ws = names else {
                out.append("\(w): 列目录失败（errno \(errno)）")
                continue
            }
            out.append("\(w): \(ws.count) 个条目")
            for n in ws.sorted() { out.append("  · " + n) }
            for n in ws.sorted() where n.lowercased().contains("commcenter") || n.lowercased().contains("carrier")
                || n.lowercased().contains("telephon") || n.lowercased().contains("cellular") {
                dump(w + "/" + n, tag: "W/\(n)", out: &out)
            }
        }

        // v2.4：CommCenter 字符串里点名的无线目录文件，逐个试读
        let wFiles = [
            "/private/var/wireless/Library/CommCenter.KeepAlive.Enabled",
            "/private/var/wireless/Library/LASD/lasdnr.db",
            "/private/var/wireless/Library/LASD/lasdlte.db",
            "/private/var/wireless/Library/LASD/lasdgsm.db",
            "/private/var/wireless/Library/LASD/lasdumts.db",
            "/private/var/wireless/Library/LASD/lasdcdma.db",
            "/private/var/wireless/Library/LASD/lasdscdma.db"
        ]
        for f in wFiles {
            let g = LockEngine.grant(f, log: log) || LockEngine.grantPhotos(f, log: log)
            if !g { out.append("\(f): grant 失败（仍试直接读）") }
            if !fm.fileExists(atPath: f) { out.append("\(f): 不存在"); continue }
            let raw = tryReadRaw(f)
            out.append("\(f): 直接 open → " + raw)
            log("[diag] \(f): 直接 open → \(raw)")
            if f.hasSuffix(".db") && raw.hasPrefix("open 成功") {
                dumpSQLite(f, out: &out)
            }
        }
        return out
    }

    // MARK: - Overlay 现状（v2.10）

    static func overlaySummary(out: inout [String]) {
        let dir = LockEngine.overlayDir
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else {
            out.append("Overlay 列目录失败（errno \(errno)）")
            return
        }
        out.append("Overlay 目录: \(names.count) 项")
        for n in names.sorted() { out.append("  · " + n) }
        let want = [
            "Show5GSwitch", "Show5GStandaloneSwitch", "Enable5GStandaloneByDefault",
            "Enable5GAutoByDefault", "Enable5GAutoAfterUpgrade", "Enable5GStandaloneAfterUpgrade",
            "ShowHighDataModeSwitch", "SupportsVoNR", "ShowVoNRSwitch",
            "Show5GWarningUnsupportedCarrier", "ShowVoNRWarningUnsupportedCarrier",
            "SupportsNRNSAInboundRoaming", "SupportsNRNSA",
            "Show5GStandaloneSwitchOnlyWhenEntitled", "Enable5GOnlyWhenEntitled",
            "DerPriFileName", "DerPriFileVersion"
        ]
        for n in names.sorted() where n.hasPrefix("device+carrier+") {
            guard let d = fm.contents(atPath: dir + "/" + n),
                  let obj = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil),
                  let plist = obj as? [String: Any] else {
                out.append("  \(n): 读失败/非 plist")
                continue
            }
            out.append("  \(n): \(d.count)B \(plist.count) 键")
            for k in want {
                if let v = plist[k] { out.append("    \(k) = \(preview(v, limit: 120))") }
            }
            if let ims = plist["IMSConfig"] as? [String: Any],
               let sim = ims["SIM"] as? [String: Any] {
                out.append("    IMSConfig.SIM = \(preview(sim, limit: 220))")
            }
        }
    }

    static func dump(_ path: String, tag: String, out: inout [String]) {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            out.append("\(tag): 读失败（errno \(errno)）")
            return
        }
        guard let obj = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) else {
            out.append("\(tag): 非 plist，\(d.count) 字节")
            return
        }
        if let dict = obj as? [String: Any] {
            out.append("\(tag): \(d.count)B 字典 \(dict.count) 键")
            for (k, v) in dict.sorted(by: { $0.key < $1.key }).prefix(80) {
                out.append("  \(k) = \(preview(v, limit: 260))")
            }
        } else if let arr = obj as? [Any] {
            out.append("\(tag): \(d.count)B 数组 \(arr.count) 项")
            for (i, v) in arr.prefix(30).enumerated() {
                out.append("  [\(i)] = \(preview(v, limit: 200))")
            }
        } else {
            out.append("\(tag): \(d.count)B \(preview(obj))")
        }
    }

    static func preview(_ v: Any, limit: Int = 180) -> String {
        var s = "\(v)"
        if s.count > limit { s = String(s.prefix(limit)) + "…" }
        return s
    }

    // MARK: - CommCenter XPC 探测

    static func probeXPC(log: (String) -> Void) -> [String] {
        let services = [
            "com.apple.commcenter.mobile-helper-rest",
            "com.apple.commcenter.xpc",
            "com.apple.commcenter.coretelephony.xpc"
        ]
        var out: [String] = []
        for svc in services {
            let sem = DispatchSemaphore(value: 0)
            var res: [AnyHashable: Any] = [:]
            rp_probe(svc) { d in
                res = d ?? [:]
                sem.signal()
            }
            if sem.wait(timeout: .now() + 8) == .timedOut {
                out.append("\(svc): 整体超时(8s)")
                continue
            }
            let kind = (res["kind"] as? String) ?? ""
            let stage = (res["stage"] as? String) ?? ""
            let err = (res["err"] as? String) ?? ""
            let pid = (res["peerPid"] as? NSNumber)?.intValue ?? -1
            if kind == "reply" {
                out.append("\(svc): 有回复 ✅ (peer pid \(pid))")
            } else if kind == "error" {
                out.append("\(svc): ✖︎ \(err) (peer pid \(pid))")
            } else {
                out.append("\(svc): \(stage)")
            }
            if let desc = res["description"] as? String, !desc.isEmpty {
                out.append("    \(String(desc.prefix(200)))")
            }
            log("[diag] \(svc) → \(kind.isEmpty ? stage : kind) \(err)")
        }
        return out
    }

    // MARK: - 直读（绕过 grant 的失败，看 POSIX open 到底给不给）

    static func tryReadRaw(_ path: String) -> String {
        let fd = open(path, O_RDONLY)
        if fd < 0 { return "open 失败 errno \(errno)" }
        defer { close(fd) }
        var buf = [UInt8](repeating: 0, count: 16)
        let n = read(fd, &buf, 16)
        if n < 0 { return "read 失败 errno \(errno)" }
        return "open 成功，read \(n) 字节: " + buf.prefix(Int(n)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - SQLite（LASD 的 NR / LTE 库）

    static func dumpSQLite(_ path: String, out: inout [String]) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = db else {
            out.append("\(path): sqlite 打开失败")
            if db != nil { sqlite3_close(db) }
            return
        }
        defer { sqlite3_close(db) }
        var st: OpaquePointer?
        var tables: [String] = []
        if sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table'", -1, &st, nil) == SQLITE_OK,
           let st = st {
            while sqlite3_step(st) == SQLITE_ROW {
                if let c = sqlite3_column_text(st, 0) { tables.append(String(cString: c)) }
            }
            sqlite3_finalize(st)
        }
        out.append("\(path): sqlite \(tables.count) 表 → \(tables.prefix(20).joined(separator: ", "))")
        for t in tables.prefix(12) {
            var cq: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \"\(t)\"", -1, &cq, nil) == SQLITE_OK, let cq = cq {
                if sqlite3_step(cq) == SQLITE_ROW {
                    out.append("  \(t): \(sqlite3_column_int64(cq, 0)) 行")
                }
                sqlite3_finalize(cq)
            }
            var q: OpaquePointer?
            let sql = "SELECT * FROM \"\(t)\" LIMIT 10"
            guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK, let q = q else { continue }
            let n = sqlite3_column_count(q)
            var row = 0
            while sqlite3_step(q) == SQLITE_ROW {
                var cells: [String] = []
                for i in 0..<n {
                    if let c = sqlite3_column_text(q, i) { cells.append(String(cString: c)) } else { cells.append("∅") }
                }
                out.append("  \(t)[\(row)] \(String(cells.joined(separator: " | ").prefix(220)))")
                row += 1
            }
            sqlite3_finalize(q)
            if row == 0 { out.append("  \(t): 空表") }
        }
    }
}

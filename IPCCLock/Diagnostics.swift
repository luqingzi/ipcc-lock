//
//  Diagnostics.swift
//  IPCCLock
//
//  v2.2 只读诊断：
//  1) 借 hotd0g 的授权读 /private/var/mobile/Library/Preferences，看 CommCenter 偏好里 5G / SA 相关的键；
//  2) 试连 CommCenter 的 XPC 服务（mobile-helper-rest 等），看沙盒是否允许 mach-lookup。
//

import Foundation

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
        }.sorted()
        out.append("Preferences 里 commcenter/cellular/telephony 相关：\(hit.count) 个")
        for n in hit.prefix(24) { out.append("  " + n) }

        for n in hit {
            let l = n.lowercased()
            if l.contains("commcenter") || l.contains("telephonyutilities") {
                dump(prefsDir + "/" + n, tag: n, out: &out)
            }
        }

        // v2.3：/private/var/wireless 也是 CommCenter 的地盘，试穿一下
        for w in ["/private/var/wireless/Library/Preferences", "/private/var/wireless/Library"] {
            let g = LockEngine.grant(w, log: log)
            out.append("grant(\(w)) → \(g)")
            guard g, let ws = try? fm.contentsOfDirectory(atPath: w) else { continue }
            out.append("\(w): \(ws.count) 个条目")
            for n in ws.sorted() where n.lowercased().contains("commcenter") || n.lowercased().contains("carrier")
                || n.lowercased().contains("telephon") || n.lowercased().contains("cellular") {
                dump(w + "/" + n, tag: "W/\(n)", out: &out)
            }
        }
        return out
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
}

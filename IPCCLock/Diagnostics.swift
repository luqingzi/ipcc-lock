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

        for n in hit.filter({ $0.lowercased().contains("commcenter") }).prefix(3) {
            let p = prefsDir + "/" + n
            guard let d = try? Data(contentsOf: URL(fileURLWithPath: p)) else {
                out.append("\(n): 读失败（errno \(errno)）")
                continue
            }
            guard let obj = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) else {
                out.append("\(n): 非 plist，\(d.count) 字节")
                continue
            }
            out.append("\(n): \(d.count) 字节")
            if let dict = obj as? [String: Any] {
                out.append("  顶层键 \(dict.count) 个")
                for (k, v) in dict.sorted(by: { $0.key < $1.key }) {
                    let lk = k.lowercased()
                    if lk.contains("5g") || lk.contains("standalone") || lk.contains("sa_")
                        || lk.contains("_sa") || lk.contains("nr_") || lk.contains("rat") {
                        out.append("  \(k) = \(preview(v))")
                    }
                }
            } else {
                out.append("  顶层类型 \(type(of: obj))")
            }
        }
        return out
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

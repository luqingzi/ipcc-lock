//
//  NetworkMonitor.swift
//  IPCCLock
//
//  读取当前无线接入技术（RAT），区分 5G SA（独立组网，真 5G）和 5G NSA（非独立组网，假 5G）。
//

import Foundation
import CoreTelephony

final class NetworkMonitor: ObservableObject {
    /// 每条线路一行：线路 1（中国电信 46011）: 5G NSA（非独立组网 · 假 5G）
    @Published var lines: [String] = []
    /// 一句话结论
    @Published var summary: String = "读取中…"

    private let info = CTTelephonyNetworkInfo()
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        refresh()
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let rats = info.serviceCurrentRadioAccessTechnology ?? [:]
        let subs = info.serviceSubscriberCellularProviders ?? [:]
        let keys = rats.keys.sorted()

        var out: [String] = []
        var sawSA = false
        var sawNSA = false

        for (i, k) in keys.enumerated() {
            let rat = rats[k]
            switch Self.kind(rat) {
            case .sa: sawSA = true
            case .nsa: sawNSA = true
            default: break
            }

            var who = ""
            if let c = subs[k] {
                let name = c.carrierName ?? ""
                let mcc = c.mobileCountryCode ?? ""
                let mnc = c.mobileNetworkCode ?? ""
                if !name.isEmpty || !mcc.isEmpty {
                    who = "（\(name) \(mcc)\(mnc)）"
                }
            }
            out.append("线路 \(i + 1)\(who): " + Self.text(rat))
        }

        if out.isEmpty {
            out.append("没有读到线路信息（插卡后自动刷新）")
        }

        let sum: String
        if sawSA && sawNSA {
            sum = "有 SA 也有 NSA（看上面是哪条线路）"
        } else if sawSA {
            sum = "当前 5G = SA（独立组网 · 真 5G）"
        } else if sawNSA {
            sum = "当前 5G = NSA（非独立组网 · 假 5G）"
        } else {
            sum = "当前没有 5G（SA / NSA 都没出现）"
        }

        let newLines = out
        if Thread.isMainThread {
            self.lines = newLines
            self.summary = sum
        } else {
            DispatchQueue.main.async {
                self.lines = newLines
                self.summary = sum
            }
        }
    }

    // MARK: - RAT 判定

    enum Kind { case sa, nsa, other, none }

    static func kind(_ rat: String?) -> Kind {
        guard let rat = rat else { return .none }
        if rat == "CTRadioAccessTechnologyNRNSA" || rat == "NRNSA" { return .nsa }
        if rat == "CTRadioAccessTechnologyNR" || rat == "NR" { return .sa }
        return .other
    }

    static func text(_ rat: String?) -> String {
        switch kind(rat) {
        case .sa: return "5G SA（独立组网 · 真 5G）"
        case .nsa: return "5G NSA（非独立组网 · 假 5G）"
        case .none: return "无信号 / 未知"
        case .other: return otherText(rat)
        }
    }

    static func otherText(_ rat: String?) -> String {
        guard let rat = rat else { return "未知" }
        switch rat {
        case "CTRadioAccessTechnologyLTE": return "4G LTE"
        case "CTRadioAccessTechnologyWCDMA": return "3G WCDMA"
        case "CTRadioAccessTechnologyHSDPA": return "3G HSDPA"
        case "CTRadioAccessTechnologyHSUPA": return "3G HSUPA"
        case "CTRadioAccessTechnologyCDMA1x": return "2G CDMA 1x"
        case "CTRadioAccessTechnologyCDMAEVDORev0": return "3G EVDO Rev0"
        case "CTRadioAccessTechnologyCDMAEVDORevA": return "3G EVDO RevA"
        case "CTRadioAccessTechnologyCDMAEVDORevB": return "3G EVDO RevB"
        case "CTRadioAccessTechnologyeHRPD": return "3G eHRPD"
        case "CTRadioAccessTechnologyGPRS": return "2G GPRS"
        case "CTRadioAccessTechnologyEdge": return "2G EDGE"
        default: return rat
        }
    }
}

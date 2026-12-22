//
//  AppModel.swift
//  IPCCLock
//
//  UI 状态 + 后台执行入口。
//

import Foundation
import SwiftUI

final class AppModel: ObservableObject {
    @Published var log = ""
    @Published var busy = false
    @Published var mode = 0            // 0 = 一键锁定, 1 = 手动替换
    @Published var slot = 1            // 1 = 卡1, 2 = 卡2
    @Published var carrierIndex = 0    // 0 = 自动检测, 1..4 = carrierOptions
    @Published var stateLines: [String] = []
    @Published var picked: [URL] = []
    @Published var showPicker = false
    @Published var diagLines: [String] = []

    // v2.8 分步开关（排查用）
    @Published var optOverrides = true
    @Published var optDerPri = true
    @Published var optOverlay = true
    @Published var optQPE = true
    @Published var optLock = true
    @Published var optBundle = true   // v2.9

    private var loggerStarted = false

    func startLogger() {
        guard !loggerStarted else { return }
        loggerStarted = true
        hd_set_logger { [weak self] line in
            self?.append("[hd] " + (line ?? ""))
        }
    }

    func append(_ s: String) {
        if Thread.isMainThread {
            log += s + "\n"
        } else {
            DispatchQueue.main.async { self.log += s + "\n" }
        }
    }

    func refresh() {
        DispatchQueue.global(qos: .userInitiated).async {
            let lines = LockEngine.stateLines()
            DispatchQueue.main.async { self.stateLines = lines }
        }
    }

    private func run(_ work: @escaping () -> Void) {
        guard !busy else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            work()
            DispatchQueue.main.async {
                self.busy = false
                self.refresh()
            }
        }
    }

    private func stepOptions() -> LockEngine.Options {
        LockEngine.Options(overrides: optOverrides, derPri: optDerPri, overlay: optOverlay,
                           qpe: optQPE, lock: optLock, bundle: optBundle)
    }

    func autoLock() {
        let slot = self.slot
        let ci = self.carrierIndex
        let opt = stepOptions()
        run { [weak self] in
            guard let self = self else { return }
            self.append("=== 一键开启锁定 (卡\(slot)) ===")
            let ok = LockEngine.autoLock(slot: slot, carrierIndex: ci, options: opt) { self.append($0) }
            self.append(ok ? "✔ 一键锁定完成" : "✘ 一键锁定失败")
        }
    }

    func manualLock() {
        let slot = self.slot
        let ci = self.carrierIndex
        let urls = self.picked
        let opt = stepOptions()
        run { [weak self] in
            guard let self = self else { return }
            self.append("=== 手动替换并锁定 (卡\(slot)) ===")
            let ok = LockEngine.manualLock(slot: slot, carrierIndex: ci, options: opt, urls: urls) { self.append($0) }
            self.append(ok ? "✔ 手动替换锁定完成" : "✘ 手动替换锁定失败")
        }
    }

    func unlock() {
        let slot = self.slot
        run { [weak self] in
            guard let self = self else { return }
            self.append("=== 解锁 / 恢复写入 (卡\(slot)) ===")
            LockEngine.unlock(slot: slot) { self.append($0) }
            self.append("✔ 已解锁")
        }
    }

    // MARK: - v2.2 诊断

    func diagPrefs() {
        run { [weak self] in
            guard let self = self else { return }
            self.append("=== 诊断：读 CommCenter 偏好 ===")
            let lines = Diagnostics.commCenterPrefs { self.append($0) }
            for l in lines { self.append(l) }
            DispatchQueue.main.async { self.diagLines = lines }
        }
    }

    func diagXPC() {
        run { [weak self] in
            guard let self = self else { return }
            self.append("=== 诊断：试连 CommCenter XPC ===")
            let lines = Diagnostics.probeXPC { self.append($0) }
            for l in lines { self.append(l) }
            DispatchQueue.main.async { self.diagLines = lines }
        }
    }
}

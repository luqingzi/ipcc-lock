//
//  ContentView.swift
//  IPCCLock
//

import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = AppModel()
    @StateObject private var net = NetworkMonitor()

    var body: some View {
        NavigationView {
            Form {
                Section("5G 类型（SA / NSA）") {
                    ForEach(net.lines, id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .textSelection(.enabled)
                    }
                    Text(net.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Picker("模式", selection: $model.mode) {
                        Text("一键锁定").tag(0)
                        Text("手动替换").tag(1)
                    }
                    .pickerStyle(.segmented)
                }

                Section("卡槽") {
                    Picker("卡槽", selection: $model.slot) {
                        Text("卡 1").tag(1)
                        Text("卡 2").tag(2)
                    }
                    .pickerStyle(.segmented)
                }

                Section("运营商") {
                    Picker("运营商", selection: $model.carrierIndex) {
                        Text("自动检测").tag(0)
                        ForEach(0..<LockEngine.carrierOptions.count, id: \.self) { i in
                            Text(LockEngine.carrierOptions[i].title).tag(i + 1)
                        }
                    }
                }

                Section("步骤开关（分步排查）") {
                    Toggle("换 bundle（symlink → x80 副本）", isOn: $model.optBundle)
                    Toggle("改 overrides 四键（5G / VoNR 开关）", isOn: $model.optOverrides)
                    Toggle("改 der.pri（频段限制 / 能力组）", isOn: $model.optDerPri)
                    Toggle("写 Overlay（carrier_N 链接 + IMS 三字段 + 5G 四键）", isOn: $model.optOverlay)
                    Toggle("QPE（Default.bundle + CarrierDefault 链接）", isOn: $model.optQPE)
                    Toggle("锁目录（0555 + uchg）", isOn: $model.optLock)
                    Text("「换 bundle」关掉 = 用系统原版 bundle（symlink 恢复原样），只走 Overlay。改 bundle 会被签名校验拦（全关也空信号 + LTE），所以想开 5G 只能从 Overlay 下手。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if model.mode == 0 {
                    Section {
                        Button {
                            model.autoLock()
                        } label: {
                            Label("一键开启锁定", systemImage: "lock.fill")
                        }
                        .disabled(model.busy)
                    }
                } else {
                    Section("手动替换") {
                        Button {
                            model.showPicker = true
                        } label: {
                            Label("选择文件或 .bundle 文件夹…", systemImage: "folder")
                        }
                        ForEach(model.picked, id: \.self) { url in
                            Text(url.lastPathComponent).font(.caption)
                        }
                        Button {
                            model.manualLock()
                        } label: {
                            Label("替换并锁定", systemImage: "lock.fill")
                        }
                        .disabled(model.busy || model.picked.isEmpty)
                    }
                }

                Section("操作") {
                    Button {
                        model.unlock()
                    } label: {
                        Label("解锁（恢复写入权限）", systemImage: "lock.open")
                    }
                    .disabled(model.busy)
                    Button {
                        model.refresh()
                    } label: {
                        Label("刷新状态", systemImage: "arrow.clockwise")
                    }
                }

                Section("诊断（v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")）") {
                    Button {
                        model.diagPrefs()
                    } label: {
                        Label("读 CommCenter 偏好", systemImage: "doc.text.magnifyingglass")
                    }
                    .disabled(model.busy)
                    Button {
                        model.diagXPC()
                    } label: {
                        Label("试连 CommCenter XPC", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .disabled(model.busy)
                    ForEach(model.diagLines, id: \.self) { line in
                        Text(line)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                }

                Section("说明") {
                    Text("写入并锁定后请重启手机（关机再开机），让 CommCenter 重新加载配置。")
                        .font(.footnote)
                    Text("一键锁定 = 写入 x80 包（含 5G 四键和 der.pri 能力组）并指向所选的卡槽；手动替换 = 选 .bundle 文件夹或单个文件覆盖后锁定。")
                        .font(.footnote)
                }

                Section("状态") {
                    ForEach(model.stateLines, id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .textSelection(.enabled)
                    }
                }

                Section("日志") {
                    ScrollView {
                        Text(model.log)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 180, maxHeight: 320)
                    Button("清空日志") { model.log = "" }
                }
            }
            .navigationTitle("IPCC 锁定")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $model.showPicker,
                          allowedContentTypes: [UTType.folder, UTType.data],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    model.picked = urls
                case .failure(let err):
                    model.append("选择文件失败: \(err.localizedDescription)")
                }
            }
        }
        .onAppear {
            model.startLogger()
            model.refresh()
            net.start()
        }
        .onDisappear {
            net.stop()
        }
    }
}

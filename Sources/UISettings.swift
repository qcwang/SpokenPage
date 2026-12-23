import AppKit
import SwiftUI

struct ModelSettingsView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("设置", systemImage: "gearshape").font(.system(size: 22, weight: .bold))
                Spacer()
                Button("完成") { store.settingsOpen = false }
                    .buttonStyle(PaperButton(prominent: true, height: 32))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.configuring != nil)
            }
            Text("本地模型").font(.system(size: 16, weight: .semibold))
            Text("应用不附带模型。可直接选择已有模型，或先设置下载位置，再按需下载。")
                .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            HStack(spacing: 12) {
                Image(systemName: "folder").font(.title2).foregroundStyle(Ink.teal)
                VStack(alignment: .leading, spacing: 4) {
                    Text("下载位置（仅用于新下载）").font(.system(size: 14, weight: .medium))
                    path(store.downloadRoot?.path ?? "尚未选择")
                }
                Spacer()
                Button(store.downloadRoot == nil ? "选择文件夹…" : "更改位置…", action: store.chooseDownloadRoot)
                    .buttonStyle(PaperButton(height: 30, horizontal: 11)).fixedSize()
                    .disabled(store.configuring != nil)
            }
            .padding(14).background(Ink.selected.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(ModelKind.allCases, id: \.self) { kind in
                        if kind != .asr { Divider() }
                        row(kind)
                    }
                }
                .padding(.horizontal, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: 248 + 12 * CGFloat(store.modelPaths.count))
            .background(Color.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.hairline))
            Group {
                if !store.modelError.isEmpty {
                    Label(store.modelError, systemImage: "exclamationmark.triangle").foregroundStyle(Color.red)
                } else if !store.modelHint.isEmpty {
                    Label(store.modelHint, systemImage: "info.circle").foregroundStyle(Ink.teal)
                } else {
                    Text("只配置语音转写时，默认使用普通转写。模型配置后可离线使用。")
                        .foregroundStyle(Ink.secondary)
                }
            }.font(.system(size: 13)).frame(height: 34, alignment: .topLeading)
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 10)
        .frame(width: 644).background(Ink.paper)
        .foregroundStyle(Ink.text).tint(Ink.teal)
        .preferredColorScheme(.light)
    }

    private func path(_ value: String) -> some View {
        Text(verbatim: value).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            .foregroundStyle(Ink.secondary).help(value).textSelection(.enabled)
    }

    private func row(_ kind: ModelKind) -> some View {
        let configured = store.modelPaths[kind.rawValue]
        let ready = kind.path(in: store.modelPaths) != nil
        return VStack(alignment: .leading, spacing: 6) {
            controls(kind, configured: configured != nil, ready: ready)
            if let configured {
                location(configured, kind: kind, ready: ready)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: configured == nil ? 82 : 94)
    }

    private func location(_ directory: String, kind: ModelKind, ready: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("本地路径").foregroundStyle(Ink.secondary).fixedSize()
            Text(verbatim: directory)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(directory, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc").frame(width: 20, height: 18)
            }
            .help("复制完整路径").accessibilityLabel("复制" + kind.title + "模型路径")
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: directory, isDirectory: true)])
            } label: {
                Image(systemName: "folder").frame(width: 20, height: 18)
            }
            .disabled(!ready)
            .help("在访达中显示").accessibilityLabel("在访达中显示" + kind.title + "模型")
        }
        .font(.system(size: 13))
        .buttonStyle(.link)
        .padding(.leading, 43)
    }

    private func controls(_ kind: ModelKind, configured: Bool, ready: Bool) -> some View {
        let name = kind == .speakers ? "Sherpa-ONNX" : kind.folder
        let size = kind == .asr ? "2.47 GB" : kind == .lm ? "2.15 GB" : "47 MB"
        return HStack(spacing: 11) {
            Image(systemName: kind == .asr ? "waveform" : kind == .lm ? "doc.text" : "person.2")
                .font(.system(size: 18)).frame(width: 32, height: 32)
                .foregroundStyle(Ink.teal).background(Ink.selected, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(kind.title).font(.system(size: 14, weight: .semibold))
                    if ready {
                        Label("已就绪", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Ink.teal)
                    } else if configured {
                        Text("路径不可用").font(.caption).foregroundStyle(.red)
                    }
                }
                if let percent = store.modelProgress, store.configuring == kind {
                    ProgressView(value: Double(percent), total: 100)
                } else {
                    path(name + "  ·  " + size)
                }
            }
            Spacer(minLength: 4)
            if store.configuring == kind {
                if let percent = store.modelProgress {
                    Text(percent == 100 ? "校验中" : "下载中  \(percent)%").monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                    Text("校验中")
                }
                Button("取消", action: store.cancelInstall)
            } else {
                HStack(spacing: 10) {
                    Button(ready ? "更换模型…" : "选择本地模型…") { store.chooseModel(kind) }
                        .buttonStyle(.link)
                    if configured {
                        Button("取消选择") { store.unlink(kind) }
                            .buttonStyle(PaperButton(height: 30, horizontal: 10))
                            .help("只移除关联，保留本地文件")
                    } else {
                        Button {
                            if store.downloadRoot == nil { store.chooseDownloadRoot() }
                            if let root = store.downloadRoot { store.configure(kind, from: root, download: true) }
                        } label: { Label("下载", systemImage: "arrow.down.circle") }
                        .buttonStyle(PaperButton(prominent: true, height: 30, horizontal: 10))
                        .help(kind == .speakers ? "从 GitHub 下载" : "从 Hugging Face 下载")
                    }
                }.disabled(store.configuring != nil).fixedSize()
            }
        }
    }
}

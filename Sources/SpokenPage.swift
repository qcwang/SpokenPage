import SwiftUI
import AppKit

@MainActor final class Lifecycle: NSObject, NSApplicationDelegate {
    let store = AppStore()
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        store.closeAllowed() ? .terminateNow : .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}

@main struct SpokenPage: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) private var lifecycle
    var body: some Scene {
        Window("声落纸",id:"main") {
            MainContent(store:lifecycle.store)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width:1180,height:840)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { lifecycle.store.settings() }.keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing:.newItem) {
                Button("新录音") { lifecycle.store.startRecording() }.keyboardShortcut("n")
                Button("导入音频…") { lifecycle.store.importAudio() }.keyboardShortcut("o")
                Button("保存") { lifecycle.store.save() }.keyboardShortcut("s")
                Button("导出当前文稿…") { lifecycle.store.export(markdown:false) }.keyboardShortcut("e",modifiers:[.command,.shift])
            }
        }
    }
}

struct MainContent: View {
    @ObservedObject var store: AppStore
    var body: some View {
        WorkspaceView(store:store)
            .preferredColorScheme(.light)
            .dropDestination(for:URL.self) { urls, _ in
                guard urls.count == 1, let first = urls.first, first.isFileURL else {
                    store.notice("请选择一个音频文件","支持 M4A、WAV、MP3。")
                    return false
                }
                store.open(first)
                return true
            }
            .onOpenURL { store.open($0) }
            .onReceive(NotificationCenter.default.publisher(for:NSWindow.didBecomeKeyNotification)) { note in
                guard let window = note.object as? NSWindow, !(window is NSPanel) else { return }
                window.standardWindowButton(.closeButton)?.target = NSApp
                window.standardWindowButton(.closeButton)?.action = #selector(NSApplication.terminate(_:))
            }

    }
}

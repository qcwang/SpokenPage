// Render the actual macOS workspace independently of production storage.
// See Docs/UI.md for the test-only invocation. This file is not an app target.
import SwiftUI
import AppKit

@main struct Inspect {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        guard CommandLine.arguments.count == 2 else { throw Failure("请输入截图输出目录。") }
        guard Ink.appIcon != nil, Ink.foldedPage != nil else { throw Failure("请将两张 PNG 资源复制到测试可执行文件旁。") }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpokenPage-UI-" + UUID().uuidString)
        let domain = "SpokenPage.Inspect." + UUID().uuidString
        let preferences = UserDefaults(suiteName: domain)!
        defer { preferences.removePersistentDomain(forName: domain) }
        let store = AppStore(library: Library(root: root), preferences: preferences)
        try render(store, at: output, name: "Settings", width: 644, height: 518)
        let demo = URL(fileURLWithPath: "/private/tmp/本地模型-" + UUID().uuidString.prefix(6))
        try FileManager.default.createDirectory(at: demo, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: demo) }
        var paths = [String: String]()
        for kind in ModelKind.allCases {
            let base = kind == .lm ? demo.appendingPathComponent("自定义目录/会议简报和精修稿使用的本地模型/MLX") : demo
            let folder = base.appendingPathComponent(kind.folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in ["model.safetensors", "config.json", "tokenizer_config.json", "preprocessor_config.json",
                         "vocab.json", "merges.txt", "tokenizer.json", "segmentation.onnx", "embedding.onnx"] {
                try Data().write(to: folder.appendingPathComponent(file))
            }
            paths[kind.rawValue] = folder.path
        }
        preferences.set(paths, forKey: "SpokenPage.models")
        let configured = AppStore(library: Library(root: root), preferences: preferences)
        precondition(ModelKind.allCases.allSatisfy { $0.path(in: configured.modelPaths) == paths[$0.rawValue] })
        try render(configured, at: output, name: "SettingsPaths", width: 644, height: 554)
        try render(store, at: output, name: "Welcome", width: 900, height: 590)
        // Fixture text and durations follow the approved concept. Never load user recordings.
        let examples: [(String, Double)] = [
            ("播客改版讨论", 1122), ("老街咖啡馆访谈", 1930), ("周末随笔", 336),
            ("选题会", 1456), ("晨间灵感", 208)
        ]
        let transcript = """
        这期节目我想先聊一个问题，为什么我们总在等一个合适的时机，才开始录第一期播客？

        不如先做三期试播。每期控制在二十分钟，聊完一个具体的问题就好。

        第一期先从身边的朋友开始，找一个最近换了工作的人，聊聊他决定离开的那个下午。

        周五之前，我把第一期的提纲发给大家。封面先用现有的版本。

        还有一个小想法，片尾留十秒钟，放一段当天录到的环境音。
        """
        let today = Date()
        let yesterday = Calendar.current.startOfDay(for: today).addingTimeInterval(-1)
        store.records = examples.enumerated().map { index, record in
            let timestamp = index == 0 ? today : yesterday.addingTimeInterval(-Double(index))
            return Project(title: record.0, updated: timestamp, duration: record.1, audio: "", transcript: transcript)
        }
        store.selected = store.records.first?.id
        store.position = 134
        // Deterministic test peaks belong to this fixture only.
        store.waveform = (1...192).map { i in
            let n = Double(i)
            return abs(sin(n / 8) * cos(n / 2)) * 0.72 + abs(sin(n / 2.3)) * 0.23
        }
        precondition(store.focus == .minutes)
        let brief = """
        讨论要点
        - 先录制 **三期试播节目**，每期围绕一个具体问题展开，时长控制在二十分钟。
        - 第一期邀请一位刚换工作的朋友，聊聊他决定离开的那个下午。

        已确认事项
        - 封面沿用现有版本，三期试播结束后再评估改版效果。

        待办事项
        - 整理第一期的采访提纲并发给大家（负责人：小王，期限：周五前，发言：说话人A）

        待确认问题
        - 片尾是否保留十秒钟现场环境音？
        """
        let blocks = ReadingBlock.parse(brief, kind: .minutes)
        precondition(blocks.count == 9 && blocks[0] == .heading("讨论要点", 2))
        precondition(blocks[6] == .item("整理第一期的采访提纲并发给大家", .tasks,
                                      ["负责人：小王", "期限：周五前", "发言：说话人A"]))
        precondition(ReadingBlock.parse("## 问题\n> 原话", kind: .polish) ==
                     [.heading("问题", 2), .quote("原话")])
        precondition(ReadingBlock.parse("说话人A：先开始。\n说话人B：好。\n说话人A：谢谢。", kind: .transcript) ==
                     [.speech("A", "先开始。"), .speech("B", "好。"), .speech("A", "谢谢。")])
        store.records[0].set(brief, for: .minutes)
        try render(store, at: output, name: "Workspace", width: 1180, height: 840)
        try render(store, at: output, name: "Compact", width: 900, height: 590)
        store.showingQuestions = true
        try render(store, at: output, name: "Ask", width: 900, height: 590)
        let version = store.records[0].briefVersion
        store.records[0].questions = [
            BriefExchange(question: "第一期采访提纲由谁负责，什么时候交？", version: version,
                          answer: "- 整理第一期的采访提纲并发给大家（负责人：小王，期限：周五前，发言：说话人A）"),
            BriefExchange(question: "这次试播的预算是多少？", version: version, answer: "找不到相关信息")
        ]
        try render(store, at: output, name: "Questions", width: 1180, height: 840)
        try render(store, at: output, name: "SmallChat", width: 900, height: 590)
        store.showingQuestions = false
        store.records[0].questions = nil
        store.records[0].minutes = nil
        store.records[0].set("""
        ## 三期试播计划
        第一期先从身边的朋友开始。我们想邀请一位刚换工作的朋友，聊聊他决定离开的那个下午。

        > 为什么我们总在等一个合适的时机，才开始录第一期播客？

        每期控制在 **二十分钟**，只聊一个具体的问题。
        """, for: .polish)
        store.records[0].revision += 1
        store.focus = .polish
        try render(store, at: output, name: "Draft", width: 900, height: 590)
        store.focus = .minutes
        try render(store, at: output, name: "EmptyMinutes", width: 900, height: 590)
        store.records[0].set("讨论要点\n- 计划先录制三期试播节目。\n\n已确认事项\n- 封面沿用现有版本。", for: .minutes)
        try render(store, at: output, name: "Minutes", width: 900, height: 590)
        store.records[0].transcript = """
        说话人A：这期节目，我们从谁开始采访？

        说话人B：我想找一位刚换工作的朋友，聊聊他决定离开的那个下午。

        说话人C：要不要加一段音乐？我还没想好。

        说话人A：先不定。小王周五之前交提纲，我们看完再讨论。
        """
        store.records[0].polish = nil
        store.records[0].set("""
        说话人A：这期节目先采访谁？

        说话人B：我想找一位刚换工作的朋友，聊聊他决定离开的那个下午。

        说话人C：要不要加一段音乐？我还没想好。

        说话人A：先不定。小王周五前交提纲，我们看完再讨论。
        """, for: .polish)
        store.focus = .transcript
        try render(store, at: output, name: "Speakers", width: 1180, height: 840)
        let sampleText = store.records[0].transcript
        store.records[0].replaceTranscript("说话人A：第一期采访谁？\n\n说话人B：【转写待核对 00:12:30–00:12:32】我想找一位刚换工作的朋友。")
        try render(store, at: output, name: "ReviewAudio", width: 900, height: 590)
        store.records[0].replaceTranscript(sampleText)
        store.status = "正在整理简报纪要 · 第 1 / 5 段"
        store.jobID = store.selected
        store.jobKind = .minutes
        store.search = "采访"
        store.records[0].title = String(repeating: "很长的录音标题", count: 7)
        store.position = 3611
        store.records[0].duration = 6324
        try render(store, at: output, name: "Processing", width: 900, height: 590)
        store.status = ""
        store.jobID = nil
        store.jobKind = nil
        store.search = ""
        store.records[0].title = examples[0].0
        store.records[0].duration = examples[0].1
        store.recording = true
        store.elapsed = 193
        store.level = 0.68
        try render(store, at: output, name: "Recording", width: 900, height: 590)
    }

    @MainActor static func render(_ store: AppStore, at output: URL, name: String, width: CGFloat, height: CGFloat) throws {
        let content = name.hasPrefix("Settings") ? AnyView(ModelSettingsView(store: store)) : AnyView(WorkspaceView(store: store))
        let view = NSHostingView(rootView: content.preferredColorScheme(.light))
        view.sizingOptions = []
        let bounds = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = view
        view.frame = bounds
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.18))
        print(name, view.bounds.size, bounds.size)
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw Failure("无法按目标尺寸生成 " + name)
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure("PNG 编码失败") }
        try png.write(to: output.appendingPathComponent(name + ".png"))
    }
}

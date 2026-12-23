import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class AppStore: ObservableObject {
    @Published var records: [Project] = []
    @Published var selected: UUID?
    @Published var search = ""
    @Published var focus: DraftKind = .minutes
    @Published var saveState = "已保存"
    @Published var settingsOpen = false
    @Published var modelHint = ""
    @Published var modelError = ""
    @Published var configuring: ModelKind?
    @Published var modelProgress: Int?
    @Published private(set) var modelPaths: [String: String]
    @Published private(set) var downloadRoot: URL?
    private var installer: EngineJob?
    private let preferences: UserDefaults
    private static let modelsKey = "SpokenPage.models"
    private static let rootKey = "SpokenPage.downloadRoot"
    @Published var status = ""
    @Published var jobID: UUID?
    @Published var jobKind: DraftKind?
    @Published var questionID: UUID?
    @Published var showingQuestions = false
    @Published var recording = false
    @Published var paused = false
    @Published var elapsed = 0.0
    @Published var level = 0.0
    @Published var playing = false
    @Published var position = 0.0
    @Published var speed = 1.0
    @Published var waveform: [Double] = []
    private var recorder: AVAudioRecorder?
    private var pending: Project?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var audioTask: Task<Void,Never>?
    private var saving: Task<Void,Never>?
    private var dirty = Set<UUID>()
    private var engine: EngineJob?
    private let library: Library
    private let lastKey = "SpokenPage.last"
    var current: Project? { records.first { $0.id == selected } }
    var projects: [Project] {
        records.filter { $0.matches(search.trimmingCharacters(in:.whitespacesAndNewlines)) }.sorted { $0.updated > $1.updated }
    }
    var busy: Bool { recording || !status.isEmpty }
    var canCancel: Bool { engine != nil }
    init(library: Library = .standard, preferences: UserDefaults = .standard) {
        self.preferences = preferences
        modelPaths = preferences.dictionary(forKey: Self.modelsKey) as? [String: String] ?? [:]
        downloadRoot = preferences.url(forKey: Self.rootKey)
        self.library = library
        let (items, skipped) = library.read()
        records = items
        selected = items.first { $0.id.uuidString == preferences.string(forKey:lastKey) }?.id ?? items.first?.id
        focus = current?.openingDraft ?? .minutes
        loadSound()
        if skipped > 0 { Task { notice("有 \(skipped) 条记录无法读取", "原文件已保留在 \(library.root.path)") } }
    }
    func settings(for missing: ModelKind? = nil) {
        modelHint = missing.map { "请先配置「\($0.title)」模型，完成后重试。" } ?? ""
        modelError = ""
        settingsOpen = true
    }
    func chooseDownloadRoot() {
        let panel = NSOpenPanel()
        panel.title = "选择模型下载位置"
        panel.prompt = "选择位置"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = downloadRoot
        if panel.runModal() == .OK, let url = panel.url {
            downloadRoot = url
            preferences.set(url, forKey: Self.rootKey)
            modelError = ""
        }
    }
    func chooseModel(_ kind: ModelKind) {
        let panel = NSOpenPanel()
        panel.title = "选择" + kind.title + "模型"
        panel.prompt = "选择模型"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = kind == .speakers ? "请选择含 segmentation.onnx 和 embedding.onnx 的文件夹。" :
            "请选择 " + kind.folder + " 的文件夹或其中的 model.safetensors。"
        let suggested = kind == .speakers ?
            Runtime().root.appendingPathComponent("Engine/Speakers") :
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Models")
        if let path = modelPaths[kind.rawValue] { panel.directoryURL = URL(fileURLWithPath: path) }
        else if let root = downloadRoot { panel.directoryURL = root }
        else if FileManager.default.fileExists(atPath: suggested.path) { panel.directoryURL = suggested }
        if panel.runModal() == .OK, let url = panel.url { configure(kind, from: url) }
    }
    func unlink(_ kind: ModelKind) {
        guard configuring == nil else { return }
        modelPaths.removeValue(forKey: kind.rawValue)
        preferences.set(modelPaths, forKey: Self.modelsKey)
        modelError = ""
        modelHint = "已取消选择，模型文件仍保留在原处。"
    }
    func configure(_ kind: ModelKind, from url: URL, download: Bool = false) {
        guard configuring == nil else { return }
        let job = EngineJob()
        installer = job
        configuring = kind
        modelProgress = download ? 0 : nil
        modelError = ""
        modelHint = ""
        Task { [self] in
            let result = await Task.detached(priority: .userInitiated) { [weak self] in
                Result {
                    try job.configure(kind, url: url, download: download) { [weak self] phase in
                        DispatchQueue.main.async { [weak self] in
                            if self?.installer === job { self?.modelProgress = Int(phase) }
                        }
                    }
                }
            }.value
            guard installer === job else { return }
            installer = nil
            configuring = nil
            modelProgress = nil
            switch result {
            case .success(let path):
                guard !path.isEmpty else { modelError = "模型校验未完成，请重试。"; return }
                modelPaths[kind.rawValue] = path
                preferences.set(modelPaths, forKey: Self.modelsKey)
                modelHint = kind.title + "模型已就绪。"
            case .failure(let error):
                modelError = error.localizedDescription
            }
        }
    }
    func cancelInstall() {
        installer?.cancel()
        installer = nil
        configuring = nil
        modelProgress = nil
        modelHint = "已取消，原有设置保持不变。"
    }
    @discardableResult
    func notice(_ title: String, _ message: String, confirm: String? = nil) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let confirm {
            alert.addButton(withTitle:confirm)
            alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
        } else { alert.addButton(withTitle:"知道了") }
        return alert.runModal() == .alertFirstButtonReturn
    }
    func select(_ id: UUID) {
        guard !recording, id != selected, records.contains(where: { $0.id == id }), flush() else { return }
        showingQuestions = false
        selected = id
        preferences.set(id.uuidString,forKey:lastKey)
        focus = current?.openingDraft ?? .minutes
        loadSound()
    }
    func delete(_ id: UUID) {
        guard !recording, jobID != id, let p = records.first(where:{ $0.id == id }),
              notice("删除「\(p.title)」？","将移除应用内的原音、关联稿件和简报问答。导入来源和已导出的文件不受影响。",confirm:"删除") else { return }
        do {
            try FileManager.default.trashItem(at:library.folder(id),resultingItemURL:nil)
            dirty.remove(id)
            records.removeAll { $0.id == id }
            if id == selected {
                showingQuestions = false
                selected = projects.first?.id ?? records.first?.id
                focus = current?.openingDraft ?? .minutes
                loadSound()
            }
            save()
        } catch { notice("删除失败",error.localizedDescription) }
    }
    func rename(_ title: String) {
        guard let i = records.firstIndex(where:{ $0.id == selected }), title != records[i].title else { return }
        records[i].title = title
        records[i].updated = Date()
        scheduleSave(records[i].id)
    }
    func edit(_ text: String, kind k: DraftKind) {
        guard let i = records.firstIndex(where:{ $0.id == selected }), text != records[i].text(k),
              !(jobID == selected && jobKind == k) else { return }
        records[i].set(text,for:k)
        scheduleSave(records[i].id)
    }
    private func scheduleSave(_ id: UUID) {
        dirty.insert(id)
        saveState = "保存中"
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds:400_000_000)
            if !Task.isCancelled { save() }
        }
    }
    func save() {
        for id in Array(dirty) {
            guard let i = records.firstIndex(where: { $0.id == id }) else { continue }
            var copy = records[i]
            if copy.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { copy.title = "未命名录音" }
            do {
                try library.write(copy)
                dirty.remove(id)
            } catch { saveState = "保存失败 · 重试"; return }
        }
        saveState = "已保存"
    }
    private func flush() -> Bool {
        save()
        if !dirty.isEmpty {
            notice("尚未保存","请检查剩余空间和资料库权限，或先复制正文。")
            return false
        }
        return true
    }
    func copyText() {
        guard let text = current?.text(focus), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text,forType:.string)
    }
    func export(markdown: Bool) {
        guard let p = current, !p.text(focus).isEmpty, flush() else { return }
        let panel = NSSavePanel()
        let ext = markdown ? "md" : "txt"
        let payload = p.exported(focus,markdown:markdown)
        panel.allowedContentTypes = [UTType(filenameExtension:ext) ?? .plainText]
        let name = p.title.components(separatedBy:CharacterSet(charactersIn:"/:\n")).joined(separator:"-")
        panel.nameFieldStringValue = "\(name)-\(focus.rawValue).\(ext)"
        if panel.runModal() == .OK, let url = panel.url {
            do { try payload.write(to:url,atomically:true,encoding:.utf8) }
            catch { notice("导出失败",error.localizedDescription) }
        }
    }
    func importAudio() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Audio,.wav,.mp3]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }
    func open(_ url: URL) {
        guard !busy else { notice("正在处理其他任务","请等当前任务结束后再导入。"); return }
        guard flush() else { return }
        status = "正在导入音频"
        let lib = library
        Task {
            do {
                let p = try await Task.detached(priority:.userInitiated) { try lib.ingest(url) }.value
                status = ""
                add(p)
            } catch {
                status = ""
                notice("导入失败","请检查是否为可播放的 M4A、WAV 或 MP3。\n"+error.localizedDescription)
            }
        }
    }
    private func add(_ p: Project, start: Bool = true) {
        records.insert(p,at:0)
        search = ""
        select(p.id)
        if start && selected == p.id { transcribe() }
    }
    func transcribe() { transcribe(speakers: ModelKind.speakers.path(in: modelPaths) == nil ? 1 : 0) }
    func transcribe(speakers: Int) { begin(.transcript, speakers: speakers) }

    func restoreTranscript() {
        guard !busy, let i = records.firstIndex(where: { $0.id == selected }),
              let old = records[i].previousTranscript, flush(),
              notice("恢复上次转写前的原稿？", "当前稿将与备份互换。两种整理稿保持不变。", confirm: "恢复") else { return }
        records[i].replaceTranscript(old)
        focus = .transcript
        dirty.insert(records[i].id)
        save()
    }
    func generate(_ type: DraftKind) { begin(type) }
    @discardableResult
    func ask(_ input: String, in projectID: UUID) -> Bool {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, selected == projectID, let p = current,
              !p.text(.minutes).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !question.isEmpty, question.unicodeScalars.count <= 500 else { return false }
        let turn = BriefExchange(question: question, version: p.briefVersion)
        begin(.minutes, turn: turn)
        return questionID == turn.id
    }
    private func begin(_ type: DraftKind, speakers: Int = 0, turn: BriefExchange? = nil) {
        guard !busy, let p = current, flush() else { return }
        let isASR = type == .transcript
        guard isASR || turn != nil || !p.transcript.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        let required: ModelKind = isASR ? .asr : .lm
        guard required.path(in: modelPaths) != nil else {
            if isASR && p.transcript.isEmpty { focus = .transcript }
            settings(for: required)
            return
        }
        if isASR && speakers != 1 && ModelKind.speakers.path(in: modelPaths) == nil {
            settings(for: .speakers)
            return
        }
        if let turn, let i = records.firstIndex(where: { $0.id == p.id }) {
            // Save before inference. An unanswered turn survives cancellation or relaunch.
            if records[i].questions == nil { records[i].questions = [] }
            records[i].questions?.append(turn)
            dirty.insert(p.id)
            guard flush() else { return }
            questionID = turn.id
        } else if !p.text(type).isEmpty {
            if isASR {
                let mode = speakers == 0 ? "自动区分说话人" : speakers == 1 ? "普通转写" : "按 \(speakers) 人区分"
                guard notice("以「\(mode)」重新转写？", "将从原音重新识别。成功后保留当前原稿作为唯一备份，可在「区分说话人」菜单中恢复。整理稿保持不变。", confirm:"重新转写") else { return }
            } else if !notice("替换现有\(type.rawValue)？","仅在成功后替换，当前稿中的手动修改会丢失。",confirm:"重新生成") {
                return
            }
        }
        if isASR { focus = .transcript }
        let work = EngineJob(paths: modelPaths)
        let path = library.audio(p)
        engine = work
        jobKind = type
        jobID = p.id
        status = turn != nil ? "正在查找简报原文" : isASR ? "正在准备转写" : "正在生成\(type.rawValue)"
        Task { [self] in
            let result = await Task.detached(priority:.userInitiated) { [weak self] in
                Result {
                    try work.run(kind:type,source:p,url:path,speakers:speakers,question:turn?.question) { [weak self] phase in
                        DispatchQueue.main.async { [weak self] in
                            if self?.engine === work { self?.status = phase }
                        }
                    }
                }
            }.value
            guard engine === work else { return }
            clearTask()
            guard let i = records.firstIndex(where:{ $0.id == p.id }) else { return }
            switch result {
            case .success(let text):
                if let turn {
                    guard let j = records[i].questions?.firstIndex(where: { $0.id == turn.id }) else { return }
                    records[i].questions?[j].answer = text
                } else if isASR { records[i].replaceTranscript(text) }
                else { records[i].set(text,for:type,from:p.revision) }
                if selected == p.id && turn == nil {
                    focus = type
                }
            case .failure(let error):
                if turn != nil { notice("未能查询简报", error.localizedDescription) }
                else if isASR { records[i].message = error.localizedDescription }
                else { notice("未能生成\(type.rawValue)",error.localizedDescription) }
            }
            dirty.insert(p.id)
            save()
        }
    }
    private func clearTask() {
        questionID = nil
        engine = nil
        jobKind = nil
        jobID = nil
        status = ""
    }
    func cancel() {
        guard let engine else { return }
        engine.cancel()
        if jobKind == .transcript, let i = records.firstIndex(where: { $0.id == jobID }) {
            records[i].message = "已取消转写，原音已保留"
            dirty.insert(records[i].id)
            save()
        }
        clearTask()
    }

    private func ticking() {
        timer?.invalidate()
        let t = Timer(timeInterval:0.1,repeats:true) { [weak self] timer in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { timer.invalidate(); return }
                if let recorder, recording, !paused {
                    recorder.updateMeters()
                    elapsed = recorder.currentTime
                    level = min(1,max(0,(Double(recorder.averagePower(forChannel:0))+55)/55))
                    if !recorder.isRecording { finishRecording() }
                } else if let player, playing {
                    position = player.currentTime
                    if !player.isPlaying {
                        playing = false
                        position = 0
                        timer.invalidate()
                    }
                } else { timer.invalidate() }
            }
        }
        timer = t
        RunLoop.main.add(t,forMode:.common)
    }
    private func loadSound() {
        timer?.invalidate()
        player?.stop()
        player = nil
        playing = false
        position = 0
        waveform = []
        audioTask?.cancel()
        guard let p = current else { return }
        let path = library.audio(p)
        audioTask = Task.detached(priority:.utility) { [weak self] in
            guard let samples = try? AudioTools.peaks(path), !Task.isCancelled else { return }
            await self?.applyPeaks(samples, id:p.id)
        }
    }
    private func applyPeaks(_ samples:[Double],id:UUID) {
        if selected == id { waveform = samples }
    }
    func togglePlay() {
        guard !recording, let p = current else { return }
        if playing {
            player?.pause()
            playing = false
            return
        }
        do {
            if player == nil { player = try AVAudioPlayer(contentsOf:library.audio(p)) }
            guard let player else { return }
            player.enableRate = true
            player.rate = Float(speed)
            player.currentTime = position >= player.duration ? 0 : position
            guard player.play() else { throw Failure("未找到可用的音频输出。") }
            playing = true
            ticking()
        } catch { notice("无法回放原音",error.localizedDescription) }
    }
    func setSpeed(_ speed: Double) {
        self.speed = speed
        player?.rate = Float(speed)
    }
    func seek(_ seconds: Double) {
        position = max(0,min(seconds,current?.duration ?? 0))
        player?.currentTime = position
    }
    func startRecording() {
        guard !busy, flush() else { return }
        status = "正在检查麦克风"
        Task {
            let ok = await AVCaptureDevice.requestAccess(for:.audio)
            status = ""
            guard ok else {
                if notice("麦克风权限未开启","请在系统设置的「隐私与安全性」中允许声落纸访问麦克风。仍可导入已有音频。",confirm:"打开系统设置") {
                    NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }
                return
            }
            if playing { togglePlay() }
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd HH.mm"
            let p = Project(title:"录音 " + fmt.string(from:Date()),audio:"recording.caf",message:"等待转写")
            do {
                try library.prepare(p)
                let rec = try AVAudioRecorder(url:library.audio(p),settings:[
                    AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:24000.0,AVNumberOfChannelsKey:1,
                    AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false])
                rec.isMeteringEnabled = true
                guard rec.record() else { throw Failure("请检查麦克风是否可用。") }
                recorder = rec
                pending = p
                recording = true
                paused = false
                elapsed = 0
                level = 0
                ticking()
            } catch { notice("录音启动失败",error.localizedDescription) }
        }
    }
    func togglePause() {
        guard let recorder else { return }
        if paused {
            guard recorder.record() else { notice("无法继续录音","请结束并保存已录部分。"); return }
            paused = false
            ticking()
        } else {
            recorder.pause()
            paused = true
            level = 0
        }
    }
    func finishRecording() { _ = finish(start:true) }
    private func finish(start: Bool) -> Bool {
        guard var p = pending else { return true }
        recorder?.stop()
        recorder = nil
        recording = false
        paused = false
        pending = nil
        do {
            p.duration = try AudioTools.duration(library.audio(p))
            try library.write(p)
            add(p,start:start)
            return true
        } catch {
            notice("未能保存完整记录","如有已写入的录音，已保留在 \(library.folder(p.id).path)\n" + error.localizedDescription)
            return false
        }
    }
    func closeAllowed() -> Bool {
        if configuring != nil {
            guard notice("正在配置模型", "退出将取消本次配置，已有模型保持不变。", confirm: "取消配置并退出") else { return false }
            cancelInstall()
        }
        if recording {
            guard notice("录音仍在进行","结束并保存后，下次打开可继续转写。",confirm:"结束并保存"), finish(start:false) else { return false }
        }
        if busy {
            guard canCancel, notice("处理尚未完成","退出会取消当前任务，保留原音和已保存的稿件。",confirm:"取消任务并退出") else { return false }
            cancel()
        }
        return flush()
    }
}

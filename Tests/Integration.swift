import AppKit
import AVFoundation

@main struct Integration {
    @MainActor static func main() async throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = Library(root:base.appendingPathComponent("db"))
        try files.createDirectory(at:base,withIntermediateDirectories:true)
        defer { try? files.removeItem(at:base) }
        let inputs = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath:$0) }
        precondition(!inputs.isEmpty)
        for input in inputs {
            let tmp = base.appendingPathComponent("待核对 声音."+input.pathExtension)
            try files.copyItem(at:input,to:tmp)
            let p = try db.ingest(tmp)
            try files.removeItem(at:tmp)
            let peaks = try AudioTools.peaks(db.audio(p))
            let player = try AVAudioPlayer(contentsOf:db.audio(p))
            precondition(player.duration > 0 && peaks.count == 192 && peaks.max()! > 0)
            print("OK",input.pathExtension,p.duration,"秒，独立副本、波形和播放解码")
        }
        let broken = base.appendingPathComponent("坏文件.m4a")
        try Data("bad audio".utf8).write(to:broken)
        do {
            _ = try db.ingest(broken)
            fatalError("Invalid audio accepted")
        } catch { print("OK 损坏文件已拒绝") }
        let loaded = db.read()
        precondition(loaded.1 == 0 && loaded.0.count == inputs.count)
        let interrupted = Project(title:"测试恢复",audio:"recording.caf")
        try db.prepare(interrupted)
        try files.copyItem(at:URL(fileURLWithPath:".build/fixtures/recording.caf"),to:db.audio(interrupted))
        let recovered = db.read()
        precondition(recovered.0.first { $0.id == interrupted.id }?.duration ?? 0 > 0)
        print("OK 仅有 CAF 的录音重开后恢复")
        let domain = "SpokenPage.Tests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        let store = AppStore(library: db, preferences: prefs)
        precondition(store.modelPaths.isEmpty && store.downloadRoot == nil)
        precondition(store.focus == .minutes)
        store.transcribe()
        precondition(store.settingsOpen && !store.busy)
        store.settingsOpen = false
        let models = files.homeDirectoryForCurrentUser.appendingPathComponent("Models")
        let local = base.appendingPathComponent("已有模型 自选目录")
        try files.createSymbolicLink(at: local, withDestinationURL: models.appendingPathComponent(ModelKind.asr.folder))
        store.configure(.asr, from: local.appendingPathComponent("model.safetensors"))
        try await wait(store)
        guard store.modelPaths["asr"] == local.path else { throw Failure("本地转写模型校验失败 " + store.modelError) }
        store.configure(.asr, from: models.appendingPathComponent(ModelKind.lm.folder))
        try await wait(store)
        precondition(!store.modelError.isEmpty && store.modelPaths["asr"] == local.path)
        store.configure(.lm, from: models)
        try await wait(store)
        guard ModelKind.lm.path(in: store.modelPaths) != nil else { throw Failure(store.modelError) }
        store.configure(.lm, from: models)
        store.cancelInstall()
        precondition(store.configuring == nil && store.modelPaths.count == 2)
        print("PASS 空配置、独立模型路径、错误选择保护、取消配置")
        let wav = loaded.0.first { $0.audio.hasSuffix(".wav") }!
        var review = wav
        review.message = "某一段转写过长，可能不完整。请拆分录音后重试。"
        precondition(review.openingDraft == .transcript && review.transcriptionNotice.contains("自动拆分"))
        review.replaceTranscript("第一次转写")
        review.replaceTranscript("开头【转写待核对 01:05:07–01:05:10】结尾")
        precondition(review.firstReviewTime == 3907 && review.message.contains("回听"))
        precondition(review.previousTranscript == "第一次转写")
        review.set("已经核对", for: .transcript)
        precondition(review.firstReviewTime == nil && review.message.isEmpty)
        precondition(DraftKind.allCases.map(\.rawValue) == ["简报纪要", "精修稿", "原稿"])
        store.selected = wav.id
        store.records = loaded.0
        store.transcribe()
        store.cancel()
        precondition(!store.busy && store.current!.message.contains("取消"))
        store.transcribe()
        try await wait(store)
        let raw = store.current!.transcript
        precondition(store.focus == .transcript)
        store.seek(-10)
        precondition(store.position == 0)
        store.seek(10)
        precondition(store.position == min(10, wav.duration))
        store.seek(wav.duration + 10)
        precondition(store.position == wav.duration)
        store.seek(2)
        print("ASR",raw,store.current!.message)
        guard !raw.isEmpty else { throw Failure(store.current!.message) }
        let text = "今天我们讨论播客改版。第一期先做十分钟，不对，改为十五分钟。小陈负责在周五之前交提纲。要不要加一段音乐还没有决定。"
        store.edit(text,kind:.transcript)
        store.generate(.polish)
        try await wait(store)
        let polished = store.current!.text(.polish)
        precondition(store.focus == .polish && store.position == 2)
        print("精修稿", polished)
        precondition(!polished.isEmpty && store.current!.transcript == text)
        store.edit(polished+"。已核对",kind:.polish)
        store.generate(.minutes)
        store.edit(text+"暂缓发布。",kind:.transcript)
        try await wait(store)
        let p = store.current!
        precondition(store.focus == .minutes && store.position == 2)
        for tab in DraftKind.allCases {
            store.focus = tab
            precondition(!p.text(store.focus).isEmpty && p.exported(store.focus, markdown: false) == p.text(tab))
        }
        print("纪要",p.text(.minutes))
        precondition(p.stale(.minutes) && p.stale(.polish) && p.text(.polish).hasSuffix("已核对") && !p.text(.minutes).isEmpty)
        let entries = p.text(.minutes).components(separatedBy:"待办事项").last?.components(separatedBy:"待确认问题").first ?? ""
        precondition(!entries.contains("音乐") && entries.contains("小陈") && entries.contains("周五"))
        precondition(p.text(.minutes).contains("音乐") && p.text(.minutes).contains("十五分钟"))
        let exported = p.exported(.minutes, markdown: true)
        precondition(exported.hasPrefix("# " + p.title + " · 简报纪要\n\n") && exported.contains("## 待办事项"))
        precondition(exported.components(separatedBy: "\n").dropFirst(2).joined(separator: "\n")
            .replacingOccurrences(of: "## ", with: "") == p.text(.minutes))
        precondition(p.exported(.transcript, markdown:true).hasPrefix("# " + p.title + " · 原稿\n\n"))
        precondition(p.exported(.polish,markdown:false) == polished+"。已核对")
        let reloaded = AppStore(library: db, preferences: prefs)
        precondition(reloaded.modelPaths == store.modelPaths)
        reloaded.search = "已核对"
        precondition(reloaded.projects.count == 1 && reloaded.projects[0].text(.minutes) == p.text(.minutes))
        print("PASS 转写取消与重试、独立整理、编辑保护、保存搜索与导出正文")
        precondition(p.questions == nil && !store.ask("  ", in: wav.id))
        let brief = "已确认事项\n- 封面沿用现有版本。\n待办事项\n- 整理采访提纲并发给大家（负责人：小王，期限：周五前，发言：说话人A）"
        store.edit(brief, kind: .minutes)
        let version = store.current!.briefVersion
        let other = store.records.first { $0.id != wav.id }!.id
        precondition(store.ask("采访提纲什么时候交？", in: wav.id))
        precondition(!store.ask("重复提交", in: wav.id))
        precondition(db.read().0.first { $0.id == wav.id }?.questions?.count == 1)
        store.edit("并发改写", kind: .minutes)
        store.select(other)
        try await wait(store)
        precondition(store.current?.questions == nil && !store.ask("其他记录", in: wav.id))
        store.select(wav.id)
        precondition(store.current?.questions?.first?.answer == String(brief.split(separator: "\n").last!))
        precondition(store.current?.text(.minutes) == brief && store.current?.revision == p.revision)
        // This fact occurs only in the transcript, never in the brief.
        precondition(store.ask("第一期节目时长是多少分钟？", in: wav.id))
        try await wait(store)
        precondition(store.current?.questions?.last?.answer == "找不到相关信息")
        store.edit("已确认事项\n- 封面沿用现有版本。", kind: .minutes)
        precondition(store.ask("有哪些待办事项？", in: wav.id))
        try await wait(store)
        precondition(store.ask("取消测试", in: wav.id))
        store.cancel()
        let saved = db.read().0.first { $0.id == wav.id }!
        let history = saved.questions!
        precondition(history.count == 4 && history[0].version == version && history[0].version != saved.briefVersion)
        precondition(history[2].answer == "找不到相关信息" && history[2].version == saved.briefVersion)
        precondition(history[3].answer == nil && saved.matches("取消测试") && saved.matches("小王"))
        precondition(saved.transcript == p.transcript && saved.polish?.body == p.polish?.body)
        print("PASS 简报原文、无依据拒答、跨录音隔离、旧版问答、取消和重载")
    }
    @MainActor static func wait(_ store:AppStore) async throws {
        let end = Date().addingTimeInterval(120)
        while (store.busy || store.configuring != nil) && end > Date() { try await Task.sleep(nanoseconds:100_000_000) }
        if store.busy || store.configuring != nil { store.cancelInstall(); store.cancel(); throw Failure("处理超时") }
    }
}
